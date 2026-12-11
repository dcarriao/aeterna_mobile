begin;

alter table public.memorial_biography_proposals
  add column if not exists evidencias text,
  add column if not exists fontes jsonb not null default '[]'::jsonb,
  add column if not exists perguntas_complementares jsonb not null default '[]'::jsonb,
  add column if not exists lacunas jsonb not null default '[]'::jsonb,
  add column if not exists duplicidades jsonb not null default '[]'::jsonb,
  add column if not exists contradicoes jsonb not null default '[]'::jsonb,
  add column if not exists trecho_aplicado text,
  add column if not exists esclarecimento text,
  add column if not exists resposta_esclarecimento text,
  add column if not exists esclarecido_em timestamptz;

alter table public.memorial_biography_proposals
  drop constraint if exists memorial_biography_proposals_status_check;
alter table public.memorial_biography_proposals
  add constraint memorial_biography_proposals_status_check
  check (status in ('pendente', 'aprovada', 'rejeitada', 'revertida', 'esclarecimento_solicitado'));

create table if not exists public.memorial_biography_proposal_revisions (
  id bigint generated always as identity primary key,
  proposta_id bigint not null references public.memorial_biography_proposals(id) on delete cascade,
  alterado_por bigint not null references public.pessoas(id) on delete restrict,
  acao text not null check (acao in ('editada', 'esclarecimento_solicitado', 'esclarecimento_respondido', 'aprovada', 'rejeitada', 'revertida')),
  texto_anterior text,
  texto_novo text,
  observacao text,
  criado_em timestamptz not null default now()
);

create index if not exists memorial_biography_proposal_revisions_idx
  on public.memorial_biography_proposal_revisions(proposta_id, criado_em desc);

alter table public.memorial_biography_proposal_revisions enable row level security;
revoke all on public.memorial_biography_proposal_revisions from anon, authenticated;
grant select on public.memorial_biography_proposal_revisions to authenticated;
create policy memorial_biography_proposal_revisions_select
  on public.memorial_biography_proposal_revisions for select to authenticated
  using (exists (
    select 1 from public.memorial_biography_proposals p
    where p.id = proposta_id
      and public.pessoa_pode_acessar_memorial(p.memorial_id)
  ));

create or replace function public.editar_proposta_biografia(
  p_proposta_id bigint,
  p_texto text,
  p_observacao text default null
)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  proposta public.memorial_biography_proposals;
  dono bigint;
begin
  select * into proposta from public.memorial_biography_proposals where id = p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select usuario_id into dono from public.memoriais where id = proposta.memorial_id;
  if dono is distinct from actor then raise exception 'memorial_owner_required' using errcode='42501'; end if;
  if proposta.status not in ('pendente', 'esclarecimento_solicitado') then raise exception 'proposal_not_editable'; end if;
  if length(trim(coalesce(p_texto, ''))) = 0 then raise exception 'proposal_text_required'; end if;

  insert into public.memorial_biography_proposal_revisions(proposta_id, alterado_por, acao, texto_anterior, texto_novo, observacao)
  values(proposta.id, actor, 'editada', proposta.biografia_proposta, trim(p_texto), nullif(trim(p_observacao), ''));
  update public.memorial_biography_proposals
  set biografia_proposta = trim(p_texto), atualizado_em = now()
  where id = proposta.id
  returning * into proposta;
  return proposta;
end;
$$;

create or replace function public.solicitar_esclarecimento_proposta(
  p_proposta_id bigint,
  p_mensagem text
)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); proposta public.memorial_biography_proposals; dono bigint;
begin
  select * into proposta from public.memorial_biography_proposals where id=p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select usuario_id into dono from public.memoriais where id=proposta.memorial_id;
  if dono is distinct from actor then raise exception 'memorial_owner_required' using errcode='42501'; end if;
  if proposta.status <> 'pendente' then raise exception 'proposal_not_pending'; end if;
  if length(trim(coalesce(p_mensagem,''))) = 0 then raise exception 'clarification_required'; end if;
  insert into public.memorial_biography_proposal_revisions(proposta_id,alterado_por,acao,observacao)
  values(proposta.id,actor,'esclarecimento_solicitado',trim(p_mensagem));
  update public.memorial_biography_proposals
  set status='esclarecimento_solicitado', esclarecimento=trim(p_mensagem), atualizado_em=now()
  where id=proposta.id returning * into proposta;
  return proposta;
