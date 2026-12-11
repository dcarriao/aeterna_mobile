create or replace function public.etr_validate_import_references(p_operation_id bigint)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.etr_import_operations; i public.etr_import_items; d jsonb; ref text;
begin
  select * into op from public.etr_import_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='staging' for update;
  if not found then raise exception 'etr_import_operation_not_found' using errcode='42501'; end if;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type='relationship' loop
    d:=coalesce(i.payload->'data',i.payload);
    foreach ref in array array[d->>'from_person',d->>'to_person'] loop
      if ref is null or not exists(select 1 from public.etr_import_items where operation_id=p_operation_id and portable_id=ref and selected and record_type='person') then raise exception 'etr_import_reference_invalid' using errcode='22023'; end if;
    end loop;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type='contribution' loop
    d:=coalesce(i.payload->'data',i.payload);
    foreach ref in array array[nullif(d->>'memory_id',''),nullif(d->>'memorial_id','')] loop
      if ref is not null and not exists(select 1 from public.etr_import_items where operation_id=p_operation_id and portable_id=ref and selected and record_type in ('memory','memorial')) then raise exception 'etr_import_reference_invalid' using errcode='22023'; end if;
    end loop;
  end loop;
end; $$;

revoke all on function public.etr_validate_import_references(bigint) from public,anon;
grant execute on function public.etr_validate_import_references(bigint) to authenticated,service_role;
