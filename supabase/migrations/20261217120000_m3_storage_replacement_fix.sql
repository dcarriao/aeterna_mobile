begin;
alter table public.billing_storage_reservations drop constraint if exists billing_storage_reservations_bucket_id_object_path_key;
create unique index if not exists billing_storage_reservations_active_path_idx on public.billing_storage_reservations(bucket_id,object_path) where status='reserved';
create or replace function public.billing_confirm_storage(p_reservation_id bigint,p_actual_bytes bigint,p_content_type text default null,p_content_id bigint default null)
returns public.billing_storage_reservations language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id();r public.billing_storage_reservations;s public.billing_spaces;old_bytes bigint:=0;
begin
  if p_actual_bytes<0 then raise exception 'invalid_actual_size'; end if;
  select * into r from public.billing_storage_reservations where id=p_reservation_id and owner_pessoa_id=actor for update;
  if not found then raise exception 'storage_reservation_not_found' using errcode='42501'; end if;
  if r.status='confirmed' then return r; end if;
  if r.status<>'reserved' or r.expires_at<=now() then raise exception 'storage_reservation_inactive' using errcode='42501'; end if;
  if p_actual_bytes>r.reserved_bytes then raise exception 'storage_reservation_exceeded' using errcode='53100'; end if;
  if not exists(select 1 from storage.objects where bucket_id=r.bucket_id and name=r.object_path) then raise exception 'storage_object_not_found'; end if;
  select coalesce(byte_size,0) into old_bytes from public.billing_storage_objects where bucket=r.bucket_id and object_path=r.object_path limit 1;
  select * into s from public.billing_spaces where id=r.space_id for update;
  if s.capacity_bytes is not null and s.consumption_bytes-old_bytes+p_actual_bytes>s.capacity_bytes then raise exception 'storage_capacity_exceeded' using errcode='53100'; end if;
  insert into public.billing_storage_objects(space_id,owner_pessoa_id,bucket,object_path,byte_size,mime_type,content_type,content_id,visibility_state,selected_for_free_quota,ownership_confidence) values(r.space_id,actor,r.bucket_id,r.object_path,p_actual_bytes,p_content_type,p_content_type,p_content_id,'visible',true,'confirmed') on conflict(bucket,object_path) do update set byte_size=excluded.byte_size,owner_pessoa_id=excluded.owner_pessoa_id,space_id=excluded.space_id,content_id=excluded.content_id,updated_at=now();
  update public.billing_spaces set consumption_bytes=greatest(consumption_bytes-old_bytes+p_actual_bytes,0),updated_at=now() where id=r.space_id;
  update public.billing_storage_reservations set status='confirmed',actual_bytes=p_actual_bytes,updated_at=now() where id=r.id returning * into r; return r;
end; $$;
commit;
