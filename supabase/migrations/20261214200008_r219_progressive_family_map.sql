begin;

create or replace function public.obter_mapa_familiar_expansao(
  p_pessoa_referencia_id bigint default null,
  p_direcao text default 'ambas',
  p_profundidade integer default 2,
  p_limite integer default 100
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  reference_id bigint := coalesce(p_pessoa_referencia_id, actor);
  direction text := lower(trim(coalesce(p_direcao, 'ambas')));
  depth_limit integer := greatest(0, least(coalesce(p_profundidade, 2), 6));
  node_limit integer := greatest(1, least(coalesce(p_limite, 100), 300));
  result jsonb;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  if direction not in ('ascendentes','descendentes','ambas') then raise exception 'invalid_family_map_direction'; end if;
  if not public.r219_pessoa_pode_administrar_relacionamento(reference_id) then
    raise exception 'family_graph_authorization_required' using errcode='42501';
  end if;

  with recursive parent_edges as (
    select case when r.tipo in ('PAI','MAE','PADRASTO','MADRASTA') then r.pessoa_b_id else r.pessoa_a_id end parent_id,
      case when r.tipo in ('PAI','MAE','PADRASTO','MADRASTA') then r.pessoa_a_id else r.pessoa_b_id end child_id
    from public.pessoas_relacionamentos r
    where r.confirmado=true and r.tipo in ('PAI','MAE','FILHO','FILHA','PADRASTO','MADRASTA','ENTEADO')
  ),
  ancestors(id, generation) as (
    select reference_id, 0
    union
    select e.parent_id, a.generation-1
    from ancestors a join parent_edges e on e.child_id=a.id
    where a.generation > -depth_limit
  ),
  descendants(id, generation) as (
    select reference_id, 0
    union
    select e.child_id, d.generation+1
    from descendants d join parent_edges e on e.parent_id=d.id
    where d.generation < depth_limit
  ),
  selected as (
    select id,generation from ancestors where direction in ('ascendentes','ambas')
    union
    select id,generation from descendants where direction in ('descendentes','ambas')
  ),
  spouse_edges as (
    select case when r.pessoa_a_id = r.pessoa_b_id then null else r.pessoa_a_id end pessoa_a_id,
      r.pessoa_b_id,
      r.tipo
    from public.pessoas_relacionamentos r
    where r.confirmado=true and r.tipo in ('CONJUGE','COMPANHEIRO') and r.pessoa_a_id <> r.pessoa_b_id
  ),
  family_selected as (
    select id,generation from selected
    union
    select case when s.pessoa_a_id = x.id then s.pessoa_b_id else s.pessoa_a_id end, x.generation
    from selected x join spouse_edges s on s.pessoa_a_id=x.id or s.pessoa_b_id=x.id
    union
    select e.child_id, x.generation+1
    from selected x
    join spouse_edges s on s.pessoa_a_id=x.id or s.pessoa_b_id=x.id
    join parent_edges e on e.parent_id=case when s.pessoa_a_id=x.id then s.pessoa_b_id else s.pessoa_a_id end
  ),
  node_rows as (
    select distinct on (s.id) s.id,s.generation,p.nome,p.sobrenome,p.tipo,p.falecido,p.situacao,p.foto_perfil
    from family_selected s join public.pessoas p on p.id=s.id
    where p.tipo='humano' and public.r219_pessoa_pode_administrar_relacionamento(p.id)
    order by s.id, abs(s.generation), s.generation
  ),
  limited_nodes as (
    select * from node_rows order by generation, nome, id limit node_limit
  ),
  node_ids as (select id from limited_nodes),
  relation_rows as (
    select r.id,r.pessoa_a_id,r.pessoa_b_id,r.tipo,r.relacao_a_para_b,r.relacao_b_para_a,r.confirmado
    from public.pessoas_relacionamentos r
    join node_ids a on a.id=r.pessoa_a_id join node_ids b on b.id=r.pessoa_b_id
    where r.confirmado=true
      and r.tipo not in ('AMIGO','CONHECIDO','OUTRO','TUTOR','PET_DE')
  ),
  nuclei as (
    select n.id as pessoa_id,
      coalesce((select jsonb_agg(distinct s.spouse_id order by s.spouse_id) from (
        select case when r.pessoa_a_id=n.id then r.pessoa_b_id else r.pessoa_a_id end spouse_id
        from public.pessoas_relacionamentos r join node_ids x on x.id=case when r.pessoa_a_id=n.id then r.pessoa_b_id else r.pessoa_a_id end
        where (r.pessoa_a_id=n.id or r.pessoa_b_id=n.id) and r.confirmado=true and r.tipo in ('CONJUGE','COMPANHEIRO')
      ) s),'[]'::jsonb) conjuges,
      coalesce((select jsonb_agg(distinct e.child_id order by e.child_id) from parent_edges e join node_ids x on x.id=e.child_id where e.parent_id=n.id),'[]'::jsonb) filhos
    from limited_nodes n
  ),
  pets as (
    select coalesce(jsonb_agg(x.value order by x.nome,x.id),'[]'::jsonb) value
    from (
      select distinct on (pet.id) pet.id,pet.nome,jsonb_build_object(
        'id',pet.id,'nome',pet.nome,'especie',pet.especie,'raca',pet.raca,'falecido',pet.falecido,
        'pessoa_tutor_id',case when r.pessoa_a_id=pet.id then r.pessoa_b_id else r.pessoa_a_id end,'tipo',r.tipo
      ) value
      from public.pessoas pet join public.pessoas_relacionamentos r on r.pessoa_a_id=pet.id or r.pessoa_b_id=pet.id
      join node_ids h on h.id=case when r.pessoa_a_id=pet.id then r.pessoa_b_id else r.pessoa_a_id end
      where pet.tipo='pet' and r.confirmado=true and r.tipo in ('TUTOR','PET_DE')
      order by pet.id,r.id
    ) x
  )
  select jsonb_build_object(
    'version',1,
    'pessoa_referencia_id',reference_id,
    'direcao',direction,
    'profundidade',depth_limit,
    'pessoas',coalesce((select jsonb_agg(jsonb_build_object(
      'id',n.id,'nome',n.nome,'sobrenome',n.sobrenome,'tipo',n.tipo,'falecido',n.falecido,'situacao',n.situacao,
      'foto_perfil',n.foto_perfil,'geracao',n.generation
    ) order by n.generation,n.nome,n.id) from limited_nodes n),'[]'::jsonb),
    'relacionamentos',coalesce((select jsonb_agg(jsonb_build_object(
      'id',r.id,'pessoa_a_id',r.pessoa_a_id,'pessoa_b_id',r.pessoa_b_id,'tipo',r.tipo,
      'relacao_a_para_b',r.relacao_a_para_b,'relacao_b_para_a',r.relacao_b_para_a,'confirmado',r.confirmado
    ) order by r.id) from relation_rows r),'[]'::jsonb),
    'nucleos',coalesce((select jsonb_agg(jsonb_build_object('pessoa_id',n.pessoa_id,'conjuges',n.conjuges,'filhos',n.filhos) order by n.pessoa_id) from nuclei n),'[]'::jsonb),
    'pets',(select value from pets),
    'expansao',jsonb_build_object(
      'pode_expandir_ascendentes',exists(select 1 from ancestors a join parent_edges e on e.child_id=a.id where a.generation=-depth_limit),
      'pode_expandir_descendentes',exists(select 1 from descendants d join parent_edges e on e.parent_id=d.id where d.generation=depth_limit)
    )
  ) into result;
  return result;
end;
$$;

grant execute on function public.obter_mapa_familiar_expansao(bigint,text,integer,integer) to authenticated, service_role;

commit;
