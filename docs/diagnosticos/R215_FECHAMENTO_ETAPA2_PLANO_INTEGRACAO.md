# R215 - Fechamento da Etapa 2 e plano de integração

Data: 2026-12-13  
Branch: `experiment/r215-curator-v19-regularization`  
Commit de implementação: `548e44a`

## Validação final local

Resultado fornecido pelo proprietário após execução local da estratégia
corrigida, sem repetir V81 ou V19:

- Fidelidade factual: `2/3` cenários.
- Perspectiva narrativa: preservada.
- Atribuição das ações: preservada.
- Correções explícitas: respeitadas.
- Respostas vazias: nenhuma.
- Latência média: `1661 ms`.
- Consumo médio: `504 tokens`.
- Limitação: o cenário com informação factual mínima ainda recebeu elaboração
  indevida.

## Proteção implementada

A Edge agora preserva o texto original somente quando todas as condições
genéricas abaixo são verdadeiras:

- `session.contexto_inicial` existe e não está vazio;
- não existe mensagem humana adicional além do próprio contexto;
- não há correções factuais pendentes;
- não há instrução editorial explícita;
- a perspectiva declarada já é compatível com o texto;
- o conhecimento atual não contém conteúdo textual adicional relevante.

Nessa situação, a proteção cria `{ "resposta": contexto_inicial }` e continua o
mesmo fluxo existente de persistência idempotente e registro da operação. Não há
limite de palavras ou caracteres.

Se qualquer condição falhar, a geração narrativa atual permanece ativa com o
mesmo modelo, temperatura, prompt e arquitetura. Solicitações editoriais,
correções, mudança de perspectiva ou conteúdo complementar não são bloqueados.

## Testes determinísticos

Executado sem OpenAI:

```text
node scripts/r215_curator_semantics_test.mjs
r215_curator_semantics_test=ok
```

Cenários cobertos pela proteção:

- preserva o original quando não há conteúdo complementar;
- não preserva quando há mensagem humana adicional;
- não preserva com correção pendente;
- não preserva com instrução editorial;
- não preserva quando a perspectiva exige transformação;
- não preserva quando o conhecimento atual contém fato novo.

Também permanecem válidos:

- rejeição de `resposta: null` em narrativa;
- rejeição de resposta vazia;
- rejeição de JSON sem `resposta` como narrativa;
- preservação do fallback Mobile diante de falha.

## Compatibilidade contratual

### Mobile

O Mobile continua enviando:

- `session_id`;
- `operation_key` idempotente;
- `content`;
- `operation_mode`;
- `model`.

O Mobile continua lendo `raw_response` ou `response` e convertendo o conteúdo
para `CuradorTurnoResult`. Nenhum campo de resposta foi removido ou renomeado.
Perguntas adaptativas não foram alteradas.

### Web

O contrato de sessão permanece:

- `POST /functions/v1/curator-ai` com JWT autenticado;
- resposta com `operation_id`, `session_id`, IDs das mensagens, `response`,
  `raw_response`, `state` e `proposal_id`;
- retry com a mesma `operation_key`;
- estados pendentes continuam retornando `202`;
- propostas continuam sendo registradas somente pelo fluxo existente.

O caminho legado com `messages`, `context_mode`, `memorial_id`, `question` e
`history_extraction` não foi alterado.

### Dados

- Nenhuma tabela ou coluna foi alterada.
- Nenhuma migration foi criada ou aplicada.
- A preservação grava a resposta no mesmo registro de mensagem assistant já
  usado pela operação.
- Idempotência, autoria, permissões e propostas continuam nos RPCs existentes.
- Nenhum dado histórico é reescrito.

## Plano de integração controlada

Este plano está documentado, mas não foi executado.

1. Abrir revisão da branch `experiment/r215-curator-v19-regularization` no
   commit `548e44a`, mantendo fora do escopo Web, Auth, secrets, RLS, R22 e
   migrations.
2. Reexecutar somente os testes locais determinísticos e `flutter test` no
   commit que será integrado.
3. Fazer merge controlado da branch em `master` por revisão explícita, sem
   alterar a implementação durante o merge.
4. Antes do deployment, registrar o commit integrado e arquivar a versão
   atualmente implantada da função `curator-ai` para rollback.
5. Publicar a Edge a partir do commit integrado, sem modificar secrets ou banco.
6. Executar smoke tests autenticados sem dados pessoais: sessão nova, retry
   idempotente, preservação de original, geração com conteúdo complementar,
   correção pendente, perspectiva declarada e resposta vazia rejeitada.
7. Confirmar que Mobile e Web continuam recebendo os mesmos campos de resposta
   e que nenhuma operação duplicada foi criada.
8. Monitorar erros, latência e tokens antes de liberar o fluxo para uso amplo.

## Rollback preparado

Se o smoke test ou a observação pós-deployment falhar:

1. interromper a liberação do fluxo;
2. redeployar a versão da Edge arquivada imediatamente antes da substituição;
3. confirmar novamente o contrato de resposta e a idempotência;
4. manter os dados gravados, pois o rollback não exige migration nem exclusão;
5. registrar o commit que falhou e o commit restaurado.

O rollback é de código da Edge, não de dados. Nenhuma operação destrutiva faz
parte deste plano.

## Estado

A Etapa 2 permanece pronta para integração controlada, mas o merge e o
deployment ainda não foram executados. As Etapas 3 e 4 não foram iniciadas.
