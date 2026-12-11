begin;

create table if not exists public.account_deletion_control (
  id boolean primary key default true check(id),
  destructive_enabled boolean not null default false,
  updated_at timestamptz not null default now()
);
insert into public.account_deletion_control(id,destructive_enabled) values(true,false) on conflict(id) do nothing;

create table if not exists public.account_deletion_requests (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  status text not null default 'diagnosed' check(status in ('diagnosed','awaiting_confirmation','confirmed','processing','needs_compensation','canceled','failed','completed')),
  idempotency_key text not null,
  reauthenticated_at timestamptz not null,
  confirmed_at timestamptz,
  export_requested boolean not null default false,
  export_operation_id bigint references public.etr_export_operations(id) on delete restrict,
  impact jsonb not null default '{}',
  progress integer not null default 0 check(progress between 0 and 100),
  error_code text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  finished_at timestamptz,
  unique(pessoa_id,idempotency_key)
);

create table if not exists public.account_deletion_events (
  id bigint generated always as identity primary key,
  request_id bigint references public.account_deletion_requests(id) on delete set null,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  event_type text not null,
  from_status text,
  to_status text,
  details jsonb not null default '{}',
  created_at timestamptz not null default now()
);

create or replace function public.account_deletion_recent_reauth()
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select coalesce((extract(epoch from now())-(auth.jwt()->>'auth_time')::bigint)<=900,false);
$$;

create or replace function public.account_deletion_diagnose(p_idempotency_key text)
returns public.account_deletion_requests language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.account_deletion_requests; existing_id bigint; impact jsonb;
begin
  if actor is null or not public.account_deletion_recent_reauth() then raise exception 'account_deletion_recent_reauth_required' using errcode='42501'; end if;
  select id into existing_id from public.account_deletion_requests where pessoa_id=actor and idempotency_key=p_idempotency_key;
  if existing_id is not null then select * into result from public.account_deletion_requests where id=existing_id; return result; end if;
  impact:=jsonb_build_object(
    'own_memories',(select count(*) from public.memorias where usuario_id=actor),
    'own_memorials',(select count(*) from public.memoriais where usuario_id=actor),
    'own_people',(select count(*) from public.pessoas where id=actor or criado_por_id=actor),
    'own_relationships',(select count(*) from public.pessoas_relacionamentos where usuario_id=actor),
    'own_contributions',(select count(*) from public.contribuicoes where usuario_dono_id=actor),
    'shared_content_preserved',(select count(*) from public.memoriais m where m.usuario_id<>actor and exists(select 1 from public.memorial_pessoas mp join public.pessoas p on p.id=mp.pessoa_id where mp.memorial_id=m.id and p.id=actor)),
    'commercial_spaces',(select count(*) from public.billing_spaces where owner_pessoa_id=actor),
    'communities',(select count(*) from public.community_members where pessoa_id=actor),
    'auth_identity',true,
    'legal_retention_review',true
  );
  insert into public.account_deletion_requests(pessoa_id,status,idempotency_key,reauthenticated_at,impact) values(actor,'awaiting_confirmation',p_idempotency_key,now(),impact) returning * into result;
  insert into public.account_deletion_events(request_id,pessoa_id,event_type,to_status,details) values(result.id,actor,'diagnosed','awaiting_confirmation',impact);
  return result;
end; $$;

create or replace function public.account_deletion_confirm(p_request_id bigint,p_confirmation text,p_export_requested boolean default false)
returns public.account_deletion_requests language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.account_deletion_requests;
begin
  if not public.account_deletion_recent_reauth() or p_confirmation<>'DELETE_MY_ACCOUNT' then raise exception 'account_deletion_confirmation_invalid' using errcode='42501'; end if;
  update public.account_deletion_requests set status='confirmed',confirmed_at=now(),export_requested=p_export_requested,updated_at=now() where id=p_request_id and pessoa_id=public.pessoa_autenticada_id() and status='awaiting_confirmation' returning * into result;
  if not found then raise exception 'account_deletion_request_not_confirmable' using errcode='42501'; end if;
  insert into public.account_deletion_events(request_id,pessoa_id,event_type,from_status,to_status,details) values(result.id,result.pessoa_id,'confirmed','awaiting_confirmation','confirmed',jsonb_build_object('export_requested',p_export_requested));
  return result;
end; $$;

create or replace function public.account_deletion_cancel(p_request_id bigint)
returns public.account_deletion_requests language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.account_deletion_requests;
begin
  update public.account_deletion_requests set status='canceled',updated_at=now(),finished_at=now() where id=p_request_id and pessoa_id=public.pessoa_autenticada_id() and status in ('diagnosed','awaiting_confirmation','confirmed') returning * into result;
  if not found then raise exception 'account_deletion_cancel_invalid' using errcode='42501'; end if;
  return result;
end; $$;

create or replace function public.account_deletion_status()
returns table(request_id bigint,status text,progress integer,impact jsonb,error_code text,export_requested boolean)
language sql security definer set search_path=public,pg_temp as $$
select id,status,progress,impact,error_code,export_requested from public.account_deletion_requests where pessoa_id=public.pessoa_autenticada_id() order by created_at desc limit 1;
$$;

create or replace function public.account_deletion_begin_processing(p_request_id bigint)
returns public.account_deletion_requests language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.account_deletion_requests;
begin
  if not exists(select 1 from public.account_deletion_control where destructive_enabled) then raise exception 'account_deletion_execution_disabled' using errcode='55000'; end if;
  update public.account_deletion_requests set status='processing',progress=1,updated_at=now() where id=p_request_id and status='confirmed' returning * into result;
  if not found then raise exception 'account_deletion_processing_invalid' using errcode='42501'; end if;
  return result;
end; $$;

create or replace function public.account_deletion_finalize(p_request_id bigint,p_residue_check boolean)
returns public.account_deletion_requests language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.account_deletion_requests;
begin
  if not p_residue_check then update public.account_deletion_requests set status='needs_compensation',error_code='residue_check_failed',updated_at=now() where id=p_request_id returning * into result; return result; end if;
  update public.account_deletion_requests set status='completed',progress=100,finished_at=now(),updated_at=now() where id=p_request_id and status='processing' returning * into result;
  if not found then raise exception 'account_deletion_finalize_invalid'; end if;
  return result;
end; $$;

alter table public.account_deletion_requests enable row level security;
alter table public.account_deletion_events enable row level security;
create policy account_deletion_requests_owner_select on public.account_deletion_requests for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());
create policy account_deletion_events_owner_select on public.account_deletion_events for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());

revoke all on function public.account_deletion_diagnose(text),public.account_deletion_confirm(bigint,text,boolean),public.account_deletion_cancel(bigint),public.account_deletion_status(),public.account_deletion_begin_processing(bigint),public.account_deletion_finalize(bigint,boolean) from public,anon;
grant execute on function public.account_deletion_diagnose(text),public.account_deletion_confirm(bigint,text,boolean),public.account_deletion_cancel(bigint),public.account_deletion_status() to authenticated;
grant execute on function public.account_deletion_begin_processing(bigint),public.account_deletion_finalize(bigint,boolean) to service_role;

commit;
