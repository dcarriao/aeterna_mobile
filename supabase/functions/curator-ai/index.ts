import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const WINDOW_MS = 60_000;
const MAX_REQUESTS = 20;
const requests = new Map<string, { started: number; count: number }>();
const DEFAULT_ALLOWED_ORIGINS = new Set([
  'http://localhost:5173',
  'http://127.0.0.1:5173',
  'http://localhost:8501',
  'http://127.0.0.1:8501',
  'https://aeterna.streamlit.app',
  'https://www.aeternalegado.com.br',
  'https://aeternalegado.com.br',
]);

function allowedOrigins(): Set<string> {
  const configured = Deno.env.get('CURATOR_ALLOWED_ORIGINS')
    ?.split(',')
    .map((origin) => origin.trim())
    .filter(Boolean) ?? [];
  return new Set([...DEFAULT_ALLOWED_ORIGINS, ...configured]);
}

function corsHeaders(origin: string | null): Headers {
  const headers = new Headers({
    'Content-Type': 'application/json',
    'Cache-Control': 'no-store',
    Vary: 'Origin',
  });
  if (origin && allowedOrigins().has(origin)) {
    headers.set('Access-Control-Allow-Origin', origin);
    headers.set('Access-Control-Allow-Methods', 'POST, OPTIONS');
    headers.set(
      'Access-Control-Allow-Headers',
      'authorization, x-client-info, apikey, content-type, x-supabase-api-version',
    );
    headers.set('Access-Control-Max-Age', '86400');
  }
  return headers;
}

function json(data: unknown, status = 200, origin: string | null = null) {
  return new Response(JSON.stringify(data), {
    status,
    headers: corsHeaders(origin),
  });
}

serve(async (req) => {
  const origin = req.headers.get('Origin');
  if (origin && !allowedOrigins().has(origin)) {
    return json({ error: 'origin_not_allowed' }, 403, origin);
  }
  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: corsHeaders(origin) });
  }
  if (req.method !== 'POST') return json('Method not allowed', 405, origin);

  const authorization = req.headers.get('Authorization');
  if (!authorization?.startsWith('Bearer ')) return json({ error: 'unauthorized' }, 401, origin);
  const token = authorization.slice('Bearer '.length);
  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_ANON_KEY')!,
    { global: { headers: { Authorization: authorization } } },
  );

  const { data: authData, error: authError } = await supabase.auth.getUser(token);
  if (authError || !authData.user) return json({ error: 'unauthorized' }, 401, origin);
  const { data: pessoa, error: pessoaError } = await supabase
    .from('pessoas')
    .select('id')
    .or(`auth_user_id.eq.${authData.user.id},auth_id.eq.${authData.user.id}`)
    .maybeSingle();
  if (pessoaError || !pessoa) return json({ error: 'user mapping not found' }, 403, origin);

  const now = Date.now();
  const current = requests.get(String(pessoa.id));
  if (!current || now - current.started >= WINDOW_MS) {
    requests.set(String(pessoa.id), { started: now, count: 1 });
  } else if (current.count >= MAX_REQUESTS) {
    return json({ error: 'rate limit exceeded' }, 429, origin);
  } else {
    current.count++;
  }

  let payload: Record<string, unknown>;
  try { payload = await req.json(); } catch { return json({ error: 'invalid json' }, 400, origin); }
  if (!Array.isArray(payload.messages) || typeof payload.model !== 'string') {
    return json({ error: 'invalid chat completion payload' }, 400, origin);
  }

  const apiKey = Deno.env.get('OPENAI_API_KEY');
  if (!apiKey) return json({ error: 'service unavailable' }, 503, origin);
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 25_000);
  try {
    const response = await fetch('https://api.openai.com/v1/chat/completions', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${apiKey}` },
      body: JSON.stringify(payload),
      signal: controller.signal,
    });
    const body = await response.text();
    const headers = corsHeaders(origin);
    headers.set('Access-Control-Expose-Headers', 'x-request-id');
    return new Response(body, { status: response.status, headers });
  } catch {
    return json({ error: 'upstream timeout or unavailable' }, 504, origin);
  } finally {
    clearTimeout(timeout);
  }
});
