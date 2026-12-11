# M.12 Account Recovery Contract

`account_recovery_summary()` is the authenticated read contract for a frozen account. It exposes only archive metadata and counts. `account_recovery_begin(mode, idempotency_key)` creates or returns an idempotent recovery operation. The worker decrypts the private M.11 archive with backend-managed key material, validates the `.etr` manifest, and stages records through the service-role staging RPCs.

The client may call `account_recovery_set_selection` before `account_recovery_prepare`. Preparation reserves only selected additional media through the M.3 reservation ledger and performs owner-local SHA-256 deduplication. `account_recovery_apply` reuses the M.10 portable-ID materialization rules and never matches by name, CPF or birth date. The source archive is not modified, and unselected records remain available for a later operation.

`account_recovery_cancel` releases reservations. Failed apply operations use the same compensating state model as M.10. The future site must not restore memberships, permissions, administrative roles or legal responsibilities. A user-password `.etr` export of the preserved archive is a separate backend worker action; it may expose only a password-protected portable copy and never backend key material.
