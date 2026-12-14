begin;

create table if not exists public.pessoas_relacionamento_sugestoes (
  id bigint generated always as identity primary key,
  pessoa_referencia_id bigint not null references public.pessoas(id) on delete cascade,
  pessoa_candidata_id bigint not null references public.pessoas(id) on delete cascade,
  tipo_sugerido text not null references public.tipos_relacionamento(id),
  tipo_inverso text not null references public.tipos_relacionamento(id),
  relacao_referencia_para_candidata text not null,
  relacao_candidata_para_referencia text not null,
  natureza text not null check (natureza in ('dedutivel', 'possivel')),
  fundamentacao text not null,
  evidencias jsonb not null default '[]'::jsonb,
  ambiguidades jsonb not null default '[]'::jsonb,
  alternativas jsonb not null default '[]'::jsonb,
  contradicoes jsonb not null default '[]'::jsonb,
  estado text not null default 'pendente'
    check (estado in ('pendente', 'confirmada', 'descartada')),
  criado_por_id bigint not null references public.pessoas(id),
  confirmado_por_id bigint references public.pessoas(id),
  confirmado_em timestamp without time zone,
  criado_em timestamp without time zone not null default now(),
  atualizado_em timestamp without time zone not null default now(),
  check (pessoa_referencia_id <> pessoa_candidata_id)
);

create unique index if not exists pessoas_relacionamento_sugestoes_pendente_idx
  on public.pessoas_relacionamento_sugestoes(
    pessoa_referencia_id,
    pessoa_candidata_id,
    tipo_sugerido
  ) where estado = 'pendente';

create index if not exists pessoas_relacionamento_sugestoes_actor_idx
  on public.pessoas_relacionamento_sugestoes(criado_por_id, estado, criado_em desc);

alter table public.pessoas_relacionamento_sugestoes enable row level security;

