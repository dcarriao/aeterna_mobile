begin;

create or replace function public.r212_relacionamentos_parentais_normalizados()
returns table(
  pessoa_parent_id bigint,
  pessoa_child_id bigint,
  evidencia_id bigint,
  tipo_origem text,
  natureza_vinculo text,
  estado_normalizacao text
)
language sql
security definer
stable
set search_path = public, pg_temp
as $$
  with labeled as (
    select r.id,r.pessoa_a_id,r.pessoa_b_id,r.tipo,r.relacao_a_para_b,
      translate(lower(coalesce(r.relacao_a_para_b,'')),'áàâãäéêëíìîïóôõöúùûüç','aaaaaeeeiiiioooouuuuc') label_a
    from public.pessoas_relacionamentos r
    where r.confirmado=true
  ),
  roles as (
    select l.*,
      case
        when l.label_a like '%padrast%' or l.label_a like '%madrast%' or l.label_a like '%pai%' or l.label_a like '%mae%' then 'parent'
        when l.label_a like '%filh%' or l.label_a like '%entead%' then 'child'
        when l.tipo in ('PAI','MAE','PADRASTO','MADRASTA') then 'child'
        when l.tipo in ('FILHO','FILHA','ENTEADO') then 'parent'
        else null
      end as role_a,
      case when l.tipo in ('PADRASTO','MADRASTA','ENTEADO') then 'afinidade' else 'parental' end as kind,
      case when l.tipo in ('PAI','MAE','PADRASTO','MADRASTA') then 'child' when l.tipo in ('FILHO','FILHA','ENTEADO') then 'parent' else null end as type_role_a
    from labeled l
  ),
  edges as (
    select case when role_a='parent' then pessoa_a_id else pessoa_b_id end parent_id,
      case when role_a='parent' then pessoa_b_id else pessoa_a_id end child_id,
      id,tipo,kind,
      case when role_a is not null and type_role_a is not null and role_a<>type_role_a then 'papel_explicito_prevalece_tipo_inconsistente' else 'consistente' end status
    from roles where role_a is not null
  )
  select distinct on (parent_id,child_id)
    parent_id,child_id,id,tipo,kind,status
  from edges
  order by parent_id,child_id,(status='consistente') desc,id;
$$;

create or replace function public.r219_validar_ciclo_genealogico(p_referencia_id bigint,p_candidata_id bigint,p_tipo text)
returns boolean language sql security definer set search_path=public,pg_temp
as $$
  with recursive descendants(id) as (
    select case when p_tipo in ('PAI','MAE','AVO','BISAVO','PADRASTO','MADRASTA') then p_referencia_id else p_candidata_id end
    union
    select n.pessoa_child_id from descendants d join public.r212_relacionamentos_parentais_normalizados() n on n.pessoa_parent_id=d.id and n.natureza_vinculo='parental'
  )
  select not exists(select 1 from descendants where id=case when p_tipo in ('PAI','MAE','AVO','BISAVO','PADRASTO','MADRASTA') then p_candidata_id else p_referencia_id end);
$$;

