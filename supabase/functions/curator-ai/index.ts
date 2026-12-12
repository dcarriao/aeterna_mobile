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

function text(value: unknown): string {
  return typeof value === 'string' ? value.trim() : '';
}

function buildMemorialMessages(context: Record<string, unknown>, question: string) {
  const memorial = (context.memorial ?? {}) as Record<string, unknown>;
  const person = (context.pessoa_canonica ?? {}) as Record<string, unknown>;
  const relationships = Array.isArray(context.relacionamentos) ? context.relacionamentos : [];
  const memories = Array.isArray(context.memorias) ? context.memorias : [];
  const contributions = Array.isArray(context.contribuicoes_aprovadas) ? context.contribuicoes_aprovadas : [];
  const enrichments = Array.isArray(context.enriquecimentos_aprovados) ? context.enriquecimentos_aprovados : [];
  const history = Array.isArray(context.conversa_historica) ? context.conversa_historica.slice(-24) : [];
  const structured = [
    `Memorial: ${text(memorial.nome)} (${text(memorial.parentesco) || 'família'})`,
    `Pessoa canônica: ${text(person.nome)} ${text(person.sobrenome)}`.trim(),
    `Biografia vigente: ${text(memorial.biografia) || 'não há biografia consolidada'}`,
    `Relacionamentos confirmados: ${JSON.stringify(relationships)}`,
    `Memórias formalmente associadas e autorizadas: ${JSON.stringify(memories)}`,
    `Contribuições aprovadas: ${JSON.stringify(contributions)}`,
    `Enriquecimentos aprovados: ${JSON.stringify(enrichments)}`,
    `Histórico da conversa (continuidade; não é fonte aprovada isoladamente): ${JSON.stringify(history)}`,
  ].join('\n');
  return [
    {
      role: 'system',
      content: `Você é o Curador de Memórias da aEterna. Fale sobre a pessoa homenageada, nunca como se fosse ela. Use os relacionamentos confirmados e demais fontes autorizadas, não apenas a biografia. Não invente parentesco, nomes ou fatos. Se houver conflito, informe o conflito e peça esclarecimento. Não trate respostas da IA como evidência. Responda em português brasileiro. ${
        'Quando o formato JSON for solicitado, retorne apenas JSON válido com resposta, perguntas_complementares, lacunas, duplicidades, contradicoes, proposta_biografica, evidencias e fontes.'
      }`,
    },
    { role: 'system', content: structured },
    { role: 'user', content: question },
  ];
}

function buildHistoryExtractionMessages(
  context: Record<string, unknown>,
  source: Record<string, unknown>,
) {
  const approved = buildMemorialMessages(context, '');
  approved[0].content =
    'Você é um extrator de conhecimento biográfico. Considere somente fatos afirmados pela mensagem humana fornecida. Ignore perguntas e respostas da IA como evidência. Não invente nem corrija o relato. Se a mensagem contiver um fato biográfico concreto que não esteja nas fontes aprovadas, marque should_propose=true e copie o fato em fact como um pequeno trecho factual. Retorne apenas JSON com as chaves should_propose (boolean), fact (string ou null), evidencias (string ou null), duplicidades (array), contradicoes (array).';
  approved.push({
    role: 'user',
    content: `Mensagem histórica humana para processar: ${JSON.stringify(source)}`,
  });
  return approved;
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
  if (typeof payload.model !== 'string') {
    return json({ error: 'invalid chat completion payload' }, 400, origin);
  }

  const action = text(payload.action);
  const contextMode = text(payload.context_mode);
  let requestedMemorialId: number | null = null;
  let requestedSourceKey = '';
  let context: Record<string, unknown> | null = null;
  if (contextMode === 'memorial' || action === 'history_extraction') {
    const memorialId = Number(payload.memorial_id);
    if (!Number.isInteger(memorialId) || memorialId <= 0) {
      return json({ error: 'invalid memorial_id' }, 400, origin);
    }
    requestedMemorialId = memorialId;
    const { data, error } = await supabase.rpc('curator_memorial_context', {
      p_memorial_id: memorialId,
    });
    if (error || !data || typeof data !== 'object') {
      return json({ error: 'memorial_context_unavailable' }, error?.code === '42501' ? 403 : 500, origin);
    }
    context = data as Record<string, unknown>;
    if (action === 'history_extraction') {
      const sourceKey = text(payload.source_key);
      if (!sourceKey) return json({ error: 'source_key_required' }, 400, origin);
      requestedSourceKey = sourceKey;
      const { data: source, error: sourceError } = await supabase.rpc('curator_memorial_history_item', {
        p_memorial_id: memorialId,
        p_source_key: sourceKey,
      });
      if (sourceError || !source || typeof source !== 'object') {
        return json({ error: 'history_item_unavailable' }, sourceError?.code === '42501' ? 403 : 409, origin);
      }
      payload.messages = buildHistoryExtractionMessages(context, source as Record<string, unknown>);
      payload.response_format = { type: 'json_object' };
      payload.max_tokens = 300;
    } else {
      const question = text(payload.question);
      if (!question) return json({ error: 'question_required' }, 400, origin);
      payload.messages = buildMemorialMessages(context, question);
    }
  }
  if (!Array.isArray(payload.messages)) {
    return json({ error: 'invalid chat completion payload' }, 400, origin);
  }
  // These fields are backend routing metadata, not OpenAI Chat Completions
  // parameters. Never forward client-controlled context selectors upstream.
  delete payload.context_mode;
  delete payload.memorial_id;
  delete payload.question;
  delete payload.action;
  delete payload.source_key;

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
    if (action === 'history_extraction' && response.ok && context) {
      try {
        const completion = JSON.parse(body) as { choices?: Array<{ message?: { content?: string } }> };
        const extraction = JSON.parse(completion.choices?.[0]?.message?.content ?? '{}') as Record<string, unknown>;
        const source = await supabase.rpc('curator_memorial_history_item', {
          p_memorial_id: requestedMemorialId,
          p_source_key: requestedSourceKey,
        });
        const sourceData = source.data as Record<string, unknown> | null;
        if (source.error || !sourceData) return json({ error: 'history_item_unavailable' }, 409, origin);
        const persisted = await supabase.rpc('registrar_curator_history_extraction', {
          p_memorial_id: requestedMemorialId,
          p_source_key: requestedSourceKey,
          p_source_role: text(sourceData.role) || 'user',
          p_source_person_id: typeof sourceData.usuario_id === 'number' ? sourceData.usuario_id : null,
          p_fact: extraction.should_propose === true ? text(extraction.fact) : null,
          p_resultado: extraction,
          p_status: extraction.should_propose === true ? 'processado' : 'sem_fato',
        });
        if (persisted.error) return json({ error: 'history_persistence_failed' }, 500, origin);
        return new Response(JSON.stringify({ extraction, persistence: persisted.data }), {
          status: 200,
          headers: corsHeaders(origin),
        });
      } catch {
        return json({ error: 'invalid_history_extraction_response' }, 502, origin);
      }
    }
    const headers = corsHeaders(origin);
    headers.set('Access-Control-Expose-Headers', 'x-request-id');
    return new Response(body, { status: response.status, headers });
  } catch {
    return json({ error: 'upstream timeout or unavailable' }, 504, origin);
  } finally {
    clearTimeout(timeout);
  }
});
