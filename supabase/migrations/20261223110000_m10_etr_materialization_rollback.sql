revoke all on function public.etr_commit_import(bigint) from public,anon,authenticated,service_role;
drop table if exists public.etr_import_auxiliary_records cascade;
