create or replace function public.account_recovery_prepare(p_operation_id bigint)
returns public.account_recovery_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.account_recovery_operations; m record; v_space_id bigint; owner_id bigint; reservation_id bigint; reservation_path text; reserved bigint:=0; selected_count bigint;
begin
  select r.* into op from public.account_recovery_operations r where r.id=p_operation_id and r.status='previewing' for update;
  if not found then raise exception 'account_recovery_operation_not_found'; end if;
  owner_id:=op.pessoa_id;
  if not exists(select 1 from public.account_recovery_items i where i.operation_id=p_operation_id and i.selected) then raise exception 'account_recovery_empty_selection'; end if;
  select s.id into v_space_id from public.billing_spaces s where s.owner_pessoa_id=owner_id and s.storage_state<>'closed' for update;
  if v_space_id is null then raise exception 'billing_space_not_found'; end if;
  for m in select rm.* from public.account_recovery_media rm where rm.operation_id=p_operation_id and rm.selected loop
    if exists(select 1 from public.billing_storage_objects so where so.owner_pessoa_id=owner_id and so.checksum=m.sha256 and so.ownership_confidence='confirmed') then update public.account_recovery_media set status='deduplicated' where id=m.id; continue; end if;
    if (select s.capacity_bytes from public.billing_spaces s where s.id=v_space_id) is not null and (select s.consumption_bytes from public.billing_spaces s where s.id=v_space_id)+(select coalesce(sum(sr.reserved_bytes),0) from public.billing_storage_reservations sr where sr.space_id=v_space_id and sr.status='reserved' and sr.expires_at>now())+reserved+m.byte_size>(select s.capacity_bytes from public.billing_spaces s where s.id=v_space_id) then raise exception 'storage_capacity_exceeded' using errcode='53100'; end if;
    reservation_path:='etr-recovery/'||owner_id||'/'||p_operation_id||'/'||m.sha256||'.bin';
    insert into public.billing_storage_reservations(idempotency_key,space_id,owner_pessoa_id,bucket_id,object_path,reserved_bytes,expires_at) values('m12-recovery:'||p_operation_id||':'||m.portable_id,v_space_id,owner_id,'fotos',reservation_path,m.byte_size,now()+interval '1 hour') returning id into reservation_id;
    update public.account_recovery_media arm set status='reserved',reservation_id=reservation_id,object_path=reservation_path where arm.id=m.id; reserved:=reserved+m.byte_size;
  end loop;
  select count(*) into selected_count from public.account_recovery_items i where i.operation_id=p_operation_id and i.selected;
  update public.account_recovery_operations r set status='ready',item_count=(select count(*) from public.account_recovery_items i where i.operation_id=p_operation_id),selected_item_count=selected_count,media_count=(select count(*) from public.account_recovery_media x where x.operation_id=p_operation_id and x.selected),additional_bytes=reserved,updated_at=now() where r.id=p_operation_id returning r.* into op;
  return op;
end; $$;
