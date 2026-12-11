create table if not exists public.etr_import_auxiliary_records (
  id bigint generated always as identity primary key,
  operation_id bigint not null references public.etr_import_operations(id) on delete cascade,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  portable_id text not null,
  record_type text not null,
  payload jsonb not null,
  created_at timestamptz not null default now(),
  unique(operation_id,portable_id)
);
alter table public.etr_import_auxiliary_records enable row level security;
create policy etr_import_auxiliary_owner_select on public.etr_import_auxiliary_records for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());

create or replace function public.etr_commit_import(p_operation_id bigint)
returns public.etr_import_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.etr_import_operations; i public.etr_import_items; m public.etr_import_media; d jsonb; mapped bigint; mapped_a bigint; mapped_b bigint; actor bigint:=public.pessoa_autenticada_id(); result public.etr_import_operations; relation_type text; memory_id bigint; memorial_id bigint;
begin
  select * into op from public.etr_import_operations where id=p_operation_id and pessoa_id=actor and status='ready' for update;
  if not found then raise exception 'etr_import_not_ready' using errcode='42501'; end if;
  update public.etr_import_operations set status='running',started_at=now() where id=p_operation_id;
  for m in select * from public.etr_import_media where operation_id=p_operation_id and selected and status='reserved' loop
    if not exists(select 1 from storage.objects where bucket_id=m.bucket_id and name=m.object_path) then raise exception 'etr_import_media_not_uploaded'; end if;
    perform public.billing_confirm_storage(m.reservation_id,m.byte_size,m.content_type,null);
    update public.billing_storage_objects set checksum=m.sha256,ownership_confidence='confirmed' where owner_pessoa_id=actor and bucket=m.bucket_id and object_path=m.object_path;
    update public.etr_import_media set status='uploaded' where id=m.id;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type='person' order by id loop
    d:=coalesce(i.payload->'data',i.payload);
    insert into public.pessoas(nome,sobrenome,data_nascimento,tipo,situacao,falecido,data_falecimento,especie,raca,criado_por_id) values(coalesce(d->>'name','Pessoa importada'),d->>'surname',nullif(d->>'birth_date','')::date,case when d->>'type'='pet' then 'pet' else 'humano' end,'pendente',coalesce((d->>'deceased')::boolean,false),nullif(d->>'death_date','')::date,d->>'species',d->>'breed',actor) returning id into mapped;
    insert into public.etr_import_id_map(operation_id,portable_id,record_type,target_table,target_id) values(p_operation_id,i.portable_id,i.record_type,'pessoas',mapped);
    update public.etr_import_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type='memorial' order by id loop
    d:=coalesce(i.payload->'data',i.payload);
    insert into public.memoriais(nome,biografia,data_nascimento,data_falecimento,visibilidade,usuario_id) values(coalesce(d->>'name','Memorial importado'),d->>'biography',nullif(d->>'birth_date','')::date,nullif(d->>'death_date','')::date,coalesce(d->>'visibility','privado'),actor) returning id into mapped;
    insert into public.etr_import_id_map(operation_id,portable_id,record_type,target_table,target_id) values(p_operation_id,i.portable_id,i.record_type,'memoriais',mapped);
    update public.etr_import_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type='memory' order by id loop
    d:=coalesce(i.payload->'data',i.payload);
    insert into public.memorias(categoria,titulo,conteudo,origem,data_criacao,data_evento,visibilidade,usuario_id) values(d->>'category',d->>'title',coalesce(d->>'content',''),'imported',nullif(d->>'created_at','')::timestamp,nullif(d->>'event_date','')::date,coalesce(d->>'visibility','privado'),actor) returning id into mapped;
    insert into public.etr_import_id_map(operation_id,portable_id,record_type,target_table,target_id) values(p_operation_id,i.portable_id,i.record_type,'memorias',mapped);
    update public.etr_import_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type='relationship' order by id loop
    d:=coalesce(i.payload->'data',i.payload);
    select target_id into mapped_a from public.etr_import_id_map where operation_id=p_operation_id and portable_id=d->>'from_person';
    select target_id into mapped_b from public.etr_import_id_map where operation_id=p_operation_id and portable_id=d->>'to_person';
    if mapped_a is null or mapped_b is null then raise exception 'etr_import_reference_invalid'; end if;
    relation_type:=coalesce(nullif(d->>'type',''),'OUTRO');
    if not exists(select 1 from public.tipos_relacionamento where id=relation_type) then relation_type:='OUTRO'; end if;
    insert into public.pessoas_relacionamentos(tipo,relacao_a_para_b,relacao_b_para_a,confirmado,pessoa_a_id,pessoa_b_id,usuario_id) values(relation_type,coalesce(d->>'label_a',''),coalesce(d->>'label_b',''),false,mapped_a,mapped_b,actor) returning id into mapped;
    insert into public.etr_import_id_map(operation_id,portable_id,record_type,target_table,target_id) values(p_operation_id,i.portable_id,i.record_type,'pessoas_relacionamentos',mapped);
    update public.etr_import_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type='contribution' order by id loop
    d:=coalesce(i.payload->'data',i.payload);
    select target_id into memory_id from public.etr_import_id_map where operation_id=p_operation_id and portable_id=d->>'memory_id';
    select target_id into memorial_id from public.etr_import_id_map where operation_id=p_operation_id and portable_id=d->>'memorial_id';
    insert into public.contribuicoes(usuario_contribuidor_email,usuario_contribuidor_nome,tipo_conteudo,conteudo_id,tipo_contribuicao,texto,status,usuario_dono_id,memorial_id) values('',coalesce(d->>'contributor_name','Importado'),'memoria',coalesce(memory_id,0),coalesce(d->>'type','texto'),d->>'text',coalesce(d->>'status','pendente'),actor,memorial_id) returning id into mapped;
    insert into public.etr_import_id_map(operation_id,portable_id,record_type,target_table,target_id) values(p_operation_id,i.portable_id,i.record_type,'contribuicoes',mapped);
    update public.etr_import_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for m in select * from public.etr_import_media where operation_id=p_operation_id and selected and status in ('uploaded','deduplicated') loop
    if coalesce(m.content_type,'') like 'video/%' then
      insert into public.videos(titulo,caminho_arquivo,visibilidade,usuario_id) values('Mídia importada',m.object_path,'privado',actor) returning id into mapped;
      insert into public.etr_import_id_map(operation_id,portable_id,record_type,target_table,target_id) values(p_operation_id,m.portable_id,'media','videos',mapped);
    else
      insert into public.fotos(titulo,caminho_arquivo,visibilidade,usuario_id) values('Mídia importada',m.object_path,'privado',actor) returning id into mapped;
      insert into public.etr_import_id_map(operation_id,portable_id,record_type,target_table,target_id) values(p_operation_id,m.portable_id,'media','fotos',mapped);
    end if;
    update public.etr_import_media set status='imported' where id=m.id;
  end loop;
  for i in select * from public.etr_import_items where operation_id=p_operation_id and selected and record_type in ('narrative','timeline','external_reference') loop
    insert into public.etr_import_auxiliary_records(operation_id,pessoa_id,portable_id,record_type,payload) values(p_operation_id,actor,i.portable_id,i.record_type,i.payload);
    update public.etr_import_items set status='imported' where id=i.id;
  end loop;
  update public.etr_import_operations set status='completed',imported_item_count=(select count(*) from public.etr_import_items where operation_id=p_operation_id and selected),finished_at=now() where id=p_operation_id returning * into result;
  return result;
exception when others then
  update public.etr_import_operations set status='needs_compensation',error_code=left(sqlerrm,80) where id=p_operation_id;
  raise;
end; $$;

revoke all on function public.etr_commit_import(bigint) from public,anon;
grant execute on function public.etr_commit_import(bigint) to authenticated,service_role;
