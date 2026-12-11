create or replace function public.account_deletion_begin_processing(p_request_id bigint)
returns public.account_deletion_requests language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.account_deletion_requests;
begin
  if not exists(select 1 from public.account_deletion_control where destructive_enabled) then raise exception 'account_deletion_execution_disabled' using errcode='55000'; end if;
  update public.account_deletion_requests set status='processing',progress=1,updated_at=now() where id=p_request_id and status='confirmed' returning * into result;
  if not found then raise exception 'account_deletion_processing_invalid' using errcode='42501'; end if;
  return result;
end; $$;
