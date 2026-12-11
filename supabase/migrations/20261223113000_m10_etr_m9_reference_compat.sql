create or replace function public.etr_export_records(p_operation_id bigint,p_record_type text)
returns table(portable_id text,record_type text,ownership_scope text,payload jsonb)
language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.etr_export_operations; actor bigint;
begin
  select * into op from public.etr_export_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='running' for update;
  if not found then raise exception 'etr_export_operation_not_found' using errcode='42501'; end if;
  actor:=op.pessoa_id;
  if p_record_type='memory' then
    return query select public.etr_portable_id('memory',m.usuario_id,coalesce(m.titulo,'')||':'||coalesce(m.data_criacao::text,'')||':'||md5(m.conteudo)),'memory','owned',jsonb_build_object('portable_id',public.etr_portable_id('memory',m.usuario_id,coalesce(m.titulo,'')||':'||coalesce(m.data_criacao::text,'')||':'||md5(m.conteudo)),'record_type','memory','ownership_scope','owned','data',jsonb_build_object('title',m.titulo,'content',m.conteudo,'category',m.categoria,'created_at',m.data_criacao,'event_date',m.data_evento,'visibility',m.visibilidade)) from public.memorias m where m.usuario_id=actor and public.minor_content_access_allowed('memory',m.id,actor) and (op.mode='complete' or (op.mode='selected' and exists(select 1 from public.billing_preservation_selections ps where ps.case_id=op.preservation_case_id and ps.target_type='memory' and ps.target_id=m.id and ps.selected)) or (op.mode='preserved_excess' and not exists(select 1 from public.billing_preservation_selections ps where ps.case_id=op.preservation_case_id and ps.target_type='memory' and ps.target_id=m.id and ps.selected)));
  elsif p_record_type='person' then
    return query select public.etr_portable_id('person',p.id,coalesce(p.nome,'')||':'||coalesce(p.sobrenome,'')),'person',case when p.id=actor then 'owned' else 'person_reference' end,jsonb_build_object('portable_id',public.etr_portable_id('person',p.id,coalesce(p.nome,'')||':'||coalesce(p.sobrenome,'')),'record_type','person','ownership_scope',case when p.id=actor then 'owned' else 'person_reference' end,'data',jsonb_build_object('name',p.nome,'surname',p.sobrenome,'type',p.tipo,'birth_date',p.data_nascimento,'deceased',p.falecido,'death_date',p.data_falecimento,'species',p.especie,'breed',p.raca)) from public.pessoas p where p.id=actor or p.criado_por_id=actor;
  elsif p_record_type='relationship' then
    return query select public.etr_portable_id('relationship',actor,pr.id::text),'relationship','owned',jsonb_build_object('portable_id',public.etr_portable_id('relationship',actor,pr.id::text),'record_type','relationship','ownership_scope','owned','data',jsonb_build_object('type',pr.tipo,'from_person',public.etr_portable_id('person',pa.id,coalesce(pa.nome,'')||':'||coalesce(pa.sobrenome,'')),'to_person',public.etr_portable_id('person',pb.id,coalesce(pb.nome,'')||':'||coalesce(pb.sobrenome,'')),'label_a',pr.relacao_a_para_b,'label_b',pr.relacao_b_para_a)) from public.pessoas_relacionamentos pr join public.pessoas pa on pa.id=pr.pessoa_a_id join public.pessoas pb on pb.id=pr.pessoa_b_id where pr.usuario_id=actor;
  elsif p_record_type='memorial' then
    return query select public.etr_portable_id('memorial',m.usuario_id,m.id::text),'memorial','owned',jsonb_build_object('portable_id',public.etr_portable_id('memorial',m.usuario_id,m.id::text),'record_type','memorial','ownership_scope','owned','data',jsonb_build_object('name',m.nome,'biography',m.biografia,'birth_date',m.data_nascimento,'death_date',m.data_falecimento,'visibility',m.visibilidade)) from public.memoriais m where m.usuario_id=actor;
  elsif p_record_type='contribution' then
    return query select public.etr_portable_id('contribution',actor,c.id::text),'contribution','owned',jsonb_build_object('portable_id',public.etr_portable_id('contribution',actor,c.id::text),'record_type','contribution','ownership_scope','owned','data',jsonb_build_object('memory_id',coalesce((select public.etr_portable_id('memory',m.usuario_id,coalesce(m.titulo,'')||':'||coalesce(m.data_criacao::text,'')||':'||md5(m.conteudo)) from public.memorias m where m.id=c.conteudo_id),''),'memorial_id',coalesce((select public.etr_portable_id('memorial',x.usuario_id,x.id::text) from public.memoriais x where x.id=c.memorial_id),''),'type',c.tipo_contribuicao,'text',c.texto,'status',c.status)) from public.contribuicoes c where c.usuario_dono_id=actor;
  elsif p_record_type in ('narrative','timeline','external_reference') then
    return;
  else
    raise exception 'etr_export_record_type_invalid' using errcode='22023';
  end if;
end; $$;

revoke all on function public.etr_export_records(bigint,text) from public,anon;
grant execute on function public.etr_export_records(bigint,text) to authenticated,service_role;
