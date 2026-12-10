begin;
create or replace function public.get_personalized_community_feed(p_limit integer default 20,p_before timestamptz default null,p_before_id bigint default null)
returns table(memoria_id bigint,titulo text,conteudo text,data_criacao timestamptz,foto_perfil text,community_id bigint,community_name text,source text)
language sql stable security definer set search_path=public,pg_temp as $$
with base as (
  select distinct on(m.id) m.id,m.titulo,m.conteudo,m.data_criacao::timestamptz created_at,null::text photo,c.id community_id,c.name community_name,case when c.id is null then 'own_or_individual' else 'community' end src
  from public.memorias m
  left join public.community_memory_publications cmp on cmp.memoria_id=m.id and cmp.publication_state='published'
  left join public.communities c on c.id=cmp.community_id and c.lifecycle_state='active'
  left join public.community_members cm on cm.community_id=c.id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active'
  where not public.pessoa_esta_suspensa(public.pessoa_autenticada_id())
    and not public.conteudo_esta_suspenso('memory',m.id)
    and (m.usuario_id=public.pessoa_autenticada_id()
      or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in('participante','compartilhado') and not public.pessoa_bloqueou(m.usuario_id,public.pessoa_autenticada_id()))
      or (cm.pessoa_id is not null and not public.conteudo_esta_suspenso('community',c.id) and (not exists(select 1 from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id()) or exists(select 1 from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id() and (p.selected_community_ids is null or c.id=any(p.selected_community_ids)) and not(c.id=any(p.silenced_community_ids))))))
  order by m.id,m.data_criacao desc,c.id nulls first
)
select b.id,b.titulo,b.conteudo,b.created_at,b.photo,b.community_id,b.community_name,b.src from base b
where p_before is null or b.created_at<p_before or (b.created_at=p_before and b.id<p_before_id)
order by b.created_at desc,b.id desc limit greatest(1,least(coalesce(p_limit,20),100));
$$;
commit;
