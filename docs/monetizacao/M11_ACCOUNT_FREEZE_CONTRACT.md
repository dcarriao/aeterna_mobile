# M.11 Account Freeze Contract

## Effective access

`account_register_effective_access(p_source, p_session_fingerprint)` is the only activity write contract. `p_source` is `mobile` or `site`; the function requires `auth.uid()` and stores only an opaque, truncated session fingerprint. Token refresh, push delivery, local notifications and background jobs do not call this RPC. Accounts without a row in `account_inactivity_tracking` are not treated as historically inactive; the service-side evaluator creates the tracking start at deployment time.

`account_inactivity_status(p_as_of)` returns the authenticated account status. It exposes `no_history`, `active`, `eligible` or `frozen`, the tracking/access timestamps, inactive days and the commercial-benefit exception.

## Notices and eligibility

The service role may call `account_evaluate_inactivity` and `account_process_inactivity_notices`. Notice thresholds are 335, 350 and 358 days and are idempotent. Existing `notificacoes` delivery is reused with `dados.kind=account_inactivity`; no new push transport is introduced. Paid spaces and active shared commercial entitlements block eligibility.

## Backend archive and freeze

The service role starts an eligible operation with `account_freeze_begin`. The backend worker `supabase/functions/freeze-account` creates the standard `.etr` archive in the private `aeterna-freezes` bucket, using backend-managed key material (`M11_ARCHIVE_MASTER_KEY_B64` and `M11_ARCHIVE_KEY_VERSION`). It records metadata through `account_freeze_record_archive`, validates the object and archive claims with `account_freeze_verify_archive`, then calls `account_freeze_finalize` only after the final activity, benefit and incompatible-operation checks.

The states are `eligible`, `archiving`, `verifying`, `ready`, `freezing`, `frozen`, `canceled`, `failed` and `needs_compensation` for operation recovery. `account_freeze_cancel` is used when the person returns before finalization. No production deletion or archive expiration is implemented. Freeze archives are outside `billing_storage_objects` and therefore outside individual commercial consumption.

The site must use the same RPC contracts and must never infer inactivity from a missing legacy timestamp, client claims, notifications or token refreshes. `account_freeze_state()` is the authenticated read contract for preparing M.12 recovery UI.
