begin;

alter table public.memorial_biography_proposals
  add column if not exists publicada_em timestamptz,
  add column if not exists publicada_por bigint references public.pessoas(id) on delete set null;

alter table public.memorial_biography_proposal_revisions
  drop constraint if exists memorial_biography_proposal_revisions_acao_check;
alter table public.memorial_biography_proposal_revisions
  add constraint memorial_biography_proposal_revisions_acao_check
  check (acao in ('editada', 'esclarecimento_solicitado', 'esclarecimento_respondido', 'aprovada', 'publicada', 'rejeitada', 'revertida'));

create table if not exists public.memorial_biography_versions (
  id bigint generated always as identity primary key,
  memorial_id bigint not null references public.memoriais(id) on delete cascade,
  proposta_id bigint references public.memorial_biography_proposals(id) on delete set null,
  biografia text not null,
  publicado_por bigint not null references public.pessoas(id) on delete restrict,
  publicado_em timestamptz not null default now()
);
create index if not exists memorial_biography_versions_memorial_idx
  on public.memorial_biography_versions(memorial_id, publicado_em desc);
alter table public.memorial_biography_versions enable row level security;
revoke all on public.memorial_biography_versions from anon, authenticated;
grant select on public.memorial_biography_versions to authenticated;
drop policy if exists memorial_biography_versions_select on public.memorial_biography_versions;
create policy memorial_biography_versions_select
  on public.memorial_biography_versions for select to authenticated
  using (public.pessoa_pode_acessar_memorial(memorial_id));

create or replace function public.aprovar_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); proposta public.memorial_biography_proposals; memorial public.memoriais;
begin
  select * into proposta from public.memorial_biography_proposals where id=p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial from public.memoriais where id=proposta.memorial_id for update;
  if memorial.usuario_id is distinct from actor then raise exception 'memorial_owner_required' using errcode='42501'; end if;
  if proposta.status <> 'pendente' then raise exception 'proposal_not_pending'; end if;
  update public.memorial_biography_proposals
  set status='aprovada', biografia_anterior=memorial.biografia,
      avaliado_por=actor, avaliado_em=now(), atualizado_em=now()
  where id=proposta.id returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(proposta_id,alterado_por,acao,observacao)
  values(proposta.id,actor,'aprovada','Fato aprovado; publicação narrativa permanece separada.');
  return proposta;
end;
$$;

create or replace function public.publicar_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); proposta public.memorial_biography_proposals; memorial public.memoriais; novo_texto text;
begin
  select * into proposta from public.memorial_biography_proposals where id=p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial from public.memoriais where id=proposta.memorial_id for update;
  if memorial.usuario_id is distinct from actor then raise exception 'memorial_owner_required' using errcode='42501'; end if;
  if proposta.status <> 'aprovada' then raise exception 'proposal_not_approved'; end if;
  if proposta.publicada_em is not null then return proposta; end if;
  novo_texto := case when nullif(trim(memorial.biografia), '') is null then trim(proposta.biografia_proposta)
    else trim(memorial.biografia) || E'\n\n' || trim(proposta.biografia_proposta) end;
  update public.memoriais set biografia=novo_texto where id=memorial.id;
  insert into public.memorial_biography_versions(memorial_id,proposta_id,biografia,publicado_por)
  values(memorial.id,proposta.id,novo_texto,actor);
  update public.memorial_biography_proposals
  set publicada_em=now(), publicada_por=actor, trecho_aplicado=trim(proposta.biografia_proposta), atualizado_em=now()
  where id=proposta.id returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(proposta_id,alterado_por,acao,texto_novo)
  values(proposta.id,actor,'publicada',novo_texto);
  return proposta;
end;
$$;

revoke all on function public.aprovar_proposta_biografia(bigint), public.publicar_proposta_biografia(bigint) from public, anon;
grant execute on function public.aprovar_proposta_biografia(bigint), public.publicar_proposta_biografia(bigint) to authenticated, service_role;

commit;
