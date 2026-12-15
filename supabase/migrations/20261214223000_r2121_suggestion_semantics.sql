begin;

alter table public.pessoas_relacionamento_sugestoes
  add column if not exists grupo_incompatibilidade text,
  add column if not exists condicoes jsonb not null default '[]'::jsonb,
  add column if not exists elegivel_confirmacao boolean not null default true;

do $$
declare source text;
begin
  select pg_get_functiondef(oid) into source
  from pg_proc
  where proname='listar_sugestoes_genealogicas'
    and pg_get_function_identity_arguments(oid)='p_pessoa_referencia_id bigint';

  source := replace(source,
    'e.tipo,e.inverso,t.rotulo_a_para_b,t.rotulo_b_para_a,e.natureza',
    'e.tipo,e.inverso,t.rotulo_b_para_a,t.rotulo_a_para_b,e.natureza');
  source := replace(source,
    'candidate.nome,t.rotulo_b_para_a,reference.nome',
    'candidate.nome,t.rotulo_a_para_b,reference.nome');
  if strpos(source,'irmao_do_tio_pode_ser_tio_por_afinidade_ou_colateralidade')=0 then
  source := regexp_replace(source,
    E'\\s+\\),\\s+eligible as \\(',
    $patch$    union
    select p_pessoa_referencia_id,s.sibling_id,'TIO','SOBRINHO','possivel',
      jsonb_build_array(jsonb_build_object('regra','irmao_do_tio_pode_ser_tio_por_afinidade_ou_colateralidade','evidencias',jsonb_build_array(u.evidence_id,s.evidence_id))),
      jsonb_build_array('O vínculo de tio é uma hipótese e não implica consanguinidade.'),
      jsonb_build_array('TIO')
    from uncle_of u join sibling_of s on s.pessoa_id=u.uncle_id
    where u.niece_id=p_pessoa_referencia_id and s.sibling_id<>p_pessoa_referencia_id
  ),
  eligible as ($patch$, 'n');
  end if;
  if strpos(source,'old.evidencias=c.evidencias')=0 then
  source := replace(source,
    'and public.r219_validar_ciclo_genealogico(c.reference_id,c.candidate_id,c.tipo)',
    $patch$and not exists (
      select 1 from public.pessoas_relacionamento_sugestoes old
      where old.pessoa_referencia_id=c.reference_id
        and old.pessoa_candidata_id=c.candidate_id
        and old.tipo_sugerido=c.tipo
        and old.estado='descartada'
        and old.evidencias=c.evidencias
    )
      and public.r219_validar_ciclo_genealogico(c.reference_id,c.candidate_id,c.tipo)$patch$);
  end if;
  source := replace(source,
    $old$  update public.pessoas_relacionamento_sugestoes s
  set grupo_incompatibilidade=case when s.tipo_sugerido in ('PAI','MAE','TIO') then 'colateral:'||s.pessoa_referencia_id::text||':'||s.pessoa_candidata_id::text else null end,
      condicoes=coalesce(s.ambiguidades,'[]'::jsonb)
  where s.pessoa_referencia_id=p_pessoa_referencia_id and s.estado='pendente' and s.criado_por_id=actor;
$old$,'');
  source := replace(source,
    $bad$from public.tipos_relacionamento t
  join public.pessoas candidate on candidate.id=s.pessoa_candidata_id
  join public.pessoas reference on reference.id=s.pessoa_referencia_id
  where t.id=s.tipo_sugerido and s.pessoa_referencia_id=p_pessoa_referencia_id and s.estado='pendente' and s.criado_por_id=actor;$bad$,
    $good$from public.tipos_relacionamento t, public.pessoas candidate, public.pessoas reference
  where t.id=s.tipo_sugerido and candidate.id=s.pessoa_candidata_id and reference.id=s.pessoa_referencia_id
    and s.pessoa_referencia_id=p_pessoa_referencia_id and s.estado='pendente' and s.criado_por_id=actor;$good$);
  if strpos(source,'relacao_referencia_para_candidata=t.rotulo_b_para_a')=0 then
  source := replace(source,
    '  return query select s.* from public.pessoas_relacionamento_sugestoes s',
    $update$  update public.pessoas_relacionamento_sugestoes s
  set relacao_referencia_para_candidata=t.rotulo_b_para_a,
      relacao_candidata_para_referencia=t.rotulo_a_para_b,
      fundamentacao=format('%s pode ser %s de %s porque os vínculos confirmados sustentam esta possibilidade.',candidate.nome,t.rotulo_a_para_b,reference.nome),
      grupo_incompatibilidade=case when s.tipo_sugerido in ('PAI','MAE','TIO') then 'colateral:'||s.pessoa_referencia_id::text||':'||s.pessoa_candidata_id::text else null end,
      condicoes=coalesce(s.ambiguidades,'[]'::jsonb)
  from public.tipos_relacionamento t, public.pessoas candidate, public.pessoas reference
  where t.id=s.tipo_sugerido and candidate.id=s.pessoa_candidata_id and reference.id=s.pessoa_referencia_id
    and s.pessoa_referencia_id=p_pessoa_referencia_id and s.estado='pendente' and s.criado_por_id=actor;
  return query select s.* from public.pessoas_relacionamento_sugestoes s$update$);
  end if;
  execute source;
