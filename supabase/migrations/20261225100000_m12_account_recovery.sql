begin;

create table if not exists public.account_recovery_operations (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  freeze_operation_id bigint not null references public.account_freeze_operations(id) on delete restrict,
  idempotency_key text not null,
  mode text not null check(mode in ('complete','selected')),
  status text not null default 'previewing' check(status in ('previewing','ready','running','completed','canceled','failed','needs_compensation')),
  item_count bigint not null default 0,
  selected_item_count bigint not null default 0,
  media_count bigint not null default 0,
  additional_bytes bigint not null default 0,
  imported_item_count bigint not null default 0,
  progress_bytes bigint not null default 0,
  error_code text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  finished_at timestamptz,
  unique(pessoa_id,idempotency_key)
);

create table if not exists public.account_recovery_items (
  id bigint generated always as identity primary key,
  operation_id bigint not null references public.account_recovery_operations(id) on delete cascade,
  portable_id text not null,
  record_type text not null,
  ownership_scope text not null,
  payload jsonb not null,
  selected boolean not null default true,
  status text not null default 'staged' check(status in ('staged','imported','skipped')),
  target_id bigint,
  unique(operation_id,portable_id)
);

create table if not exists public.account_recovery_media (
  id bigint generated always as identity primary key,
  operation_id bigint not null references public.account_recovery_operations(id) on delete cascade,
  portable_id text not null,
  sha256 text not null check(sha256 ~ '^[a-f0-9]{64}$'),
  byte_size bigint not null check(byte_size>=0),
  content_type text,
  selected boolean not null default true,
  status text not null default 'staged' check(status in ('staged','reserved','deduplicated','uploaded','imported','skipped')),
  object_path text,
  reservation_id bigint references public.billing_storage_reservations(id),
  unique(operation_id,portable_id)
);

create table if not exists public.account_recovery_id_map (
  id bigint generated always as identity primary key,
  operation_id bigint not null references public.account_recovery_operations(id) on delete cascade,
  portable_id text not null,
  target_table text not null,
  target_id bigint not null,
  unique(operation_id,portable_id)
);

create or replace function public.account_recovery_summary()
returns table(freeze_operation_id bigint,archive_id text,archive_version text,archive_bytes bigint,archive_sha256 text,manifest_sha256 text,status text,item_count bigint,media_count bigint)
language sql security definer set search_path=public,pg_temp as $$
select f.id,f.archive_id,f.archive_version,f.archive_bytes,f.archive_sha256,f.manifest_sha256,f.status,
  (select count(*) from public.account_recovery_items i join public.account_recovery_operations r on r.id=i.operation_id where r.freeze_operation_id=f.id),
  (select count(*) from public.account_recovery_media m join public.account_recovery_operations r on r.id=m.operation_id where r.freeze_operation_id=f.id)
from public.account_freeze_operations f where f.pessoa_id=public.pessoa_autenticada_id() and f.status='frozen' order by f.frozen_at desc limit 1;
$$;

create or replace function public.account_recovery_begin(p_mode text,p_idempotency_key text)
returns public.account_recovery_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); freeze public.account_freeze_operations; result public.account_recovery_operations; existing_id bigint;
begin
  if actor is null or p_mode not in ('complete','selected') or nullif(trim(p_idempotency_key),'') is null then raise exception 'account_recovery_invalid_request' using errcode='22023'; end if;
  select id into existing_id from public.account_recovery_operations where pessoa_id=actor and idempotency_key=p_idempotency_key; if existing_id is not null then select * into result from public.account_recovery_operations where id=existing_id; return result; end if;
  select * into freeze from public.account_freeze_operations where pessoa_id=actor and status='frozen' order by frozen_at desc limit 1;
  if not found then raise exception 'account_recovery_account_not_frozen' using errcode='42501'; end if;
  insert into public.account_recovery_operations(pessoa_id,freeze_operation_id,idempotency_key,mode) values(actor,freeze.id,p_idempotency_key,p_mode) returning * into result;
  return result;
