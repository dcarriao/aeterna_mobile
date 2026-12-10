begin;

create table if not exists public.community_memory_publications (
  id bigint generated always as identity primary key,
  community_id bigint not null references public.communities(id) on delete cascade,
  memoria_id bigint not null references public.memorias(id) on delete cascade,
  published_by_id bigint not null references public.pessoas(id) on delete restrict,
  publication_state text not null default 'published'
    check (publication_state in ('published','revoked','removed')),
  published_at timestamptz not null default now(),
  revoked_at timestamptz,
  revoked_by_id bigint references public.pessoas(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists community_memory_publication_active_uq
  on public.community_memory_publications(community_id, memoria_id)
  where publication_state = 'published';
create index if not exists community_memory_publications_memory_idx
  on public.community_memory_publications(memoria_id, publication_state);

create or replace function public.publish_memory_to_community(p_memory_id bigint, p_community_id bigint)
returns public.community_memory_publications
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); result public.community_memory_publications;
begin
  if not exists(select 1 from public.memorias where id=p_memory_id and usuario_id=actor) then raise exception 'memory_owner_required' using errcode='42501'; end if;
  if public.community_member_role(p_community_id) is null then raise exception 'active_membership_required' using errcode='42501'; end if;
  insert into public.community_memory_publications(community_id,memoria_id,published_by_id)
  values(p_community_id,p_memory_id,actor)
  on conflict (community_id,memoria_id) where publication_state='published'
  do update set updated_at=now()
  returning * into result;
  insert into public.community_admin_events(community_id,actor_pessoa_id,event_type,metadata)
  values(p_community_id,actor,'created',jsonb_build_object('memoria_id',p_memory_id,'operation','memory_published'));
  return result;
end;
$$;

create or replace function public.revoke_memory_publication(p_publication_id bigint)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); c bigint; m bigint;
begin
  select community_id, memoria_id into c,m from public.community_memory_publications where id=p_publication_id and publication_state='published' for update;
  if c is null or (not exists(select 1 from public.memorias where id=m and usuario_id=actor) and public.community_member_role(c) not in ('owner','administrator','moderator')) then raise exception 'publication_owner_or_admin_required' using errcode='42501'; end if;
  update public.community_memory_publications set publication_state='revoked',revoked_at=now(),revoked_by_id=actor,updated_at=now() where id=p_publication_id;
  insert into public.community_admin_events(community_id,actor_pessoa_id,event_type,metadata) values(c,actor,'membership_removed',jsonb_build_object('memoria_id',m,'operation','memory_publication_revoked'));
end;
$$;

create or replace function public.pessoa_pode_acessar_memoria(p_memoria_id bigint)
returns boolean language sql stable security definer set search_path = public, pg_temp
as $$
  select exists(select 1 from public.memorias m where m.id=p_memoria_id and (
    m.usuario_id=public.pessoa_autenticada_id()
    or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in ('participante','compartilhado'))
    or exists(select 1 from public.community_memory_publications p join public.community_members cm on cm.community_id=p.community_id where p.memoria_id=m.id and p.publication_state='published' and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active')
  ));
$$;

revoke all on function public.publish_memory_to_community(bigint,bigint),public.revoke_memory_publication(bigint) from public,anon;
grant execute on function public.publish_memory_to_community(bigint,bigint),public.revoke_memory_publication(bigint) to authenticated,service_role;

alter table public.community_memory_publications enable row level security;
revoke all on public.community_memory_publications from anon;
create policy community_publications_member_select on public.community_memory_publications for select to authenticated using (
  published_by_id=public.pessoa_autenticada_id() or exists(select 1 from public.community_members cm where cm.community_id=community_memory_publications.community_id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active')
);

commit;
