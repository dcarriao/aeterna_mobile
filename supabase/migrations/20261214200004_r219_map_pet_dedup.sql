begin;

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
    select distinct id from walk
    order by id limit greatest(1, least(coalesce(p_limite, 200), 500))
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

grant execute on function public.obter_mapa_familiar_genealogico(bigint, integer) to authenticated, service_role;

commit;
