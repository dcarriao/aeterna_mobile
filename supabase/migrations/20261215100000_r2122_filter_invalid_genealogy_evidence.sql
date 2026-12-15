begin;

do $$
declare source text;
begin
  select pg_get_functiondef(oid) into source
  from pg_proc
  where proname='listar_sugestoes_genealogicas'
    and pg_get_function_identity_arguments(oid)='p_pessoa_referencia_id bigint';
  if source is null then raise exception 'genealogy_suggestion_function_not_found'; end if;
  if strpos(source,'r2122_consistent_parent_filter')=0 then
    source := replace(source,
      'from public.r212_relacionamentos_parentais_normalizados() where natureza_vinculo=''parental''',
      'from public.r212_relacionamentos_parentais_normalizados() where natureza_vinculo=''parental'' and estado_normalizacao=''consistente'' /* r2122_consistent_parent_filter */');
    execute source;
  end if;
end;
$$;

insert into supabase_migrations.schema_migrations(version,name)
values ('20261215100000','r2122_filter_invalid_genealogy_evidence')
on conflict (version) do nothing;

commit;
