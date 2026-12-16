begin;

create or replace function public.create_community(
  p_type_id text, p_name text, p_description text default null
) returns public.communities
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  result public.communities;
begin
  if actor is null then
    raise exception 'authentication_required' using errcode='42501';
  end if;

  -- Um retry do mesmo formulário não cria uma segunda comunidade. O índice
  -- natural usa apenas os dados da tentativa e não altera comunidades antigas.
  select * into result
  from public.communities
  where created_by_id = actor
    and type_id = p_type_id
    and lower(trim(name)) = lower(trim(p_name))
    and description is not distinct from p_description
    and lifecycle_state <> 'archived'
  order by id
  limit 1;
  if found then
    return result;
  end if;

  insert into public.communities(type_id,name,description,created_by_id,responsible_pessoa_id)
  values(p_type_id,trim(p_name),p_description,actor,actor)
  returning * into result;
  insert into public.community_members(community_id,pessoa_id,role,membership_state,joined_at)
  values(result.id,actor,'owner','active',now());
  insert into public.community_admin_events(community_id,actor_pessoa_id,event_type,target_pessoa_id)
  values(result.id,actor,'created',actor);
  return result;
end;
$$;

commit;
