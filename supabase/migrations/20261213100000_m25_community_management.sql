begin;

create or replace function public.cancel_community_invitation(p_invitation_id bigint)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare inv public.community_invitations;
begin
  select * into inv from public.community_invitations where id=p_invitation_id for update;
  if not found or public.community_member_role(inv.community_id) not in ('owner','administrator','moderator') then raise exception 'community_admin_required' using errcode='42501'; end if;
  update public.community_invitations set status='cancelled', updated_at=now() where id=p_invitation_id and status='pending';
end; $$;

create or replace function public.decline_community_invitation(p_invitation_id bigint)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.community_invitations set status='declined', updated_at=now()
  where id=p_invitation_id and target_pessoa_id=public.pessoa_autenticada_id() and status='pending';
end; $$;

create or replace function public.set_community_member_state(p_member_id bigint, p_state text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare m public.community_members;
begin
  if p_state not in ('active','suspended','removed') then raise exception 'invalid_membership_state'; end if;
  select * into m from public.community_members where id=p_member_id;
  if not found or public.community_member_role(m.community_id) not in ('owner','administrator') then raise exception 'community_admin_required' using errcode='42501'; end if;
  if m.role='owner' then raise exception 'owner_cannot_be_changed'; end if;
  update public.community_members set membership_state=p_state, updated_at=now(), left_at=case when p_state='removed' then now() else left_at end where id=p_member_id;
  insert into public.community_admin_events(community_id,actor_pessoa_id,target_pessoa_id,event_type,metadata) values(m.community_id,public.pessoa_autenticada_id(),m.pessoa_id,case when p_state='suspended' then 'membership_suspended' else 'membership_removed' end,jsonb_build_object('state',p_state));
end; $$;

create or replace function public.set_community_member_role(p_member_id bigint, p_role text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare m public.community_members;
begin
  if p_role not in ('administrator','moderator','member') then raise exception 'invalid_member_role'; end if;
  select * into m from public.community_members where id=p_member_id;
  if not found or public.community_member_role(m.community_id) not in ('owner','administrator') then raise exception 'community_admin_required' using errcode='42501'; end if;
  if m.role='owner' then raise exception 'owner_cannot_be_changed'; end if;
  update public.community_members set role=p_role, updated_at=now() where id=p_member_id;
  insert into public.community_admin_events(community_id,actor_pessoa_id,target_pessoa_id,event_type,metadata) values(m.community_id,public.pessoa_autenticada_id(),m.pessoa_id,'role_changed',jsonb_build_object('role',p_role));
end; $$;

create or replace function public.set_community_lifecycle(p_community_id bigint, p_state text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if p_state not in ('active','suspended','archived') then raise exception 'invalid_lifecycle_state'; end if;
  if public.community_member_role(p_community_id) not in ('owner','administrator') then raise exception 'community_admin_required' using errcode='42501'; end if;
  update public.communities set lifecycle_state=p_state, updated_at=now() where id=p_community_id;
  insert into public.community_admin_events(community_id,actor_pessoa_id,event_type) values(p_community_id,public.pessoa_autenticada_id(),case when p_state='archived' then 'community_archived' when p_state='active' then 'community_restored' else 'community_suspended' end);
end; $$;

revoke all on function public.cancel_community_invitation(bigint), public.decline_community_invitation(bigint), public.set_community_member_state(bigint,text), public.set_community_member_role(bigint,text), public.set_community_lifecycle(bigint,text) from public, anon;
grant execute on function public.cancel_community_invitation(bigint), public.decline_community_invitation(bigint), public.set_community_member_state(bigint,text), public.set_community_member_role(bigint,text), public.set_community_lifecycle(bigint,text) to authenticated, service_role;
commit;
