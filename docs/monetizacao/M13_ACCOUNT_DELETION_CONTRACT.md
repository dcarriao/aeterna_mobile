# M.13 Account Deletion Contract

`account_deletion_diagnose` requires an authenticated JWT with `auth_time` no older than 15 minutes and returns an impact summary. `account_deletion_confirm` requires the same recent reauthentication and the exact explicit confirmation `DELETE_MY_ACCOUNT`. The optional `.etr` export flag does not block deletion.

The request is idempotent by owner and idempotency key. `account_deletion_cancel` remains available until irreversible processing starts. `account_deletion_status` is the authenticated web/mobile read contract. The physical worker is protected by a separate secret and the database control row `account_deletion_control.destructive_enabled`, which is false by default and remains false during M.13 development.

The future worker must use Storage API deletion, revoke sessions/tokens, update M.3 billing accounting, revoke grants, preserve third-party-owned content and minimum genealogical references, handle communities and shared commercial spaces, and remove Auth only after the residue audit passes. Backups and legally required retention are not treated as application-visible content and must not be reintroduced by future M.12 recovery.
