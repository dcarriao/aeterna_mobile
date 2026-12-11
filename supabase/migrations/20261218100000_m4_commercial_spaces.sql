begin;

alter table public.billing_space_invitations
  add column if not exists created_by_pessoa_id bigint references public.pessoas(id) on delete restrict,
  add column if not exists responded_at timestamptz,
  add column if not exists revoked_at timestamptz;

alter table public.billing_space_invitations
  drop constraint if exists billing_space_invitations_status_ck;
alter table public.billing_space_invitations
  add constraint billing_space_invitations_status_ck
  check (status in ('pending','accepted','declined','expired','canceled','revoked'));

create table if not exists public.billing_space_movements (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  actor_pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  from_space_id bigint not null references public.billing_spaces(id) on delete restrict,
  to_space_id bigint not null references public.billing_spaces(id) on delete restrict,
  reason text not null,
  object_bytes bigint not null default 0,
  reserved_bytes bigint not null default 0,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint billing_space_movements_reason_ck check (reason in ('accepted','left','removed','restored_free')),
  constraint billing_space_movements_bytes_ck check (object_bytes >= 0 and reserved_bytes >= 0),
  constraint billing_space_movements_spaces_ck check (from_space_id <> to_space_id)
);

create index if not exists billing_space_movements_person_idx
  on public.billing_space_movements(pessoa_id, created_at desc);
create index if not exists billing_space_movements_space_idx
  on public.billing_space_movements(from_space_id, to_space_id, created_at desc);

create or replace function public.billing_expire_space_invitations()
returns bigint language plpgsql security definer set search_path=public,pg_temp as $$
declare n bigint;
begin
  update public.billing_space_invitations
  set status='expired', updated_at=now()
  where status='pending' and expires_at<=now();
  get diagnostics n=row_count;
  return n;
end;
$$;

create or replace function public.billing_create_space_invitation(
  p_invited_pessoa_id bigint,
  p_invited_email text,
  p_token_hash text,
  p_ttl_seconds integer default 604800
)
returns public.billing_space_invitations
language plpgsql security definer set search_path=public,pg_temp as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  s public.billing_spaces;
  p public.billing_plans;
  result public.billing_space_invitations;
  active_count integer;
begin
  if actor is null or p_token_hash is null or length(trim(p_token_hash)) < 16
     or p_ttl_seconds not between 60 and 2592000 then
    raise exception 'invalid_space_invitation' using errcode='22023';
  end if;
  if p_invited_pessoa_id is null and nullif(trim(p_invited_email),'') is null then
    raise exception 'invitation_recipient_required' using errcode='22023';
  end if;
  perform public.billing_expire_space_invitations();
  select * into s from public.billing_spaces
  where owner_pessoa_id=actor and storage_state<>'closed' and billing_state='active'
  for update;
  if not found then raise exception 'commercial_space_not_found' using errcode='42501'; end if;
  select * into p from public.billing_plans where code=s.plan_code and active;
  if not found or not p.is_shared or p.code='free' then
    raise exception 'free_plan_cannot_be_shared' using errcode='42501';
  end if;
  select count(*) into active_count from public.billing_space_members
  where space_id=s.id and status='active';
  if active_count >= p.max_members then raise exception 'space_member_limit_reached' using errcode='54000'; end if;
  if p_invited_pessoa_id=actor then raise exception 'owner_cannot_invite_self' using errcode='22023'; end if;
  if p_invited_pessoa_id is not null and exists(
    select 1 from public.billing_space_members where pessoa_id=p_invited_pessoa_id and status='active'
  ) then raise exception 'person_already_in_active_space' using errcode='23505'; end if;
  insert into public.billing_space_invitations(
    space_id, invited_pessoa_id, invited_email, token_hash, expires_at, created_by_pessoa_id
  ) values (
    s.id, p_invited_pessoa_id, nullif(trim(p_invited_email),''), p_token_hash,
    now()+make_interval(secs=>p_ttl_seconds), actor
  ) returning * into result;
  return result;
end;
$$;

create or replace function public.billing_cancel_space_invitation(p_invitation_id bigint)
returns public.billing_space_invitations
language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.billing_space_invitations;
begin
  update public.billing_space_invitations i
  set status='canceled', revoked_at=now(), updated_at=now()
  where i.id=p_invitation_id and i.status='pending'
    and exists(select 1 from public.billing_spaces s where s.id=i.space_id and s.owner_pessoa_id=public.pessoa_autenticada_id());
  if not found then raise exception 'space_invitation_not_found' using errcode='42501'; end if;
  select * into result from public.billing_space_invitations where id=p_invitation_id;
  return result;
