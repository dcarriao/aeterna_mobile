begin;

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
    select 1
    from public.billing_space_members m
    join public.billing_spaces active_space on active_space.id=m.space_id
    where m.pessoa_id=p_invited_pessoa_id
      and m.status='active'
      and active_space.plan_code<>'free'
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

commit;