create or replace function public.r219_pessoa_pode_administrar_relacionamento(
  p_pessoa_id bigint
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
begin
  if actor is null then return false; end if;
  return exists (
    select 1
    from public.pessoas p
    where p.id = p_pessoa_id
      and p.tipo = 'humano'
      and (
        p.id = actor
        or p.criado_por_id = actor
        or exists (
          select 1
          from public.pessoas_relacionamentos r
          where r.confirmado = true
            and r.usuario_id = actor
            and (r.pessoa_a_id = p_pessoa_id or r.pessoa_b_id = p_pessoa_id)
        )
      )
  );
end;
$$;

create or replace function public.listar_sugestoes_genealogicas(
  p_pessoa_referencia_id bigint
)
returns setof public.pessoas_relacionamento_sugestoes
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
begin
  if actor is null then
    raise exception 'authenticated_session_required' using errcode = '42501';
  end if;
  if not public.r219_pessoa_pode_administrar_relacionamento(p_pessoa_referencia_id) then
    raise exception 'relationship_suggestion_authorization_required' using errcode = '42501';
  end if;

  with parent_of as (
    select r.pessoa_b_id as parent_id, r.pessoa_a_id as child_id, r.id as evidence_id
    from public.pessoas_relacionamentos r
    join public.pessoas parent on parent.id = r.pessoa_b_id and parent.tipo = 'humano'
    join public.pessoas child on child.id = r.pessoa_a_id and child.tipo = 'humano'
    where r.confirmado = true and r.tipo in ('PAI', 'MAE')
  ),
  sibling_of as (
    select r.pessoa_a_id as pessoa_id, r.pessoa_b_id as sibling_id, r.id as evidence_id
    from public.pessoas_relacionamentos r
    join public.pessoas a on a.id = r.pessoa_a_id and a.tipo = 'humano'
    join public.pessoas b on b.id = r.pessoa_b_id and b.tipo = 'humano'
    where r.confirmado = true and r.tipo = 'IRMAO'
  ),
  candidates as (
    select p_pessoa_referencia_id as reference_id, gp.parent_id as candidate_id,
      'AVO'::text as tipo, 'NETO'::text as inverso, 'dedutivel'::text as natureza,
      jsonb_build_array(jsonb_build_object('regra', 'duas_parentalidades_confirmadas', 'evidencias', jsonb_build_array(p1.evidence_id, gp.evidence_id))) as evidencias,
      jsonb_build_array('A ascendência paterna ou materna ainda não pode ser distinguida.') as ambiguidades,
      jsonb_build_array('ascendencia_paterna', 'ascendencia_materna') as alternativas
    from parent_of p1
    join parent_of gp on gp.child_id = p1.parent_id
    where p1.child_id = p_pessoa_referencia_id

    union

    select p_pessoa_referencia_id, gc.child_id,
      'NETO', 'AVO', 'dedutivel',
      jsonb_build_array(jsonb_build_object('regra', 'duas_parentalidades_confirmadas', 'evidencias', jsonb_build_array(p1.evidence_id, gc.evidence_id))),
      '[]'::jsonb, '[]'::jsonb
    from parent_of p1
    join parent_of gc on gc.parent_id = p1.child_id
    where p1.parent_id = p_pessoa_referencia_id

    union

    select p_pessoa_referencia_id, sibling.child_id,
      'IRMAO', 'IRMAO', 'dedutivel',
      jsonb_build_array(jsonb_build_object('regra', 'parentalidade_compartilhada', 'evidencia', p1.evidence_id)),
      '[]'::jsonb, '[]'::jsonb
    from parent_of p1
    join parent_of sibling on sibling.parent_id = p1.parent_id
    where p1.child_id = p_pessoa_referencia_id
      and sibling.child_id <> p_pessoa_referencia_id

    union

    select p_pessoa_referencia_id, uncle.sibling_id,
      'TIO', 'SOBRINHO', 'dedutivel',
      jsonb_build_array(jsonb_build_object('regra', 'irmao_do_progenitor', 'evidencias', jsonb_build_array(p1.evidence_id, uncle.evidence_id))),
      '[]'::jsonb, '[]'::jsonb
    from parent_of p1
    join sibling_of uncle on uncle.pessoa_id = p1.parent_id
    where p1.child_id = p_pessoa_referencia_id
      and uncle.sibling_id <> p_pessoa_referencia_id

    union

    select p_pessoa_referencia_id, cousin.child_id,
      'PRIMO', 'PRIMO', 'dedutivel',
      jsonb_build_array(jsonb_build_object('regra', 'filho_do_irmao_do_progenitor', 'evidencias', jsonb_build_array(p1.evidence_id, uncle.evidence_id, cousin.evidence_id))),
      '[]'::jsonb, '[]'::jsonb
    from parent_of p1
    join sibling_of uncle on uncle.pessoa_id = p1.parent_id
    join parent_of cousin on cousin.parent_id = uncle.sibling_id
    where p1.child_id = p_pessoa_referencia_id
      and cousin.child_id <> p_pessoa_referencia_id
  ),
  eligible as (
    select distinct c.*
    from candidates c
    where c.candidate_id <> c.reference_id
      and public.r219_pessoa_pode_administrar_relacionamento(c.candidate_id)
      and not exists (
        select 1
        from public.pessoas_relacionamentos r
        where (r.pessoa_a_id = c.reference_id and r.pessoa_b_id = c.candidate_id)
           or (r.pessoa_a_id = c.candidate_id and r.pessoa_b_id = c.reference_id)
      )
  )
  insert into public.pessoas_relacionamento_sugestoes(
    pessoa_referencia_id, pessoa_candidata_id, tipo_sugerido, tipo_inverso,
    relacao_referencia_para_candidata, relacao_candidata_para_referencia,
    natureza, fundamentacao, evidencias, ambiguidades, alternativas,
    criado_por_id, atualizado_em
  )
  select e.reference_id, e.candidate_id, e.tipo, e.inverso,
    t.rotulo_a_para_b, t.rotulo_b_para_a, e.natureza,
    format(
      '%s pode ser %s de %s porque os relacionamentos confirmados formam uma cadeia familiar.',
      candidate.nome, t.rotulo_b_para_a, reference.nome
    ),
    e.evidencias, e.ambiguidades, e.alternativas, actor, now()
  from eligible e
  join public.pessoas reference on reference.id = e.reference_id
  join public.pessoas candidate on candidate.id = e.candidate_id
  join public.tipos_relacionamento t on t.id = e.tipo and t.ativo = true
  on conflict (pessoa_referencia_id, pessoa_candidata_id, tipo_sugerido)
    where estado = 'pendente'
  do update set
    tipo_inverso = excluded.tipo_inverso,
    relacao_referencia_para_candidata = excluded.relacao_referencia_para_candidata,
    relacao_candidata_para_referencia = excluded.relacao_candidata_para_referencia,
    natureza = excluded.natureza,
    fundamentacao = excluded.fundamentacao,
    evidencias = excluded.evidencias,
    ambiguidades = excluded.ambiguidades,
    alternativas = excluded.alternativas,
    atualizado_em = now();

  return query
  select s.*
  from public.pessoas_relacionamento_sugestoes s
  where s.pessoa_referencia_id = p_pessoa_referencia_id
    and s.estado = 'pendente'
    and s.criado_por_id = actor
  order by s.natureza, s.tipo_sugerido, s.pessoa_candidata_id;
end;
$$;

create or replace function public.confirmar_sugestoes_genealogicas(
  p_sugestao_ids bigint[]
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  requested_count integer;
  available_count integer;
  row_suggestion record;
  duplicate_pair boolean;
  created jsonb := '[]'::jsonb;
begin
  if actor is null then
    raise exception 'authenticated_session_required' using errcode = '42501';
  end if;
  if p_sugestao_ids is null or cardinality(p_sugestao_ids) = 0 then
    raise exception 'relationship_suggestion_required';
  end if;
  select count(*) into requested_count from unnest(p_sugestao_ids);
  select count(*) into available_count
  from public.pessoas_relacionamento_sugestoes s
  where s.id = any(p_sugestao_ids)
    and s.estado = 'pendente'
    and s.criado_por_id = actor
    and public.r219_pessoa_pode_administrar_relacionamento(s.pessoa_referencia_id)
    and public.r219_pessoa_pode_administrar_relacionamento(s.pessoa_candidata_id);
  if available_count <> requested_count then
    raise exception 'relationship_suggestion_revalidation_failed' using errcode = '42501';
  end if;

  select exists (
    select 1
    from public.pessoas_relacionamento_sugestoes s
    where s.id = any(p_sugestao_ids)
    group by s.pessoa_referencia_id, s.pessoa_candidata_id
    having count(*) > 1
  ) into duplicate_pair;
  if duplicate_pair then raise exception 'relationship_suggestion_alternatives_conflict'; end if;

  if exists (
    select 1
    from public.pessoas_relacionamento_sugestoes s
    join public.pessoas_relacionamentos r on
      (r.pessoa_a_id = s.pessoa_referencia_id and r.pessoa_b_id = s.pessoa_candidata_id)
      or (r.pessoa_a_id = s.pessoa_candidata_id and r.pessoa_b_id = s.pessoa_referencia_id)
    where s.id = any(p_sugestao_ids)
  ) then
    raise exception 'relationship_already_exists';
  end if;

  for row_suggestion in
    select s.*
    from public.pessoas_relacionamento_sugestoes s
    where s.id = any(p_sugestao_ids)
    order by s.id
    for update
  loop
    perform public.criar_pessoas_relacionamento_transacional(
      row_suggestion.pessoa_referencia_id,
      row_suggestion.pessoa_candidata_id,
      row_suggestion.tipo_sugerido,
      row_suggestion.tipo_inverso,
      row_suggestion.relacao_referencia_para_candidata,
      row_suggestion.relacao_candidata_para_referencia,
      true,
      'sugestao_genealogica:' || row_suggestion.id,
      null,
      null
    );
    update public.pessoas_relacionamento_sugestoes
    set estado = 'confirmada', confirmado_por_id = actor,
        confirmado_em = now(), atualizado_em = now()
    where id = row_suggestion.id;
    created := created || jsonb_build_array(row_suggestion.id);
  end loop;
  return jsonb_build_object('confirmadas', created, 'quantidade', requested_count);
end;
$$;

create or replace function public.descartar_sugestao_genealogica(
  p_sugestao_id bigint
)
returns public.pessoas_relacionamento_sugestoes
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  suggestion public.pessoas_relacionamento_sugestoes;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode = '42501'; end if;
  update public.pessoas_relacionamento_sugestoes
  set estado = 'descartada', atualizado_em = now()
  where id = p_sugestao_id and estado = 'pendente' and criado_por_id = actor
  returning * into suggestion;
  if not found then raise exception 'relationship_suggestion_not_found'; end if;
  return suggestion;
end;
$$;

create or replace function public.obter_mapa_familiar_genealogico(
  p_pessoa_referencia_id bigint default null,
  p_limite integer default 200
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  reference_id bigint := coalesce(p_pessoa_referencia_id, actor);
  result jsonb;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode = '42501'; end if;
  if not public.r219_pessoa_pode_administrar_relacionamento(reference_id) then
    raise exception 'family_graph_authorization_required' using errcode = '42501';
  end if;
  if not exists (select 1 from public.pessoas where id = reference_id and tipo = 'humano') then
    raise exception 'family_graph_reference_not_found';
  end if;

  with recursive walk(id, depth) as (
    select reference_id, 0
    union
    select case when r.pessoa_a_id = w.id then r.pessoa_b_id else r.pessoa_a_id end, w.depth + 1
    from walk w
    join public.pessoas_relacionamentos r on r.pessoa_a_id = w.id or r.pessoa_b_id = w.id
    join public.pessoas other on other.id = case when r.pessoa_a_id = w.id then r.pessoa_b_id else r.pessoa_a_id end
    where r.confirmado = true
      and w.depth < 6
      and other.tipo = 'humano'
      and r.tipo not in ('AMIGO', 'CONHECIDO', 'OUTRO', 'TUTOR', 'PET_DE')
      and public.r219_pessoa_pode_administrar_relacionamento(other.id)
  ),
  node_ids as (
    select distinct id from walk order by id limit greatest(1, least(coalesce(p_limite, 200), 500))
  ),
  nodes as (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id, 'nome', p.nome, 'sobrenome', p.sobrenome,
      'tipo', p.tipo, 'falecido', p.falecido, 'situacao', p.situacao,
      'foto_perfil', p.foto_perfil
    ) order by p.nome, p.id), '[]'::jsonb) as value
    from public.pessoas p join node_ids n on n.id = p.id
  ),
  edges as (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', r.id, 'pessoa_a_id', r.pessoa_a_id, 'pessoa_b_id', r.pessoa_b_id,
      'tipo', r.tipo, 'relacao_a_para_b', r.relacao_a_para_b,
      'relacao_b_para_a', r.relacao_b_para_a, 'confirmado', r.confirmado
    ) order by r.id), '[]'::jsonb) as value
    from public.pessoas_relacionamentos r
    join node_ids a on a.id = r.pessoa_a_id
    join node_ids b on b.id = r.pessoa_b_id
    where r.confirmado = true
  ),
  pets as (
    select coalesce(jsonb_agg(x.value order by x.nome, x.id), '[]'::jsonb) as value
    from (
      select distinct on (pet.id) pet.id, pet.nome,
        jsonb_build_object(
          'id', pet.id, 'nome', pet.nome, 'especie', pet.especie,
          'raca', pet.raca, 'falecido', pet.falecido,
          'pessoa_tutor_id', case when r.pessoa_a_id = pet.id then r.pessoa_b_id else r.pessoa_a_id end,
          'tipo', r.tipo
        ) as value
      from public.pessoas pet
      join public.pessoas_relacionamentos r on
        (r.pessoa_a_id = pet.id or r.pessoa_b_id = pet.id)
      join node_ids human on human.id = case when r.pessoa_a_id = pet.id then r.pessoa_b_id else r.pessoa_a_id end
      where pet.tipo = 'pet' and r.confirmado = true and r.tipo in ('TUTOR', 'PET_DE')
      order by pet.id, r.id
    ) x
  )
  select jsonb_build_object(
    'version', 1,
    'pessoa_referencia_id', reference_id,
    'pessoas', (select value from nodes),
    'relacionamentos', (select value from edges),
    'pets', (select value from pets)
  ) into result;
  return result;
end;
$$;

revoke all on table public.pessoas_relacionamento_sugestoes from anon, authenticated;
grant execute on function public.listar_sugestoes_genealogicas(bigint) to authenticated, service_role;
grant execute on function public.confirmar_sugestoes_genealogicas(bigint[]) to authenticated, service_role;
grant execute on function public.descartar_sugestao_genealogica(bigint) to authenticated, service_role;
grant execute on function public.obter_mapa_familiar_genealogico(bigint, integer) to authenticated, service_role;

commit;
