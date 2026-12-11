begin;

create table if not exists public.etr_import_operations (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  idempotency_key text not null,
  archive_id text not null,
  manifest_sha256 text not null,
  target_mode text not null check (target_mode in ('original_account','new_account')),
  status text not null default 'staging' check (status in ('staging','ready','running','completed','canceled','failed','needs_compensation')),
  item_count bigint not null default 0,
  selected_item_count bigint not null default 0,
  media_count bigint not null default 0,
  additional_bytes bigint not null default 0,
  imported_item_count bigint not null default 0,
  error_code text,
  created_at timestamptz not null default now(),
  started_at timestamptz,
  finished_at timestamptz,
  unique(pessoa_id,idempotency_key),
  unique(pessoa_id,archive_id,manifest_sha256)
);

create table if not exists public.etr_import_items (
  id bigint generated always as identity primary key,
  operation_id bigint not null references public.etr_import_operations(id) on delete cascade,
  portable_id text not null,
  record_type text not null check (record_type in ('memory','person','relationship','memorial','contribution','narrative','timeline','external_reference')),
  ownership_scope text not null check (ownership_scope in ('owned','person_reference','protected_minor')),
  payload jsonb not null,
  selected boolean not null default true,
  status text not null default 'staged' check (status in ('staged','imported','skipped')),
  target_id bigint,
  created_at timestamptz not null default now(),
  unique(operation_id,portable_id)
);

create table if not exists public.etr_import_media (
  id bigint generated always as identity primary key,
  operation_id bigint not null references public.etr_import_operations(id) on delete cascade,
  portable_id text not null,
  sha256 text not null check (sha256 ~ '^[a-f0-9]{64}$'),
  byte_size bigint not null check (byte_size >= 0),
  content_type text,
  selected boolean not null default true,
  status text not null default 'staged' check (status in ('staged','reserved','deduplicated','uploaded','imported','skipped')),
  bucket_id text not null default 'fotos',
  object_path text,
  reservation_id bigint references public.billing_storage_reservations(id),
  created_at timestamptz not null default now(),
  unique(operation_id,portable_id)
);

create table if not exists public.etr_import_id_map (
  id bigint generated always as identity primary key,
  operation_id bigint not null references public.etr_import_operations(id) on delete cascade,
  portable_id text not null,
  record_type text not null,
  target_table text not null,
  target_id bigint not null,
  created_at timestamptz not null default now(),
  unique(operation_id,portable_id),
  unique(operation_id,target_table,target_id)
);

create index if not exists etr_import_operations_owner_idx on public.etr_import_operations(pessoa_id,created_at desc);
create index if not exists etr_import_items_operation_idx on public.etr_import_items(operation_id,selected,status);
create index if not exists etr_import_media_operation_idx on public.etr_import_media(operation_id,selected,status);

create or replace function public.etr_start_import(p_idempotency_key text,p_archive_id text,p_manifest_sha256 text,p_target_mode text default 'original_account')
returns public.etr_import_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.etr_import_operations;
begin
  if actor is null or nullif(trim(p_idempotency_key),'') is null or nullif(trim(p_archive_id),'') is null or p_manifest_sha256 !~ '^[a-f0-9]{64}$' or p_target_mode not in ('original_account','new_account') then raise exception 'etr_import_invalid_request' using errcode='22023'; end if;
  select * into result from public.etr_import_operations where pessoa_id=actor and idempotency_key=p_idempotency_key;
  if result.id is not null then return result; end if;
  select * into result from public.etr_import_operations where pessoa_id=actor and archive_id=p_archive_id and manifest_sha256=p_manifest_sha256;
  if result.id is not null then return result; end if;
  insert into public.etr_import_operations(pessoa_id,idempotency_key,archive_id,manifest_sha256,target_mode) values(actor,p_idempotency_key,p_archive_id,p_manifest_sha256,p_target_mode) returning * into result;
  return result;
end; $$;

