import assert from 'node:assert/strict';
import {
  accumulatedKnowledge,
  mergeKnowledge,
  parseSessionResponse,
  preservableOriginalNarrative,
  sessionContextValue,
} from '../supabase/functions/curator-ai/curator_semantics.mjs';

const previous = {
  fatos: ['A viagem começou na Praia Clara.'],
  local: 'Praia Clara',
  perspectiva: 'primeira_pessoa',
};

assert.equal(mergeKnowledge(previous, null), null);
assert.equal(mergeKnowledge(previous, {}), null);
assert.deepEqual(previous, {
  fatos: ['A viagem começou na Praia Clara.'],
  local: 'Praia Clara',
  perspectiva: 'primeira_pessoa',
});

assert.deepEqual(
  mergeKnowledge(previous, { sentimentos: ['orgulho'] }),
  {
    fatos: ['A viagem começou na Praia Clara.'],
    local: 'Praia Clara',
    perspectiva: 'primeira_pessoa',
    sentimentos: ['orgulho'],
  },
);

assert.deepEqual(
  mergeKnowledge(previous, {
    correcoes: [{ remove: 'Praia Clara', substitui: 'A viagem começou na Praia Serena.' }],
  }),
  {
    fatos: ['A viagem começou na Praia Serena.'],
    local: 'Praia Clara',
    perspectiva: 'primeira_pessoa',
    correcoes: [{ remove: 'Praia Clara', substitui: 'A viagem começou na Praia Serena.' }],
  },
);

assert.equal(parseSessionResponse('{"resposta":null}', true).response, '');
assert.equal(parseSessionResponse('{"resposta":"   "}', true).response, '');
assert.equal(parseSessionResponse('{"outra_chave":"texto"}', true).response, '');
assert.equal(parseSessionResponse('{"resposta":null}', false).response, '{"resposta":null}');
assert.equal(sessionContextValue({ session: { contexto_atual: '{"fatos":["x"]}' } }).fatos[0], 'x');
assert.equal(sessionContextValue({ session: { contexto_atual: 'not-json' } }), null);

const originalContext = {
  session: {
    contexto_inicial: 'Eu guardei a carta na gaveta.',
    contexto_atual: '',
  },
  memorial_context: {
    contrato_semantico: {
      perspectiva_narrativa: 'primeira_pessoa',
    },
  },
};
assert.equal(
  preservableOriginalNarrative(originalContext, [
    { role: 'user', conteudo: originalContext.session.contexto_inicial },
  ]),
  originalContext.session.contexto_inicial,
);
assert.equal(
  preservableOriginalNarrative(originalContext, [
    { role: 'user', conteudo: originalContext.session.contexto_inicial },
    { role: 'user', conteudo: 'A carta era azul.' },
  ]),
  null,
);
assert.equal(
  preservableOriginalNarrative({
    ...originalContext,
    memorial_context: { contrato_semantico: { correcoes_factuais: [{ remove: 'gaveta', substitui: 'caixa' }] } },
  }),
  null,
);
assert.equal(
  preservableOriginalNarrative({
    ...originalContext,
    memorial_context: { contrato_semantico: { instrucoes_editoriais: 'escreva em terceira pessoa' } },
  }),
  null,
);
assert.equal(
  preservableOriginalNarrative({
    ...originalContext,
    memorial_context: { contrato_semantico: { perspectiva_narrativa: 'terceira_pessoa' } },
  }),
  null,
);
assert.equal(
  preservableOriginalNarrative({
    ...originalContext,
    session: { ...originalContext.session, contexto_atual: '{"fatos":["um fato novo"]}' },
  }),
  null,
);
assert.deepEqual(
  accumulatedKnowledge(
    { session: { contexto_atual: '[GERAR_NARRATIVA]' } },
    [
      { role: 'assistant', conteudo: JSON.stringify({ conhecimento: { fatos: ['O gol aconteceu.'] } }) },
      { role: 'user', conteudo: '[GERAR_NARRATIVA]' },
    ],
  ),
  { fatos: ['O gol aconteceu.'] },
);

console.log('r215_curator_semantics_test=ok');
