begin;

create table if not exists public.billing_storage_reservations (
  id bigint generated always as identity primary key,
  idempotency_key text not null unique,
  space_id bigint not null references public.billing_spaces(id) on delete restrict,
  owner_pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  bucket_id text not null,
  object_path text not null,
  reserved_bytes bigint not null check (reserved_bytes > 0),
  status text not null default 'reserved' check (status in ('reserved','confirmed','released','expired')),
  actual_bytes bigint,
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(bucket_id,object_path) deferrable initially immediate
);
create index if not exists billing_storage_reservations_active_idx on public.billing_storage_reservations(space_id,status,expires_at);

create or replace function public.billing_expire_storage_reservations()
returns bigint language plpgsql security definer set search_path=public,pg_temp as $$
declare n bigint;
begin
  update public.billing_storage_reservations set status='expired',updated_at=now() where status='reserved' and expires_at<=now(); get diagnostics n=row_count; return n;
end; $$;

create or replace function public.billing_storage_capacity()
returns table(space_id bigint,plan_code text,capacity_bytes bigint,consumption_bytes bigint,reserved_bytes bigint,available_bytes bigint,storage_state text)
language sql stable security definer set search_path=public,pg_temp as $$
select s.id,s.plan_code,s.capacity_bytes,s.consumption_bytes,coalesce(r.bytes,0),case when s.capacity_bytes is null then null else greatest(s.capacity_bytes-s.consumption_bytes-coalesce(r.bytes,0),0) end,s.storage_state
from public.billing_spaces s left join (select space_id,sum(reserved_bytes) bytes from public.billing_storage_reservations where status='reserved' and expires_at>now() group by space_id) r on r.space_id=s.id
where s.owner_pessoa_id=public.pessoa_autenticada_id() and s.storage_state<>'closed';
$$;

create or replace function public.billing_reserve_storage(p_idempotency_key text,p_bucket_id text,p_object_path text,p_reserved_bytes bigint,p_ttl_seconds integer default 900)
returns public.billing_storage_reservations language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id();s public.billing_spaces;r public.billing_storage_reservations;active_reserved bigint;
begin
  if actor is null or p_reserved_bytes<=0 or p_ttl_seconds not between 60 and 3600 then raise exception 'invalid_storage_reservation' using errcode='22023'; end if;
  select * into r from public.billing_storage_reservations where idempotency_key=p_idempotency_key;
  if r.id is not null then return r; end if;
  perform public.billing_expire_storage_reservations();
  select * into s from public.billing_spaces where owner_pessoa_id=actor and storage_state<>'closed' for update;
  if not found then raise exception 'billing_space_not_found' using errcode='42501'; end if;
  select coalesce(sum(reserved_bytes),0) into active_reserved from public.billing_storage_reservations where space_id=s.id and status='reserved' and expires_at>now();
  if s.capacity_bytes is not null and s.consumption_bytes+active_reserved+p_reserved_bytes>s.capacity_bytes then raise exception 'storage_capacity_exceeded' using errcode='53100'; end if;
  insert into public.billing_storage_reservations(idempotency_key,space_id,owner_pessoa_id,bucket_id,object_path,reserved_bytes,expires_at) values(p_idempotency_key,s.id,actor,p_bucket_id,p_object_path,p_reserved_bytes,now()+make_interval(secs=>p_ttl_seconds)) returning * into r; return r;
end; $$;

create or replace function public.billing_confirm_storage(p_reservation_id bigint,p_actual_bytes bigint,p_content_type text default null,p_content_id bigint default null)
returns public.billing_storage_reservations language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id();r public.billing_storage_reservations;s public.billing_spaces;
begin
  if p_actual_bytes<0 then raise exception 'invalid_actual_size'; end if;
  select * into r from public.billing_storage_reservations where id=p_reservation_id and owner_pessoa_id=actor for update;
  if not found then raise exception 'storage_reservation_not_found' using errcode='42501'; end if;
  if r.status='confirmed' then return r; end if;
  if r.status<>'reserved' or r.expires_at<=now() then raise exception 'storage_reservation_inactive' using errcode='42501'; end if;
  if not exists(select 1 from storage.objects where bucket_id=r.bucket_id and name=r.object_path) then raise exception 'storage_object_not_found'; end if;
  select * into s from public.billing_spaces where id=r.space_id for update;
  if s.capacity_bytes is not null and s.consumption_bytes+p_actual_bytes> s.capacity_bytes then raise exception 'storage_capacity_exceeded' using errcode='53100'; end if;
  insert into public.billing_storage_objects(space_id,owner_pessoa_id,bucket,object_path,byte_size,mime_type,content_type,content_id,visibility_state,selected_for_free_quota,ownership_confidence) values(r.space_id,actor,r.bucket_id,r.object_path,p_actual_bytes,p_content_type,p_content_type,p_content_id,'visible',true,'confirmed') on conflict(bucket,object_path) do update set byte_size=excluded.byte_size,updated_at=now();
  update public.billing_spaces set consumption_bytes=consumption_bytes-past.actual_bytes+p_actual_bytes,updated_at=now() from (select coalesce((select actual_bytes from public.billing_storage_reservations where id=r.id and status='confirmed'),0) actual_bytes) past where id=r.space_id;
  update public.billing_storage_reservations set status='confirmed',actual_bytes=p_actual_bytes,updated_at=now() where id=r.id returning * into r; return r;
end; $$;

create or replace function public.billing_release_storage(p_reservation_id bigint)
returns public.billing_storage_reservations language plpgsql security definer set search_path=public,pg_temp as $$
declare r public.billing_storage_reservations;
begin update public.billing_storage_reservations set status='released',updated_at=now() where id=p_reservation_id and owner_pessoa_id=public.pessoa_autenticada_id() and status='reserved' returning * into r; if r.id is null then raise exception 'storage_reservation_not_found' using errcode='42501'; end if; return r; end; $$;

create or replace function public.billing_storage_insert_allowed(p_bucket text,p_path text,p_byte_size bigint)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.billing_storage_reservations r where r.owner_pessoa_id=public.pessoa_autenticada_id() and r.bucket_id=p_bucket and r.object_path=p_path and r.status='reserved' and r.expires_at>now() and r.reserved_bytes>=coalesce(p_byte_size,0));
$$;

alter table public.billing_storage_reservations enable row level security;
create policy billing_storage_reservations_owner_select on public.billing_storage_reservations for select to authenticated using(owner_pessoa_id=public.pessoa_autenticada_id());
revoke all on function public.billing_storage_capacity(),public.billing_reserve_storage(text,text,text,bigint,integer),public.billing_confirm_storage(bigint,bigint,text,bigint),public.billing_release_storage(bigint),public.billing_storage_insert_allowed(text,text,bigint),public.billing_expire_storage_reservations() from public,anon;
grant execute on function public.billing_storage_capacity(),public.billing_reserve_storage(text,text,text,bigint,integer),public.billing_confirm_storage(bigint,bigint,text,bigint),public.billing_release_storage(bigint),public.billing_storage_insert_allowed(text,text,bigint) to authenticated,service_role;

drop policy if exists m21c_storage_authenticated_insert on storage.objects;
create policy m21c_storage_authenticated_insert on storage.objects for insert to authenticated
with check (owner_id=auth.uid()::text and (name not like 'usuario_%/%' or name like ('usuario_' || public.pessoa_autenticada_id()::text || '/%')) and public.billing_storage_insert_allowed(bucket_id,name,coalesce((metadata->>'size')::bigint,0)));
commit;
