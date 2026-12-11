begin;
revoke all on function public.account_deletion_diagnose(text),public.account_deletion_confirm(bigint,text,boolean),public.account_deletion_cancel(bigint),public.account_deletion_status(),public.account_deletion_begin_processing(bigint),public.account_deletion_finalize(bigint,boolean) from public,anon,authenticated,service_role;
