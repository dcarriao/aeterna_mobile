# M.14 — Contrato de pagamentos e assinaturas

## Source of truth

The backend owns plan, price, currency, interval, capacity, subscription state,
transaction state and effective entitlements. A client may select a catalog
entry but cannot grant itself a benefit or define its amount.

Supported provider adapters are `apple`, `google`, `web` and `fixture`. The
adapter verifies the provider event outside the database, then calls the
service-role-only RPC `billing_ingest_provider_event` with the verified
normalized payload. Secrets and provider credentials never enter the mobile
client or database payload.

## Normalized event

Required fields:

- `provider`: `apple`, `google`, `web` or `fixture`.
- `environment`: `sandbox` or `production`.
- `provider_event_id`: provider event identity.
- `provider_transaction_id`: transaction identity.
- `original_transaction_id`: subscription family identity when supplied.
- `provider_subscription_id`: provider subscription identity when supplied.
- `pessoa_id` and `space_id`: backend-resolved owner and commercial space.
- `plan_code`, `price_id`, `amount_cents` and `currency`: backend catalog snapshot.
- `event_type`: purchase, pending, renewal, cancel, expire, upgrade, downgrade,
  refund, grace or restore.
- `verification_status`: verified only after provider validation.
- `simulated`: true only for controlled fixtures.
- `event_sequence`, `occurred_at` and normalized provider payload.

The RPC rejects invalid provider/environment pairs, owner-space mismatches,
catalog mismatches, unverified events and duplicate provider identities.

## Provider rules

Apple adapter: verify App Store signed transaction/JWS and notification
signature server-side; map App Store product IDs through
`billing_provider_products`.

Google adapter: verify Play purchase token and notification authenticity
server-side; map Play product IDs through `billing_provider_products`.

Web adapter: verify the future gateway signature server-side; map gateway
price IDs through `billing_provider_products`.

Fixture adapter: permitted only for synthetic validation. It cannot represent a
real provider charge and is never a production credential path.

## State semantics

- `cancel` sets `cancel_at_period_end` and preserves benefits until the period
  ends.
- `expire` and `refund` end or revoke effective benefits and return the space
  to the internal `free` plan.
- `grace` preserves benefits while the grace period is valid.
- `upgrade` and `downgrade` use the verified internal catalog snapshot.
- Repeated provider events are idempotent.
- Older sequence/timestamp events are recorded and ignored.
- A provider transaction or original transaction cannot be attached to another
  account.
- Sandbox events are recorded for audit but cannot activate production benefits.

## Financial history

`billing_events` preserves provider identity, verification, environment,
normalized event, amount, currency, sequence and raw normalized payload.
`billing_payment_transactions` preserves transaction status, period,
subscription and owner linkage. Future partner attribution can use these
records without presuming unavailable provider values: gross amount, discount,
provider fee, tax, net amount, refund, transaction identity, competence period
and future attribution reference are retained only when supplied by the
provider.

## Reconciliation

Adapters may create a reconciliation run and items through service-role-only
contracts. Automatic reconciliation is disabled in M.14. A failed or
out-of-order event remains auditable and can be retried after provider
verification without changing ownership.

## Site consumption

The site must consume the same catalog and effective entitlement state through
the backend. It must not write billing tables directly, calculate plan
capacity from client input, or treat a sandbox event as production access.
