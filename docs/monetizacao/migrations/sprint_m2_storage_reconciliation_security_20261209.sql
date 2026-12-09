-- Enable RLS on M.2 audit tables. Access remains administrative only.
alter table public.billing_storage_inventory_runs enable row level security;
alter table public.billing_storage_object_refs enable row level security;
alter table public.billing_storage_reconciliation_issues enable row level security;
