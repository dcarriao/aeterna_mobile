# Sprint M.1 — Dicionário e estados

## Dicionário resumido

| Tabela | Finalidade | Chave principal |
|---|---|---|
| `billing_plans` | Catálogo e franquia comercial | `code` |
| `billing_plan_prices` | Preço mensal/anual por moeda | `id`, único `(plan_code, interval, currency)` |
| `billing_subscriptions` | Estado da relação comercial | `id`, único provider reference |
| `billing_spaces` | Unidade de armazenamento e titular | `id`, único titular ativo |
| `billing_space_members` | Participação no espaço | `id`, único `(space_id, pessoa_id)` ativo por regra |
| `billing_space_invitations` | Convites de espaço | `id`, token hash único |
| `billing_storage_objects` | Um objeto contabilizado | `id`, único `(bucket, object_path)` |
| `billing_storage_usage` | Snapshot/reconciliação do consumo | `space_id` |
| `billing_entitlements` | Direitos efetivos auditáveis | `id` |
| `billing_preservation_cases` | Preservação após perda de plano | `id` |
| `billing_events` | Idempotência e auditoria de integrações | `id`, único `idempotency_key` |

Campos comuns: `created_at` e `updated_at` usam `timestamptz`. IDs usam `bigint`
identity. Valores monetários usam `integer` em centavos. Capacidades usam
`bigint` em bytes; `NULL` significa ilimitado.

## Estados

### Assinatura

`pending`, `active`, `grace`, `canceled`, `expired`, `refunded`, `revoked`.

- `pending -> active` após confirmação server-side.
- `active -> canceled|grace|refunded|revoked` conforme evento validado.
- `grace -> active|expired`.
- `canceled -> expired` no fim do período; não apagar dados.
- Estados terminais não são reabertos; novo ciclo cria novo registro ou evento
  validado pelo backend.

### Espaço

`active`, `preservation`, `suspended`, `closed`.

`closed` é administrativo e não autoriza exclusão automática. `preservation`
permite login, leitura, edição textual, exportação e liberação de espaço, mas
qualquer bloqueio de upload depende de M.3.

### Membro

`invited`, `active`, `removed`.

Somente `active` conta no limite. O titular é sempre `role='owner'`; convidados
são `role='member'`.

### Entitlement

`pending`, `active`, `revoked`, `expired`. Direitos são derivados de eventos
server-side e não substituem a assinatura nem o membro.

### Preservação

`open`, `selection_required`, `restored`, `expired`, `closed`.

O prazo inicial é 90 dias. A consequência após o prazo não é decidida aqui.

## Integridade e concorrência

- Triggers de atualização de `updated_at` não são incluídos nesta proposta.
- Aceite de convite e alteração de membros devem ocorrer em transação/RPC com
  lock do espaço e contagem de membros ativos.
- Alteração de assinatura deve bloquear o espaço durante a troca de plano.
- Reconciliador deve atualizar usage por snapshot, nunca por incremento cego.
- `billing_events.idempotency_key` impede replay de webhook.
- `billing_storage_objects` não possui `ON DELETE CASCADE` para conteúdo.
- Exclusão de pessoa não é propagada para conteúdo nem para os espaços.
