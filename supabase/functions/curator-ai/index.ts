import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  mergeKnowledge,
  parseSessionResponse,
  preservableOriginalNarrative,
  sessionContextValue,
} from './curator_semantics.mjs';

const CURATOR_MODEL = 'gpt-5.4';
const DEFAULT_MAX_COMPLETION_TOKENS = 900;
const SESSION_MAX_COMPLETION_TOKENS = 1400;
const BIOGRAPHY_MAX_COMPLETION_TOKENS = 1800;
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

const SEMANTIC_CONTRACT =
  'Antes de responder, classifique cada mensagem humana pelo papel que ela exerce no contexto: fato do acontecimento, informação complementar, característica pessoal ou física, hábito, acontecimento pontual, sentimento expressado, opinião, hipótese, pergunta, pergunta retórica, ironia, sarcasmo, correção factual, crítica à ferramenta, instrução editorial ou informação desconhecida. ' +
  'Somente afirmações factuais do autor, fontes autorizadas e correções factuais explicitamente confirmadas podem entrar em conhecimento ou narrativa. Perguntas, perguntas retóricas, ironias, sarcasmos, críticas, instruções e desconhecimento não são fatos. Não trate uma resposta irônica como afirmação literal, não transforme uma crítica ao Curador em acontecimento e não transforme o desconhecimento do Curador em esquecimento do autor. Uma correção factual explícita substitui o fato anterior; uma dúvida ou hipótese mantém a incerteza. Se uma ambiguidade puder mudar significativamente a história, peça esclarecimento objetivo em vez de escolher uma interpretação. Não atribua sentimentos, intenções, motivações, hábitos, presença física ou ações que não estejam sustentados pelas fontes. ';

