import assert from 'node:assert/strict';
import {
  mergeKnowledge,
  parseSessionResponse,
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

console.log('r215_curator_semantics_test=ok');
