create or replace function public.etr_recover_import(p_operation_id bigint,p_error_code text default 'compensated_failure')
returns public.etr_import_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.etr_import_operations;
begin
  update public.etr_import_operations e set error_code=left(p_error_code,80) where e.id=p_operation_id and e.pessoa_id=public.pessoa_autenticada_id() and e.status='needs_compensation' returning e.* into result;
  if not found then raise exception 'etr_import_recovery_not_available' using errcode='42501'; end if;
  update public.billing_storage_reservations r set status='released',updated_at=now() from public.etr_import_media m where m.reservation_id=r.id and m.operation_id=p_operation_id and r.status='reserved';
  return result;
end; $$;

create or replace function public.etr_import_recovery_plan(p_operation_id bigint)
returns table(bucket_id text,object_path text) language sql security definer set search_path=public,pg_temp as $$
select m.bucket_id,m.object_path from public.etr_import_media m join public.etr_import_operations o on o.id=m.operation_id where m.operation_id=p_operation_id and o.pessoa_id=public.pessoa_autenticada_id() and o.status='needs_compensation' and m.object_path is not null and m.status in ('reserved','uploaded');
$$;

create or replace function public.etr_confirm_import_recovery(p_operation_id bigint)
returns public.etr_import_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.etr_import_operations;
begin
  if not exists(select 1 from public.etr_import_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='needs_compensation') then raise exception 'etr_import_recovery_not_available' using errcode='42501'; end if;
  if exists(select 1 from public.etr_import_media m join storage.objects o on o.bucket_id=m.bucket_id and o.name=m.object_path where m.operation_id=p_operation_id and m.object_path is not null and m.status in ('reserved','uploaded')) then raise exception 'etr_recovery_storage_cleanup_pending' using errcode='55000'; end if;
  update public.etr_import_media set status='skipped' where operation_id=p_operation_id and status in ('reserved','uploaded');
  update public.etr_import_operations set status='failed',finished_at=now() where id=p_operation_id returning * into result;
  return result;
end; $$;

revoke all on function public.etr_recover_import(bigint,text),public.etr_import_recovery_plan(bigint),public.etr_confirm_import_recovery(bigint) from public,anon;
grant execute on function public.etr_recover_import(bigint,text),public.etr_import_recovery_plan(bigint),public.etr_confirm_import_recovery(bigint) to authenticated,service_role;
