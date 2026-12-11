create or replace function public.etr_finalize_import_links(p_operation_id bigint)
returns public.etr_import_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.etr_import_operations; m public.etr_import_media; source_id bigint; target_id bigint; result public.etr_import_operations; media_table text;
begin
  select * into op from public.etr_import_operations where id=p_operation_id and pessoa_id=public.pessoa_autenticada_id() and status='completed' for update;
  if not found then raise exception 'etr_import_not_completed' using errcode='42501'; end if;
  for m in select * from public.etr_import_media where operation_id=p_operation_id and status='imported' loop
    select x.target_id into target_id from public.etr_import_id_map x where x.operation_id=p_operation_id and x.portable_id=m.portable_id;
    if target_id is null then continue; end if;
    select x.target_table into media_table from public.etr_import_id_map x where x.operation_id=p_operation_id and x.portable_id=m.portable_id;
    for source_id in select x.target_id from public.etr_import_id_map x where x.operation_id=p_operation_id and x.portable_id=any(m.source_portable_ids) and x.target_table='memorias' loop
      if media_table='fotos' then
        insert into public.memoria_fotos(memoria_id,foto_id) select source_id,target_id where not exists(select 1 from public.memoria_fotos where memoria_id=source_id and foto_id=target_id);
      elsif media_table='videos' then
        insert into public.memoria_videos(memoria_id,video_id) select source_id,target_id where not exists(select 1 from public.memoria_videos where memoria_id=source_id and video_id=target_id);
      end if;
    end loop;
  end loop;
  select * into result from public.etr_import_operations where id=p_operation_id;
  return result;
end; $$;

revoke all on function public.etr_finalize_import_links(bigint) from public,anon;
grant execute on function public.etr_finalize_import_links(bigint) to authenticated,service_role;
