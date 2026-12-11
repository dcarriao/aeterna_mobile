begin;
revoke all on function public.etr_start_import(text,text,text,text),public.etr_import_stage_item(bigint,text,text,text,jsonb,boolean,boolean),public.etr_import_stage_media(bigint,text,text,bigint,text,boolean),public.etr_import_set_selection(bigint,text[]),public.etr_prepare_import(bigint),public.etr_import_media_plan(bigint),public.etr_commit_import(bigint),public.etr_cancel_import(bigint,text) from public,anon,authenticated,service_role;
drop table if exists public.etr_import_id_map,public.etr_import_media,public.etr_import_items,public.etr_import_operations cascade;
commit;
