begin;

create table if not exists public.community_feed_preferences (
  pessoa_id bigint primary key references public.pessoas(id) on delete cascade,
  selected_community_ids bigint[] null,
  silenced_community_ids bigint[] not null default '{}',
  updated_at timestamptz not null default now(),
  constraint community_feed_preferences_silenced_ck check (not (silenced_community_ids && array[null::bigint]))
);

alter table public.community_feed_preferences enable row level security;
revoke all on public.community_feed_preferences from anon;
create policy community_feed_preferences_owner on public.community_feed_preferences
  for all to authenticated using (pessoa_id=public.pessoa_autenticada_id())
  with check (pessoa_id=public.pessoa_autenticada_id());

create or replace function public.get_community_feed_preferences()
returns table(selected_community_ids bigint[], silenced_community_ids bigint[])
language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce(p.selected_community_ids, null::bigint[]), p.silenced_community_ids
  from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id()
  union all
  select null::bigint[], '{}'::bigint[]
  where not exists (select 1 from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id())
  limit 1;
$$;

create or replace function public.set_community_feed_preferences(
  p_selected_community_ids bigint[], p_silenced_community_ids bigint[]
) returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint := public.pessoa_autenticada_id();
  if actor is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_silenced_community_ids is null then p_silenced_community_ids := '{}'; end if;
  if exists (select 1 from unnest(coalesce(p_selected_community_ids,'{}') || p_silenced_community_ids) x(id)
             where not exists (select 1 from public.community_members cm where cm.community_id=x.id and cm.pessoa_id=actor and cm.membership_state='active')) then
    raise exception 'community_membership_required' using errcode='42501';
  end if;
  insert into public.community_feed_preferences(pessoa_id,selected_community_ids,silenced_community_ids,updated_at)
  values(actor,p_selected_community_ids,p_silenced_community_ids,now())
  on conflict (pessoa_id) do update set selected_community_ids=excluded.selected_community_ids,silenced_community_ids=excluded.silenced_community_ids,updated_at=now();
end; $$;

create or replace function public.get_personalized_community_feed(
  p_limit integer default 20, p_before timestamptz default null
) returns table(
  memoria_id bigint, titulo text, conteudo text, data_criacao timestamptz,
  foto_perfil text, community_id bigint, community_name text, source text
) language sql stable security definer set search_path=public,pg_temp as $$
  with pref as (select * from public.get_community_feed_preferences()),
  allowed as (
    select m.id memoria_id, m.titulo, m.conteudo, m.data_criacao::timestamptz, null::bigint community_id, null::text community_name, 'own_or_individual'::text source
    from public.memorias m
    where (m.usuario_id=public.pessoa_autenticada_id() or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in ('participante','compartilhado')))
    union all
    select m.id,m.titulo,m.conteudo,m.data_criacao::timestamptz,c.id,c.name,'community'::text
    from public.memorias m
    join public.community_memory_publications cmp on cmp.memoria_id=m.id and cmp.publication_state='published'
    join public.communities c on c.id=cmp.community_id and c.lifecycle_state='active'
    join public.community_members cm on cm.community_id=c.id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active'
    cross join pref
    where (pref.selected_community_ids is null or c.id=any(pref.selected_community_ids))
      and not (c.id=any(coalesce(pref.silenced_community_ids,'{}')))
  ), dedup as (
    select distinct on (memoria_id) * from allowed order by memoria_id,data_criacao desc,community_id nulls first
  )
  select d.memoria_id,d.titulo,d.conteudo,d.data_criacao,null::text,d.community_id,d.community_name,d.source
  from dedup d
  where (p_before is null or d.data_criacao < p_before)
  order by d.data_criacao desc,d.memoria_id desc
  limit greatest(1,least(coalesce(p_limit,20),100));
$$;

revoke all on function public.get_community_feed_preferences(), public.set_community_feed_preferences(bigint[],bigint[]), public.get_personalized_community_feed(integer,timestamptz) from public,anon;
grant execute on function public.get_community_feed_preferences(), public.set_community_feed_preferences(bigint[],bigint[]), public.get_personalized_community_feed(integer,timestamptz) to authenticated,service_role;
commit;
