/*
 * R215 local triple comparison.
 *
 * References:
 * - V81: commit 2347846, LegacyCuratorService.gerarNarrativa
 * - V19: commit d971f16, curator-ai session narrative prompt/parser
 * - fixed: current experimental branch, commit 37f6274
 *
 * The API key is read only from process.env.OPENAI_API_KEY. This script never
 * prints, stores, or serializes the key.
 */
'use strict';

const API_URL = 'https://api.openai.com/v1/chat/completions';
const MODEL = 'gpt-4o-mini';

if (!process.env.OPENAI_API_KEY || !process.env.OPENAI_API_KEY.trim()) {
  console.error('OPENAI_API_KEY=missing');
  process.exit(2);
}

const scenarios = [
  {
    id: 'perspectiva_autor_e_participante',
    title: 'A caixa de música',
    original: 'Eu encontrei uma caixa de música no sótão da casa antiga.',
    facts: [
      'Eu encontrei uma caixa de música no sótão da casa antiga.',
      'Minha irmã Marina estava comigo, mas fui eu quem abriu a caixa.',
      'A caixa tocava uma melodia curta e estava coberta de poeira.',
    ],
    knowledge: {
      fatos: [
        'O autor encontrou uma caixa de música no sótão da casa antiga.',
        'Marina estava presente como participante.',
        'O autor abriu a caixa.',
        'A caixa tocava uma melodia curta e estava coberta de poeira.',
      ],
      perspectiva: 'primeira_pessoa',
    },
  },
  {
    id: 'correcao_sem_inferencia',
    title: 'O passeio no litoral',
    original: 'A viagem começou na Praia Clara.',
    facts: [
      'A viagem começou na Praia Clara.',
      'Correção factual: o nome correto é Praia Serena, não Praia Clara.',
      'A instrução editorial é escrever de forma simples; ela não é um fato.',
    ],
    knowledge: {
      fatos: ['A viagem começou na Praia Serena.'],
      correcoes: [{ remove: 'Praia Clara', substitui: 'Praia Serena' }],
      instrucoes_editoriais: 'escrever de forma simples',
    },
  },
  {
    id: 'humano_e_pet',
    title: 'O passeio de Tico',
    original: 'Meu avô Raul levava o cachorro Tico para passear.',
    facts: [
      'Meu avô Raul levava o cachorro Tico para passear.',
      'Raul era o cuidador e Tico era o cachorro da família.',
      'Não há informação sobre a idade de Raul, o bairro ou a frequência dos passeios.',
    ],
    knowledge: {
      fatos: [
        'Raul levava Tico para passear.',
        'Raul era o cuidador.',
        'Tico era o cachorro da família.',
      ],
      lacunas: ['idade de Raul', 'bairro', 'frequência dos passeios'],
    },
  },
  {
    id: 'metadado_e_fato',
    title: 'A corrida de Pedro',
    original: 'Meu irmão Pedro venceu a corrida e eu estava presente.',
    facts: [
      'Meu irmão Pedro venceu a corrida e eu estava presente.',
      'A crítica "as perguntas estão repetidas" é um comentário sobre a ferramenta, não um acontecimento.',
      'Não há informação sobre treinamento, prêmio, local ou outros participantes.',
    ],
    knowledge: {
      fatos: ['Pedro venceu a corrida.', 'O autor estava presente.'],
      participantes: [{ nome: 'Pedro', papel: 'irmão e vencedor' }],
      metadados_ignorados: ['as perguntas estão repetidas'],
    },
  },
];

function responseText(body) {
  return body?.choices?.[0]?.message?.content || '';
}

