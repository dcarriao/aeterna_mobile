begin;

create or replace function public.associar_avatar_pet(
  p_pet_id bigint,
  p_reservation_id bigint,
  p_bucket_id text,
  p_object_path text,
  p_actual_bytes bigint,
  p_content_type text default null
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  pet public.pessoas;
  reservation public.billing_storage_reservations;
  space public.billing_spaces;
  old_bytes bigint := 0;
  old_path text;
begin
  if actor is null then
    raise exception 'authenticated_person_required' using errcode='42501';
  end if;
  if p_actual_bytes <= 0 or p_bucket_id <> 'fotos' or nullif(trim(p_object_path),'') is null then
    raise exception 'invalid_pet_avatar_reference' using errcode='22023';
  end if;

  select * into pet
  from public.pessoas p
  where p.id=p_pet_id
    and p.tipo='pet'
    and (
      p.criado_por_id=actor
      or exists (
        select 1 from public.pessoas_relacionamentos r
        where r.pessoa_a_id=actor and r.pessoa_b_id=p.id
          and r.tipo='PET_DE' and r.confirmado=true
      )
    );
  if not found then raise exception 'pet_management_not_authorized' using errcode='42501'; end if;

  select * into reservation
  from public.billing_storage_reservations r
  where r.id=p_reservation_id and r.owner_pessoa_id=actor
  for update;
  if not found then raise exception 'storage_reservation_not_found' using errcode='42501'; end if;
  if reservation.status<>'reserved' or reservation.expires_at<=now()
     or reservation.bucket_id<>p_bucket_id or reservation.object_path<>p_object_path
     or p_actual_bytes>reservation.reserved_bytes then
    raise exception 'storage_reservation_inactive' using errcode='42501';
  end if;
  if not exists(
    select 1 from storage.objects o
    where o.bucket_id=p_bucket_id and o.name=p_object_path and o.owner_id=auth.uid()::text
  ) then raise exception 'storage_object_not_found'; end if;

  select * into space from public.billing_spaces where id=reservation.space_id for update;
  if not found then raise exception 'billing_space_not_found' using errcode='42501'; end if;
  if space.capacity_bytes is not null
     and space.consumption_bytes-coalesce((select so.byte_size from public.billing_storage_objects so where so.bucket=p_bucket_id and so.object_path=p_object_path),0)+p_actual_bytes>space.capacity_bytes then
    raise exception 'storage_capacity_exceeded' using errcode='53100';
  end if;

  old_path := pet.foto_perfil;
  select coalesce(so.byte_size,0) into old_bytes
  from public.billing_storage_objects so
  where so.bucket=p_bucket_id and so.object_path=p_object_path
  limit 1;

  insert into public.billing_storage_objects(
    space_id,owner_pessoa_id,bucket,object_path,byte_size,mime_type,content_type,
    content_id,visibility_state,selected_for_free_quota,ownership_confidence
  ) values(
    reservation.space_id,actor,p_bucket_id,p_object_path,p_actual_bytes,
    p_content_type,p_content_type,p_pet_id,'visible',true,'confirmed'
  ) on conflict(bucket,object_path) do update set
    byte_size=excluded.byte_size, owner_pessoa_id=excluded.owner_pessoa_id,
    space_id=excluded.space_id, content_id=excluded.content_id,
    mime_type=excluded.mime_type, content_type=excluded.content_type,
    updated_at=now();

  -- Recalculate from the authoritative object ledger so replacements and retries
  -- cannot drift from the actual bytes stored in the space.
  update public.billing_spaces s
  set consumption_bytes=coalesce((
    select sum(so.byte_size)
    from public.billing_storage_objects so
    where so.space_id=s.id
  ),0),updated_at=now()
  where s.id=reservation.space_id;
  update public.billing_storage_reservations
  set status='confirmed',actual_bytes=p_actual_bytes,updated_at=now()
  where id=reservation.id;
  update public.pessoas set foto_perfil=p_object_path,updated_at=now() where id=p_pet_id;

  return jsonb_build_object(
    'pet_id',p_pet_id,
    'bucket_id',p_bucket_id,
    'object_path',p_object_path,
    'previous_reference',old_path,
    'reservation_id',reservation.id
  );
end;
$$;

create or replace function public.remover_avatar_pet(p_pet_id bigint)
returns jsonb
language plpgsql security definer set search_path=public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); old_path text;
  select p.foto_perfil into old_path
  from public.pessoas p
  where p.id=p_pet_id and p.tipo='pet'
    and (p.criado_por_id=actor or exists(
      select 1 from public.pessoas_relacionamentos r
      where r.pessoa_a_id=actor and r.pessoa_b_id=p.id and r.tipo='PET_DE' and r.confirmado=true
    ))
  for update;
  if not found then raise exception 'pet_management_not_authorized' using errcode='42501'; end if;
  update public.pessoas set foto_perfil=null,updated_at=now() where id=p_pet_id;
  return jsonb_build_object('pet_id',p_pet_id,'removed_reference',old_path);
end;
$$;

revoke all on function public.associar_avatar_pet(bigint,bigint,text,text,bigint,text), public.remover_avatar_pet(bigint) from public, anon;
grant execute on function public.associar_avatar_pet(bigint,bigint,text,text,bigint,text), public.remover_avatar_pet(bigint) to authenticated, service_role;

commit;
