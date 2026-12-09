# Sprint M.1 — Arquitetura e modelo de monetização

## Escopo

Modelo lógico e físico proposto para planos, espaços compartilhados, medição,
preservação e eventos. Esta sprint não executa SQL, não altera tabelas existentes
e não implementa cobrança, StoreKit, Play Billing, bloqueio de upload ou RLS.

Referências: `auditoria/00_RESUMO_EXECUTIVO.md`,
`auditoria/12_ARQUITETURA_CONCEITUAL_PROPOSTA.md`,
`auditoria/13_PLANO_DE_SPRINTS_FUTURAS.md` e
`auditoria/14_PERGUNTAS_E_DECISOES_PENDENTES.md`.

## Decisões

- Identidade canônica: `pessoas.id`, somente pessoas `tipo='humano'` com conta.
- Titular financeiro, membro e proprietário do conteúdo são conceitos separados.
- Cada conteúdo paga bytes no espaço do seu criador, não no espaço de viewers.
- Um objeto Storage é contabilizado uma vez por `(bucket, object_path)`.
- Um usuário pode ter no máximo um espaço ativo e no máximo um vínculo ativo.
- Espaço gratuito tem exatamente um membro, o titular, e não aceita convites.
- Espaços pagos têm no máximo dez membros ativos, incluindo o titular.
- Os valores de capacidade são bytes decimais e preços são centavos BRL.
- Ausência de assinatura ativa não apaga dados e inicia preservação por 90 dias.
- A seleção de conteúdo visível na franquia gratuita é representada por flags,
  mas sua política final e destino após preservação permanecem fora desta sprint.
- Nenhuma alteração em `pessoas.situacao` representa cobrança ou preservação.

## Diagrama lógico

```text
billing_plans ──< billing_plan_prices
       │
       └──< billing_subscriptions >── billing_spaces ──< billing_space_members >── pessoas
                                      │          └──< billing_space_invitations
                                      │
                                      ├──< billing_storage_objects ── billing_storage_usage
                                      ├──< billing_entitlements
                                      ├──< billing_preservation_cases
                                      └──< billing_events
```

Conteúdo operacional continua apontando para seu autor nas tabelas atuais.
`billing_storage_objects.content_type/content_id` é uma referência controlada
por aplicação/server, pois não existe FK polimórfica SQL.

## Fluxos modelados

### Inicialização

Criar um espaço gratuito e um membro `owner/active` para cada humano elegível,
com `billing_space_members.pessoa_id` apontando para `pessoas.id`. A operação
deve ser idempotente e não altera conteúdo, permissões ou Storage.

### Upgrade e downgrade

Uma assinatura nova gera evento idempotente, atualiza o espaço e mantém os
mesmos membros e objetos. Downgrade não remove conteúdo: muda o estado para
`preservation` quando o consumo exceder a franquia aplicável.

### Entrada e saída

Convite aceito vira membro ativo somente após validação server-side de capacidade.
Remoção ou saída marca o membro como `removed`; objetos criados por ele não
migram automaticamente e continuam no espaço que já os contabiliza, salvo uma
operação explícita posterior.

### Preservação

`billing_preservation_cases` registra início, prazo de 90 dias e seleção de
objetos. Não há purge automático, definição de retenção definitiva ou destino
de `.etr` nesta sprint.

## Limites de segurança

As tabelas novas não recebem policies permissivas. Antes de uso operacional,
Edge Functions/RPCs devem validar a sessão real e resolver a identidade sem
assumir que `auth.uid()` é `pessoas.id`. O cliente não poderá escolher
`space_id`, `pessoa_id`, plano ou quota como autoridade.

## Dependências

- M.2: descoberta/reconciliação de objetos e `byte_size` real.
- M.3: enforcement server-side e policies/RPCs restritivas.
- M.4: UX e fluxo de convites de espaço.
- M.5: interface de consumo.
- M.14–M.16: cobrança e validação Apple/Google.
- Backend para substituir a chave OpenAI no aplicativo antes da distribuição
  comercial.
