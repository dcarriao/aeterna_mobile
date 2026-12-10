begin;
create or replace function public.guard_community_membership()
returns trigger language plpgsql security definer
set search_path = public, pg_temp as $$
declare actor bigint := public.pessoa_autenticada_id(); owner_id bigint; actor_role text;
begin
  select pessoa_id into owner_id from public.community_members
  where community_id = new.community_id and role = 'owner' and membership_state = 'active'
  order by updated_at desc limit 1;
  actor_role := public.community_member_role(new.community_id, actor);
  if new.role = 'owner' then
    if new.pessoa_id = owner_id then return new; end if;
    if actor <> owner_id then raise exception 'community_owner_assignment_denied' using errcode='42501'; end if;
  elsif actor <> owner_id and actor_role not in ('owner','administrator') then
    raise exception 'community_role_assignment_denied' using errcode='42501';
  end if;
  return new;
end; $$;
commit;
