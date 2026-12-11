begin;

create table if not exists public.etr_export_operations (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  mode text not null,
  preservation_case_id bigint references public.billing_preservation_cases(id) on delete restrict,
  status text not null default 'running',
  item_count bigint not null default 0,
  byte_estimate bigint not null default 0,
  error_code text,
  created_at timestamptz not null default now(),
  finished_at timestamptz,
  canceled_at timestamptz,
  constraint etr_export_mode_ck check (mode in ('complete','selected','preserved_excess')),
  constraint etr_export_status_ck check (status in ('running','completed','canceled','failed'))
);

create index if not exists etr_export_operations_owner_idx
  on public.etr_export_operations(pessoa_id,created_at desc);

create or replace function public.etr_portable_id(p_type text,p_owner_id bigint,p_natural text)
returns text language sql immutable as $$
select 'etr_'||md5(coalesce(p_type,'')||':'||coalesce(p_owner_id::text,'')||':'||coalesce(p_natural,''));
$$;

create or replace function public.etr_start_export(p_mode text,p_case_id bigint default null)
returns public.etr_export_operations
language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.etr_export_operations; c public.billing_preservation_cases;
begin
  if actor is null or p_mode not in ('complete','selected','preserved_excess') then raise exception 'etr_export_invalid_mode' using errcode='22023'; end if;
  if p_mode in ('selected','preserved_excess') then
    select * into c from public.billing_preservation_cases c0 where c0.id=p_case_id and c0.status in ('open','selection_required') and exists(select 1 from public.billing_space_members sm where sm.space_id=c0.space_id and sm.pessoa_id=actor and sm.status='active') for update;
    if not found then raise exception 'etr_preservation_case_not_authorized' using errcode='42501'; end if;
  end if;
  insert into public.etr_export_operations(pessoa_id,mode,preservation_case_id) values(actor,p_mode,p_case_id) returning * into result;
  return result;
end;
$$;

create or replace function public.etr_export_records(p_operation_id bigint,p_record_type text)
returns table(portable_id text,record_type text,ownership_scope text,payload jsonb)
language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.etr_export_operations; actor bigint;
begin
  select * into op from public.etr_export_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='running' for update;
  if not found then raise exception 'etr_export_operation_not_found' using errcode='42501'; end if;
  actor:=op.pessoa_id;
  if p_record_type='memory' then
    return query
    select public.etr_portable_id('memory',m.usuario_id,coalesce(m.titulo,'')||':'||coalesce(m.data_criacao::text,'')||':'||md5(m.conteudo)), 'memory','owned',
      jsonb_build_object('portable_id',public.etr_portable_id('memory',m.usuario_id,coalesce(m.titulo,'')||':'||coalesce(m.data_criacao::text,'')||':'||md5(m.conteudo)),'record_type','memory','ownership_scope','owned','data',jsonb_build_object('title',m.titulo,'content',m.conteudo,'category',m.categoria,'created_at',m.data_criacao,'event_date',m.data_evento,'visibility',m.visibilidade))
    from public.memorias m
    where m.usuario_id=actor and public.minor_content_access_allowed('memory',m.id,actor)
      and (op.mode='complete' or (op.mode='selected' and exists(select 1 from public.billing_preservation_selections ps where ps.case_id=op.preservation_case_id and ps.target_type='memory' and ps.target_id=m.id and ps.selected)) or (op.mode='preserved_excess' and not exists(select 1 from public.billing_preservation_selections ps where ps.case_id=op.preservation_case_id and ps.target_type='memory' and ps.target_id=m.id and ps.selected)));
  elsif p_record_type='person' then
    return query select public.etr_portable_id('person',p.id,coalesce(p.nome,'')||':'||coalesce(p.sobrenome,'')),'person',case when p.id=actor then 'owned' else 'person_reference' end,jsonb_build_object('portable_id',public.etr_portable_id('person',p.id,coalesce(p.nome,'')||':'||coalesce(p.sobrenome,'')),'record_type','person','ownership_scope',case when p.id=actor then 'owned' else 'person_reference' end,'data',jsonb_build_object('name',p.nome,'surname',p.sobrenome,'type',p.tipo,'birth_date',p.data_nascimento,'deceased',p.falecido,'species',p.especie,'breed',p.raca)) from public.pessoas p where p.id=actor or p.criado_por_id=actor;
  elsif p_record_type='relationship' then
    return query select public.etr_portable_id('relationship',actor,pr.id::text),'relationship','owned',jsonb_build_object('portable_id',public.etr_portable_id('relationship',actor,pr.id::text),'record_type','relationship','ownership_scope','owned','data',jsonb_build_object('type',pr.tipo,'from_person',pr.pessoa_a_id,'to_person',pr.pessoa_b_id,'label_a',pr.relacao_a_para_b,'label_b',pr.relacao_b_para_a)) from public.pessoas_relacionamentos pr where pr.usuario_id=actor;
  elsif p_record_type='memorial' then
    return query select public.etr_portable_id('memorial',m.usuario_id,m.id::text),'memorial','owned',jsonb_build_object('portable_id',public.etr_portable_id('memorial',m.usuario_id,m.id::text),'record_type','memorial','ownership_scope','owned','data',jsonb_build_object('name',m.nome,'biography',m.biografia,'birth_date',m.data_nascimento,'death_date',m.data_falecimento,'visibility',m.visibilidade)) from public.memoriais m where m.usuario_id=actor;
  elsif p_record_type='contribution' then
    return query select public.etr_portable_id('contribution',actor,c.id::text),'contribution','owned',jsonb_build_object('portable_id',public.etr_portable_id('contribution',actor,c.id::text),'record_type','contribution','ownership_scope','owned','data',jsonb_build_object('memory_id',c.conteudo_id,'memorial_id',c.memorial_id,'type',c.tipo_contribuicao,'text',c.texto,'status',c.status)) from public.contribuicoes c where c.usuario_dono_id=actor;
  elsif p_record_type in ('narrative','timeline','external_reference') then
    return;
  else
    raise exception 'etr_export_record_type_invalid' using errcode='22023';
  end if;
