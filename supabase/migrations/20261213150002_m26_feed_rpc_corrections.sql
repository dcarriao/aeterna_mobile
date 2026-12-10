begin;

-- Corrected server-side contracts applied individually after the initial batch
-- exposed a Management API 400 without a PostgreSQL body.
create or replace function public.get_community_feed_preferences()
returns table(selected_community_ids bigint[], silenced_community_ids bigint[])
language sql stable security definer set search_path=public,pg_temp as $$
select coalesce(p.selected_community_ids,null::bigint[]),p.silenced_community_ids
from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id()
union all select null::bigint[],'{}'::bigint[]
where not exists(select 1 from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id()) limit 1;
$$;

create or replace function public.set_community_feed_preferences(p_selected_community_ids bigint[],p_silenced_community_ids bigint[])
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint := public.pessoa_autenticada_id();
begin
  if actor is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_silenced_community_ids is null then p_silenced_community_ids := '{}'; end if;
  if exists(select 1 from unnest(coalesce(p_selected_community_ids,'{}') || p_silenced_community_ids) x(id) where not exists(select 1 from public.community_members cm where cm.community_id=x.id and cm.pessoa_id=actor and cm.membership_state='active')) then raise exception 'community_membership_required' using errcode='42501'; end if;
  insert into public.community_feed_preferences(pessoa_id,selected_community_ids,silenced_community_ids,updated_at) values(actor,p_selected_community_ids,p_silenced_community_ids,now()) on conflict(pessoa_id) do update set selected_community_ids=excluded.selected_community_ids,silenced_community_ids=excluded.silenced_community_ids,updated_at=now();
end; $$;

create or replace function public.get_personalized_community_feed(p_limit integer default 20,p_before timestamptz default null)
returns table(memoria_id bigint,titulo text,conteudo text,data_criacao timestamptz,foto_perfil text,community_id bigint,community_name text,source text)
language sql stable security definer set search_path=public,pg_temp as $$
select distinct on(m.id) m.id,m.titulo,m.conteudo,m.data_criacao::timestamptz,null::text,c.id,c.name,case when c.id is null then 'own_or_individual' else 'community' end
from public.memorias m left join public.community_memory_publications cmp on cmp.memoria_id=m.id and cmp.publication_state='published' left join public.communities c on c.id=cmp.community_id and c.lifecycle_state='active' left join public.community_members cm on cm.community_id=c.id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active'
where (p_before is null or m.data_criacao::timestamptz<p_before) and (m.usuario_id=public.pessoa_autenticada_id() or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in('participante','compartilhado')) or (cm.pessoa_id is not null and (exists(select 1 from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id() and (p.selected_community_ids is null or c.id=any(p.selected_community_ids)) and not(c.id=any(p.silenced_community_ids))) or not exists(select 1 from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id()))))
order by m.id,m.data_criacao desc,c.id nulls first limit greatest(1,least(coalesce(p_limit,20),100));
$$;

revoke all on function public.get_community_feed_preferences(),public.set_community_feed_preferences(bigint[],bigint[]),public.get_personalized_community_feed(integer,timestamptz) from public,anon;
grant execute on function public.get_community_feed_preferences(),public.set_community_feed_preferences(bigint[],bigint[]),public.get_personalized_community_feed(integer,timestamptz) to authenticated,service_role;
commit;
