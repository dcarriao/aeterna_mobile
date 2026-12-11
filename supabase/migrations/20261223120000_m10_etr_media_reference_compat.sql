alter table public.etr_import_media add column if not exists source_portable_ids text[] not null default '{}';
drop function if exists public.etr_import_stage_media(bigint,text,text,bigint,text,boolean);
drop function if exists public.etr_export_media(bigint);
create function public.etr_export_media(p_operation_id bigint)
returns table(portable_id text,bucket_id text,object_path text,byte_size bigint,sha256 text,ownership_scope text,source_portable_ids text[])
language sql security definer set search_path=public,pg_temp as $$
with op as (select * from public.etr_export_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='running'), allowed_memories as (
 select m.id,m.usuario_id,m.titulo,m.data_criacao,m.conteudo from public.memorias m join op on true where m.usuario_id=op.pessoa_id and public.minor_content_access_allowed('memory',m.id,op.pessoa_id) and (op.mode='complete' or (op.mode='selected' and exists(select 1 from public.billing_preservation_selections ps where ps.case_id=op.preservation_case_id and ps.target_type='memory' and ps.target_id=m.id and ps.selected)) or (op.mode='preserved_excess' and not exists(select 1 from public.billing_preservation_selections ps where ps.case_id=op.preservation_case_id and ps.target_type='memory' and ps.target_id=m.id and ps.selected)))
), paths as (
 select am.usuario_id,am.id memory_id,public.etr_portable_id('memory',am.usuario_id,coalesce(am.titulo,'')||':'||coalesce(am.data_criacao::text,'')||':'||md5(am.conteudo)) memory_portable_id,f.caminho_arquivo path from allowed_memories am join public.memoria_fotos mf on mf.memoria_id=am.id join public.fotos f on f.id=mf.foto_id
 union select am.usuario_id,am.id,public.etr_portable_id('memory',am.usuario_id,coalesce(am.titulo,'')||':'||coalesce(am.data_criacao::text,'')||':'||md5(am.conteudo)),v.caminho_arquivo from allowed_memories am join public.memoria_videos mv on mv.memoria_id=am.id join public.videos v on v.id=mv.video_id
)
select public.etr_portable_id('media',o.owner_pessoa_id,o.bucket||':'||o.object_path),o.bucket,o.object_path,o.byte_size,o.checksum,'owned',array_agg(distinct p.memory_portable_id) from paths p join public.billing_storage_objects o on o.owner_pessoa_id=p.usuario_id and o.bucket='fotos' and o.object_path=(select n.object_path from public.billing_m2_normalize_storage_ref(p.path,'fotos') n limit 1) and o.ownership_confidence='confirmed' group by o.id,o.owner_pessoa_id,o.bucket,o.object_path,o.byte_size,o.checksum;
$$;
revoke all on function public.etr_export_media(bigint) from public,anon;
grant execute on function public.etr_export_media(bigint) to authenticated,service_role;

create or replace function public.etr_import_stage_media(p_operation_id bigint,p_portable_id text,p_sha256 text,p_byte_size bigint,p_content_type text default null,p_selected boolean default true,p_source_portable_ids text[] default '{}')
returns public.etr_import_media language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.etr_import_media; op public.etr_import_operations;
begin
  select * into op from public.etr_import_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='staging' for update;
  if not found or p_portable_id !~ '^etr_[a-f0-9]{32}$' or p_sha256 !~ '^[a-f0-9]{64}$' or p_byte_size<0 then raise exception 'etr_import_media_invalid' using errcode='22023'; end if;
  insert into public.etr_import_media(operation_id,portable_id,sha256,byte_size,content_type,selected,source_portable_ids) values(p_operation_id,p_portable_id,p_sha256,p_byte_size,p_content_type,p_selected,coalesce(p_source_portable_ids,'{}')) on conflict(operation_id,portable_id) do update set sha256=excluded.sha256,byte_size=excluded.byte_size,content_type=excluded.content_type,selected=excluded.selected,source_portable_ids=excluded.source_portable_ids,status='staged',object_path=null,reservation_id=null returning * into result;
  return result;
end; $$;
revoke all on function public.etr_import_stage_media(bigint,text,text,bigint,text,boolean,text[]) from public,anon;
grant execute on function public.etr_import_stage_media(bigint,text,text,bigint,text,boolean,text[]) to authenticated,service_role;
