create or replace function public.etr_mark_import_needs_compensation(p_operation_id bigint,p_error_code text default 'import_failed')
returns public.etr_import_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.etr_import_operations;
begin
  update public.etr_import_operations e set status='needs_compensation',error_code=left(p_error_code,80) where e.id=p_operation_id and e.pessoa_id=public.pessoa_autenticada_id() and e.status in ('staging','ready','running') returning e.* into result;
  if not found then raise exception 'etr_import_compensation_transition_invalid' using errcode='42501'; end if;
  return result;
end; $$;
revoke all on function public.etr_mark_import_needs_compensation(bigint,text) from public,anon;
grant execute on function public.etr_mark_import_needs_compensation(bigint,text) to authenticated,service_role;