end;
$$;

create or replace function public.billing_decline_space_invitation(p_invitation_id bigint,p_token_hash text default null)
returns public.billing_space_invitations
language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.billing_space_invitations;
begin
  perform public.billing_expire_space_invitations();
  update public.billing_space_invitations i
  set status='declined', responded_at=now(), updated_at=now()
  where i.id=p_invitation_id and i.status='pending'
    and (i.invited_pessoa_id=public.pessoa_autenticada_id() or (i.invited_pessoa_id is null and i.invited_email=(select email from public.pessoas where id=public.pessoa_autenticada_id())))
    and (p_token_hash is null or i.token_hash=p_token_hash);
  if not found then raise exception 'space_invitation_not_found' using errcode='42501'; end if;
  select * into result from public.billing_space_invitations where id=p_invitation_id;
  return result;
end;
$$;

create or replace function public.billing_move_person_between_spaces(
  p_pessoa_id bigint,
  p_from_space_id bigint,
  p_to_space_id bigint,
  p_actor_pessoa_id bigint,
  p_reason text
)
returns public.billing_space_movements
language plpgsql security definer set search_path=public,pg_temp as $$
declare
  source_space public.billing_spaces;
  target_space public.billing_spaces;
  source_plan public.billing_plans;
  target_plan public.billing_plans;
  object_bytes bigint;
  reserved_bytes bigint;
  target_members integer;
  movement public.billing_space_movements;
begin
  if p_from_space_id=p_to_space_id or p_reason not in ('accepted','left','removed','restored_free') then
    raise exception 'invalid_space_movement' using errcode='22023';
  end if;
  -- Locks are acquired in id order to serialize movement against uploads and other moves.
  perform 1 from public.billing_spaces where id in (p_from_space_id,p_to_space_id) order by id for update;
  select * into source_space from public.billing_spaces where id=p_from_space_id for update;
  select * into target_space from public.billing_spaces where id=p_to_space_id for update;
  if not found or source_space.storage_state='closed' or target_space.storage_state='closed' then
    raise exception 'space_not_available' using errcode='42501';
  end if;
  select * into source_plan from public.billing_plans where code=source_space.plan_code;
  select * into target_plan from public.billing_plans where code=target_space.plan_code;
  select coalesce(sum(byte_size),0) into object_bytes
  from public.billing_storage_objects where owner_pessoa_id=p_pessoa_id and space_id=p_from_space_id;
  select coalesce(sum(sr.reserved_bytes),0) into reserved_bytes
  from public.billing_storage_reservations sr
  where sr.owner_pessoa_id=p_pessoa_id and sr.space_id=p_from_space_id and sr.status='reserved' and sr.expires_at>now();
  select count(*) into target_members from public.billing_space_members where space_id=p_to_space_id and status='active';
  if p_reason='accepted' then
    if not target_plan.is_shared or target_plan.code='free' then raise exception 'free_plan_cannot_be_shared' using errcode='42501'; end if;
    if target_members >= target_plan.max_members then raise exception 'space_member_limit_reached' using errcode='54000'; end if;
    if target_space.capacity_bytes is not null and target_space.consumption_bytes+object_bytes+reserved_bytes>target_space.capacity_bytes then
      raise exception 'storage_capacity_exceeded' using errcode='53100';
    end if;
  end if;
  update public.billing_storage_objects set space_id=p_to_space_id,updated_at=now()
  where owner_pessoa_id=p_pessoa_id and space_id=p_from_space_id;
  update public.billing_storage_reservations set space_id=p_to_space_id,updated_at=now()
  where owner_pessoa_id=p_pessoa_id and space_id=p_from_space_id and status='reserved';
  update public.billing_spaces set consumption_bytes=greatest(consumption_bytes-object_bytes,0),updated_at=now() where id=p_from_space_id;
  update public.billing_spaces set consumption_bytes=consumption_bytes+object_bytes,updated_at=now() where id=p_to_space_id;
  update public.billing_spaces set storage_state=case when capacity_bytes is not null and consumption_bytes>capacity_bytes then 'at_limit' else storage_state end,updated_at=now() where id in (p_from_space_id,p_to_space_id);
  insert into public.billing_space_movements(pessoa_id,actor_pessoa_id,from_space_id,to_space_id,reason,object_bytes,reserved_bytes)
  values(p_pessoa_id,p_actor_pessoa_id,p_from_space_id,p_to_space_id,p_reason,object_bytes,reserved_bytes)
  returning * into movement;
  return movement;
