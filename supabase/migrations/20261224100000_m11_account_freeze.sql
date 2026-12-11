begin;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('aeterna-freezes','aeterna-freezes',false,null,array['application/octet-stream','application/zip'])
on conflict(id) do update set public=false;

create table if not exists public.account_inactivity_tracking (
  pessoa_id bigint primary key references public.pessoas(id) on delete restrict,
  tracking_started_at timestamptz not null default now(),
  first_effective_access_at timestamptz,
  last_effective_access_at timestamptz,
  last_source text,
  effective_access_count bigint not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.account_effective_access_events (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  auth_user_id uuid not null,
  source text not null check(source in ('mobile','site')),
  session_fingerprint text,
  occurred_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index if not exists account_effective_access_events_owner_idx on public.account_effective_access_events(pessoa_id,occurred_at desc);

create table if not exists public.account_inactivity_notices (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  threshold_days integer not null check(threshold_days in (335,350,358)),
  status text not null default 'pending' check(status in ('pending','sent','canceled')),
  notification_id bigint references public.notificacoes(id) on delete set null,
  scheduled_at timestamptz not null default now(),
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  unique(pessoa_id,threshold_days)
);

create table if not exists public.account_freeze_accounts (
  pessoa_id bigint primary key references public.pessoas(id) on delete restrict,
  status text not null default 'active' check(status in ('active','eligible','archiving','verifying','ready','freezing','frozen','canceled','failed')),
  eligible_since timestamptz,
  frozen_at timestamptz,
  updated_at timestamptz not null default now()
);

create table if not exists public.account_freeze_operations (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  status text not null default 'eligible' check(status in ('eligible','archiving','verifying','ready','freezing','frozen','canceled','failed','needs_compensation')),
  archive_bucket text not null default 'aeterna-freezes',
  archive_path text,
  archive_id text,
  archive_version text,
  archive_sha256 text check(archive_sha256 is null or archive_sha256 ~ '^[a-f0-9]{64}$'),
  manifest_sha256 text check(manifest_sha256 is null or manifest_sha256 ~ '^[a-f0-9]{64}$'),
  archive_bytes bigint check(archive_bytes is null or archive_bytes>0),
  key_version text,
  source_export_operation_id bigint references public.etr_export_operations(id) on delete restrict,
  progress_bytes bigint not null default 0,
  error_code text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  verified_at timestamptz,
  frozen_at timestamptz
);
create index if not exists account_freeze_operations_owner_idx on public.account_freeze_operations(pessoa_id,created_at desc);

create table if not exists public.account_freeze_events (
  id bigint generated always as identity primary key,
  operation_id bigint references public.account_freeze_operations(id) on delete set null,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  event_type text not null,
  from_status text,
  to_status text,
  details jsonb not null default '{}',
  created_at timestamptz not null default now()
);

create or replace function public.account_register_effective_access(p_source text,p_session_fingerprint text default null)
returns public.account_inactivity_tracking language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); auth_id uuid:=auth.uid(); result public.account_inactivity_tracking; now_at timestamptz:=now();
begin
  if actor is null or auth_id is null or p_source not in ('mobile','site') then raise exception 'account_effective_access_invalid' using errcode='22023'; end if;
  insert into public.account_inactivity_tracking(pessoa_id,tracking_started_at,first_effective_access_at,last_effective_access_at,last_source,effective_access_count,updated_at) values(actor,now_at,now_at,now_at,p_source,1,now_at)
    on conflict(pessoa_id) do update set first_effective_access_at=coalesce(account_inactivity_tracking.first_effective_access_at,excluded.first_effective_access_at),last_effective_access_at=excluded.last_effective_access_at,last_source=excluded.last_source,effective_access_count=account_inactivity_tracking.effective_access_count+1,updated_at=now_at returning * into result;
  insert into public.account_effective_access_events(pessoa_id,auth_user_id,source,session_fingerprint,occurred_at) values(actor,auth_id,p_source,left(p_session_fingerprint,128),now_at);
  update public.account_freeze_accounts set status='active',updated_at=now_at where pessoa_id=actor and status in ('eligible','archiving','verifying','ready','freezing','canceled','failed');
  update public.account_freeze_operations set status='canceled',error_code='account_returned',updated_at=now_at where pessoa_id=actor and status in ('eligible','archiving','verifying','ready','freezing');
  return result;
end; $$;

create or replace function public.account_inactivity_status(p_as_of timestamptz default now())
returns table(pessoa_id bigint,status text,tracking_started_at timestamptz,first_effective_access_at timestamptz,last_effective_access_at timestamptz,inactive_days integer,paid_or_shared_benefit boolean,freeze_status text)
language sql security definer set search_path=public,pg_temp as $$
with actor as (select public.pessoa_autenticada_id() id), t as (select x.* from public.account_inactivity_tracking x join actor a on a.id=x.pessoa_id), benefits as (
 select a.id,exists(select 1 from public.billing_spaces s where s.owner_pessoa_id=a.id and s.billing_state in ('active','grace') and s.plan_code<>'free') or exists(select 1 from public.billing_space_members sm join public.billing_entitlements e on e.space_id=sm.space_id and e.pessoa_id=sm.pessoa_id where sm.pessoa_id=a.id and sm.status='active' and e.entitlement_code in ('storage','commercial_storage','shared_space') and e.status='active' and e.starts_at<=p_as_of and (e.ends_at is null or e.ends_at>p_as_of)) as active from actor a)
select t.pessoa_id,case when f.status='frozen' then 'frozen' when t.last_effective_access_at is null then 'no_history' when t.last_effective_access_at>p_as_of-interval '365 days' then 'active' else 'eligible' end,t.tracking_started_at,t.first_effective_access_at,t.last_effective_access_at,case when t.last_effective_access_at is null then greatest(0,floor(extract(epoch from (p_as_of-t.tracking_started_at))/86400)::integer) else greatest(0,floor(extract(epoch from (p_as_of-t.last_effective_access_at))/86400)::integer) end,b.active,f.status from t left join benefits b on b.id=t.pessoa_id left join public.account_freeze_accounts f on f.pessoa_id=t.pessoa_id;
$$;

create or replace function public.account_evaluate_inactivity(p_as_of timestamptz default now())
returns bigint language plpgsql security definer set search_path=public,pg_temp as $$
declare p public.pessoas; t public.account_inactivity_tracking; n bigint:=0; benefit boolean;
begin
  for p in select * from public.pessoas where tipo='humano' and situacao='ativo' and not falecido loop
    insert into public.account_inactivity_tracking(pessoa_id,tracking_started_at) values(p.id,p_as_of) on conflict(pessoa_id) do nothing;
    select * into t from public.account_inactivity_tracking where pessoa_id=p.id;
    select exists(select 1 from public.billing_spaces s where s.owner_pessoa_id=p.id and s.billing_state in ('active','grace') and s.plan_code<>'free') or exists(select 1 from public.billing_space_members sm join public.billing_entitlements e on e.space_id=sm.space_id and e.pessoa_id=sm.pessoa_id where sm.pessoa_id=p.id and sm.status='active' and e.entitlement_code in ('storage','commercial_storage','shared_space') and e.status='active' and e.starts_at<=p_as_of and (e.ends_at is null or e.ends_at>p_as_of)) into benefit;
    if coalesce(t.last_effective_access_at,t.tracking_started_at)<=p_as_of-interval '365 days' and not benefit then
      insert into public.account_freeze_accounts(pessoa_id,status,eligible_since) values(p.id,'eligible',p_as_of) on conflict(pessoa_id) do update set status=case when account_freeze_accounts.status in ('active','canceled','failed') then 'eligible' else account_freeze_accounts.status end,eligible_since=coalesce(account_freeze_accounts.eligible_since,p_as_of),updated_at=p_as_of;
      n:=n+1;
    end if;
  end loop;
  return n;
end; $$;

create or replace function public.account_process_inactivity_notices(p_as_of timestamptz default now())
returns bigint language plpgsql security definer set search_path=public,pg_temp as $$
declare t public.account_inactivity_tracking; days integer; notice_id bigint; n bigint:=0;
begin
  for t in select * from public.account_inactivity_tracking loop
    days:=greatest(0,floor(extract(epoch from (p_as_of-coalesce(t.last_effective_access_at,t.tracking_started_at)))/86400)::integer);
    foreach days in array array[335,350,358] loop
      if floor(extract(epoch from (p_as_of-coalesce(t.last_effective_access_at,t.tracking_started_at)))/86400)::integer>=days then
        insert into public.account_inactivity_notices(pessoa_id,threshold_days,status) values(t.pessoa_id,days,'sent') on conflict(pessoa_id,threshold_days) do nothing returning id into notice_id;
        if notice_id is not null then
          insert into public.notificacoes(pessoa_id,tipo,titulo,corpo,dados) values(t.pessoa_id,'atualizacao_conteudo','Sua história continua protegida','Sua conta está se aproximando do período de inatividade. Acesse o aEterna para manter o acesso.',jsonb_build_object('kind','account_inactivity','threshold_days',days));
          update public.account_inactivity_notices set sent_at=p_as_of where id=notice_id;
          n:=n+1;
        end if;
      end if;
    end loop;
  end loop;
  return n;
end; $$;

create or replace function public.account_freeze_begin(p_pessoa_id bigint default null)
returns public.account_freeze_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=coalesce(p_pessoa_id,public.pessoa_autenticada_id()); result public.account_freeze_operations; tracking public.account_inactivity_tracking; benefit boolean;
begin
  if actor is null then raise exception 'account_freeze_actor_required' using errcode='42501'; end if;
  if not exists(select 1 from public.account_freeze_accounts where pessoa_id=actor and status='eligible') then raise exception 'account_freeze_not_marked_eligible' using errcode='42501'; end if;
  select * into tracking from public.account_inactivity_tracking where pessoa_id=actor;
  if tracking.pessoa_id is null or coalesce(tracking.last_effective_access_at,tracking.tracking_started_at)>now()-interval '365 days' then raise exception 'account_freeze_not_eligible' using errcode='42501'; end if;
  select exists(select 1 from public.billing_spaces s where s.owner_pessoa_id=actor and s.billing_state in ('active','grace') and s.plan_code<>'free') or exists(select 1 from public.billing_space_members sm join public.billing_entitlements e on e.space_id=sm.space_id and e.pessoa_id=sm.pessoa_id where sm.pessoa_id=actor and sm.status='active' and e.entitlement_code in ('storage','commercial_storage','shared_space') and e.status='active' and e.starts_at<=now() and (e.ends_at is null or e.ends_at>now())) into benefit;
  if benefit or exists(select 1 from public.etr_export_operations where pessoa_id=actor and status='running') or exists(select 1 from public.etr_import_operations where pessoa_id=actor and status in ('staging','ready','running','needs_compensation')) then raise exception 'account_freeze_incompatible_operation' using errcode='42501'; end if;
  insert into public.account_freeze_operations(pessoa_id,status) values(actor,'archiving') returning * into result;
  insert into public.account_freeze_accounts(pessoa_id,status,eligible_since) values(actor,'archiving',now()) on conflict(pessoa_id) do update set status='archiving',updated_at=now();
  insert into public.account_freeze_events(operation_id,pessoa_id,event_type,from_status,to_status) values(result.id,actor,'started','eligible','archiving');
  return result;
end; $$;

create or replace function public.account_freeze_record_archive(p_operation_id bigint,p_archive_id text,p_archive_version text,p_archive_path text,p_archive_sha256 text,p_manifest_sha256 text,p_archive_bytes bigint,p_source_export_operation_id bigint,p_key_version text)
returns public.account_freeze_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.account_freeze_operations; op public.account_freeze_operations;
begin
  select * into op from public.account_freeze_operations where id=p_operation_id and status='archiving' for update;
  if not found or p_archive_version<>'1.0' or p_archive_path not like 'account-freezes/%' or p_archive_sha256 !~ '^[a-f0-9]{64}$' or p_manifest_sha256 !~ '^[a-f0-9]{64}$' or p_archive_bytes<=0 or nullif(p_key_version,'') is null then raise exception 'account_freeze_archive_metadata_invalid' using errcode='22023'; end if;
  if p_source_export_operation_id is not null and not exists(select 1 from public.etr_export_operations e where e.id=p_source_export_operation_id and e.pessoa_id=op.pessoa_id and e.status='completed') then raise exception 'account_freeze_source_export_invalid' using errcode='42501'; end if;
  update public.account_freeze_operations set status='verifying',archive_id=p_archive_id,archive_version=p_archive_version,archive_path=p_archive_path,archive_sha256=p_archive_sha256,manifest_sha256=p_manifest_sha256,archive_bytes=p_archive_bytes,source_export_operation_id=p_source_export_operation_id,key_version=p_key_version,updated_at=now() where id=op.id returning * into result;
  update public.account_freeze_accounts set status='verifying',updated_at=now() where pessoa_id=op.pessoa_id;
  insert into public.account_freeze_events(operation_id,pessoa_id,event_type,from_status,to_status) values(op.id,op.pessoa_id,'archive_recorded','archiving','verifying');
  return result;
end; $$;

create or replace function public.account_freeze_verify_archive(p_operation_id bigint,p_manifest_valid boolean,p_references_valid boolean,p_complete boolean,p_recovery_valid boolean)
returns public.account_freeze_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.account_freeze_operations; op public.account_freeze_operations;
begin
  select * into op from public.account_freeze_operations where id=p_operation_id and status='verifying' for update;
  if not found then raise exception 'account_freeze_operation_not_found' using errcode='42501'; end if;
  if not exists(select 1 from storage.objects where bucket_id=op.archive_bucket and name=op.archive_path) then update public.account_freeze_operations set status='failed',error_code='archive_object_missing',updated_at=now() where id=op.id returning * into result; return result; end if;
  if not p_manifest_valid or not p_references_valid or not p_complete or not p_recovery_valid then update public.account_freeze_operations set status='failed',error_code='archive_validation_failed',updated_at=now() where id=op.id returning * into result; return result; end if;
  update public.account_freeze_operations set status='ready',verified_at=now(),updated_at=now() where id=op.id returning * into result;
  update public.account_freeze_accounts set status='ready',updated_at=now() where pessoa_id=op.pessoa_id;
  return result;
end; $$;

create or replace function public.account_freeze_finalize(p_operation_id bigint)
returns public.account_freeze_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.account_freeze_operations; result public.account_freeze_operations;
begin
  select * into op from public.account_freeze_operations where id=p_operation_id and status='ready' for update;
  if not found or exists(select 1 from public.account_inactivity_tracking t where t.pessoa_id=op.pessoa_id and coalesce(t.last_effective_access_at,t.tracking_started_at)>now()-interval '365 days') or exists(select 1 from public.billing_spaces s where s.owner_pessoa_id=op.pessoa_id and s.billing_state in ('active','grace') and s.plan_code<>'free') or exists(select 1 from public.billing_space_members sm join public.billing_entitlements e on e.space_id=sm.space_id and e.pessoa_id=sm.pessoa_id where sm.pessoa_id=op.pessoa_id and sm.status='active' and e.entitlement_code in ('storage','commercial_storage','shared_space') and e.status='active' and e.starts_at<=now() and (e.ends_at is null or e.ends_at>now())) or exists(select 1 from public.etr_export_operations e where e.pessoa_id=op.pessoa_id and e.status='running') or exists(select 1 from public.etr_import_operations i where i.pessoa_id=op.pessoa_id and i.status in ('staging','ready','running','needs_compensation')) then raise exception 'account_freeze_revalidation_failed' using errcode='42501'; end if;
  update public.account_freeze_operations set status='frozen',frozen_at=now(),updated_at=now() where id=op.id returning * into result;
  update public.account_freeze_accounts set status='frozen',frozen_at=now(),updated_at=now() where pessoa_id=op.pessoa_id;
  insert into public.account_freeze_events(operation_id,pessoa_id,event_type,from_status,to_status) values(op.id,op.pessoa_id,'frozen','ready','frozen');
  return result;
end; $$;

create or replace function public.account_freeze_cancel(p_operation_id bigint,p_reason text default 'canceled')
returns public.account_freeze_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.account_freeze_operations; op public.account_freeze_operations;
begin
  update public.account_freeze_operations set status='canceled',error_code=left(p_reason,80),updated_at=now() where id=p_operation_id and status in ('eligible','archiving','verifying','ready','freezing') returning * into result;
  if not found then raise exception 'account_freeze_cancel_invalid' using errcode='42501'; end if;
  update public.account_freeze_accounts set status='canceled',updated_at=now() where pessoa_id=result.pessoa_id;
  return result;
end; $$;

create or replace function public.account_freeze_state()
returns table(status text,frozen_at timestamptz,archive_id text,archive_version text,archive_bytes bigint,archive_sha256 text)
select a.status,o.frozen_at,o.archive_id,o.archive_version,o.archive_bytes,o.archive_sha256 from public.account_freeze_accounts a left join lateral (select * from public.account_freeze_operations x where x.pessoa_id=a.pessoa_id order by x.created_at desc limit 1) o on true where a.pessoa_id=public.pessoa_autenticada_id();
$$;

alter table public.account_inactivity_tracking enable row level security;
alter table public.account_effective_access_events enable row level security;
alter table public.account_inactivity_notices enable row level security;
alter table public.account_freeze_accounts enable row level security;
alter table public.account_freeze_operations enable row level security;
alter table public.account_freeze_events enable row level security;
create policy account_inactivity_tracking_owner_select on public.account_inactivity_tracking for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());
create policy account_freeze_accounts_owner_select on public.account_freeze_accounts for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());
create policy account_freeze_operations_owner_select on public.account_freeze_operations for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());
create policy account_freeze_events_owner_select on public.account_freeze_events for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());

revoke all on function public.account_register_effective_access(text,text),public.account_inactivity_status(timestamptz),public.account_evaluate_inactivity(timestamptz),public.account_process_inactivity_notices(timestamptz),public.account_freeze_begin(bigint),public.account_freeze_record_archive(bigint,text,text,text,text,text,bigint,bigint,text),public.account_freeze_verify_archive(bigint,boolean,boolean,boolean,boolean),public.account_freeze_finalize(bigint),public.account_freeze_cancel(bigint,text),public.account_freeze_state() from public,anon;
grant execute on function public.account_register_effective_access(text,text),public.account_inactivity_status(timestamptz),public.account_freeze_state() to authenticated;
grant execute on function public.account_evaluate_inactivity(timestamptz),public.account_process_inactivity_notices(timestamptz),public.account_freeze_begin(bigint),public.account_freeze_record_archive(bigint,text,text,text,text,text,bigint,bigint,text),public.account_freeze_verify_archive(bigint,boolean,boolean,boolean,boolean),public.account_freeze_finalize(bigint),public.account_freeze_cancel(bigint,text) to service_role;

commit;
