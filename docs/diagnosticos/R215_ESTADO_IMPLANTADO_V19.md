# R215 - Estado experimental implantado

Branch: `experiment/r215-curator-v19-regularization`

## Edge Function

- Função: `curator-ai`
- Versão remota auditada: `19`
- SHA remoto: `2e9b225a2cfd383a1365abadfb7e2d637b3f52103f945989411f5d5bac09be68`
- Estado Git correspondente: `supabase/functions/curator-ai/index.ts` nesta
  branch experimental.

O CLI disponibiliza a versão corrente, mas não o histórico completo de
deployments. Portanto, versões intermediárias não foram atribuídas por
suposição.

## Migrations Remotas

Aplicadas durante R215, em ordem:

1. `20261213203123 r215_memory_session_operations`
2. `20261213203153 r215_memory_session_operations_fix`
3. `20261213203949 rollback_r215_memory_session_operations`
4. `20261213204517 r215_memory_session_operations_reapply`
5. `20261213205006 r215_memory_operation_result_fix`

Também existente, mas pertencente à Etapa 1:

- `20261213202302 r21_5_memorial_history_bundle`

R22 não aparece na lista remota e não foi aplicada.

As migrations R215 foram aplicadas remotamente durante a investigação e não
possuem arquivos equivalentes versionados no `master`. Esta branch registra a
correspondência e não as reaplica.

## Correções Locais Não Publicadas

- Objetos de conhecimento vazios não substituem o estado anterior.
- Campos ausentes não são tratados como exclusões.
- Correções explícitas podem remover fatos correspondentes e inserir a forma
  corrigida.
- Resposta narrativa vazia não é sucesso.
- JSON bruto não é fallback de narrativa.
- A operação narrativa inválida é marcada como recuperável antes de persistir
  a resposta inválida.

Essas correções permanecem experimentais nesta branch e não foram publicadas.