end;
$$;

create or replace function public.billing_accept_space_invitation(p_invitation_id bigint,p_token_hash text default null)
returns public.billing_space_movements
language plpgsql security definer set search_path=public,pg_temp as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  invitation public.billing_space_invitations;
  old_member public.billing_space_members;
  new_member public.billing_space_members;
  target_space_id bigint;
  result public.billing_space_movements;
begin
  perform public.billing_expire_space_invitations();
  select * into invitation from public.billing_space_invitations where id=p_invitation_id for update;
  if not found or invitation.status<>'pending' or invitation.expires_at<=now() then raise exception 'space_invitation_inactive' using errcode='42501'; end if;
  if not (
    (invitation.invited_pessoa_id is not null and invitation.invited_pessoa_id=actor)
    or (invitation.invited_pessoa_id is null and invitation.invited_email=(select email from public.pessoas where id=actor))
  ) or (p_token_hash is not null and invitation.token_hash<>p_token_hash) then
    raise exception 'space_invitation_not_found' using errcode='42501';
  end if;
  select * into old_member from public.billing_space_members where pessoa_id=actor and status='active' for update;
  if not found then raise exception 'active_space_membership_not_found' using errcode='42501'; end if;
  target_space_id:=invitation.space_id;
  if old_member.space_id=target_space_id then raise exception 'already_space_member' using errcode='23505'; end if;
  result:=public.billing_move_person_between_spaces(actor,old_member.space_id,target_space_id,actor,'accepted');
  update public.billing_space_members set status='removed',removed_at=now(),updated_at=now() where id=old_member.id;
  insert into public.billing_space_members(space_id,pessoa_id,role,status,joined_at) values(target_space_id,actor,'member','active',now()) on conflict(space_id,pessoa_id) do update set status='active',joined_at=now(),removed_at=null,updated_at=now();
  update public.billing_space_invitations set status='accepted',accepted_at=now(),responded_at=now(),updated_at=now() where id=invitation.id;
  return result;
end;
$$;

create or replace function public.billing_leave_space()
returns public.billing_space_movements
language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); current_member public.billing_space_members; free_space public.billing_spaces; result public.billing_space_movements;
begin
  select * into current_member from public.billing_space_members where pessoa_id=actor and status='active' for update;
  if not found then raise exception 'active_space_membership_not_found' using errcode='42501'; end if;
  if current_member.role='owner' then raise exception 'owner_cannot_leave_space' using errcode='42501'; end if;
  select * into free_space from public.billing_spaces where owner_pessoa_id=actor and plan_code='free' and storage_state<>'closed' for update;
  if not found then raise exception 'free_space_not_found' using errcode='42501'; end if;
  result:=public.billing_move_person_between_spaces(actor,current_member.space_id,free_space.id,actor,'left');
  update public.billing_space_members set status='removed',removed_at=now(),updated_at=now() where id=current_member.id;
  update public.billing_space_members set status='active',joined_at=coalesce(joined_at,now()),removed_at=null,updated_at=now() where space_id=free_space.id and pessoa_id=actor;
  return result;
end;
$$;

create or replace function public.billing_remove_space_member(p_pessoa_id bigint)
returns public.billing_space_movements
language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); owner_space public.billing_spaces; member public.billing_space_members; free_space public.billing_spaces; result public.billing_space_movements;
begin
  select * into owner_space from public.billing_spaces where owner_pessoa_id=actor and storage_state<>'closed' for update;
  if not found then raise exception 'commercial_space_not_found' using errcode='42501'; end if;
  select * into member from public.billing_space_members where space_id=owner_space.id and pessoa_id=p_pessoa_id and status='active' and role='member' for update;
  if not found then raise exception 'space_member_not_found' using errcode='42501'; end if;
  select * into free_space from public.billing_spaces where owner_pessoa_id=p_pessoa_id and plan_code='free' and storage_state<>'closed' for update;
  if not found then raise exception 'free_space_not_found' using errcode='42501'; end if;
  result:=public.billing_move_person_between_spaces(p_pessoa_id,owner_space.id,free_space.id,actor,'removed');
  update public.billing_space_members set status='removed',removed_at=now(),updated_at=now() where id=member.id;
  update public.billing_space_members set status='active',joined_at=coalesce(joined_at,now()),removed_at=null,updated_at=now() where space_id=free_space.id and pessoa_id=p_pessoa_id;
  return result;
