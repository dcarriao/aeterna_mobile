begin;

create table if not exists public.memorial_biography_proposals (
  id bigint generated always as identity primary key,
  memorial_id bigint not null references public.memoriais(id) on delete cascade,
  proposto_por bigint not null references public.pessoas(id) on delete restrict,
  biografia_proposta text not null check (length(trim(biografia_proposta)) > 0),
  biografia_anterior text,
  status text not null default 'pendente'
    check (status in ('pendente', 'aprovada', 'rejeitada', 'revertida')),
  avaliado_por bigint references public.pessoas(id) on delete restrict,
  avaliado_em timestamptz,
  motivo_rejeicao text,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

create index if not exists memorial_biography_proposals_memorial_idx
  on public.memorial_biography_proposals(memorial_id, status, criado_em desc);

alter table public.memorial_biography_proposals enable row level security;
revoke all on public.memorial_biography_proposals from anon;
revoke all on public.memorial_biography_proposals from authenticated;
grant select, insert on public.memorial_biography_proposals to authenticated;

create policy memorial_biography_proposals_select
  on public.memorial_biography_proposals for select to authenticated
  using (public.pessoa_pode_acessar_memorial(memorial_id));

create policy memorial_biography_proposals_insert
  on public.memorial_biography_proposals for insert to authenticated
  with check (
    proposto_por = public.pessoa_autenticada_id()
    and public.pessoa_pode_acessar_memorial(memorial_id)
  );

create or replace function public.aprovar_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  proposta public.memorial_biography_proposals;
  memorial public.memoriais;
begin
  select * into proposta
  from public.memorial_biography_proposals
  where id = p_proposta_id
  for update;
  if not found then raise exception 'proposal_not_found'; end if;

  select * into memorial from public.memoriais where id = proposta.memorial_id for update;
  if memorial.usuario_id is distinct from actor then
    raise exception 'memorial_owner_required' using errcode = '42501';
  end if;
  if proposta.status <> 'pendente' then raise exception 'proposal_not_pending'; end if;

  update public.memoriais
  set biografia = proposta.biografia_proposta
  where id = memorial.id;

  update public.memorial_biography_proposals
  set status = 'aprovada',
      biografia_anterior = memorial.biografia,
      avaliado_por = actor,
      avaliado_em = now(),
      atualizado_em = now()
  where id = proposta.id
  returning * into proposta;
  return proposta;
end;
$$;

create or replace function public.rejeitar_proposta_biografia(
  p_proposta_id bigint,
  p_motivo text default null
)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  proposta public.memorial_biography_proposals;
  dono bigint;
begin
  select p.* into proposta
  from public.memorial_biography_proposals p
  where p.id = p_proposta_id
  for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select usuario_id into dono from public.memoriais where id = proposta.memorial_id;
  if dono is distinct from actor then
    raise exception 'memorial_owner_required' using errcode = '42501';
  end if;
  if proposta.status <> 'pendente' then raise exception 'proposal_not_pending'; end if;

  update public.memorial_biography_proposals
  set status = 'rejeitada', motivo_rejeicao = nullif(trim(p_motivo), ''),
      avaliado_por = actor, avaliado_em = now(), atualizado_em = now()
  where id = proposta.id
  returning * into proposta;
  return proposta;
end;
$$;

create or replace function public.reverter_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  proposta public.memorial_biography_proposals;
  memorial public.memoriais;
begin
  select * into proposta from public.memorial_biography_proposals
  where id = p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial from public.memoriais where id = proposta.memorial_id for update;
  if memorial.usuario_id is distinct from actor then
    raise exception 'memorial_owner_required' using errcode = '42501';
  end if;
  if proposta.status <> 'aprovada' or proposta.biografia_anterior is null then
    raise exception 'proposal_not_revertible';
  end if;
  if exists (
    select 1 from public.memorial_biography_proposals newer
    where newer.memorial_id = proposta.memorial_id
      and newer.status = 'aprovada'
      and newer.criado_em > proposta.criado_em
  ) then raise exception 'newer_approved_proposal_exists'; end if;

  update public.memoriais set biografia = proposta.biografia_anterior where id = memorial.id;
  update public.memorial_biography_proposals
  set status = 'revertida', avaliado_por = actor, avaliado_em = now(), atualizado_em = now()
  where id = proposta.id
  returning * into proposta;
  return proposta;
end;
$$;

revoke all on function public.aprovar_proposta_biografia(bigint),
  public.rejeitar_proposta_biografia(bigint,text),
  public.reverter_proposta_biografia(bigint) from public, anon;
grant execute on function public.aprovar_proposta_biografia(bigint),
  public.rejeitar_proposta_biografia(bigint,text),
  public.reverter_proposta_biografia(bigint) to authenticated, service_role;

commit;
