begin;
create or replace function public.get_personalized_community_feed(p_limit integer default 20,p_before timestamptz default null,p_before_id bigint default null)
returns table(memoria_id bigint,titulo text,conteudo text,data_criacao timestamptz,foto_perfil text,community_id bigint,community_name text,source text)
language sql stable security definer set search_path=public,pg_temp as $$
select distinct on(m.id) m.id,m.titulo,m.conteudo,m.data_criacao::timestamptz,null::text,c.id,c.name,case when c.id is null then 'own_or_individual' else 'community' end
from public.memorias m left join public.community_memory_publications cmp on cmp.memoria_id=m.id and cmp.publication_state='published' left join public.communities c on c.id=cmp.community_id and c.lifecycle_state='active' left join public.community_members cm on cm.community_id=c.id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active'
where (p_before is null or m.data_criacao::timestamptz<p_before or (m.data_criacao::timestamptz=p_before and m.id<p_before_id)) and (m.usuario_id=public.pessoa_autenticada_id() or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in('participante','compartilhado')) or (cm.pessoa_id is not null and (exists(select 1 from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id() and (p.selected_community_ids is null or c.id=any(p.selected_community_ids)) and not(c.id=any(p.silenced_community_ids))) or not exists(select 1 from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id()))))
order by m.id,m.data_criacao desc,c.id nulls first limit greatest(1,least(coalesce(p_limit,20),100));
$$;
revoke all on function public.get_personalized_community_feed(integer,timestamptz,bigint) from public,anon;
grant execute on function public.get_personalized_community_feed(integer,timestamptz,bigint) to authenticated,service_role;
commit;
