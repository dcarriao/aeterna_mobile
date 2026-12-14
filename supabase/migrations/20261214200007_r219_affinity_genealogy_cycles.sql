begin;

create or replace function public.r219_validar_ciclo_genealogico(
  p_referencia_id bigint,
  p_candidata_id bigint,
  p_tipo text
)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  with recursive parent_edges as (
    select
      case when r.tipo in ('PAI', 'MAE', 'PADRASTO', 'MADRASTA') then r.pessoa_b_id else r.pessoa_a_id end as parent_id,
      case when r.tipo in ('PAI', 'MAE', 'PADRASTO', 'MADRASTA') then r.pessoa_a_id else r.pessoa_b_id end as child_id
    from public.pessoas_relacionamentos r
    where r.confirmado = true
      and r.tipo in ('PAI', 'MAE', 'FILHO', 'FILHA', 'PADRASTO', 'MADRASTA', 'ENTEADO')
  ),
  descendants(id) as (
    select case
      when p_tipo in ('PAI', 'MAE', 'AVO', 'BISAVO', 'PADRASTO', 'MADRASTA') then p_referencia_id
      else p_candidata_id
    end
    union
    select e.child_id
    from descendants d
    join parent_edges e on e.parent_id = d.id
  )
  select not exists (
    select 1
    from descendants d
    where d.id = case
      when p_tipo in ('PAI', 'MAE', 'AVO', 'BISAVO', 'PADRASTO', 'MADRASTA') then p_candidata_id
      else p_referencia_id
    end
  );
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
  if actor is null then raise exception 'authenticated_session_required' using errcode = '42501'; end if;
  if not public.r219_pessoa_pode_administrar_relacionamento(p_pessoa_referencia_id) then
    raise exception 'relationship_suggestion_authorization_required' using errcode = '42501';
  end if;

  with parent_of as (
    select r.pessoa_b_id as parent_id, r.pessoa_a_id as child_id, r.id as evidence_id
    from public.pessoas_relacionamentos r
    join public.pessoas parent on parent.id = r.pessoa_b_id and parent.tipo = 'humano'
    join public.pessoas child on child.id = r.pessoa_a_id and child.tipo = 'humano'
     where r.confirmado = true and r.tipo in ('PAI', 'MAE', 'PADRASTO', 'MADRASTA')
  ),
  sibling_of as (
    select r.pessoa_a_id as pessoa_id, r.pessoa_b_id as sibling_id, r.id as evidence_id
    from public.pessoas_relacionamentos r
    join public.pessoas a on a.id = r.pessoa_a_id and a.tipo = 'humano'
    join public.pessoas b on b.id = r.pessoa_b_id and b.tipo = 'humano'
    where r.confirmado = true and r.tipo = 'IRMAO'
  ),
  spouse_of as (
    select r.pessoa_a_id as pessoa_id, r.pessoa_b_id as spouse_id, r.id as evidence_id
    from public.pessoas_relacionamentos r
    join public.pessoas a on a.id = r.pessoa_a_id and a.tipo = 'humano'
    join public.pessoas b on b.id = r.pessoa_b_id and b.tipo = 'humano'
    where r.confirmado = true and r.tipo in ('CONJUGE', 'COMPANHEIRO')
  ),
  candidates as (
    select p_pessoa_referencia_id reference_id, gp.parent_id candidate_id,
      'AVO' tipo, 'NETO' inverso, 'dedutivel' natureza,
      jsonb_build_array(jsonb_build_object('regra','duas_parentalidades_confirmadas','evidencias',jsonb_build_array(p1.evidence_id,gp.evidence_id))) evidencias,
      jsonb_build_array('A ascendência paterna ou materna ainda não pode ser distinguida.') ambiguidades,
      jsonb_build_array('ascendencia_paterna','ascendencia_materna') alternativas
    from parent_of p1 join parent_of gp on gp.child_id = p1.parent_id
    where p1.child_id = p_pessoa_referencia_id
    union
    select p_pessoa_referencia_id, gc.child_id, 'NETO','AVO','dedutivel',
      jsonb_build_array(jsonb_build_object('regra','duas_parentalidades_confirmadas','evidencias',jsonb_build_array(p1.evidence_id,gc.evidence_id))), '[]'::jsonb,'[]'::jsonb
    from parent_of p1 join parent_of gc on gc.parent_id = p1.child_id
    where p1.parent_id = p_pessoa_referencia_id
    union
    select p_pessoa_referencia_id, sibling.child_id, 'IRMAO','IRMAO','dedutivel',
      jsonb_build_array(jsonb_build_object('regra','parentalidade_compartilhada','evidencia',p1.evidence_id)), '[]'::jsonb,'[]'::jsonb
    from parent_of p1 join parent_of sibling on sibling.parent_id = p1.parent_id
    where p1.child_id = p_pessoa_referencia_id and sibling.child_id <> p_pessoa_referencia_id
    union
    select p_pessoa_referencia_id, uncle.sibling_id, 'TIO','SOBRINHO','dedutivel',
      jsonb_build_array(jsonb_build_object('regra','irmao_do_progenitor','evidencias',jsonb_build_array(p1.evidence_id,uncle.evidence_id))), '[]'::jsonb,'[]'::jsonb
    from parent_of p1 join sibling_of uncle on uncle.pessoa_id = p1.parent_id
    where p1.child_id = p_pessoa_referencia_id and uncle.sibling_id <> p_pessoa_referencia_id
    union
    select p_pessoa_referencia_id, cousin.child_id, 'PRIMO','PRIMO','dedutivel',
      jsonb_build_array(jsonb_build_object('regra','filho_do_irmao_do_progenitor','evidencias',jsonb_build_array(p1.evidence_id,uncle.evidence_id,cousin.evidence_id))), '[]'::jsonb,'[]'::jsonb
    from parent_of p1 join sibling_of uncle on uncle.pessoa_id = p1.parent_id join parent_of cousin on cousin.parent_id = uncle.sibling_id
    where p1.child_id = p_pessoa_referencia_id and cousin.child_id <> p_pessoa_referencia_id
    union
    select p_pessoa_referencia_id, parent.parent_id, 'SOGRO','GENRO','possivel',
      jsonb_build_array(jsonb_build_object('regra','progenitor_do_conjuge','evidencias',jsonb_build_array(sp.evidence_id,parent.evidence_id))),
      jsonb_build_array('Afinidade não implica parentalidade entre o casal.'), '[]'::jsonb
    from spouse_of sp join parent_of parent on parent.child_id = sp.spouse_id
    where sp.pessoa_id = p_pessoa_referencia_id
    union
    select p_pessoa_referencia_id, sp.spouse_id, 'GENRO','SOGRO','possivel',
      jsonb_build_array(jsonb_build_object('regra','conjuge_do_descendente','evidencias',jsonb_build_array(parent.evidence_id,sp.evidence_id))),
      jsonb_build_array('O gênero do cônjuge não foi inferido.'), jsonb_build_array('GENRO','NORA')
    from parent_of parent join spouse_of sp on sp.pessoa_id = parent.child_id
    where parent.parent_id = p_pessoa_referencia_id
    union
    select p_pessoa_referencia_id, sibling.sibling_id, 'CUNHADO','CUNHADO','possivel',
      jsonb_build_array(jsonb_build_object('regra','irmao_do_conjuge','evidencias',jsonb_build_array(sp.evidence_id,sibling.evidence_id))),
      jsonb_build_array('Afinidade não implica parentesco consanguíneo.'), '[]'::jsonb
    from spouse_of sp join sibling_of sibling on sibling.pessoa_id = sp.spouse_id
    where sp.pessoa_id = p_pessoa_referencia_id
    union
    select p_pessoa_referencia_id, sp.spouse_id, 'PADRASTO','ENTEADO','possivel',
      jsonb_build_array(jsonb_build_object('regra','conjuge_do_progenitor','evidencias',jsonb_build_array(parent.evidence_id,sp.evidence_id))),
      jsonb_build_array('Não é possível inferir gênero; PADRASTO e MADRASTA são alternativas.'), jsonb_build_array('PADRASTO','MADRASTA')
    from parent_of parent join spouse_of sp on sp.pessoa_id = parent.parent_id
    where parent.child_id = p_pessoa_referencia_id
    union
    select p_pessoa_referencia_id, sp.spouse_id, 'MADRASTA','ENTEADO','possivel',
      jsonb_build_array(jsonb_build_object('regra','conjuge_do_progenitor','evidencias',jsonb_build_array(parent.evidence_id,sp.evidence_id))),
      jsonb_build_array('Não é possível inferir gênero; PADRASTO e MADRASTA são alternativas.'), jsonb_build_array('PADRASTO','MADRASTA')
    from parent_of parent join spouse_of sp on sp.pessoa_id = parent.parent_id
    where parent.child_id = p_pessoa_referencia_id
    union
    select p_pessoa_referencia_id, child.child_id, 'ENTEADO','PADRASTO','possivel',
      jsonb_build_array(jsonb_build_object('regra','filho_do_conjuge','evidencias',jsonb_build_array(sp.evidence_id,child.evidence_id))),
      jsonb_build_array('A relação de afinidade precisa ser confirmada explicitamente.'), '[]'::jsonb
    from spouse_of sp join parent_of child on child.parent_id = sp.spouse_id
    where sp.pessoa_id = p_pessoa_referencia_id
  ),
  eligible as (
    select distinct c.*
    from candidates c
    where c.candidate_id <> c.reference_id
      and public.r219_pessoa_pode_administrar_relacionamento(c.candidate_id)
      and not exists (
        select 1 from public.pessoas_relacionamentos r
        where (r.pessoa_a_id = c.reference_id and r.pessoa_b_id = c.candidate_id)
           or (r.pessoa_a_id = c.candidate_id and r.pessoa_b_id = c.reference_id)
      )
      and public.r219_validar_ciclo_genealogico(c.reference_id, c.candidate_id, c.tipo)
  )
  insert into public.pessoas_relacionamento_sugestoes(
    pessoa_referencia_id,pessoa_candidata_id,tipo_sugerido,tipo_inverso,
    relacao_referencia_para_candidata,relacao_candidata_para_referencia,
    natureza,fundamentacao,evidencias,ambiguidades,alternativas,criado_por_id,atualizado_em
  )
  select e.reference_id,e.candidate_id,e.tipo,e.inverso,t.rotulo_a_para_b,t.rotulo_b_para_a,
    e.natureza,format('%s pode ser %s de %s porque os vínculos confirmados sustentam esta possibilidade.',candidate.nome,t.rotulo_b_para_a,reference.nome),
    e.evidencias,e.ambiguidades,e.alternativas,actor,now()
  from eligible e
  join public.pessoas reference on reference.id=e.reference_id
  join public.pessoas candidate on candidate.id=e.candidate_id
  join public.tipos_relacionamento t on t.id=e.tipo and t.ativo=true
  on conflict (pessoa_referencia_id,pessoa_candidata_id,tipo_sugerido) where estado='pendente'
  do update set tipo_inverso=excluded.tipo_inverso,relacao_referencia_para_candidata=excluded.relacao_referencia_para_candidata,
    relacao_candidata_para_referencia=excluded.relacao_candidata_para_referencia,natureza=excluded.natureza,
    fundamentacao=excluded.fundamentacao,evidencias=excluded.evidencias,ambiguidades=excluded.ambiguidades,
    alternativas=excluded.alternativas,atualizado_em=now();

  return query select s.* from public.pessoas_relacionamento_sugestoes s
  where s.pessoa_referencia_id=p_pessoa_referencia_id and s.estado='pendente' and s.criado_por_id=actor
  order by s.natureza,s.tipo_sugerido,s.pessoa_candidata_id;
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
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  if p_sugestao_ids is null or cardinality(p_sugestao_ids)=0 then raise exception 'relationship_suggestion_required'; end if;
  select count(*) into requested_count from unnest(p_sugestao_ids);
  select count(*) into available_count from public.pessoas_relacionamento_sugestoes s
  where s.id=any(p_sugestao_ids) and s.estado='pendente' and s.criado_por_id=actor
    and public.r219_pessoa_pode_administrar_relacionamento(s.pessoa_referencia_id)
    and public.r219_pessoa_pode_administrar_relacionamento(s.pessoa_candidata_id);
  if available_count<>requested_count then raise exception 'relationship_suggestion_revalidation_failed' using errcode='42501'; end if;
  select exists(select 1 from public.pessoas_relacionamento_sugestoes s where s.id=any(p_sugestao_ids)
    group by s.pessoa_referencia_id,s.pessoa_candidata_id having count(*)>1) into duplicate_pair;
  if duplicate_pair then raise exception 'relationship_suggestion_alternatives_conflict'; end if;
  if exists(select 1 from public.pessoas_relacionamento_sugestoes s join public.pessoas_relacionamentos r on
    (r.pessoa_a_id=s.pessoa_referencia_id and r.pessoa_b_id=s.pessoa_candidata_id) or
    (r.pessoa_a_id=s.pessoa_candidata_id and r.pessoa_b_id=s.pessoa_referencia_id) where s.id=any(p_sugestao_ids)) then
    raise exception 'relationship_already_exists';
  end if;
  for row_suggestion in select s.* from public.pessoas_relacionamento_sugestoes s where s.id=any(p_sugestao_ids) order by s.id for update loop
    if not public.r219_validar_ciclo_genealogico(row_suggestion.pessoa_referencia_id,row_suggestion.pessoa_candidata_id,row_suggestion.tipo_sugerido) then
      raise exception 'genealogical_cycle_invalid';
    end if;
    perform public.criar_pessoas_relacionamento_transacional(
      row_suggestion.pessoa_referencia_id,row_suggestion.pessoa_candidata_id,row_suggestion.tipo_sugerido,
      row_suggestion.tipo_inverso,row_suggestion.relacao_referencia_para_candidata,
      row_suggestion.relacao_candidata_para_referencia,true,'sugestao_genealogica:'||row_suggestion.id,null,null
    );
    update public.pessoas_relacionamento_sugestoes set estado='confirmada',confirmado_por_id=actor,confirmado_em=now(),atualizado_em=now() where id=row_suggestion.id;
    created:=created||jsonb_build_array(row_suggestion.id);
  end loop;
  return jsonb_build_object('confirmadas',created,'quantidade',requested_count);
end;
$$;

grant execute on function public.r219_validar_ciclo_genealogico(bigint,bigint,text) to authenticated, service_role;
grant execute on function public.listar_sugestoes_genealogicas(bigint) to authenticated, service_role;
grant execute on function public.confirmar_sugestoes_genealogicas(bigint[]) to authenticated, service_role;

commit;
