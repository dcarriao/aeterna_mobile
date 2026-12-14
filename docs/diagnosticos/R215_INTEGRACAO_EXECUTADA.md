# R215 - Integração e deployment executados

Data: 2026-12-14
Branch de origem: `experiment/r215-curator-v19-regularization`
Commit aprovado: `7c9c19d`
Commit de merge no `master`: `8c7a98d`
Commit final do `master`: `fd1aaea`

## Edge implantada

- Projeto: `zfpvfljmnlgsqiqdxmka`
- Função: `curator-ai`
- Versão anterior: `19`
- Versão implantada: `20`
- Estado: `ACTIVE`
- `verify_jwt`: `false`, preservado
- SHA-256 baixado do `index.ts`: `8CFD6D01921BE76FFCA3E98488B54B7FD5C18912C05A46E3F93D736BF806FF98`
- SHA-256 baixado do `curator_semantics.mjs`: `09C06521DB4E2BA1E19F0A306F6759181D85E8D801FCED500ADA373CFC744EAF`

O deployment enviou somente `curator-ai`, usando `--use-api`, `--no-verify-jwt`
e sem `--prune`. Nenhuma outra Edge Function foi modificada.

## Validação técnica

- `node scripts/r215_curator_semantics_test.mjs`: passou.
- `flutter test --reporter compact`: passou, `29` testes.
- `flutter analyze`: sem erros bloqueantes; avisos e informações preexistentes.
- Smoke sem JWT: HTTP `401`.
- Smoke autenticado com sessão sintética: HTTP `200`.
- Estado da operação: `concluida`.
- Narrativa preservada literalmente: `Eu guardei uma carta na gaveta.`
- `raw_response` com JSON estruturado: confirmado.
- `proposal_id`: `null`.
- Nenhum conteúdo real foi criado ou alterado.
- Fixture sintética removida; verificação final: zero pessoas com prefixo
  `r215.smoke.`.

## Compatibilidade

O contrato Mobile permanece compatível com `session_id`, `operation_key`,
`content`, `operation_mode` e `model`. A leitura de `raw_response`/`response`,
`state` e `proposal_id` não foi alterada.

O contrato Web permanece compatível com o endpoint autenticado, idempotência,
respostas `202`, campos de operação, histórico legado, `context_mode`,
`history_extraction`, propostas biográficas e aprovação exclusiva pelo dono do
Memorial. Não houve alteração de Auth, RLS, secrets, RPCs, tabelas ou dados.

## Migrations

- Nenhuma migration foi criada ou aplicada.
- R22 não foi aplicada.
- O histórico SQL das migrations R215 já aplicadas permanece versionado em
  `docs/diagnosticos/R215_MIGRATIONS_SQL_HISTORY.sql`.

## Rollback

O artefato anterior foi capturado em `docs/diagnosticos/R215_EDGE_V19_ROLLBACK.md`
e baixado antes da troca. O procedimento é redeployar a cópia da V19 com:

```powershell
npx --yes supabase@latest functions deploy curator-ai --remote=zfpvfljmnlgsqiqdxmka --no-verify-jwt --use-api --yes
```

O comando deve ser executado com `--workdir` apontando para a cópia recuperada
da V19 e com o token somente no ambiente do processo. O rollback é de código da
Edge; não exige migration nem altera dados persistidos.

## Handoff para o Chat Web

O Web deve continuar criando/retomando sessões pelos RPCs existentes e enviar
`session_id`, `operation_key` estável por tentativa, `content`, `model` e
`operation_mode` para `curator-ai`. Deve tratar `202` como pendência, repetir
com a mesma chave em retry, exibir proposta somente quando `proposal_id` existir
e aprovar somente pelo RPC autenticado do proprietário do Memorial.

O Web não precisa de alteração para esta integração. A proteção narrativa é
transparente ao contrato: quando aplicável, a resposta apenas preserva o
contexto inicial; quando há conteúdo adicional, o fluxo normal continua.

## Escopo encerrado

O merge ao `master`, push e deployment autorizado foram executados. Etapas 3 e
4 não foram iniciadas. Nenhum build foi gerado.