create or replace function public.etr_import_stage_item(p_operation_id bigint,p_portable_id text,p_record_type text,p_ownership_scope text,p_payload jsonb,p_selected boolean default true,p_minor_authorized boolean default false)
returns public.etr_import_items language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.etr_import_items; op public.etr_import_operations; forbidden text[]:=array['cpf','password','senha_hash','salt','token','refresh_token','device_token','secret','signing_key','auth_id','auth_user_id']; key text;
begin
  select * into op from public.etr_import_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='staging' for update;
  if not found then raise exception 'etr_import_operation_not_found' using errcode='42501'; end if;
  if p_portable_id !~ '^etr_[a-f0-9]{32}$' or p_record_type not in ('memory','person','relationship','memorial','contribution','narrative','timeline','external_reference') or p_ownership_scope not in ('owned','person_reference','protected_minor') or p_payload is null then raise exception 'etr_import_item_invalid' using errcode='22023'; end if;
  if p_ownership_scope='protected_minor' and not p_minor_authorized then raise exception 'etr_import_minor_authorization_required' using errcode='42501'; end if;
  foreach key in array forbidden loop if p_payload ? key or (p_payload->'data') ? key then raise exception 'etr_import_sensitive_field_rejected' using errcode='22023'; end if; end loop;
  insert into public.etr_import_items(operation_id,portable_id,record_type,ownership_scope,payload,selected) values(p_operation_id,p_portable_id,p_record_type,p_ownership_scope,p_payload,p_selected) on conflict(operation_id,portable_id) do update set record_type=excluded.record_type,ownership_scope=excluded.ownership_scope,payload=excluded.payload,selected=excluded.selected,status='staged',target_id=null returning * into result;
  return result;
end; $$;

create or replace function public.etr_import_stage_media(p_operation_id bigint,p_portable_id text,p_sha256 text,p_byte_size bigint,p_content_type text default null,p_selected boolean default true)
returns public.etr_import_media language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.etr_import_media; op public.etr_import_operations;
begin
  select * into op from public.etr_import_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='staging' for update;
  if not found or p_portable_id !~ '^etr_[a-f0-9]{32}$' or p_sha256 !~ '^[a-f0-9]{64}$' or p_byte_size<0 then raise exception 'etr_import_media_invalid' using errcode='22023'; end if;
  insert into public.etr_import_media(operation_id,portable_id,sha256,byte_size,content_type,selected) values(p_operation_id,p_portable_id,p_sha256,p_byte_size,p_content_type,p_selected) on conflict(operation_id,portable_id) do update set sha256=excluded.sha256,byte_size=excluded.byte_size,content_type=excluded.content_type,selected=excluded.selected,status='staged',object_path=null,reservation_id=null returning * into result;
  return result;
end; $$;

create or replace function public.etr_import_set_selection(p_operation_id bigint,p_portable_ids text[])
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not exists(select 1 from public.etr_import_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='staging') then raise exception 'etr_import_operation_not_found' using errcode='42501'; end if;
  update public.etr_import_items set selected=(portable_id=any(p_portable_ids)) where operation_id=p_operation_id;
  update public.etr_import_media set selected=(portable_id=any(p_portable_ids)) where operation_id=p_operation_id;
end; $$;

