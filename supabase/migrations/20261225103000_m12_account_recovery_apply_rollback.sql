revoke all on function public.account_recovery_apply(bigint) from public,anon,authenticated,service_role;
drop function if exists public.account_recovery_apply(bigint);
