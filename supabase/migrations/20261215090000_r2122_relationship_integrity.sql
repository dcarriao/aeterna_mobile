begin;

create or replace function public.r212_catalog_pair_valido(
  p_tipo text,
  p_tipo_inverso text,
  p_relacao_a_para_b text,
  p_relacao_b_para_a text
)
returns boolean
language sql
stable
security definer
set search_path=public,pg_temp
as $$
  select exists (
    select 1
    from public.tipos_relacionamento t
    join public.tipos_relacionamento ti on ti.id=p_tipo_inverso and ti.ativo=true
    where t.id=p_tipo
      and t.ativo=true
      and (
        (p_relacao_a_para_b=t.rotulo_a_para_b and p_relacao_b_para_a=t.rotulo_b_para_a
          and ti.rotulo_a_para_b=t.rotulo_b_para_a and ti.rotulo_b_para_a=t.rotulo_a_para_b)
        or
        (p_relacao_a_para_b=t.rotulo_b_para_a and p_relacao_b_para_a=t.rotulo_a_para_b
          and ti.rotulo_a_para_b=t.rotulo_a_para_b and ti.rotulo_b_para_a=t.rotulo_b_para_a)
      )
  );
$$;

revoke all on function public.r212_catalog_pair_valido(text,text,text,text) from public,anon;
grant execute on function public.r212_catalog_pair_valido(text,text,text,text) to authenticated,service_role;

do $$
declare source text;
begin
  select pg_get_functiondef(oid) into source
  from pg_proc
  where proname='criar_pessoas_relacionamento_transacional'
    and pg_get_function_identity_arguments(oid)='p_pessoa_a_id bigint, p_pessoa_b_id bigint, p_tipo text, p_tipo_inverso text, p_relacao_a_para_b text, p_relacao_b_para_a text, p_confirmado boolean, p_observacoes text, p_data_inicio date, p_data_fim date';
  if source is null then raise exception 'relationship_create_function_not_found'; end if;
  if strpos(source,'r212_catalog_pair_valido')=0 then
    source := replace(source,
      'if p_pessoa_a_id is null or p_pessoa_b_id is null or p_pessoa_a_id=p_pessoa_b_id then',
      $patch$if not public.r212_catalog_pair_valido(p_tipo,p_tipo_inverso,p_relacao_a_para_b,p_relacao_b_para_a) then
    raise exception 'relationship_catalog_pair_invalid';
  end if;
  if p_pessoa_a_id is null or p_pessoa_b_id is null or p_pessoa_a_id=p_pessoa_b_id then$patch$);
    execute source;
  end if;
end;
$$;

create or replace function public.atualizar_pessoas_relacionamento_transacional(
  p_relacionamento_id bigint,
  p_tipo text,
  p_tipo_inverso text,
  p_relacao_a_para_b text,
  p_relacao_b_para_a text,
  p_observacoes text default null,
  p_data_inicio date default null,
  p_data_fim date default null
)
returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare actor bigint:=public.pessoa_autenticada_id(); r record; inverse_id bigint;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  if not public.r212_catalog_pair_valido(p_tipo,p_tipo_inverso,p_relacao_a_para_b,p_relacao_b_para_a) then
    raise exception 'relationship_catalog_pair_invalid';
  end if;
  select * into r from public.pessoas_relacionamentos where id=p_relacionamento_id for update;
  if not found then raise exception 'relationship_not_found'; end if;
  if r.usuario_id is distinct from actor and not exists(select 1 from public.pessoas where id=r.pessoa_a_id and criado_por_id=actor) then
    raise exception 'relationship_authorization_required' using errcode='42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(least(r.pessoa_a_id,r.pessoa_b_id)::text||':'||greatest(r.pessoa_a_id,r.pessoa_b_id),0));
  select id into inverse_id from public.pessoas_relacionamentos where usuario_id=r.usuario_id and pessoa_a_id=r.pessoa_b_id and pessoa_b_id=r.pessoa_a_id and id<>r.id order by id limit 1;
  update public.pessoas_relacionamentos set tipo=p_tipo,relacao_a_para_b=p_relacao_a_para_b,relacao_b_para_a=p_relacao_b_para_a,observacoes=p_observacoes,data_inicio=p_data_inicio,data_fim=p_data_fim,atualizado_em=now() where id=r.id;
  if inverse_id is not null then
    update public.pessoas_relacionamentos set tipo=p_tipo_inverso,relacao_a_para_b=p_relacao_b_para_a,relacao_b_para_a=p_relacao_a_para_b,observacoes=p_observacoes,data_inicio=p_data_inicio,data_fim=p_data_fim,atualizado_em=now() where id=inverse_id;
  end if;
  return jsonb_build_object('id_direta',r.id,'id_inversa',inverse_id,'updated_by',actor);
end;
$$;

create or replace function public.inativar_pessoas_relacionamento_transacional(p_relacionamento_id bigint)
returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare actor bigint:=public.pessoa_autenticada_id(); r record;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  select * into r from public.pessoas_relacionamentos where id=p_relacionamento_id for update;
  if not found then raise exception 'relationship_not_found'; end if;
  if r.usuario_id is distinct from actor then raise exception 'relationship_authorization_required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(least(r.pessoa_a_id,r.pessoa_b_id)::text||':'||greatest(r.pessoa_a_id,r.pessoa_b_id),0));
  update public.pessoas_relacionamentos set confirmado=false,atualizado_em=now() where usuario_id=r.usuario_id and ((pessoa_a_id=r.pessoa_a_id and pessoa_b_id=r.pessoa_b_id) or (pessoa_a_id=r.pessoa_b_id and pessoa_b_id=r.pessoa_a_id));
  return jsonb_build_object('inativado',true,'id',r.id);
end;
$$;

create or replace function public.deletar_pessoas_relacionamento_transacional(p_relacionamento_id bigint)
returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare actor bigint:=public.pessoa_autenticada_id(); r record; removidos integer;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  select * into r from public.pessoas_relacionamentos where id=p_relacionamento_id for update;
  if not found then raise exception 'relationship_not_found'; end if;
  if r.usuario_id is distinct from actor then raise exception 'relationship_authorization_required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(least(r.pessoa_a_id,r.pessoa_b_id)::text||':'||greatest(r.pessoa_a_id,r.pessoa_b_id),0));
  delete from public.pessoas_relacionamentos where usuario_id=r.usuario_id and ((pessoa_a_id=r.pessoa_a_id and pessoa_b_id=r.pessoa_b_id) or (pessoa_a_id=r.pessoa_b_id and pessoa_b_id=r.pessoa_a_id));
  get diagnostics removidos=row_count;
  return jsonb_build_object('removidos',removidos,'id',r.id);
end;
$$;

revoke all on function public.atualizar_pessoas_relacionamento_transacional(bigint,text,text,text,text,text,date,date),public.inativar_pessoas_relacionamento_transacional(bigint),public.deletar_pessoas_relacionamento_transacional(bigint) from public,anon;
grant execute on function public.atualizar_pessoas_relacionamento_transacional(bigint,text,text,text,text,text,date,date),public.inativar_pessoas_relacionamento_transacional(bigint),public.deletar_pessoas_relacionamento_transacional(bigint) to authenticated,service_role;

insert into supabase_migrations.schema_migrations(version,name)
values ('20261215090000','r2122_relationship_integrity')
on conflict (version) do nothing;

commit;