end;
$$;

create or replace function public.etr_export_media(p_operation_id bigint)
returns table(portable_id text,bucket_id text,object_path text,byte_size bigint,sha256 text,ownership_scope text)
language sql security definer set search_path=public,pg_temp as $$
with op as (select * from public.etr_export_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='running'), allowed_memories as (
 select m.id,m.usuario_id from public.memorias m join op on true where m.usuario_id=op.pessoa_id and public.minor_content_access_allowed('memory',m.id,op.pessoa_id) and (op.mode='complete' or (op.mode='selected' and exists(select 1 from public.billing_preservation_selections ps where ps.case_id=op.preservation_case_id and ps.target_type='memory' and ps.target_id=m.id and ps.selected)) or (op.mode='preserved_excess' and not exists(select 1 from public.billing_preservation_selections ps where ps.case_id=op.preservation_case_id and ps.target_type='memory' and ps.target_id=m.id and ps.selected)))
), paths as (
 select am.usuario_id, f.caminho_arquivo path from allowed_memories am join public.memoria_fotos mf on mf.memoria_id=am.id join public.fotos f on f.id=mf.foto_id union select am.usuario_id,v.caminho_arquivo from allowed_memories am join public.memoria_videos mv on mv.memoria_id=am.id join public.videos v on v.id=mv.video_id
)
select public.etr_portable_id('media',o.owner_pessoa_id,o.bucket||':'||o.object_path),o.bucket,o.object_path,o.byte_size,o.checksum,'owned' from paths p join public.billing_storage_objects o on o.owner_pessoa_id=p.usuario_id and o.bucket='fotos' and o.object_path=(select n.object_path from public.billing_m2_normalize_storage_ref(p.path,'fotos') n limit 1) and o.ownership_confidence='confirmed' group by o.id,o.owner_pessoa_id,o.bucket,o.object_path,o.byte_size,o.checksum;
$$;

create or replace function public.etr_estimate_export(p_operation_id bigint)
returns table(item_count bigint,byte_estimate bigint)
language plpgsql security definer set search_path=public,pg_temp as $$
declare types text[]:=array['memory','person','relationship','memorial','contribution','narrative','timeline','external_reference']; t text; v_items bigint:=0; v_bytes bigint:=0; v_count bigint; op public.etr_export_operations;
begin
  select * into op from public.etr_export_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='running' for update;
  if not found then raise exception 'etr_export_operation_not_found' using errcode='42501'; end if;
  foreach t in array types loop select count(*) into v_count from public.etr_export_records(p_operation_id,t); v_items:=v_items+v_count; end loop;
  select count(*),coalesce(sum(m.byte_size),0) into v_count,v_bytes from public.etr_export_media(p_operation_id) m;
  v_items:=v_items+v_count;
  update public.etr_export_operations e set item_count=v_items,byte_estimate=v_bytes where e.id=p_operation_id;
  item_count:=v_items; byte_estimate:=v_bytes; return next;
end;
$$;

create or replace function public.etr_finish_export(p_operation_id bigint,p_status text,p_item_count bigint default 0,p_byte_estimate bigint default 0,p_error_code text default null)
returns public.etr_export_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.etr_export_operations;
begin
  if p_status not in ('completed','canceled','failed') then raise exception 'etr_export_status_invalid' using errcode='22023'; end if;
  update public.etr_export_operations set status=p_status,item_count=p_item_count,byte_estimate=p_byte_estimate,error_code=case when p_error_code is null then null else left(p_error_code,80) end,finished_at=case when p_status='completed' then now() else finished_at end,canceled_at=case when p_status='canceled' then now() else canceled_at end where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='running' returning * into result;
  if not found then raise exception 'etr_export_operation_not_found' using errcode='42501'; end if;
  return result;
end;
$$;

alter table public.etr_export_operations enable row level security;
create policy etr_export_operations_owner_select on public.etr_export_operations for select to authenticated using (pessoa_id=public.pessoa_autenticada_id());
revoke all on function public.etr_portable_id(text,bigint,text),public.etr_start_export(text,bigint),public.etr_export_records(bigint,text),public.etr_export_media(bigint),public.etr_estimate_export(bigint),public.etr_finish_export(bigint,text,bigint,bigint,text) from public,anon;
grant execute on function public.etr_start_export(text,bigint),public.etr_export_records(bigint,text),public.etr_export_media(bigint),public.etr_estimate_export(bigint),public.etr_finish_export(bigint,text,bigint,bigint,text) to authenticated,service_role;

commit;