end; $$;

create or replace function public.account_recovery_stage_item(p_operation_id bigint,p_portable_id text,p_record_type text,p_ownership_scope text,p_payload jsonb,p_selected boolean default true)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not exists(select 1 from public.account_recovery_operations where id=p_operation_id and status='previewing') then raise exception 'account_recovery_operation_not_found' using errcode='42501'; end if;
  if p_portable_id !~ '^etr_[a-f0-9]{32}$' or p_record_type not in ('person','memory','memorial','relationship','contribution','narrative','timeline','external_reference') or p_payload ?| array['cpf','password','senha_hash','salt','token','refresh_token','device_token','secret'] then raise exception 'account_recovery_item_invalid' using errcode='22023'; end if;
  insert into public.account_recovery_items(operation_id,portable_id,record_type,ownership_scope,payload,selected) values(p_operation_id,p_portable_id,p_record_type,p_ownership_scope,p_payload,p_selected) on conflict(operation_id,portable_id) do update set payload=excluded.payload,selected=excluded.selected,status='staged',target_id=null;
end; $$;

create or replace function public.account_recovery_stage_media(p_operation_id bigint,p_portable_id text,p_sha256 text,p_byte_size bigint,p_content_type text default null,p_selected boolean default true)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not exists(select 1 from public.account_recovery_operations where id=p_operation_id and status='previewing') or p_portable_id !~ '^etr_[a-f0-9]{32}$' or p_sha256 !~ '^[a-f0-9]{64}$' or p_byte_size<0 then raise exception 'account_recovery_media_invalid' using errcode='22023'; end if;
  insert into public.account_recovery_media(operation_id,portable_id,sha256,byte_size,content_type,selected) values(p_operation_id,p_portable_id,p_sha256,p_byte_size,p_content_type,p_selected) on conflict(operation_id,portable_id) do update set sha256=excluded.sha256,byte_size=excluded.byte_size,content_type=excluded.content_type,selected=excluded.selected,status='staged',reservation_id=null,object_path=null;
end; $$;

create or replace function public.account_recovery_set_selection(p_operation_id bigint,p_portable_ids text[])
returns void language plpgsql security definer set search_path=public,pg_temp as $$
  if not exists(select 1 from public.account_recovery_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='previewing') then raise exception 'account_recovery_operation_not_found' using errcode='42501'; end if;
  update public.account_recovery_items set selected=portable_id=any(p_portable_ids) where operation_id=p_operation_id;
  update public.account_recovery_media set selected=portable_id=any(p_portable_ids) where operation_id=p_operation_id;
end; $$;

create or replace function public.account_recovery_prepare(p_operation_id bigint)
returns public.account_recovery_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.account_recovery_operations; m public.account_recovery_media; space public.billing_spaces; reserved bigint:=0; selected_count bigint;
begin
  select * into op from public.account_recovery_operations where id=p_operation_id and status='previewing' for update; if not found then raise exception 'account_recovery_operation_not_found' using errcode='42501'; end if;
  if not exists(select 1 from public.account_recovery_items where operation_id=p_operation_id and selected) then raise exception 'account_recovery_empty_selection'; end if;
  select * into space from public.billing_spaces where owner_pessoa_id=op.pessoa_id and storage_state<>'closed' for update; if not found then raise exception 'billing_space_not_found'; end if;
  for m in select * from public.account_recovery_media where operation_id=p_operation_id and selected loop
    if exists(select 1 from public.billing_storage_objects o where o.owner_pessoa_id=op.pessoa_id and o.checksum=m.sha256 and o.ownership_confidence='confirmed') then update public.account_recovery_media set status='deduplicated' where id=m.id; continue; end if;
    if space.capacity_bytes is not null and space.consumption_bytes+(select coalesce(sum(reserved_bytes),0) from public.billing_storage_reservations where space_id=space.id and status='reserved' and expires_at>now())+reserved+m.byte_size>space.capacity_bytes then raise exception 'storage_capacity_exceeded' using errcode='53100'; end if;
    insert into public.billing_storage_reservations(idempotency_key,space_id,owner_pessoa_id,bucket_id,object_path,reserved_bytes,expires_at) values('m12-recovery:'||p_operation_id||':'||m.portable_id,space.id,op.pessoa_id,'fotos','etr-recovery/'||op.pessoa_id||'/'||p_operation_id||'/'||m.sha256||'.bin',m.byte_size,now()+interval '1 hour') returning id,object_path into m.reservation_id,m.object_path;
    update public.account_recovery_media set status='reserved',reservation_id=m.reservation_id,object_path=m.object_path where id=m.id; reserved:=reserved+m.byte_size;
  end loop;
  select count(*) into selected_count from public.account_recovery_items where operation_id=p_operation_id and selected;
  update public.account_recovery_operations set status='ready',item_count=(select count(*) from public.account_recovery_items where operation_id=p_operation_id),selected_item_count=selected_count,media_count=(select count(*) from public.account_recovery_media where operation_id=p_operation_id and selected),additional_bytes=reserved,updated_at=now() where id=p_operation_id returning * into op;
  return op;
