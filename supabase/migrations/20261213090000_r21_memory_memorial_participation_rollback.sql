begin;

create or replace function public.associar_memoria_memorial(p_memoria_id bigint,p_memorial_id bigint)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.pessoa_pode_gerenciar_memoria_memorial(p_memoria_id,p_memorial_id) then raise exception 'memoria_memorial_not_authorized' using errcode='42501'; end if;
  insert into public.memoria_memoriais(memoria_id,memorial_id) values(p_memoria_id,p_memorial_id) on conflict do nothing;
end;
$$;
create or replace function public.desassociar_memoria_memorial(p_memoria_id bigint,p_memorial_id bigint)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.pessoa_pode_gerenciar_memoria_memorial(p_memoria_id,p_memorial_id) then raise exception 'memoria_memorial_not_authorized' using errcode='42501'; end if;
  delete from public.memoria_memoriais where memoria_id=p_memoria_id and memorial_id=p_memorial_id;
end;
$$;
create or replace function public.substituir_permissoes_memoria(p_memoria_id bigint,p_pessoa_ids bigint[] default '{}'::bigint[],p_papel text default 'participante')
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); owner_id bigint; ids bigint[]:=coalesce(p_pessoa_ids,'{}'::bigint[]); inserted_count integer:=0;
begin
  if p_papel not in ('participante','compartilhado') then raise exception 'invalid_permission_role'; end if;
  select m.usuario_id into owner_id from public.memorias m where m.id=p_memoria_id for update;
  if owner_id is null then raise exception 'memory_not_found'; end if;
  if owner_id is distinct from actor then raise exception 'memory_owner_required' using errcode='42501'; end if;
  if exists(select 1 from unnest(ids) candidate(id) where candidate.id is null or not exists(select 1 from public.pessoas p where p.id=candidate.id)) then raise exception 'permission_person_not_found'; end if;
  delete from public.conteudo_permissoes where tipo_conteudo='memoria' and conteudo_id=p_memoria_id and papel=p_papel;
  insert into public.conteudo_permissoes(tipo_conteudo,conteudo_id,pessoa_id,papel) select 'memoria',p_memoria_id,distinct_ids.id,p_papel from(select distinct id from unnest(ids) candidate(id)) distinct_ids;
  get diagnostics inserted_count=row_count;
  return jsonb_build_object('memoria_id',p_memoria_id,'papel',p_papel,'quantidade',inserted_count);
end;
$$;
alter table public.memoria_memoriais drop constraint if exists memoria_memoriais_origem_check;
alter table public.memoria_memoriais drop column if exists origem;

revoke all on function public.associar_memoria_memorial(bigint,bigint),public.desassociar_memoria_memorial(bigint,bigint),public.substituir_permissoes_memoria(bigint,bigint[],text) from public,anon;
grant execute on function public.associar_memoria_memorial(bigint,bigint),public.desassociar_memoria_memorial(bigint,bigint),public.substituir_permissoes_memoria(bigint,bigint[],text) to public,authenticated,service_role;

commit;
