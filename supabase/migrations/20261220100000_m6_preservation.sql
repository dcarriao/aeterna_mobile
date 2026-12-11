begin;

create table if not exists public.billing_preservation_events (
  id bigint generated always as identity primary key,
  case_id bigint not null references public.billing_preservation_cases(id) on delete restrict,
  space_id bigint not null references public.billing_spaces(id) on delete restrict,
  actor_pessoa_id bigint references public.pessoas(id) on delete restrict,
  event_type text not null,
  from_status text,
  to_status text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint billing_preservation_events_type_ck check (event_type in ('opened','selection_required','restored','closed','expired','recalculated'))
);

create index if not exists billing_preservation_events_case_idx
  on public.billing_preservation_events(case_id,created_at desc);

create table if not exists public.billing_preservation_selections (
  id bigint generated always as identity primary key,
  case_id bigint not null references public.billing_preservation_cases(id) on delete restrict,
  target_type text not null,
  target_id bigint not null,
  selected boolean not null default false,
  selected_at timestamptz,
  selected_by_pessoa_id bigint references public.pessoas(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint billing_preservation_selections_target_ck check (target_type in ('memory','media','photo','video','contribution')),
  unique(case_id,target_type,target_id)
);

create index if not exists billing_preservation_selections_case_idx
  on public.billing_preservation_selections(case_id,selected,target_type,target_id);

create or replace function public.billing_effective_capacity(p_space_id bigint)
returns table(capacity_bytes bigint, benefit_active boolean)
language sql stable security definer set search_path=public,pg_temp as $$
select
  case when s.plan_code='free' or s.billing_state not in ('active','grace')
    then free_plan.capacity_bytes else s.capacity_bytes end,
  case when s.plan_code='free' or s.billing_state not in ('active','grace') then false
    when not exists(select 1 from public.billing_entitlements e where e.space_id=s.id and e.entitlement_code in ('storage','commercial_storage','shared_space')) then true
    else exists(select 1 from public.billing_entitlements e where e.space_id=s.id and e.entitlement_code in ('storage','commercial_storage','shared_space') and e.status='active' and e.starts_at<=now() and (e.ends_at is null or e.ends_at>now()))
  end
from public.billing_spaces s
left join public.billing_plans free_plan on free_plan.code='free'
where s.id=p_space_id;
$$;

create or replace function public.billing_record_preservation_event(
  p_case_id bigint,
  p_space_id bigint,
  p_actor_pessoa_id bigint,
  p_event_type text,
  p_from_status text,
  p_to_status text,
  p_details jsonb default '{}'::jsonb
)
returns public.billing_preservation_events
language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.billing_preservation_events;
begin
  insert into public.billing_preservation_events(case_id,space_id,actor_pessoa_id,event_type,from_status,to_status,details)
  values(p_case_id,p_space_id,p_actor_pessoa_id,p_event_type,p_from_status,p_to_status,coalesce(p_details,'{}'::jsonb))
  returning * into result;
  return result;
end;
$$;

create or replace function public.billing_evaluate_preservation(
  p_space_id bigint,
  p_reason text default 'downgrade'
)
returns public.billing_preservation_cases
language plpgsql security definer set search_path=public,pg_temp as $$
declare
  s public.billing_spaces;
  effective_capacity bigint;
  effective_benefit_active boolean;
  current_case public.billing_preservation_cases;
  result public.billing_preservation_cases;
  actor bigint := public.pessoa_autenticada_id();
begin
  if p_reason not in ('downgrade','expiration','cancelation','revocation') then raise exception 'invalid_preservation_reason' using errcode='22023'; end if;
  select * into s from public.billing_spaces where id=p_space_id for update;
  if not found then raise exception 'space_not_found' using errcode='42501'; end if;
  select capacity_bytes,benefit_active into effective_capacity,effective_benefit_active from public.billing_effective_capacity(p_space_id);
  select * into current_case from public.billing_preservation_cases
  where space_id=p_space_id and status in ('open','selection_required','expired','restored','closed')
  order by created_at desc,id desc limit 1 for update;
  if effective_capacity is null or s.consumption_bytes<=effective_capacity then
    if current_case.id is not null and current_case.status in ('open','selection_required','expired') then
      update public.billing_preservation_cases set status='restored',restored_at=now(),updated_at=now() where id=current_case.id returning * into result;
      perform public.billing_record_preservation_event(current_case.id,p_space_id,actor,'restored',current_case.status,'restored',jsonb_build_object('capacity_bytes',effective_capacity,'consumption_bytes',s.consumption_bytes));
      return result;
    end if;
    return null;
  end if;
  if current_case.id is not null and current_case.status in ('open','selection_required','expired') then
    return current_case;
  end if;
  insert into public.billing_preservation_cases(space_id,status,started_at,selection_deadline_at,reason)
  values(p_space_id,'open',now(),now()+interval '90 days',p_reason)
  returning * into result;
  perform public.billing_record_preservation_event(result.id,p_space_id,actor,'opened',null,'open',jsonb_build_object('capacity_bytes',effective_capacity,'consumption_bytes',s.consumption_bytes,'benefit_active',effective_benefit_active));
  return result;
end;
$$;

create or replace function public.billing_process_preservation_cases()
returns bigint
language plpgsql security definer set search_path=public,pg_temp as $$
declare n bigint:=0; c public.billing_preservation_cases; updated_count bigint;
begin
  for c in select * from public.billing_preservation_cases where status='open' and selection_deadline_at<=now() for update loop
    update public.billing_preservation_cases set status='selection_required',updated_at=now() where id=c.id;
    perform public.billing_record_preservation_event(c.id,c.space_id,null,'selection_required','open','selection_required',jsonb_build_object('deadline',c.selection_deadline_at));
    n:=n+1;
  end loop;
  for c in select * from public.billing_preservation_cases where status in ('open','selection_required') for update loop
    perform public.billing_evaluate_preservation(c.space_id,c.reason);
  end loop;
  return n;
end;
$$;

create or replace function public.billing_current_preservation()
returns table(case_id bigint,status text,reason text,started_at timestamptz,selection_deadline_at timestamptz,days_remaining integer,capacity_bytes bigint,consumption_bytes bigint,available_bytes bigint)
language sql stable security definer set search_path=public,pg_temp as $$
select c.id,c.status,c.reason,c.started_at,c.selection_deadline_at,
  greatest(ceil(extract(epoch from (c.selection_deadline_at-now()))/86400.0),0)::integer,
  e.capacity_bytes,s.consumption_bytes,
  case when e.capacity_bytes is null then null else greatest(e.capacity_bytes-s.consumption_bytes,0) end
from public.billing_preservation_cases c
join public.billing_spaces s on s.id=c.space_id
cross join lateral public.billing_effective_capacity(c.space_id) e
join public.billing_space_members m on m.space_id=c.space_id and m.pessoa_id=public.pessoa_autenticada_id() and m.status='active'
where c.status in ('open','selection_required')
  order by c.created_at desc,c.id desc limit 1;
$$;

create or replace function public.billing_memory_access_allowed(
  p_memoria_id bigint,
  p_actor_id bigint default public.pessoa_autenticada_id()
)
returns boolean
language sql stable security definer set search_path=public,pg_temp as $$
with owner_space as (
  select m.usuario_id,s.id space_id
  from public.memorias m
  join public.billing_space_members sm on sm.pessoa_id=m.usuario_id and sm.status='active'
  join public.billing_spaces s on s.id=sm.space_id
  where m.id=p_memoria_id
), active_case as (
  select c.* from public.billing_preservation_cases c join owner_space os on os.space_id=c.space_id
  where c.status in ('open','selection_required')
  order by c.created_at desc limit 1
)
select not exists(select 1 from active_case)
  or exists(select 1 from active_case c where now()<=c.selection_deadline_at)
  or exists(select 1 from active_case c join public.billing_preservation_selections ps on ps.case_id=c.id and ps.target_type='memory' and ps.target_id=p_memoria_id and ps.selected)
  or exists(select 1 from owner_space os where os.usuario_id=p_actor_id and not exists(select 1 from active_case));
$$;

create or replace function public.billing_preservation_on_space_change()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare reason text;
begin
  reason:=case
    when old.billing_state in ('active','grace') and new.billing_state in ('canceled','expired','revoked') then 'cancelation'
    when new.billing_state='expired' then 'expiration'
    else 'downgrade'
  end;
  perform public.billing_evaluate_preservation(new.id,reason);
  return new;
end;
$$;

drop trigger if exists billing_preservation_space_change on public.billing_spaces;
create trigger billing_preservation_space_change
after update of plan_code,billing_state,capacity_bytes,consumption_bytes on public.billing_spaces
for each row when (
  old.plan_code is distinct from new.plan_code or
  old.billing_state is distinct from new.billing_state or
  old.capacity_bytes is distinct from new.capacity_bytes or
  old.consumption_bytes is distinct from new.consumption_bytes
)
execute function public.billing_preservation_on_space_change();

create or replace function public.billing_preservation_on_entitlement_change()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if tg_op='DELETE' then
    perform public.billing_evaluate_preservation(old.space_id,'expiration');
    return old;
  end if;
  perform public.billing_evaluate_preservation(new.space_id,'expiration');
  return new;
end;
$$;

drop trigger if exists billing_preservation_entitlement_change on public.billing_entitlements;
create trigger billing_preservation_entitlement_change
after insert or update or delete on public.billing_entitlements
for each row execute function public.billing_preservation_on_entitlement_change();

create or replace function public.pessoa_pode_acessar_memoria(p_memoria_id bigint)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.memorias m where m.id=p_memoria_id and public.billing_memory_access_allowed(m.id,public.pessoa_autenticada_id()) and not public.pessoa_esta_suspensa(public.pessoa_autenticada_id()) and public.minor_content_access_allowed('memory',m.id) and (public.minor_content_access_allowed('memory',m.id) or m.usuario_id=public.pessoa_autenticada_id() or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in('participante','compartilhado') and not public.pessoa_bloqueou(m.usuario_id,public.pessoa_autenticada_id())) or exists(select 1 from public.community_memory_publications cmp join public.community_members cm on cm.community_id=cmp.community_id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active' where cmp.memoria_id=m.id and cmp.publication_state='published' and not public.conteudo_esta_suspenso('community',cmp.community_id) and not public.conteudo_esta_suspenso('memory',m.id,cmp.community_id))));
$$;

alter table public.billing_preservation_events enable row level security;
create policy billing_preservation_events_member_select on public.billing_preservation_events for select to authenticated using (exists(select 1 from public.billing_space_members m where m.space_id=billing_preservation_events.space_id and m.pessoa_id=public.pessoa_autenticada_id() and m.status='active'));
revoke all on function public.billing_effective_capacity(bigint),public.billing_record_preservation_event(bigint,bigint,bigint,text,text,text,jsonb),public.billing_evaluate_preservation(bigint,text),public.billing_process_preservation_cases(),public.billing_current_preservation(),public.billing_memory_access_allowed(bigint,bigint),public.billing_preservation_on_space_change(),public.billing_preservation_on_entitlement_change() from public,anon;
grant execute on function public.billing_current_preservation() to authenticated,service_role;

commit;
