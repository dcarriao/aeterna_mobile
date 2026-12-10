import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const WINDOW_MS = 60_000;
const MAX_REQUESTS = 20;
const requests = new Map<string, { started: number; count: number }>();

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

serve(async (req) => {
  if (req.method !== 'POST') return new Response('Method not allowed', { status: 405 });

  const authorization = req.headers.get('Authorization');
  if (!authorization?.startsWith('Bearer ')) return json({ error: 'unauthorized' }, 401);
  const token = authorization.slice('Bearer '.length);
  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_ANON_KEY')!,
    { global: { headers: { Authorization: authorization } } },
  );

  const { data: authData, error: authError } = await supabase.auth.getUser(token);
  if (authError || !authData.user) return json({ error: 'unauthorized' }, 401);
  const { data: pessoa, error: pessoaError } = await supabase
    .from('pessoas')
    .select('id')
    .or(`auth_user_id.eq.${authData.user.id},auth_id.eq.${authData.user.id}`)
    .maybeSingle();
  if (pessoaError || !pessoa) return json({ error: 'user mapping not found' }, 403);

  const now = Date.now();
  const current = requests.get(String(pessoa.id));
  if (!current || now - current.started >= WINDOW_MS) {
    requests.set(String(pessoa.id), { started: now, count: 1 });
  } else if (current.count >= MAX_REQUESTS) {
    return json({ error: 'rate limit exceeded' }, 429);
  } else {
    current.count++;
  }

  let payload: Record<string, unknown>;
  try { payload = await req.json(); } catch { return json({ error: 'invalid json' }, 400); }
  if (!Array.isArray(payload.messages) || typeof payload.model !== 'string') {
    return json({ error: 'invalid chat completion payload' }, 400);
  }

  const apiKey = Deno.env.get('OPENAI_API_KEY');
  if (!apiKey) return json({ error: 'service unavailable' }, 503);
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
    return new Response(body, { status: response.status, headers: { 'Content-Type': 'application/json' } });
  } catch {
    return json({ error: 'upstream timeout or unavailable' }, 504);
  } finally {
    clearTimeout(timeout);
  }
});