const CONVERSATION_CONTRACT =
  'Atue como um interlocutor interessado em compreender e preservar a história, não como um questionário mecânico. Cada pergunta deve ter finalidade contextual relevante. Não repita informações já respondidas ou disponíveis nos dados estruturados, não desvie para acontecimentos futuros sem relação, não faça perguntas apenas para prolongar a conversa e respeite uma manifestação de encerramento. Quando já houver informação suficiente, responda ou produza a narrativa sem insistir em novas perguntas. ';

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
    `Conhecimento biográfico aprovado pelo proprietário: ${JSON.stringify(context.conhecimento_biografico_aprovado ?? [])}`,
    `Histórico da conversa (continuidade; não é fonte aprovada isoladamente): ${JSON.stringify(history)}`,
  ].join('\n');
  return [
    {
      role: 'system',
      content: `Você é o Curador de Memórias da aEterna. Fale sobre a pessoa homenageada, nunca como se fosse ela. Use os relacionamentos confirmados e demais fontes autorizadas, não apenas a biografia. Não invente parentesco, nomes ou fatos. Se a lista de participantes já tiver pessoas, não pergunte novamente quem participou nem peça os nomes dessas pessoas. Se houver conflito, informe o conflito e peça esclarecimento. Não trate respostas da IA como evidência. ${SEMANTIC_CONTRACT}${CONVERSATION_CONTRACT}Responda em português brasileiro. ${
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
    `Você é um extrator de conhecimento biográfico. ${SEMANTIC_CONTRACT}Considere somente fatos afirmados pela mensagem humana fornecida. Ignore perguntas e respostas da IA como evidência. Não invente nem corrija o relato. Se a mensagem contiver um fato biográfico concreto que não esteja nas fontes aprovadas, marque should_propose=true e copie o fato em fact como um pequeno trecho factual. Retorne apenas JSON com as chaves should_propose (boolean), fact (string ou null), evidencias (string ou null), duplicidades (array), contradicoes (array).`;
  approved.push({
    role: 'user',
    content: `Mensagem histórica humana para processar: ${JSON.stringify(source)}`,
  });
  return approved;
}

function buildBiographyGenerationMessages(context: Record<string, unknown>) {
  const memorial = (context.memorial ?? {}) as Record<string, unknown>;
  const approvedKnowledge = Array.isArray(context.conhecimento_biografico_aprovado)
    ? context.conhecimento_biografico_aprovado
    : [];
  const contributions = Array.isArray(context.contribuicoes_aprovadas)
    ? context.contribuicoes_aprovadas
    : [];
  const memories = Array.isArray(context.memorias) ? context.memorias : [];
  const relationships = Array.isArray(context.relacionamentos) ? context.relacionamentos : [];
  const canonical = (context.pessoa_canonica ?? {}) as Record<string, unknown>;
  const structured = [
    `Pessoa homenageada: ${text(canonical.nome)} ${text(canonical.sobrenome)}`.trim(),
    `Biografia vigente completa: ${text(memorial.biografia) || '(não há biografia vigente)'}`,
    `Conhecimentos aprovados, com fontes e autoria: ${JSON.stringify(approvedKnowledge)}`,
    `Relacionamentos confirmados: ${JSON.stringify(relationships)}`,
    `Memórias autorizadas: ${JSON.stringify(memories)}`,
    `Contribuições aprovadas, preservando a autoria das percepções: ${JSON.stringify(contributions)}`,
  ].join('\n');
  return [
    {
      role: 'system',
      content:
        `Você é o editor biográfico da aEterna. ${SEMANTIC_CONTRACT}${CONVERSATION_CONTRACT}` +
        'Produza uma nova biografia integral, única e completa, não um complemento da biografia anterior. Reescreva o conjunto inteiro com liberdade literária e revisão de ortografia, gramática, concordância, pontuação, coesão e coerência. Preserve todos os fatos anteriores ainda válidos e integre naturalmente os conhecimentos aprovados nos trechos pertinentes. Não copie a biografia vigente como bloco imutável, não acrescente frases ao final e elimine redundâncias. Preserve a perspectiva narrativa sustentada pela biografia vigente. Percepções subjetivas devem manter sua autoria e não podem virar verdades universais. Não invente acontecimentos, sentimentos, motivações, períodos ou relações. Não inclua classificações, fontes, IDs, listas, metadados ou explicações técnicas no texto biográfico. Retorne somente JSON válido com as chaves biografia_integral, evidencias, fontes, lacunas, duplicidades e contradicoes.',
    },
    { role: 'system', content: structured },
    {
      role: 'user',
      content: 'Reconstrua agora a biografia integral a partir do conjunto autorizado acima.',
    },
  ];
}

function buildSessionMessages(
  context: Record<string, unknown>,
  persisted: Array<Record<string, unknown>>,
  operationMode = 'question',
) {
  const memorialContext = (context.memorial_context ?? {}) as Record<string, unknown>;
  const semantic = (memorialContext.contrato_semantico ?? {}) as Record<string, unknown>;
  const session = (context.session ?? {}) as Record<string, unknown>;
  const initialContext = text(session.contexto_inicial);
  const knowledge = sessionContextValue(context) ?? {};
  const approvedKnowledge = Array.isArray(memorialContext.conhecimento_biografico_aprovado)
    ? memorialContext.conhecimento_biografico_aprovado
    : [];
  const messages = buildMemorialMessages(memorialContext, '');
  messages.pop();
  const narrativeMode = operationMode === 'narrative';
  messages.push({
    role: 'system',
    content:
      'Nesta sessão, preserve o narrador e a perspectiva do contexto inicial e das mensagens humanas. Se o relato estiver em primeira pessoa, escreva em primeira pessoa usando eu/nós e não substitua o narrador por "a pessoa homenageada" ou "o autor". Se estiver em terceira pessoa, mantenha a terceira pessoa. Não confunda pessoa homenageada, autor original, narrador, participante e executor de ações.\n' +
      `Contrato semantico estruturado: ${JSON.stringify(semantic)}\n` +
      `Contexto estruturado extraído da conversa; confirme-o contra as mensagens humanas: ${JSON.stringify(knowledge)}\n` +
      `Conhecimento biográfico aprovado pelo proprietário: ${JSON.stringify(approvedKnowledge)}\n` +
      `${SEMANTIC_CONTRACT}\n` +
      `${CONVERSATION_CONTRACT}\n` +
      `Modo da operacao: ${operationMode}.\n` +
      (narrativeMode
        ? 'Retorne apenas JSON válido com a chave resposta. Você atua como editor literário de uma história real, não como autor de ficção. Tenha liberdade linguística para organizar, conectar e tornar o texto natural, mas não tenha liberdade factual: use somente informações efetivamente relatadas ou presentes nas fontes autorizadas. Preserve a identidade do narrador, a perspectiva narrativa, a identidade dos participantes, a atribuição correta das ações, as correções explícitas e as emoções expressadas pelo usuário. Não acrescente acontecimentos, sentimentos, motivações, condições ambientais, diálogos, hábitos ou características pessoais que não estejam sustentados pelas fontes. Uma correção factual explícita substitui o valor anterior: não repita o valor corrigido como se ainda fosse verdadeiro nem o inclua na narrativa final, salvo se a própria história exigir explicar a correção. Não mencione lacunas, instruções administrativas, críticas ou comentários sobre o funcionamento do Curador na história. Não estabeleça tamanho mínimo; quando houver poucas informações, produza uma narrativa proporcionalmente curta. '
        : 'Retorne apenas JSON válido com as chaves resposta, proposta_biografica, conhecimento, evidencias, fontes, perguntas_complementares, lacunas, duplicidades e contradicoes. Atualize conhecimento somente com fatos afirmados pelo autor ou fontes autorizadas; mantenha correções e perspectiva sem transformar inferências em fatos. Seja compacto: não escreva uma biografia integral neste turno, limite cada conhecimento e evidência a uma frase objetiva, evite duplicar o mesmo fato e finalize o JSON completo. ') +
      'Distinga usuario autenticado, autor original, narrador, participantes, pessoas mencionadas e executor de ações. Participante não implica autoria nem executor. ' +
      'Respostas anteriores da IA, reclamações sobre a ferramenta e instruções editoriais não são evidência factual. ' +
      (narrativeMode ? 'Não inclua título, identificadores, IDs ou metadados administrativos no corpo. ' : '') +
      (narrativeMode
        ? ''
        : 'Considere a última mensagem humana como fonte de fatos: se ela afirmar qualquer acontecimento biográfico concreto, com pessoa, data, lugar, atividade ou relação, e esse fato não estiver nas fontes aprovadas, proposta_biografica NÃO pode ser null. Nesse caso, use um objeto com texto ou acontecimento e evidencias; não exija que o participante formule uma pergunta. Use null somente quando a mensagem não trouxer nenhum fato biográfico novo.'),
  });
  if (initialContext) {
    messages.push({
      role: 'user',
      content: `Contexto inicial fornecido pelo autor: ${initialContext}`,
    });
  }
  for (const item of persisted) {
    const role = text(item.role);
    const content = text(item.conteudo);
    if ((role === 'user' || role === 'assistant' || role === 'system') && content) {
      messages.push({ role, content });
    }
  }
  return messages;
}

async function getOperationSnapshot(service: any, operationId: number) {
  const { data: operation, error: operationError } = await service
    .from('curador_operacoes')
    .select('id,sessao_id,memorial_id,participante_id,chave_idempotencia,estado,tentativa,erro_codigo')
    .eq('id', operationId)
    .maybeSingle();
  if (operationError || !operation) return null;
  const { data: messages } = await service
    .from('curador_mensagens')
    .select('id,role,conteudo,ordem,operacao_id')
    .eq('operacao_id', operationId)
    .order('ordem', { ascending: true });
  return { operation: operation as Record<string, unknown>, messages: (messages ?? []) as Array<Record<string, unknown>> };
}

async function registerOperationResult(
  service: any,
  operationId: number,
  rawResponse: string,
) {
  const parsed = parseSessionResponse(rawResponse);
  const { data, error } = await service.rpc('curator_register_operation_result', {
    p_operation_id: operationId,
    p_fact: parsed.fact || null,
    p_evidencias: parsed.evidencias,
    p_fontes: parsed.fontes,
    p_perguntas: parsed.perguntas,
    p_lacunas: parsed.lacunas,
    p_duplicidades: parsed.duplicidades,
    p_contradicoes: parsed.contradicoes,
  });
  return { parsed, data, error };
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
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const service = serviceRoleKey
    ? createClient(Deno.env.get('SUPABASE_URL')!, serviceRoleKey, {
        auth: { autoRefreshToken: false, persistSession: false },
      })
    : null;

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
  const sessionId = Number(payload.session_id);
  const operationKey = text(payload.operation_key ?? payload.idempotency_key);
  const sessionContent = text(payload.content);
  const operationMode = text(payload.operation_mode) || 'question';
  const isSessionOperation = Number.isInteger(sessionId) && sessionId > 0 && operationKey.length > 0 && sessionContent.length > 0;
  if (isSessionOperation) {
    if (!service) return json({ error: 'service unavailable' }, 503, origin);
    const begun = await supabase.rpc('curator_begin_operation', {
      p_sessao_id: sessionId,
      p_chave_idempotencia: operationKey,
      p_conteudo: sessionContent,
    });
    if (begun.error || !begun.data) {
      return json({ error: 'operation_start_failed', detail: begun.error?.code }, begun.error?.code === '42501' ? 403 : 409, origin);
    }
    const beginData = begun.data as Record<string, unknown>;
    const operationId = Number(beginData.operation_id);
    if (!Number.isInteger(operationId) || operationId <= 0) return json({ error: 'operation_invalid' }, 500, origin);
    let snapshot = await getOperationSnapshot(service, operationId);
    if (!snapshot) return json({ error: 'operation_unavailable' }, 500, origin);
    const initialState = text(snapshot.operation.estado);
    if (initialState === 'em_andamento') {
      return json({ operation_id: operationId, session_id: sessionId, state: initialState }, 202, origin);
    }
    const existingAssistant = snapshot.messages.find((message) => text(message.role) === 'assistant');
    let rawResponse = existingAssistant ? text(existingAssistant.conteudo) : '';
    let parsed = rawResponse ? parseSessionResponse(rawResponse, operationMode === 'narrative') : null;

    if (!rawResponse && initialState !== 'processamento_pendente') {
      const sessionContext = await supabase.rpc('curator_sessao_contexto', { p_sessao_id: sessionId });
      if (sessionContext.error || !sessionContext.data || typeof sessionContext.data !== 'object') {
        await service.rpc('curator_mark_operation_failure', {
          p_operation_id: operationId,
          p_error_code: 'session_context_unavailable',
          p_retryable: true,
        });
        return json({ error: 'session_context_unavailable', operation_id: operationId }, 409, origin);
      }
      const contextData = sessionContext.data as Record<string, unknown>;
      const persistedMessages = Array.isArray(contextData.messages)
        ? contextData.messages as Array<Record<string, unknown>>
        : [];
      const preservedNarrative = operationMode === 'narrative'
        ? preservableOriginalNarrative(contextData, persistedMessages)
        : null;
      if (preservedNarrative) {
        rawResponse = JSON.stringify({ resposta: preservedNarrative });
      }
      if (!rawResponse) {
        const apiKey = Deno.env.get('OPENAI_API_KEY');
        if (!apiKey) return json({ error: 'service unavailable' }, 503, origin);
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), 25_000);
        const llmStartedAt = Date.now();
        try {
          const response = await fetch('https://api.openai.com/v1/chat/completions', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${apiKey}` },
            body: JSON.stringify({
              model: CURATOR_MODEL,
              messages: buildSessionMessages(contextData, persistedMessages, operationMode),
              response_format: { type: 'json_object' },
              max_completion_tokens: SESSION_MAX_COMPLETION_TOKENS,
            }),
            signal: controller.signal,
          });
          const body = await response.text();
          if (!response.ok) {
            await service.rpc('curator_mark_operation_failure', { p_operation_id: operationId, p_error_code: `llm_${response.status}`, p_retryable: response.status >= 500 || response.status === 429 });
            return json({ error: 'llm_failed', operation_id: operationId }, response.status >= 500 || response.status === 429 ? 502 : 400, origin);
          }
          const completion = JSON.parse(body) as { choices?: Array<{ message?: { content?: string } }>; usage?: { prompt_tokens?: number; completion_tokens?: number; total_tokens?: number } };
          rawResponse = completion.choices?.[0]?.message?.content ?? '';
          console.log(JSON.stringify({
            event: 'curator_llm_metrics',
            operation_id: operationId,
            mode: operationMode,
            latency_ms: Date.now() - llmStartedAt,
            prompt_tokens: completion.usage?.prompt_tokens ?? null,
            completion_tokens: completion.usage?.completion_tokens ?? null,
            total_tokens: completion.usage?.total_tokens ?? null,
          }));
          if (!rawResponse) throw new Error('llm_empty_response');
        } catch (error) {
          await service.rpc('curator_mark_operation_failure', { p_operation_id: operationId, p_error_code: error instanceof Error ? error.message : 'llm_unavailable', p_retryable: true });
          return json({ error: 'llm_unavailable', operation_id: operationId }, 502, origin);
        } finally {
          clearTimeout(timeout);
        }
      }
      const turn = parseSessionResponse(rawResponse, operationMode === 'narrative');
      if (operationMode === 'narrative' && !turn.response) {
        await service.rpc('curator_mark_operation_failure', {
          p_operation_id: operationId,
          p_error_code: 'narrative_response_empty',
          p_retryable: true,
        });
        return json({ error: 'narrative_response_empty', operation_id: operationId }, 422, origin);
      }
      const persisted = await service.rpc('curator_persist_ai_response', {
        p_operation_id: operationId,
        p_conteudo: rawResponse,
        p_proveniencia: 'curator-ai:v7:memorial-session',
      });
      if (persisted.error) {
        return json({ error: 'assistant_persistence_failed', operation_id: operationId }, 500, origin);
      }
      if (operationMode !== 'narrative' && turn.knowledge) {
        const previousContext = sessionContextValue(contextData);
        const merged = mergeKnowledge(previousContext, turn.knowledge);
        if (merged) {
          await service
            .from('curador_sessoes')
            .update({ contexto_atual: JSON.stringify(merged) })
            .eq('id', sessionId);
        }
      }
    }

    if (!rawResponse) return json({ error: 'operation_response_unavailable', operation_id: operationId }, 409, origin);
    parsed = parseSessionResponse(rawResponse, operationMode === 'narrative');
    const registered = await registerOperationResult(service, operationId, rawResponse);
    if (registered.error) {
      await service.rpc('curator_mark_operation_failure', { p_operation_id: operationId, p_error_code: 'biographical_processing_failed', p_retryable: true });
      return json({ error: 'biographical_processing_failed', operation_id: operationId }, 500, origin);
    }
    snapshot = await getOperationSnapshot(service, operationId);
    return json({
      operation_id: operationId,
      session_id: sessionId,
      human_message_id: snapshot?.messages.find((message) => text(message.role) === 'user')?.id ?? null,
      assistant_message_id: snapshot?.messages.find((message) => text(message.role) === 'assistant')?.id ?? null,
      response: parsed.response,
      raw_response: rawResponse,
      state: registered.data?.state ?? snapshot?.operation.estado ?? 'concluida',
      proposal_id: registered.data?.proposal_id ?? null,
    }, 200, origin);
  }
  const action = text(payload.action);
  const contextMode = text(payload.context_mode);
  let requestedMemorialId: number | null = null;
  let requestedSourceKey = '';
  let requestedIdempotencyKey = '';
  let context: Record<string, unknown> | null = null;
  if (contextMode === 'memorial' || action === 'history_extraction' || action === 'biography_generation') {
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
      payload.max_completion_tokens = 300;
    } else if (action === 'biography_generation') {
      const idempotencyKey = text(payload.idempotency_key);
      if (!idempotencyKey) return json({ error: 'idempotency_key_required' }, 400, origin);
      requestedIdempotencyKey = idempotencyKey;
      payload.messages = buildBiographyGenerationMessages(context);
      payload.response_format = { type: 'json_object' };
      payload.max_completion_tokens = BIOGRAPHY_MAX_COMPLETION_TOKENS;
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
  delete payload.idempotency_key;
  payload.model = CURATOR_MODEL;
  const requestedMaxCompletionTokens = typeof payload.max_completion_tokens === 'number'
    ? Math.floor(payload.max_completion_tokens)
    : contextMode === 'memorial'
      ? SESSION_MAX_COMPLETION_TOKENS
      : DEFAULT_MAX_COMPLETION_TOKENS;
  payload.max_completion_tokens = action === 'biography_generation'
    ? Math.min(Math.max(requestedMaxCompletionTokens, 1), BIOGRAPHY_MAX_COMPLETION_TOKENS)
    : Math.min(Math.max(requestedMaxCompletionTokens, 1), DEFAULT_MAX_COMPLETION_TOKENS);
  delete payload.max_tokens;
  delete payload.temperature;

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
    if (action === 'biography_generation' && response.ok && context) {
      try {
        const completion = JSON.parse(body) as { choices?: Array<{ message?: { content?: string } }> };
        const generated = JSON.parse(completion.choices?.[0]?.message?.content ?? '{}') as Record<string, unknown>;
        const biography = text(generated.biografia_integral);
        if (!biography) return json({ error: 'integral_biography_empty' }, 422, origin);
        const persisted = await supabase.rpc('criar_proposta_biografia_integral', {
          p_memorial_id: requestedMemorialId,
          p_biografia: biography,
          p_evidencias: typeof generated.evidencias === 'string'
            ? generated.evidencias
            : JSON.stringify(generated.evidencias ?? null),
          p_fontes: Array.isArray(generated.fontes) ? generated.fontes : [],
          p_perguntas_complementares: [],
          p_lacunas: Array.isArray(generated.lacunas) ? generated.lacunas : [],
          p_duplicidades: Array.isArray(generated.duplicidades) ? generated.duplicidades : [],
          p_contradicoes: Array.isArray(generated.contradicoes) ? generated.contradicoes : [],
          p_chave_idempotencia: requestedIdempotencyKey,
        });
        if (persisted.error || !persisted.data) return json({ error: 'integral_biography_persistence_failed' }, 500, origin);
        return json({
          proposal: persisted.data,
          biografia_integral: biography,
          evidencias: generated.evidencias ?? null,
          fontes: generated.fontes ?? [],
          lacunas: generated.lacunas ?? [],
          duplicidades: generated.duplicidades ?? [],
          contradicoes: generated.contradicoes ?? [],
          model: CURATOR_MODEL,
        }, 200, origin);
      } catch {
        return json({ error: 'invalid_integral_biography_response' }, 502, origin);
      }
    }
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
