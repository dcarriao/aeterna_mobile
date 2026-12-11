create or replace function public.etr_estimate_export(p_operation_id bigint)
returns table(item_count bigint,byte_estimate bigint)
language plpgsql security definer set search_path=public,pg_temp as $$
declare types text[]:=array['memory','person','relationship','memorial','contribution','narrative','timeline','external_reference']; t text; v_items bigint:=0; v_bytes bigint:=0; v_count bigint; op public.etr_export_operations;
begin
  select * into op from public.etr_export_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='running' for update;
  if not found then raise exception 'etr_export_operation_not_found' using errcode='42501'; end if;
  foreach t in array types loop select count(*) into v_count from public.etr_export_records(p_operation_id,t); v_items:=v_items+v_count; end loop;
  select count(*),coalesce(sum(m.byte_size),0) into v_count,v_bytes from public.etr_export_media(p_operation_id) m;
  v_items:=v_items+v_count;
  update public.etr_export_operations e set item_count=v_items,byte_estimate=v_bytes where e.id=p_operation_id;
  item_count:=v_items; byte_estimate:=v_bytes; return next;
end;
$$;

revoke all on function public.etr_estimate_export(bigint) from public,anon;
grant execute on function public.etr_estimate_export(bigint) to authenticated,service_role;