end;
$$;

create or replace function public.responder_esclarecimento_proposta(
  p_proposta_id bigint,
  p_resposta text
)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); proposta public.memorial_biography_proposals;
begin
  select * into proposta from public.memorial_biography_proposals where id=p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  if proposta.proposto_por is distinct from actor then raise exception 'proposal_author_required' using errcode='42501'; end if;
  if proposta.status <> 'esclarecimento_solicitado' then raise exception 'clarification_not_requested'; end if;
  if length(trim(coalesce(p_resposta,''))) = 0 then raise exception 'clarification_required'; end if;
  insert into public.memorial_biography_proposal_revisions(proposta_id,alterado_por,acao,observacao)
  values(proposta.id,actor,'esclarecimento_respondido',trim(p_resposta));
  update public.memorial_biography_proposals
  set status='pendente', resposta_esclarecimento=trim(p_resposta), esclarecido_em=now(), atualizado_em=now()
  where id=proposta.id returning * into proposta;
  return proposta;
end;
$$;

create or replace function public.aprovar_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); proposta public.memorial_biography_proposals; memorial public.memoriais; novo_texto text;
begin
  select * into proposta from public.memorial_biography_proposals where id=p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial from public.memoriais where id=proposta.memorial_id for update;
  if memorial.usuario_id is distinct from actor then raise exception 'memorial_owner_required' using errcode='42501'; end if;
  if proposta.status <> 'pendente' then raise exception 'proposal_not_pending'; end if;
  novo_texto := case when nullif(trim(memorial.biografia), '') is null then trim(proposta.biografia_proposta)
    else trim(memorial.biografia) || E'\n\n' || trim(proposta.biografia_proposta) end;
  update public.memoriais set biografia=novo_texto where id=memorial.id;
  update public.memorial_biography_proposals set status='aprovada', biografia_anterior=memorial.biografia, trecho_aplicado=trim(proposta.biografia_proposta), avaliado_por=actor, avaliado_em=now(), atualizado_em=now() where id=proposta.id returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(proposta_id,alterado_por,acao,texto_novo) values(proposta.id,actor,'aprovada',proposta.biografia_proposta);
  return proposta;
end;
$$;

create or replace function public.reverter_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); proposta public.memorial_biography_proposals; memorial public.memoriais; pos integer; trecho text; atual text; removido text;
begin
  select * into proposta from public.memorial_biography_proposals where id=p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial from public.memoriais where id=proposta.memorial_id for update;
  if memorial.usuario_id is distinct from actor then raise exception 'memorial_owner_required' using errcode='42501'; end if;
  if proposta.status <> 'aprovada' or proposta.trecho_aplicado is null then raise exception 'proposal_not_revertible'; end if;
  atual := coalesce(memorial.biografia, ''); trecho := trim(proposta.trecho_aplicado); pos := strpos(atual, trecho);
  if pos = 0 then raise exception 'applied_text_not_found'; end if;
  removido := trim(substring(atual from 1 for pos - 1) || ' ' || substring(atual from pos + length(trecho)));
  update public.memoriais set biografia=nullif(removido,'') where id=memorial.id;
  update public.memorial_biography_proposals set status='revertida', avaliado_por=actor, avaliado_em=now(), atualizado_em=now() where id=proposta.id returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(proposta_id,alterado_por,acao,texto_anterior,texto_novo) values(proposta.id,actor,'revertida',atual,removido);
  return proposta;
end;
$$;

revoke all on function public.editar_proposta_biografia(bigint,text,text), public.solicitar_esclarecimento_proposta(bigint,text), public.responder_esclarecimento_proposta(bigint,text) from public, anon;
grant execute on function public.editar_proposta_biografia(bigint,text,text), public.solicitar_esclarecimento_proposta(bigint,text), public.responder_esclarecimento_proposta(bigint,text) to authenticated, service_role;

commit;
