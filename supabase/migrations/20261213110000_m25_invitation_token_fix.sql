begin;
create or replace function public.create_community_invitation(
  p_community_id bigint, p_target_pessoa_id bigint, p_expires_in_seconds integer default 604800
) returns table(invitation_id bigint, raw_token text, expires_at timestamptz)
language plpgsql security definer set search_path = public, pg_temp as $$
declare actor bigint := public.pessoa_autenticada_id(); raw text; expiry timestamptz;
begin
  if public.community_member_role(p_community_id) not in ('owner','administrator','moderator') then raise exception 'community_admin_required' using errcode='42501'; end if;
  if p_expires_in_seconds not between 300 and 2592000 then raise exception 'invalid_expiration'; end if;
  raw := gen_random_uuid()::text || '-' || gen_random_uuid()::text;
  expiry := now()+make_interval(secs=>p_expires_in_seconds);
  return query insert into public.community_invitations(community_id,target_pessoa_id,invited_by_id,token_hash,expires_at)
  values(p_community_id,p_target_pessoa_id,actor,encode(extensions.digest(raw::bytea, 'sha256'), 'hex'),expiry)
  returning community_invitations.id,raw,community_invitations.expires_at;
end; $$;

create or replace function public.accept_community_invitation(p_raw_token text)
returns public.community_members
language plpgsql security definer set search_path = public, pg_temp as $$
declare actor bigint := public.pessoa_autenticada_id(); inv public.community_invitations; result public.community_members;
begin
  select * into inv from public.community_invitations where token_hash=encode(extensions.digest(p_raw_token::bytea, 'sha256'), 'hex') for update;
  if not found or inv.status <> 'pending' or inv.expires_at <= now() then raise exception 'invitation_invalid_or_expired'; end if;
  if inv.target_pessoa_id is not null and inv.target_pessoa_id <> actor then raise exception 'invitation_target_mismatch' using errcode='42501'; end if;
  insert into public.community_members(community_id,pessoa_id,role,membership_state,invited_by_id,joined_at)
  values(inv.community_id,actor,'member','active',inv.invited_by_id,now())
  on conflict (community_id,pessoa_id) where membership_state in ('invited','active','suspended') do update set membership_state='active',updated_at=now()
  returning * into result;
  update public.community_invitations set status='accepted',accepted_at=now(),accepted_by_id=actor,updated_at=now() where id=inv.id;
  insert into public.community_admin_events(community_id,actor_pessoa_id,target_pessoa_id,event_type) values(inv.community_id,actor,actor,'membership_approved');
  return result;
end; $$;
commit;