create or replace function public.etr_prepare_import(p_operation_id bigint)
returns table(operation_id bigint,item_count bigint,selected_item_count bigint,media_count bigint,additional_bytes bigint,status text)
language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.etr_import_operations; m public.etr_import_media; r public.billing_storage_reservations; existing public.billing_storage_objects; path text; actor bigint:=public.pessoa_autenticada_id(); bytes bigint:=0; items bigint:=0; medias bigint:=0;
begin
  select * into op from public.etr_import_operations where id=p_operation_id and pessoa_id=actor and status in ('staging','ready') for update;
  if not found then raise exception 'etr_import_operation_not_found' using errcode='42501'; end if;
  if not exists(select 1 from public.etr_import_items where operation_id=p_operation_id and selected) then raise exception 'etr_import_empty_selection' using errcode='22023'; end if;
  for m in select * from public.etr_import_media where operation_id=p_operation_id and selected loop
    select * into existing from public.billing_storage_objects where owner_pessoa_id=actor and checksum=m.sha256 and ownership_confidence='confirmed' limit 1;
    if existing.id is not null then update public.etr_import_media set status='deduplicated',bucket_id=existing.bucket,object_path=existing.object_path where id=m.id; continue; end if;
    path:='etr-import/'||actor::text||'/'||p_operation_id::text||'/'||m.sha256||'.bin';
    select * into r from public.billing_reserve_storage('etr-import:'||p_operation_id::text||':'||m.portable_id,'fotos',path,m.byte_size,3600);
    update public.etr_import_media set status='reserved',bucket_id=r.bucket_id,object_path=r.object_path,reservation_id=r.id where id=m.id;
    bytes:=bytes+m.byte_size;
  end loop;
  select count(*) into items from public.etr_import_items where operation_id=p_operation_id and selected;
  select count(*) into medias from public.etr_import_media where operation_id=p_operation_id and selected;
  update public.etr_import_operations set status='ready',item_count=(select count(*) from public.etr_import_items where operation_id=p_operation_id),selected_item_count=items,media_count=medias,additional_bytes=bytes where id=p_operation_id returning * into op;
  operation_id:=op.id; item_count:=op.item_count; selected_item_count:=op.selected_item_count; media_count:=op.media_count; additional_bytes:=op.additional_bytes; status:=op.status; return next;
end; $$;

create or replace function public.etr_import_media_plan(p_operation_id bigint)
returns setof public.etr_import_media language sql security definer set search_path=public,pg_temp as $$
select m from public.etr_import_media m join public.etr_import_operations o on o.id=m.operation_id where m.operation_id=p_operation_id and o.pessoa_id=public.pessoa_autenticada_id() and m.selected and m.status='reserved';
$$;

create or replace function public.etr_commit_import(p_operation_id bigint)
returns public.etr_import_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.etr_import_operations; i public.etr_import_items; m public.etr_import_media; d jsonb; mapped bigint; actor bigint:=public.pessoa_autenticada_id(); result public.etr_import_operations;
begin
  select * into op from public.etr_import_operations where id=p_operation_id and pessoa_id=actor and status='ready' for update;
  if not found then raise exception 'etr_import_not_ready' using errcode='42501'; end if;
  update public.etr_import_operations set status='running',started_at=now() where id=p_operation_id;
  for m in select * from public.etr_import_media where operation_id=p_operation_id and selected and status='reserved' loop
    if not exists(select 1 from storage.objects where bucket_id=m.bucket_id and name=m.object_path) then raise exception 'etr_import_media_not_uploaded' using errcode='42501'; end if;
    perform public.billing_confirm_storage(m.reservation_id,m.byte_size,m.content_type,null);
    update public.etr_import_media set status='uploaded' where id=m.id;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type='person' order by id loop
    d:=coalesce(i.payload->'data',i.payload);
    insert into public.pessoas(nome,sobrenome,data_nascimento,tipo,situacao,falecido,data_falecimento,especie,raca,criado_por_id) values(coalesce(d->>'name','Pessoa importada'),d->>'surname',nullif(d->>'birth_date','')::date,case when d->>'type'='pet' then 'pet' else 'humano' end,'pendente',coalesce((d->>'deceased')::boolean,false),nullif(d->>'death_date','')::date,d->>'species',d->>'breed',actor) returning id into mapped;
    insert into public.etr_import_id_map(operation_id,portable_id,record_type,target_table,target_id) values(p_operation_id,i.portable_id,i.record_type,'pessoas',mapped);
    update public.etr_import_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type='memory' order by id loop
    d:=coalesce(i.payload->'data',i.payload);
    insert into public.memorias(categoria,titulo,conteudo,origem,data_criacao,data_evento,visibilidade,usuario_id) values(d->>'category',d->>'title',coalesce(d->>'content',''), 'imported',nullif(d->>'created_at','')::timestamp,nullif(d->>'event_date','')::date,coalesce(d->>'visibility','privado'),actor) returning id into mapped;
    insert into public.etr_import_id_map(operation_id,portable_id,record_type,target_table,target_id) values(p_operation_id,i.portable_id,i.record_type,'memorias',mapped);
    update public.etr_import_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type='memorial' order by id loop
    d:=coalesce(i.payload->'data',i.payload);
    insert into public.memoriais(nome,biografia,data_nascimento,data_falecimento,visibilidade,usuario_id) values(coalesce(d->>'name','Memorial importado'),d->>'biography',nullif(d->>'birth_date','')::date,nullif(d->>'death_date','')::date,coalesce(d->>'visibility','privado'),actor) returning id into mapped;
    insert into public.etr_import_id_map(operation_id,portable_id,record_type,target_table,target_id) values(p_operation_id,i.portable_id,i.record_type,'memoriais',mapped);
    update public.etr_import_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type in ('relationship','contribution','narrative','timeline','external_reference') loop
    update public.etr_import_items set status='imported' where id=i.id;
  end loop;
  update public.etr_import_media set status='imported' where operation_id=p_operation_id and selected and status in ('uploaded','deduplicated');
  update public.etr_import_operations set status='completed',imported_item_count=(select count(*) from public.etr_import_items where operation_id=p_operation_id and selected),finished_at=now() where id=p_operation_id returning * into result;
  return result;