end;
$$;

create or replace function public.confirmar_sugestoes_genealogicas(p_sugestao_ids bigint[])
returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  actor bigint:=public.pessoa_autenticada_id(); requested integer; pending_count integer; confirmed_count integer; duplicate_pair boolean; row_suggestion record; created jsonb:='[]'::jsonb;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  if p_sugestao_ids is null or cardinality(p_sugestao_ids)=0 then raise exception 'relationship_suggestion_required'; end if;
  select count(*) into requested from unnest(p_sugestao_ids);
  select count(*) into pending_count from public.pessoas_relacionamento_sugestoes s where s.id=any(p_sugestao_ids) and s.estado='pendente' and s.criado_por_id=actor and s.elegivel_confirmacao;
  select count(*) into confirmed_count from public.pessoas_relacionamento_sugestoes s where s.id=any(p_sugestao_ids) and s.estado='confirmada' and s.criado_por_id=actor;
  if pending_count=0 and confirmed_count=requested then return jsonb_build_object('confirmadas',to_jsonb(p_sugestao_ids),'quantidade',requested,'already_confirmed',true); end if;
  if pending_count+confirmed_count<>requested then raise exception 'relationship_suggestion_revalidation_failed' using errcode='42501'; end if;
  select exists(select 1 from public.pessoas_relacionamento_sugestoes s where s.id=any(p_sugestao_ids) and s.estado='pendente' group by s.pessoa_referencia_id,s.pessoa_candidata_id having count(*)>1) into duplicate_pair;
  if duplicate_pair then raise exception 'relationship_suggestion_alternatives_conflict'; end if;
  if exists(select 1 from public.pessoas_relacionamento_sugestoes s join public.pessoas_relacionamentos r on ((r.pessoa_a_id=s.pessoa_referencia_id and r.pessoa_b_id=s.pessoa_candidata_id) or (r.pessoa_a_id=s.pessoa_candidata_id and r.pessoa_b_id=s.pessoa_referencia_id)) where s.id=any(p_sugestao_ids) and s.estado='pendente') then raise exception 'relationship_already_exists'; end if;
  for row_suggestion in select s.* from public.pessoas_relacionamento_sugestoes s where s.id=any(p_sugestao_ids) and s.estado='pendente' order by s.id for update loop
    if not public.r219_validar_ciclo_genealogico(row_suggestion.pessoa_referencia_id,row_suggestion.pessoa_candidata_id,row_suggestion.tipo_sugerido) then raise exception 'genealogical_cycle_invalid'; end if;
    perform public.criar_pessoas_relacionamento_transacional(
      row_suggestion.pessoa_referencia_id,row_suggestion.pessoa_candidata_id,row_suggestion.tipo_sugerido,row_suggestion.tipo_inverso,
      t.rotulo_b_para_a,t.rotulo_a_para_b,true,'sugestao_genealogica:'||row_suggestion.id,null,null
    ) from public.tipos_relacionamento t where t.id=row_suggestion.tipo_sugerido;
    update public.pessoas_relacionamento_sugestoes set estado='confirmada',confirmado_por_id=actor,confirmado_em=now(),atualizado_em=now() where id=row_suggestion.id;
    update public.pessoas_relacionamento_sugestoes set estado='descartada',elegivel_confirmacao=false,atualizado_em=now() where pessoa_referencia_id=row_suggestion.pessoa_referencia_id and pessoa_candidata_id=row_suggestion.pessoa_candidata_id and id<>row_suggestion.id and estado='pendente';
    created:=created||jsonb_build_array(row_suggestion.id);
  end loop;
  return jsonb_build_object('confirmadas',created,'quantidade',requested,'already_confirmed',false);
end;
$$;

create or replace function public.descartar_sugestao_genealogica(p_sugestao_id bigint)
returns public.pessoas_relacionamento_sugestoes language plpgsql security definer set search_path=public,pg_temp
as $$
declare actor bigint:=public.pessoa_autenticada_id(); suggestion public.pessoas_relacionamento_sugestoes;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  update public.pessoas_relacionamento_sugestoes set estado='descartada',elegivel_confirmacao=false,atualizado_em=now() where id=p_sugestao_id and estado='pendente' and criado_por_id=actor returning * into suggestion;
  if not found then raise exception 'relationship_suggestion_not_found'; end if;
  return suggestion;
end;
$$;

grant execute on function public.confirmar_sugestoes_genealogicas(bigint[]),public.descartar_sugestao_genealogica(bigint) to authenticated,service_role;

commit;
