create or replace function public.account_freeze_record_archive(p_operation_id bigint,p_archive_id text,p_archive_version text,p_archive_path text,p_archive_sha256 text,p_manifest_sha256 text,p_archive_bytes bigint,p_source_export_operation_id bigint,p_key_version text)
returns public.account_freeze_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.account_freeze_operations; op public.account_freeze_operations;
begin
  select * into op from public.account_freeze_operations where id=p_operation_id and status='archiving' for update;
  if not found or p_archive_version<>'1.0' or p_archive_path not like 'account-freezes/%' or p_archive_sha256 !~ '^[a-f0-9]{64}$' or p_manifest_sha256 !~ '^[a-f0-9]{64}$' or p_archive_bytes<=0 or nullif(p_key_version,'') is null then raise exception 'account_freeze_archive_metadata_invalid' using errcode='22023'; end if;
  if p_source_export_operation_id is not null and not exists(select 1 from public.etr_export_operations e where e.id=p_source_export_operation_id and e.pessoa_id=op.pessoa_id and e.status='completed') then raise exception 'account_freeze_source_export_invalid' using errcode='42501'; end if;
  update public.account_freeze_operations set status='verifying',archive_id=p_archive_id,archive_version=p_archive_version,archive_path=p_archive_path,archive_sha256=p_archive_sha256,manifest_sha256=p_manifest_sha256,archive_bytes=p_archive_bytes,source_export_operation_id=p_source_export_operation_id,key_version=p_key_version,updated_at=now() where id=op.id returning * into result;
  update public.account_freeze_accounts set status='verifying',updated_at=now() where pessoa_id=op.pessoa_id;
  insert into public.account_freeze_events(operation_id,pessoa_id,event_type,from_status,to_status) values(op.id,op.pessoa_id,'archive_recorded','archiving','verifying');
  return result;
end; $$;