exception when others then
  update public.etr_import_operations set status='needs_compensation',error_code=left(sqlerrm,80) where id=p_operation_id;
  raise;
end; $$;

create or replace function public.etr_cancel_import(p_operation_id bigint,p_error_code text default 'canceled')
returns public.etr_import_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.etr_import_operations;
begin
  update public.etr_import_operations set status='canceled',error_code=left(p_error_code,80),finished_at=now() where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status in ('staging','ready','needs_compensation') returning * into result;
  if not found then raise exception 'etr_import_operation_not_found' using errcode='42501'; end if;
  update public.billing_storage_reservations r set status='released',updated_at=now() from public.etr_import_media m where m.reservation_id=r.id and m.operation_id=p_operation_id and r.status='reserved';
  return result;
end; $$;

alter table public.etr_import_operations enable row level security;
alter table public.etr_import_items enable row level security;
alter table public.etr_import_media enable row level security;
alter table public.etr_import_id_map enable row level security;
create policy etr_import_operations_owner_select on public.etr_import_operations for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());
create policy etr_import_items_owner_select on public.etr_import_items for select to authenticated using(exists(select 1 from public.etr_import_operations o where o.id=operation_id and o.pessoa_id=public.pessoa_autenticada_id()));
create policy etr_import_media_owner_select on public.etr_import_media for select to authenticated using(exists(select 1 from public.etr_import_operations o where o.id=operation_id and o.pessoa_id=public.pessoa_autenticada_id()));
create policy etr_import_id_map_owner_select on public.etr_import_id_map for select to authenticated using(exists(select 1 from public.etr_import_operations o where o.id=operation_id and o.pessoa_id=public.pessoa_autenticada_id()));

revoke all on function public.etr_start_import(text,text,text,text),public.etr_import_stage_item(bigint,text,text,text,jsonb,boolean,boolean),public.etr_import_stage_media(bigint,text,text,bigint,text,boolean),public.etr_import_set_selection(bigint,text[]),public.etr_prepare_import(bigint),public.etr_import_media_plan(bigint),public.etr_commit_import(bigint),public.etr_cancel_import(bigint,text) from public,anon;
grant execute on function public.etr_start_import(text,text,text,text),public.etr_import_stage_item(bigint,text,text,text,jsonb,boolean,boolean),public.etr_import_stage_media(bigint,text,text,bigint,text,boolean),public.etr_import_set_selection(bigint,text[]),public.etr_prepare_import(bigint),public.etr_import_media_plan(bigint),public.etr_commit_import(bigint),public.etr_cancel_import(bigint,text) to authenticated,service_role;

commit;
