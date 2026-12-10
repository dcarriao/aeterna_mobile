begin;

create table if not exists public.community_invitations (
  id bigint generated always as identity primary key,
  community_id bigint not null references public.communities(id) on delete cascade,
  target_pessoa_id bigint references public.pessoas(id) on delete restrict,
  invited_by_id bigint not null references public.pessoas(id) on delete restrict,
  token_hash text not null unique,
  status text not null default 'pending'
    check (status in ('pending','accepted','declined','cancelled','expired')),
  expires_at timestamptz not null,
  accepted_at timestamptz,
  accepted_by_id bigint references public.pessoas(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists community_invites_target_idx
  on public.community_invitations(target_pessoa_id, status);
create index if not exists community_invites_community_idx
  on public.community_invitations(community_id, status);

create or replace function public.create_community(
  p_type_id text, p_name text, p_description text default null
) returns public.communities
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); result public.communities;
begin
  if actor is null then raise exception 'authentication_required' using errcode='42501'; end if;
  insert into public.communities(type_id,name,description,created_by_id,responsible_pessoa_id)
  values(p_type_id,trim(p_name),p_description,actor,actor) returning * into result;
  insert into public.community_members(community_id,pessoa_id,role,membership_state,joined_at)
  values(result.id,actor,'owner','active',now());
  insert into public.community_admin_events(community_id,actor_pessoa_id,event_type,target_pessoa_id)
  values(result.id,actor,'created',actor);
  return result;
end;
$$;

create or replace function public.transfer_community_ownership(p_community_id bigint, p_target_pessoa_id bigint)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id();
begin
  if public.community_member_role(p_community_id) <> 'owner' then raise exception 'owner_required' using errcode='42501'; end if;
  if not exists(select 1 from public.community_members where community_id=p_community_id and pessoa_id=p_target_pessoa_id and membership_state='active') then raise exception 'target_must_be_active_member'; end if;
  update public.community_members set role='administrator',updated_at=now() where community_id=p_community_id and pessoa_id=actor and role='owner';
  update public.community_members set role='owner',updated_at=now() where community_id=p_community_id and pessoa_id=p_target_pessoa_id;
  update public.communities set responsible_pessoa_id=p_target_pessoa_id,updated_at=now() where id=p_community_id;
  insert into public.community_admin_events(community_id,actor_pessoa_id,target_pessoa_id,event_type) values(p_community_id,actor,p_target_pessoa_id,'role_changed');
end;
$$;

create or replace function public.leave_community(p_community_id bigint)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); owners int;
begin
  if public.community_member_role(p_community_id) = 'owner' then
    select count(*) into owners from public.community_members where community_id=p_community_id and role='owner' and membership_state='active';
    if owners <= 1 then raise exception 'transfer_ownership_or_archive_required'; end if;
  end if;
  update public.community_members set membership_state='left',left_at=now(),updated_at=now()
  where community_id=p_community_id and pessoa_id=actor and membership_state in ('active','suspended');
end;
$$;

create or replace function public.create_community_invitation(
  p_community_id bigint, p_target_pessoa_id bigint, p_expires_in_seconds integer default 604800
) returns table(invitation_id bigint, raw_token text, expires_at timestamptz)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); raw text; expiry timestamptz;
begin
  if public.community_member_role(p_community_id) not in ('owner','administrator','moderator') then raise exception 'community_admin_required' using errcode='42501'; end if;
  if p_expires_in_seconds not between 300 and 2592000 then raise exception 'invalid_expiration'; end if;
  raw := encode(gen_random_bytes(32),'hex'); expiry := now()+make_interval(secs=>p_expires_in_seconds);
  return query insert into public.community_invitations(community_id,target_pessoa_id,invited_by_id,token_hash,expires_at)
  values(p_community_id,p_target_pessoa_id,actor,encode(digest(raw,'sha256'),'hex'),expiry)
  returning id,raw,expires_at;
end;
$$;

create or replace function public.accept_community_invitation(p_raw_token text)
returns public.community_members
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); inv public.community_invitations; result public.community_members;
begin
  select * into inv from public.community_invitations where token_hash=encode(digest(p_raw_token,'sha256'),'hex') for update;
  if not found or inv.status <> 'pending' or inv.expires_at <= now() then raise exception 'invitation_invalid_or_expired'; end if;
  if inv.target_pessoa_id is not null and inv.target_pessoa_id <> actor then raise exception 'invitation_target_mismatch' using errcode='42501'; end if;
  insert into public.community_members(community_id,pessoa_id,role,membership_state,invited_by_id,joined_at)
  values(inv.community_id,actor,'member','active',inv.invited_by_id,now())
  on conflict (community_id,pessoa_id) where membership_state in ('invited','active','suspended')
  do update set membership_state='active',updated_at=now()
  returning * into result;
  update public.community_invitations set status='accepted',accepted_at=now(),accepted_by_id=actor,updated_at=now() where id=inv.id;
  insert into public.community_admin_events(community_id,actor_pessoa_id,target_pessoa_id,event_type) values(inv.community_id,actor,actor,'membership_approved');
  return result;
end;
$$;

revoke all on function public.create_community(text,text,text), public.transfer_community_ownership(bigint,bigint), public.leave_community(bigint), public.create_community_invitation(bigint,bigint,integer), public.accept_community_invitation(text) from public, anon;
grant execute on function public.create_community(text,text,text), public.transfer_community_ownership(bigint,bigint), public.leave_community(bigint), public.create_community_invitation(bigint,bigint,integer), public.accept_community_invitation(text) to authenticated, service_role;

alter table public.community_invitations enable row level security;
revoke all on public.community_invitations from anon;
create policy community_invites_participant_select on public.community_invitations for select to authenticated using (
  target_pessoa_id = public.pessoa_autenticada_id() or public.community_member_role(community_id) in ('owner','administrator','moderator')
);
create policy community_invites_admin_update on public.community_invitations for update to authenticated using (
  public.community_member_role(community_id) in ('owner','administrator','moderator')
);

commit;
