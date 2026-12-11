begin;
-- The canonical M.14 migration contains the complete normalized functions.
-- This idempotent follow-up records the live mapping/index contract used by
-- the provider adapters after the first remote application.
create index if not exists billing_events_provider_product_idx on public.billing_events(provider,environment,provider_product_id);
commit;
