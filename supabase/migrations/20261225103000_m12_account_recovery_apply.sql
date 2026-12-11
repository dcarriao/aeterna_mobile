create or replace function public.account_recovery_apply(p_operation_id bigint)
returns public.account_recovery_operations language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.account_recovery_operations; i public.account_recovery_items; m public.account_recovery_media; d jsonb; mapped bigint; a_id bigint; b_id bigint; mem_id bigint; memorial_id bigint; result public.account_recovery_operations;
begin
  select * into op from public.account_recovery_operations where id=p_operation_id and status='ready' for update;
  if not found then raise exception 'account_recovery_not_ready' using errcode='42501'; end if;
  update public.account_recovery_operations set status='running',updated_at=now() where id=p_operation_id;
  for m in select * from public.account_recovery_media where operation_id=p_operation_id and selected and status='reserved' loop
    if not exists(select 1 from storage.objects where bucket_id='fotos' and name=m.object_path) then raise exception 'account_recovery_media_not_uploaded'; end if;
    perform public.billing_confirm_storage(m.reservation_id,m.byte_size,m.content_type,null);
    update public.billing_storage_objects set checksum=m.sha256,ownership_confidence='confirmed' where owner_pessoa_id=op.pessoa_id and bucket='fotos' and object_path=m.object_path;
    update public.account_recovery_media set status='uploaded' where id=m.id;
  end loop;
  for i in select * from public.account_recovery_items where operation_id=p_operation_id and selected and record_type='person' order by id loop
    d:=coalesce(i.payload->'data',i.payload);
    if (d->>'id')::bigint=op.pessoa_id then mapped:=op.pessoa_id; else insert into public.pessoas(nome,sobrenome,data_nascimento,tipo,situacao,falecido,data_falecimento,especie,raca,criado_por_id) values(coalesce(d->>'nome',d->>'name','Pessoa recuperada'),coalesce(d->>'sobrenome',d->>'surname'),nullif(coalesce(d->>'data_nascimento',d->>'birth_date'),'')::date,case when coalesce(d->>'tipo',d->>'type')='pet' then 'pet' else 'humano' end,'pendente',coalesce((d->>'falecido')::boolean,(d->>'deceased')::boolean,false),nullif(coalesce(d->>'data_falecimento',d->>'death_date'),'')::date,d->>'especie',d->>'raca',op.pessoa_id) returning id into mapped; end if;
    insert into public.account_recovery_id_map(operation_id,portable_id,target_table,target_id) values(p_operation_id,i.portable_id,'pessoas',mapped) on conflict(operation_id,portable_id) do nothing; update public.account_recovery_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.account_recovery_items where operation_id=p_operation_id and selected and record_type='memory' loop
    d:=coalesce(i.payload->'data',i.payload); insert into public.memorias(categoria,titulo,conteudo,origem,data_criacao,data_evento,visibilidade,usuario_id) values(d->>'categoria',coalesce(d->>'titulo',d->>'title'),coalesce(d->>'conteudo',d->>'content',''),'recovered',nullif(coalesce(d->>'data_criacao',d->>'created_at'),'')::timestamp,nullif(coalesce(d->>'data_evento',d->>'event_date'),'')::date,coalesce(d->>'visibilidade',d->>'visibility','privado'),op.pessoa_id) returning id into mapped; insert into public.account_recovery_id_map(operation_id,portable_id,target_table,target_id) values(p_operation_id,i.portable_id,'memorias',mapped); update public.account_recovery_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.account_recovery_items where operation_id=p_operation_id and selected and record_type='memorial' loop
    d:=coalesce(i.payload->'data',i.payload); insert into public.memoriais(nome,biografia,data_nascimento,data_falecimento,visibilidade,usuario_id) values(coalesce(d->>'nome',d->>'name','Memorial recuperado'),coalesce(d->>'biografia',d->>'biography'),nullif(coalesce(d->>'data_nascimento',d->>'birth_date'),'')::date,nullif(coalesce(d->>'data_falecimento',d->>'death_date'),'')::date,coalesce(d->>'visibilidade',d->>'visibility','privado'),op.pessoa_id) returning id into mapped; insert into public.account_recovery_id_map(operation_id,portable_id,target_table,target_id) values(p_operation_id,i.portable_id,'memoriais',mapped); update public.account_recovery_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.account_recovery_items where operation_id=p_operation_id and selected and record_type='relationship' loop
    d:=coalesce(i.payload->'data',i.payload); select target_id into a_id from public.account_recovery_id_map where operation_id=p_operation_id and portable_id=d->>'from_person'; select target_id into b_id from public.account_recovery_id_map where operation_id=p_operation_id and portable_id=d->>'to_person'; if a_id is null or b_id is null then raise exception 'account_recovery_reference_invalid'; end if; insert into public.pessoas_relacionamentos(tipo,relacao_a_para_b,relacao_b_para_a,confirmado,pessoa_a_id,pessoa_b_id,usuario_id) values(coalesce(d->>'type','OUTRO'),coalesce(d->>'label_a',''),coalesce(d->>'label_b',''),false,a_id,b_id,op.pessoa_id) returning id into mapped; insert into public.account_recovery_id_map(operation_id,portable_id,target_table,target_id) values(p_operation_id,i.portable_id,'pessoas_relacionamentos',mapped); update public.account_recovery_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  for i in select * from public.account_recovery_items where operation_id=p_operation_id and selected and record_type='contribution' loop
    d:=coalesce(i.payload->'data',i.payload); select target_id into mem_id from public.account_recovery_id_map where operation_id=p_operation_id and portable_id=coalesce(d->>'memory_id',d->>'memoria_id'); select target_id into memorial_id from public.account_recovery_id_map where operation_id=p_operation_id and portable_id=coalesce(d->>'memorial_id',d->>'memorial'); insert into public.contribuicoes(usuario_contribuidor_email,usuario_contribuidor_nome,tipo_conteudo,conteudo_id,tipo_contribuicao,texto,status,usuario_dono_id,memorial_id) values('', 'Recuperado','memoria',coalesce(mem_id,0),coalesce(d->>'type','texto'),d->>'text',coalesce(d->>'status','pendente'),op.pessoa_id,memorial_id) returning id into mapped; insert into public.account_recovery_id_map(operation_id,portable_id,target_table,target_id) values(p_operation_id,i.portable_id,'contribuicoes',mapped); update public.account_recovery_items set status='imported',target_id=mapped where id=i.id;
  end loop;
  update public.account_recovery_media set status='imported' where operation_id=p_operation_id and selected and status in ('uploaded','deduplicated');
  update public.account_recovery_operations set status='completed',imported_item_count=(select count(*) from public.account_recovery_items where operation_id=p_operation_id and selected),finished_at=now(),updated_at=now() where id=p_operation_id returning * into result;
  return result;
exception when others then update public.account_recovery_operations set status='needs_compensation',error_code=left(sqlerrm,80),updated_at=now() where id=p_operation_id; raise;
end; $$;
revoke all on function public.account_recovery_apply(bigint) from public,anon;
grant execute on function public.account_recovery_apply(bigint) to service_role;
