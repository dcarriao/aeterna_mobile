begin;
create or replace function public.publish_memory_to_community(p_memory_id bigint,p_community_id bigint)
returns public.community_memory_publications language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.community_memory_publications;
begin
  if actor is null or public.pessoa_esta_suspensa(actor) then raise exception 'account_suspended' using errcode='42501'; end if;
  if public.conteudo_esta_suspenso('memory',p_memory_id,p_community_id) or public.conteudo_esta_suspenso('community',p_community_id) then raise exception 'content_suspended' using errcode='42501'; end if;
  if not exists(select 1 from public.memorias where id=p_memory_id and usuario_id=actor) then raise exception 'memory_owner_required' using errcode='42501'; end if;
  if not exists(select 1 from public.community_members where community_id=p_community_id and pessoa_id=actor and membership_state='active') then raise exception 'active_membership_required' using errcode='42501'; end if;
  select * into result from public.community_memory_publications where memoria_id=p_memory_id and community_id=p_community_id order by id desc limit 1 for update;
  if found then update public.community_memory_publications set publication_state='published',updated_at=now() where id=result.id returning * into result;
  else insert into public.community_memory_publications(memoria_id,community_id,published_by_id) values(p_memory_id,p_community_id,actor) returning * into result; end if;
  return result;
end; $$;
commit;
