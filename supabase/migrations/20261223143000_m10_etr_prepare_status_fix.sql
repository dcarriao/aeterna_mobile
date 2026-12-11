create or replace function public.etr_prepare_import(p_operation_id bigint)
returns table(operation_id bigint,item_count bigint,selected_item_count bigint,media_count bigint,additional_bytes bigint,status text)
language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.etr_import_operations; m public.etr_import_media; r public.billing_storage_reservations; existing public.billing_storage_objects; path text; actor bigint:=public.pessoa_autenticada_id(); bytes bigint:=0; items bigint:=0; medias bigint:=0;
begin
  select e.* into op from public.etr_import_operations e where e.id=p_operation_id and e.pessoa_id=actor and e.status in ('staging','ready') for update;
  if not found then raise exception 'etr_import_operation_not_found' using errcode='42501'; end if;
  if not exists(select 1 from public.etr_import_items ii where ii.operation_id=p_operation_id and ii.selected) then raise exception 'etr_import_empty_selection' using errcode='22023'; end if;
  for m in select im.* from public.etr_import_media im where im.operation_id=p_operation_id and im.selected loop
    select o.* into existing from public.billing_storage_objects o where o.owner_pessoa_id=actor and o.checksum=m.sha256 and o.ownership_confidence='confirmed' limit 1;
    if existing.id is not null then update public.etr_import_media im set status='deduplicated',bucket_id=existing.bucket,object_path=existing.object_path where im.id=m.id; continue; end if;
    path:='etr-import/'||actor::text||'/'||p_operation_id::text||'/'||m.sha256||'.bin';
    select x.* into r from public.billing_reserve_storage('etr-import:'||p_operation_id::text||':'||m.portable_id,'fotos',path,m.byte_size,3600) x;
    update public.etr_import_media im set status='reserved',bucket_id=r.bucket_id,object_path=r.object_path,reservation_id=r.id where im.id=m.id;
    bytes:=bytes+m.byte_size;
  end loop;
  select count(*) into items from public.etr_import_items ii where ii.operation_id=p_operation_id and ii.selected;
  select count(*) into medias from public.etr_import_media im where im.operation_id=p_operation_id and im.selected;
  update public.etr_import_operations e set status='ready',item_count=(select count(*) from public.etr_import_items ii where ii.operation_id=p_operation_id),selected_item_count=items,media_count=medias,additional_bytes=bytes where e.id=p_operation_id returning e.* into op;
  operation_id:=op.id; item_count:=op.item_count; selected_item_count:=op.selected_item_count; media_count:=op.media_count; additional_bytes:=op.additional_bytes; status:=op.status; return next;
end; $$;
revoke all on function public.etr_prepare_import(bigint) from public,anon;
grant execute on function public.etr_prepare_import(bigint) to authenticated,service_role;