create or replace function public.obter_mapa_familiar_expansao(
  p_pessoa_referencia_id bigint default null,
  p_direcao text default 'ambas',
  p_profundidade integer default 2,
  p_limite integer default 100
)
returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  actor bigint:=public.pessoa_autenticada_id(); reference_id bigint:=coalesce(p_pessoa_referencia_id,actor);
  direction text:=lower(trim(coalesce(p_direcao,'ambas'))); depth_limit integer:=greatest(0,least(coalesce(p_profundidade,2),6)); node_limit integer:=greatest(1,least(coalesce(p_limite,100),300)); result jsonb;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  if direction not in ('ascendentes','descendentes','ambas') then raise exception 'invalid_family_map_direction'; end if;
  if not public.r219_pessoa_pode_administrar_relacionamento(reference_id) then raise exception 'family_graph_authorization_required' using errcode='42501'; end if;
  with recursive all_edges as (select * from public.r212_relacionamentos_parentais_normalizados()),
  parent_edges as (select * from all_edges where natureza_vinculo='parental'),
  affinity_edges as (select * from all_edges where natureza_vinculo='afinidade'),
  ancestors(id,generation) as (
    select reference_id,0 union select e.pessoa_parent_id,a.generation-1 from ancestors a join parent_edges e on e.pessoa_child_id=a.id where a.generation>-depth_limit
  ),
  descendants(id,generation) as (
    select reference_id,0 union select e.pessoa_child_id,d.generation+1 from descendants d join parent_edges e on e.pessoa_parent_id=d.id where d.generation<depth_limit
  ),
  selected as (
    select id,generation from ancestors where direction in ('ascendentes','ambas') union select id,generation from descendants where direction in ('descendentes','ambas')
  ),
  spouse_edges as (
    select case when r.pessoa_a_id=r.pessoa_b_id then null else r.pessoa_a_id end pessoa_a_id,r.pessoa_b_id
    from public.pessoas_relacionamentos r where r.confirmado=true and r.tipo in ('CONJUGE','COMPANHEIRO') and r.pessoa_a_id<>r.pessoa_b_id
  ),
  family_selected as (
    select id,generation from selected
    union select e.pessoa_child_id,x.generation+1 from selected x join parent_edges e on e.pessoa_parent_id=x.id
    union select case when s.pessoa_a_id=x.id then s.pessoa_b_id else s.pessoa_a_id end,x.generation from selected x join spouse_edges s on s.pessoa_a_id=x.id or s.pessoa_b_id=x.id
    union select e.pessoa_child_id,x.generation+1 from selected x join spouse_edges s on s.pessoa_a_id=x.id or s.pessoa_b_id=x.id join parent_edges e on e.pessoa_parent_id=case when s.pessoa_a_id=x.id then s.pessoa_b_id else s.pessoa_a_id end
    union select e.pessoa_child_id,x.generation+1 from selected x join spouse_edges s on s.pessoa_a_id=x.id or s.pessoa_b_id=x.id join affinity_edges e on e.pessoa_parent_id=case when s.pessoa_a_id=x.id then s.pessoa_b_id else s.pessoa_a_id end
  ),
  node_rows as (
    select distinct on (s.id) s.id,s.generation,p.nome,p.sobrenome,p.tipo,p.falecido,p.situacao,p.foto_perfil from family_selected s join public.pessoas p on p.id=s.id where p.tipo='humano' and public.r219_pessoa_pode_administrar_relacionamento(p.id) order by s.id,abs(s.generation),s.generation
  ),
  limited_nodes as (select * from node_rows order by generation,nome,id limit node_limit),
  node_ids as (select id from limited_nodes),
  relation_rows as (
    select r.id,r.pessoa_a_id,r.pessoa_b_id,r.tipo,r.relacao_a_para_b,r.relacao_b_para_a,r.confirmado from public.pessoas_relacionamentos r join node_ids a on a.id=r.pessoa_a_id join node_ids b on b.id=r.pessoa_b_id where r.confirmado=true and r.tipo not in ('AMIGO','CONHECIDO','OUTRO','TUTOR','PET_DE')
  ),
  nuclei as (
    select n.id pessoa_id,
      coalesce((select jsonb_agg(distinct case when r.pessoa_a_id=n.id then r.pessoa_b_id else r.pessoa_a_id end order by case when r.pessoa_a_id=n.id then r.pessoa_b_id else r.pessoa_a_id end) from public.pessoas_relacionamentos r join node_ids x on x.id=case when r.pessoa_a_id=n.id then r.pessoa_b_id else r.pessoa_a_id end where (r.pessoa_a_id=n.id or r.pessoa_b_id=n.id) and r.confirmado=true and r.tipo in ('CONJUGE','COMPANHEIRO')),'[]'::jsonb) conjuges,
      coalesce((select jsonb_agg(distinct e.pessoa_child_id order by e.pessoa_child_id) from parent_edges e join node_ids x on x.id=e.pessoa_child_id where e.pessoa_parent_id=n.id),'[]'::jsonb) filhos,
      coalesce((select jsonb_agg(distinct e.pessoa_child_id order by e.pessoa_child_id) from affinity_edges e join node_ids x on x.id=e.pessoa_child_id where e.pessoa_parent_id=n.id),'[]'::jsonb) enteados
    from limited_nodes n
  ),
  pets as (
    select coalesce(jsonb_agg(x.value order by x.nome,x.id),'[]'::jsonb) value from (
      select distinct on (pet.id) pet.id,pet.nome,jsonb_build_object('id',pet.id,'nome',pet.nome,'especie',pet.especie,'raca',pet.raca,'falecido',pet.falecido,'pessoa_tutor_id',case when r.pessoa_a_id=pet.id then r.pessoa_b_id else r.pessoa_a_id end,'tipo',r.tipo) value
      from public.pessoas pet join public.pessoas_relacionamentos r on r.pessoa_a_id=pet.id or r.pessoa_b_id=pet.id join node_ids h on h.id=case when r.pessoa_a_id=pet.id then r.pessoa_b_id else r.pessoa_a_id end where pet.tipo='pet' and r.confirmado=true and r.tipo in ('TUTOR','PET_DE') order by pet.id,r.id
    ) x
  )
  select jsonb_build_object('version',2,'pessoa_referencia_id',reference_id,'direcao',direction,'profundidade',depth_limit,
    'pessoas',coalesce((select jsonb_agg(jsonb_build_object('id',n.id,'nome',n.nome,'sobrenome',n.sobrenome,'tipo',n.tipo,'falecido',n.falecido,'situacao',n.situacao,'foto_perfil',n.foto_perfil,'geracao',n.generation) order by n.generation,n.nome,n.id) from limited_nodes n),'[]'::jsonb),
    'relacionamentos',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'pessoa_a_id',r.pessoa_a_id,'pessoa_b_id',r.pessoa_b_id,'tipo',r.tipo,'relacao_a_para_b',r.relacao_a_para_b,'relacao_b_para_a',r.relacao_b_para_a,'confirmado',r.confirmado) order by r.id) from relation_rows r),'[]'::jsonb),
    'parentalidade_normalizada',coalesce((select jsonb_agg(jsonb_build_object('pessoa_parent_id',e.pessoa_parent_id,'pessoa_child_id',e.pessoa_child_id,'evidencia_id',e.evidencia_id,'tipo_origem',e.tipo_origem,'natureza_vinculo',e.natureza_vinculo,'estado_normalizacao',e.estado_normalizacao) order by e.pessoa_parent_id,e.pessoa_child_id) from all_edges e),'[]'::jsonb),
    'nucleos',coalesce((select jsonb_agg(jsonb_build_object('pessoa_id',n.pessoa_id,'conjuges',n.conjuges,'filhos',n.filhos,'enteados',n.enteados) order by n.pessoa_id) from nuclei n),'[]'::jsonb),
    'pets',(select value from pets),'expansao',jsonb_build_object('pode_expandir_ascendentes',exists(select 1 from ancestors a join parent_edges e on e.pessoa_child_id=a.id where a.generation=-depth_limit),'pode_expandir_descendentes',exists(select 1 from descendants d join parent_edges e on e.pessoa_parent_id=d.id where d.generation=depth_limit))) into result;
  return result;