end;
$$;

create or replace function public.billing_list_space_members(p_space_id bigint default null)
returns table(space_id bigint,pessoa_id bigint,nome text,email text,role text,status text,individual_bytes bigint,individual_reserved_bytes bigint,space_consumption_bytes bigint,space_capacity_bytes bigint)
language sql security definer set search_path=public,pg_temp as $$
select m.space_id,m.pessoa_id,p.nome,p.email,m.role,m.status,
  coalesce((select sum(o.byte_size) from public.billing_storage_objects o where o.space_id=m.space_id and o.owner_pessoa_id=m.pessoa_id),0),
  coalesce((select sum(r.reserved_bytes) from public.billing_storage_reservations r where r.space_id=m.space_id and r.owner_pessoa_id=m.pessoa_id and r.status='reserved' and r.expires_at>now()),0),
  s.consumption_bytes,s.capacity_bytes
from public.billing_space_members m join public.billing_spaces s on s.id=m.space_id join public.pessoas p on p.id=m.pessoa_id
where m.status='active' and (p_space_id is null or m.space_id=p_space_id)
  and exists(select 1 from public.billing_space_members me where me.space_id=m.space_id and me.pessoa_id=public.pessoa_autenticada_id() and me.status='active');
$$;

create or replace function public.billing_space_consumption(p_space_id bigint)
returns table(space_id bigint,capacity_bytes bigint,consumption_bytes bigint,reserved_bytes bigint,available_bytes bigint,individual_bytes bigint)
language sql security definer set search_path=public,pg_temp as $$
select s.id,s.capacity_bytes,s.consumption_bytes,
  coalesce((select sum(r.reserved_bytes) from public.billing_storage_reservations r where r.space_id=s.id and r.status='reserved' and r.expires_at>now()),0),
  case when s.capacity_bytes is null then null else greatest(s.capacity_bytes-s.consumption_bytes-coalesce((select sum(r.reserved_bytes) from public.billing_storage_reservations r where r.space_id=s.id and r.status='reserved' and r.expires_at>now()),0),0) end,
  coalesce((select sum(o.byte_size) from public.billing_storage_objects o where o.space_id=s.id and o.owner_pessoa_id=public.pessoa_autenticada_id()),0)
from public.billing_spaces s
where s.id=p_space_id and exists(select 1 from public.billing_space_members m where m.space_id=s.id and m.pessoa_id=public.pessoa_autenticada_id() and m.status='active');
$$;

alter table public.billing_space_members enable row level security;
alter table public.billing_space_invitations enable row level security;
alter table public.billing_space_movements enable row level security;
create policy billing_space_members_authenticated_select on public.billing_space_members for select to authenticated using (exists(select 1 from public.billing_space_members me where me.space_id=billing_space_members.space_id and me.pessoa_id=public.pessoa_autenticada_id() and me.status='active'));
create policy billing_space_invitations_authenticated_select on public.billing_space_invitations for select to authenticated using (created_by_pessoa_id=public.pessoa_autenticada_id() or invited_pessoa_id=public.pessoa_autenticada_id());
create policy billing_space_movements_authenticated_select on public.billing_space_movements for select to authenticated using (pessoa_id=public.pessoa_autenticada_id() or actor_pessoa_id=public.pessoa_autenticada_id() or exists(select 1 from public.billing_space_members m where m.space_id=billing_space_movements.to_space_id and m.pessoa_id=public.pessoa_autenticada_id() and m.role='owner' and m.status='active'));

revoke all on function public.billing_expire_space_invitations(),public.billing_create_space_invitation(bigint,text,text,integer),public.billing_cancel_space_invitation(bigint),public.billing_decline_space_invitation(bigint,text),public.billing_accept_space_invitation(bigint,text),public.billing_move_person_between_spaces(bigint,bigint,bigint,bigint,text),public.billing_leave_space(),public.billing_remove_space_member(bigint),public.billing_list_space_members(bigint),public.billing_space_consumption(bigint) from public,anon;
grant execute on function public.billing_create_space_invitation(bigint,text,text,integer),public.billing_cancel_space_invitation(bigint),public.billing_decline_space_invitation(bigint,text),public.billing_accept_space_invitation(bigint,text),public.billing_leave_space(),public.billing_remove_space_member(bigint),public.billing_list_space_members(bigint),public.billing_space_consumption(bigint) to authenticated,service_role;

commit;