end; $$;

create or replace function public.account_recovery_cancel(p_operation_id bigint,p_reason text default 'canceled')
returns public.account_recovery_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.account_recovery_operations;
begin
  update public.account_recovery_operations set status='canceled',error_code=left(p_reason,80),finished_at=now() where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status in ('previewing','ready','running','needs_compensation') returning * into result;
  if not found then raise exception 'account_recovery_cancel_invalid'; end if;
  update public.billing_storage_reservations r set status='released',updated_at=now() from public.account_recovery_media m where m.reservation_id=r.id and m.operation_id=p_operation_id and r.status='reserved';
  return result;
end; $$;

create or replace function public.account_recovery_state()
returns table(status text,operation_id bigint,selected_item_count bigint,additional_bytes bigint,imported_item_count bigint,error_code text)
language sql security definer set search_path=public,pg_temp as $$ select r.status,r.id,r.selected_item_count,r.additional_bytes,r.imported_item_count,r.error_code from public.account_recovery_operations r where r.pessoa_id=public.pessoa_autenticada_id() order by r.created_at desc limit 1; $$;

alter table public.account_recovery_operations enable row level security;
alter table public.account_recovery_items enable row level security;
alter table public.account_recovery_media enable row level security;
create policy account_recovery_operations_owner_select on public.account_recovery_operations for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());
create policy account_recovery_items_owner_select on public.account_recovery_items for select to authenticated using(exists(select 1 from public.account_recovery_operations r where r.id=operation_id and r.pessoa_id=public.pessoa_autenticada_id()));
create policy account_recovery_media_owner_select on public.account_recovery_media for select to authenticated using(exists(select 1 from public.account_recovery_operations r where r.id=operation_id and r.pessoa_id=public.pessoa_autenticada_id()));

revoke all on function public.account_recovery_summary(),public.account_recovery_begin(text,text),public.account_recovery_stage_item(bigint,text,text,text,jsonb,boolean),public.account_recovery_stage_media(bigint,text,text,bigint,text,boolean),public.account_recovery_set_selection(bigint,text[]),public.account_recovery_prepare(bigint),public.account_recovery_cancel(bigint,text),public.account_recovery_state() from public,anon;
grant execute on function public.account_recovery_summary(),public.account_recovery_begin(text,text),public.account_recovery_set_selection(bigint,text[]),public.account_recovery_prepare(bigint),public.account_recovery_cancel(bigint,text),public.account_recovery_state() to authenticated;
grant execute on function public.account_recovery_stage_item(bigint,text,text,text,jsonb,boolean),public.account_recovery_stage_media(bigint,text,text,bigint,text,boolean) to service_role;

commit;