end;
$$;

create or replace function public.listar_sugestoes_genealogicas(p_pessoa_referencia_id bigint)
returns setof public.pessoas_relacionamento_sugestoes language plpgsql security definer set search_path=public,pg_temp
as $$
declare actor bigint:=public.pessoa_autenticada_id();
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  if not public.r219_pessoa_pode_administrar_relacionamento(p_pessoa_referencia_id) then raise exception 'relationship_suggestion_authorization_required' using errcode='42501'; end if;
  with parent_of as (select pessoa_parent_id parent_id,pessoa_child_id child_id,evidencia_id from public.r212_relacionamentos_parentais_normalizados() where natureza_vinculo='parental'),
  sibling_of as (select r.pessoa_a_id pessoa_id,r.pessoa_b_id sibling_id,r.id evidence_id from public.pessoas_relacionamentos r where r.confirmado=true and r.tipo='IRMAO'),
  spouse_of as (select r.pessoa_a_id pessoa_id,r.pessoa_b_id spouse_id,r.id evidence_id from public.pessoas_relacionamentos r where r.confirmado=true and r.tipo in ('CONJUGE','COMPANHEIRO')),
  uncle_of as (
    select r.pessoa_a_id uncle_id,r.pessoa_b_id niece_id,r.id evidence_id from public.pessoas_relacionamentos r where r.confirmado=true and r.tipo='TIO' and translate(lower(coalesce(r.relacao_a_para_b,'')),'áàâãäéêëíìîïóôõöúùûüç','aaaaaeeeiiiioooouuuuc') like '%tio%'
    union
    select r.pessoa_b_id,r.pessoa_a_id,r.id from public.pessoas_relacionamentos r where r.confirmado=true and r.tipo='SOBRINHO' and translate(lower(coalesce(r.relacao_a_para_b,'')),'áàâãäéêëíìîïóôõöúùûüç','aaaaaeeeiiiioooouuuuc') like '%sobrinh%'
  ),
  candidates as (
    select p_pessoa_referencia_id reference_id,gp.parent_id candidate_id,'AVO' tipo,'NETO' inverso,'dedutivel' natureza,jsonb_build_array(jsonb_build_object('regra','duas_parentalidades_confirmadas','evidencias',jsonb_build_array(p1.evidencia_id,gp.evidencia_id))) evidencias,jsonb_build_array('A ascendência paterna ou materna ainda não pode ser distinguida.') ambiguidades,jsonb_build_array('ascendencia_paterna','ascendencia_materna') alternativas from parent_of p1 join parent_of gp on gp.child_id=p1.parent_id where p1.child_id=p_pessoa_referencia_id
    union select p_pessoa_referencia_id,gc.child_id,'NETO','AVO','dedutivel',jsonb_build_array(jsonb_build_object('regra','duas_parentalidades_confirmadas','evidencias',jsonb_build_array(p1.evidencia_id,gc.evidencia_id))),'[]'::jsonb,'[]'::jsonb from parent_of p1 join parent_of gc on gc.parent_id=p1.child_id where p1.parent_id=p_pessoa_referencia_id
    union select p_pessoa_referencia_id,sibling.child_id,'IRMAO','IRMAO','dedutivel',jsonb_build_array(jsonb_build_object('regra','parentalidade_compartilhada','evidencia',p1.evidencia_id)),'[]'::jsonb,'[]'::jsonb from parent_of p1 join parent_of sibling on sibling.parent_id=p1.parent_id where p1.child_id=p_pessoa_referencia_id and sibling.child_id<>p_pessoa_referencia_id
    union select p_pessoa_referencia_id,uncle.sibling_id,'TIO','SOBRINHO','dedutivel',jsonb_build_array(jsonb_build_object('regra','irmao_do_progenitor','evidencias',jsonb_build_array(p1.evidencia_id,uncle.evidence_id))),'[]'::jsonb,'[]'::jsonb from parent_of p1 join sibling_of uncle on uncle.pessoa_id=p1.parent_id where p1.child_id=p_pessoa_referencia_id and uncle.sibling_id<>p_pessoa_referencia_id
    union select p_pessoa_referencia_id,cousin.child_id,'PRIMO','PRIMO','dedutivel',jsonb_build_array(jsonb_build_object('regra','filho_do_irmao_do_progenitor','evidencias',jsonb_build_array(p1.evidencia_id,uncle.evidence_id,cousin.evidencia_id))),'[]'::jsonb,'[]'::jsonb from parent_of p1 join sibling_of uncle on uncle.pessoa_id=p1.parent_id join parent_of cousin on cousin.parent_id=uncle.sibling_id where p1.child_id=p_pessoa_referencia_id and cousin.child_id<>p_pessoa_referencia_id
    union select p_pessoa_referencia_id,parent.parent_id,'SOGRO','GENRO','possivel',jsonb_build_array(jsonb_build_object('regra','progenitor_do_conjuge','evidencias',jsonb_build_array(sp.evidence_id,parent.evidencia_id))),jsonb_build_array('Afinidade não implica parentalidade.'),'[]'::jsonb from spouse_of sp join parent_of parent on parent.child_id=sp.spouse_id where sp.pessoa_id=p_pessoa_referencia_id
    union select p_pessoa_referencia_id,sp.spouse_id,'GENRO','SOGRO','possivel',jsonb_build_array(jsonb_build_object('regra','conjuge_do_descendente','evidencias',jsonb_build_array(parent.evidencia_id,sp.evidence_id))),jsonb_build_array('O gênero do cônjuge não foi inferido.'),jsonb_build_array('GENRO','NORA') from parent_of parent join spouse_of sp on sp.pessoa_id=parent.child_id where parent.parent_id=p_pessoa_referencia_id
    union select p_pessoa_referencia_id,sibling.sibling_id,'CUNHADO','CUNHADO','possivel',jsonb_build_array(jsonb_build_object('regra','irmao_do_conjuge','evidencias',jsonb_build_array(sp.evidence_id,sibling.evidence_id))),jsonb_build_array('Afinidade não implica consanguinidade.'),'[]'::jsonb from spouse_of sp join sibling_of sibling on sibling.pessoa_id=sp.spouse_id where sp.pessoa_id=p_pessoa_referencia_id
    union select p_pessoa_referencia_id,sp.spouse_id,'PADRASTO','ENTEADO','possivel',jsonb_build_array(jsonb_build_object('regra','conjuge_do_progenitor','evidencias',jsonb_build_array(parent.evidencia_id,sp.evidence_id))),jsonb_build_array('PADRASTO e MADRASTA são alternativas.'),jsonb_build_array('PADRASTO','MADRASTA') from parent_of parent join spouse_of sp on sp.pessoa_id=parent.parent_id where parent.child_id=p_pessoa_referencia_id
    union select p_pessoa_referencia_id,child.child_id,'ENTEADO','PADRASTO','possivel',jsonb_build_array(jsonb_build_object('regra','filho_do_conjuge','evidencias',jsonb_build_array(sp.evidence_id,child.evidencia_id))),jsonb_build_array('A afinidade precisa de confirmação explícita.'),'[]'::jsonb from spouse_of sp join parent_of child on child.parent_id=sp.spouse_id where sp.pessoa_id=p_pessoa_referencia_id
    union select p_pessoa_referencia_id,s.sibling_id,'PAI','FILHO','possivel',jsonb_build_array(jsonb_build_object('regra','irmao_do_tio_pode_ser_progenitor','evidencias',jsonb_build_array(u.evidence_id,s.evidence_id))),jsonb_build_array('Hipótese condicional: o irmão do tio ainda precisa ser confirmado como progenitor.'),jsonb_build_array('PAI','MAE','TIO') from uncle_of u join sibling_of s on s.pessoa_id=u.uncle_id where u.niece_id=p_pessoa_referencia_id and s.sibling_id<>p_pessoa_referencia_id
    union select p_pessoa_referencia_id,s.sibling_id,'MAE','FILHO','possivel',jsonb_build_array(jsonb_build_object('regra','irmao_do_tio_pode_ser_progenitor','evidencias',jsonb_build_array(u.evidence_id,s.evidence_id))),jsonb_build_array('Hipótese condicional: o irmão do tio ainda precisa ser confirmado como progenitor.'),jsonb_build_array('PAI','MAE','TIO') from uncle_of u join sibling_of s on s.pessoa_id=u.uncle_id where u.niece_id=p_pessoa_referencia_id and s.sibling_id<>p_pessoa_referencia_id
    union select p_pessoa_referencia_id,p.parent_id,'AVO','NETO','possivel',jsonb_build_array(jsonb_build_object('regra','progenitor_do_tio_pode_ser_avo','evidencias',jsonb_build_array(u.evidence_id,p.evidencia_id))),jsonb_build_array('Hipótese condicional derivada do tio confirmado.'),'[]'::jsonb from uncle_of u join parent_of p on p.child_id=u.uncle_id where u.niece_id=p_pessoa_referencia_id
    union select p_pessoa_referencia_id,c.child_id,'PRIMO','PRIMO','possivel',jsonb_build_array(jsonb_build_object('regra','filho_do_tio_pode_ser_primo','evidencias',jsonb_build_array(u.evidence_id,c.evidencia_id))),jsonb_build_array('Hipótese condicional derivada do tio confirmado.'),'[]'::jsonb from uncle_of u join parent_of c on c.parent_id=u.uncle_id where u.niece_id=p_pessoa_referencia_id and c.child_id<>p_pessoa_referencia_id
    union select p_pessoa_referencia_id,sp.spouse_id,'TIO','SOBRINHO','possivel',jsonb_build_array(jsonb_build_object('regra','conjuge_do_tio_pode_ser_tia_por_afinidade','evidencias',jsonb_build_array(u.evidence_id,sp.evidence_id))),jsonb_build_array('Afinidade não implica consanguinidade.'),'[]'::jsonb from uncle_of u join spouse_of sp on sp.pessoa_id=u.uncle_id where u.niece_id=p_pessoa_referencia_id
  ),
  eligible as (
    select distinct on (c.reference_id,c.candidate_id,c.tipo) c.* from candidates c where c.candidate_id<>c.reference_id and public.r219_pessoa_pode_administrar_relacionamento(c.candidate_id)
      and not exists(select 1 from public.pessoas_relacionamentos r where (r.pessoa_a_id=c.reference_id and r.pessoa_b_id=c.candidate_id) or (r.pessoa_a_id=c.candidate_id and r.pessoa_b_id=c.reference_id))
      and public.r219_validar_ciclo_genealogico(c.reference_id,c.candidate_id,c.tipo)
    order by c.reference_id,c.candidate_id,c.tipo
  )
  insert into public.pessoas_relacionamento_sugestoes(pessoa_referencia_id,pessoa_candidata_id,tipo_sugerido,tipo_inverso,relacao_referencia_para_candidata,relacao_candidata_para_referencia,natureza,fundamentacao,evidencias,ambiguidades,alternativas,criado_por_id,atualizado_em)
  select e.reference_id,e.candidate_id,e.tipo,e.inverso,t.rotulo_a_para_b,t.rotulo_b_para_a,e.natureza,format('%s pode ser %s de %s porque os vínculos confirmados sustentam esta possibilidade.',candidate.nome,t.rotulo_b_para_a,reference.nome),e.evidencias,e.ambiguidades,e.alternativas,actor,now()
  from eligible e join public.pessoas reference on reference.id=e.reference_id join public.pessoas candidate on candidate.id=e.candidate_id join public.tipos_relacionamento t on t.id=e.tipo and t.ativo=true
  on conflict (pessoa_referencia_id,pessoa_candidata_id,tipo_sugerido) where estado='pendente' do update set tipo_inverso=excluded.tipo_inverso,relacao_referencia_para_candidata=excluded.relacao_referencia_para_candidata,relacao_candidata_para_referencia=excluded.relacao_candidata_para_referencia,natureza=excluded.natureza,fundamentacao=excluded.fundamentacao,evidencias=excluded.evidencias,ambiguidades=excluded.ambiguidades,alternativas=excluded.alternativas,atualizado_em=now();
  return query select s.* from public.pessoas_relacionamento_sugestoes s where s.pessoa_referencia_id=p_pessoa_referencia_id and s.estado='pendente' and s.criado_por_id=actor order by s.natureza,s.tipo_sugerido,s.pessoa_candidata_id;
end;
$$;

revoke all on function public.r212_relacionamentos_parentais_normalizados() from public,anon,authenticated;
grant execute on function public.r212_relacionamentos_parentais_normalizados() to service_role;
grant execute on function public.obter_mapa_familiar_expansao(bigint,text,integer,integer),public.listar_sugestoes_genealogicas(bigint),public.r219_validar_ciclo_genealogico(bigint,bigint,text) to authenticated,service_role;

commit;
