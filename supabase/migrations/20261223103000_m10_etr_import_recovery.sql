create or replace function public.etr_recover_import(p_operation_id bigint,p_error_code text default 'compensated_failure')
returns public.etr_import_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.etr_import_operations;
begin
  if not exists(select 1 from public.etr_import_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='needs_compensation') then raise exception 'etr_import_recovery_not_available' using errcode='42501'; end if;
  update public.billing_storage_reservations r set status='released',updated_at=now() from public.etr_import_media m where m.reservation_id=r.id and m.operation_id=p_operation_id and r.status='reserved';
  delete from storage.objects o using public.etr_import_media m where m.operation_id=p_operation_id and m.status in ('reserved','uploaded') and o.bucket_id=m.bucket_id and o.name=m.object_path;
  update public.etr_import_media set status='skipped' where operation_id=p_operation_id and status in ('reserved','uploaded');
  update public.etr_import_operations set status='failed',error_code=left(p_error_code,80),finished_at=now() where id=p_operation_id returning * into result;
  return result;
end; $$;

revoke all on function public.etr_recover_import(bigint,text) from public,anon;
grant execute on function public.etr_recover_import(bigint,text) to authenticated,service_role;
