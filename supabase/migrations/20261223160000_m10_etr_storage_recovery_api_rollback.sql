revoke all on function public.etr_import_recovery_plan(bigint),public.etr_confirm_import_recovery(bigint) from public,anon,authenticated,service_role;
drop function if exists public.etr_import_recovery_plan(bigint);
drop function if exists public.etr_confirm_import_recovery(bigint);
