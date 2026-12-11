begin;

drop policy if exists etr_export_operations_owner_select on public.etr_export_operations;
drop function if exists public.etr_finish_export(bigint,text,bigint,bigint,text);
drop function if exists public.etr_export_media(bigint);
drop function if exists public.etr_export_records(bigint,text);
drop function if exists public.etr_start_export(text,bigint);
drop function if exists public.etr_portable_id(text,bigint,text);
drop table if exists public.etr_export_operations;

commit;