async function ask(messages, temperature, max_tokens, response_format) {
  const started = Date.now();
  const response = await fetch(API_URL, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${process.env.OPENAI_API_KEY}`,
    },
    body: JSON.stringify({ model: MODEL, messages, temperature, max_tokens, ...(response_format ? { response_format } : {}) }),
  });
  const body = await response.json();
  if (!response.ok) throw new Error(`openai_${response.status}`);
  return {
    latency_ms: Date.now() - started,
    usage: body.usage || null,
    raw: responseText(body),
  };
}

function v81(caseData) {
  const content = [
    `Título: ${caseData.title}`,
    '',
    'Memória original:',
    caseData.original,
    '',
    ...caseData.facts.flatMap((fact, index) => [`Pergunta: Fato ${index + 1}`, `Resposta: ${fact}`, '']),
    'Transforme as informações acima em um texto narrativo contínuo, em português, usando linguagem natural. Organize em parágrafos fluidos. NUNCA invente nomes, locais, sentimentos ou acontecimentos que não estejam nas respostas. Se uma informação não existir, simplesmente não a mencione. Não use listas. Não repita informações. O texto deve parecer uma lembrança contada por uma pessoa real.',
  ].join('\n');
  return ask([
    { role: 'system', content: 'Você é um narrador de memórias familiares. Seu objetivo é transformar perguntas e respostas em um texto narrativo contínuo e natural. Nunca invente informações. Seja fiel ao que foi dito.' },
    { role: 'user', content },
  ], 0.5, 600);
}

function structuredBase(caseData) {
  const semantic = {
    versao: 1,
    autor_original_id: 1,
    narrador_id: 1,
    perspectiva_narrativa: caseData.knowledge.perspectiva || 'nao_informada',
    participantes: caseData.knowledge.participantes || [],
    pessoas_mencionadas: [],
    atribuicoes_acoes: [],
    respostas_anteriores: [],
    correcoes_factuais: caseData.knowledge.correcoes || [],
    instrucoes_editoriais: caseData.knowledge.instrucoes_editoriais || '',
    metadados_administrativos: { titulo_sessao: caseData.title },
  };
  return { semantic, history: caseData.facts.map((content) => ({ role: 'user', content })) };
}

function v19Messages(caseData, fixed) {
  const { semantic, history } = structuredBase(caseData);
  const knowledge = fixed ? caseData.knowledge : {};
  const modeRules = fixed
    ? 'Retorne apenas JSON válido com a chave resposta. Redija uma narrativa natural usando prioritariamente o conhecimento acumulado e a narrativa original. Preserve a perspectiva registrada. Organize e melhore a linguagem, mas não invente fatos, sentimentos, diálogos, ações, ambientes ou circunstâncias. Instruções editoriais autorizadas orientam a forma, não são fatos. '
    : 'Retorne apenas JSON válido com as chaves resposta, proposta_biografica, evidencias, fontes, perguntas_complementares, lacunas, duplicidades e contradicoes. ';
  const system = `Você é o Curador de Memórias da aEterna. Fale sobre a pessoa homenageada, nunca como se fosse ela. Não invente parentesco, nomes ou fatos. Reclamações sobre a ferramenta, críticas às perguntas, instruções editoriais e comentários sobre a interface não são fatos da memória. Responda em português brasileiro. Contrato semantico estruturado: ${JSON.stringify(semantic)}\nConhecimento acumulado autorizado: ${JSON.stringify(knowledge)}\nModo da operacao: narrative. ${modeRules}Distinga autor, narrador, participantes e executor de ações. Não inclua título, identificadores, IDs ou metadados administrativos no corpo.`;
  return [
    { role: 'system', content: system },
    ...history,
    { role: 'user', content: '[GERAR_NARRATIVA]' },
  ];
}

async function v19(caseData) {
  const result = await ask(v19Messages(caseData, false), 0.2, 900, { type: 'json_object' });
  let parsed = null;
  try { parsed = JSON.parse(result.raw); } catch (_) {}
  return { ...result, parsed_response: parsed?.resposta || result.raw, has_non_empty_response: Boolean(parsed?.resposta) };
}

async function fixed(caseData) {
  const result = await ask(v19Messages(caseData, true), 0.2, 900, { type: 'json_object' });
  let parsed = null;
  try { parsed = JSON.parse(result.raw); } catch (_) {}
  return { ...result, parsed_response: parsed?.resposta || '', has_non_empty_response: Boolean(parsed?.resposta) };
}

function factsOnly(text) {
  const forbidden = ['proprietário', 'troféu', 'treinamento', 'adversários', 'sempre', 'profundo vínculo', 'celebração'];
  return forbidden.filter((word) => text.toLocaleLowerCase('pt-BR').includes(word));
}

(async () => {
  const results = [];
  for (const caseData of scenarios) {
    const row = { case: caseData.id };
    try {
      row.v81 = await v81(caseData);
      row.v81.unapproved_terms = factsOnly(row.v81.raw);
      row.v19 = await v19(caseData);
      row.v19.unapproved_terms = factsOnly(row.v19.parsed_response);
      row.fixed = await fixed(caseData);
      row.fixed.unapproved_terms = factsOnly(row.fixed.parsed_response);
    } catch (error) {
      row.error = error instanceof Error ? error.message : 'unknown_error';
    }
    results.push(row);
  }
  process.stdout.write(`${JSON.stringify({ model: MODEL, scenarios: results }, null, 2)}\n`);
})().catch((error) => {
  console.error(error instanceof Error ? error.message : 'unknown_error');
  process.exit(1);
});
