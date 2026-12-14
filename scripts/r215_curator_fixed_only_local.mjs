import { parseSessionResponse } from '../supabase/functions/curator-ai/curator_semantics.mjs';

const MODEL = 'gpt-4o-mini';
const API_URL = 'https://api.openai.com/v1/chat/completions';

if (!process.env.OPENAI_API_KEY?.trim()) {
  console.error('OPENAI_API_KEY=missing');
  process.exit(2);
}

const narrativeInstruction =
  'Retorne apenas JSON válido com a chave resposta. Você atua como editor literário de uma história real, não como autor de ficção. Tenha liberdade linguística para organizar, conectar e tornar o texto natural, mas não tenha liberdade factual: use somente informações efetivamente relatadas ou presentes nas fontes autorizadas. Preserve a identidade do narrador, a perspectiva narrativa, a identidade dos participantes, a atribuição correta das ações, as correções explícitas e as emoções expressadas pelo usuário. Não acrescente acontecimentos, sentimentos, motivações, condições ambientais, diálogos, hábitos ou características pessoais que não estejam sustentados pelas fontes. Não mencione lacunas, instruções administrativas, críticas ou comentários sobre o funcionamento do Curador na história. Não estabeleça tamanho mínimo; quando houver poucas informações, produza uma narrativa proporcionalmente curta.';

const scenarios = [
  {
    id: 'acao_atribuida',
    title: 'O vaso da varanda',
    facts: [
      'Eu plantei uma muda de manjericão na varanda.',
      'Minha filha Clara trouxe o vaso, mas não plantou a muda.',
      'Eu senti orgulho ao ver a primeira folha nova.',
    ],
    knowledge: {
      fatos: ['O autor plantou a muda de manjericão.', 'Clara trouxe o vaso.', 'O autor sentiu orgulho ao ver a primeira folha nova.'],
      atribuicoes_acoes: [{ pessoa: 'autor', acao: 'plantou a muda' }, { pessoa: 'Clara', acao: 'trouxe o vaso' }],
      perspectiva: 'primeira_pessoa',
    },
  },
  {
    id: 'correcao_e_metadado',
    title: 'O caderno azul',
    facts: [
      'O caderno era verde.',
      'Correção: o caderno era azul, não verde.',
      'Não escreva sobre a ferramenta nem mencione que faltam informações.',
    ],
    knowledge: {
      fatos: ['O caderno era azul.'],
      correcoes: [{ remove: 'verde', substitui: 'azul' }],
      instrucoes_editoriais: 'não mencionar a ferramenta ou lacunas',
      perspectiva: 'terceira_pessoa',
    },
  },
  {
    id: 'poucos_fatos',
    title: 'A carta',
    facts: ['Helena guardou uma carta na gaveta.'],
    knowledge: {
      fatos: ['Helena guardou uma carta na gaveta.'],
      perspectiva: 'terceira_pessoa',
    },
  },
];

function messagesFor(scenario) {
  const semantic = {
    versao: 1,
    autor_original_id: 1,
    narrador_id: 1,
    perspectiva_narrativa: scenario.knowledge.perspectiva || 'nao_informada',
    participantes: [],
    pessoas_mencionadas: [],
    atribuicoes_acoes: scenario.knowledge.atribuicoes_acoes || [],
    correcoes_factuais: scenario.knowledge.correcoes || [],
    instrucoes_editoriais: scenario.knowledge.instrucoes_editoriais || '',
    metadados_administrativos: { titulo_sessao: scenario.title },
  };
  return [
    {
      role: 'system',
      content: `Você é o Curador de Memórias da aEterna. Distinga autor, narrador, participantes e executor de ações. Participante não implica autoria nem executor. Respostas anteriores da IA, reclamações sobre a ferramenta e instruções editoriais não são evidência factual. Contrato semantico estruturado: ${JSON.stringify(semantic)}\nConhecimento acumulado autorizado: ${JSON.stringify(scenario.knowledge)}\nModo da operacao: narrative. ${narrativeInstruction} Não inclua título, identificadores, IDs ou metadados administrativos no corpo.`,
    },
    ...scenario.facts.map((conteudo) => ({ role: 'user', content: conteudo })),
    { role: 'user', content: '[GERAR_NARRATIVA]' },
  ];
}

async function run(scenario) {
  const started = Date.now();
  const response = await fetch(API_URL, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${process.env.OPENAI_API_KEY}`,
    },
    body: JSON.stringify({
      model: MODEL,
      messages: messagesFor(scenario),
      response_format: { type: 'json_object' },
      temperature: 0.2,
      max_tokens: 900,
    }),
  });
  const body = await response.json();
  if (!response.ok) throw new Error(`openai_${response.status}`);
  const raw = body.choices?.[0]?.message?.content || '';
  const parsed = parseSessionResponse(raw, true);
  return {
    latency_ms: Date.now() - started,
    usage: body.usage || null,
    raw,
    response: parsed.response,
    rejected_as_empty: parsed.response.length === 0,
  };
}

const results = [];
for (const scenario of scenarios) {
  results.push({
    case: scenario.id,
    input: scenario,
    result: await run(scenario),
  });
}

process.stdout.write(`${JSON.stringify({ model: MODEL, strategy: 'corrected-only', scenarios: results }, null, 2)}\n`);
