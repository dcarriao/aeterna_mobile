begin;

-- O rollback remove a validação adicional da função transacional. A função de
-- catálogo permanece com a correção, pois também é usada na atualização de
-- pares e não altera registros existentes.
do $$
declare
  source text;
begin
  select pg_get_functiondef(oid)
    into source
  from pg_proc
  where pronamespace = 'public'::regnamespace
    and proname = 'criar_pessoas_relacionamento_transacional'
    and pg_get_function_identity_arguments(oid) =
      'p_pessoa_a_id bigint, p_pessoa_b_id bigint, p_tipo text, p_tipo_inverso text, p_relacao_a_para_b text, p_relacao_b_para_a text, p_confirmado boolean, p_observacoes text, p_data_inicio date, p_data_fim date';

  if source is null then
    raise exception 'relationship_create_function_not_found';
  end if;

  source := replace(
    source,
    $guard$if not public.r212_catalog_pair_valido(
      p_tipo, p_tipo_inverso, p_relacao_a_para_b, p_relacao_b_para_a
    ) then
      raise exception 'relationship_catalog_pair_invalid';
    end if;
    if p_pessoa_a_id is null or p_pessoa_b_id is null or p_pessoa_a_id=p_pessoa_b_id then$guard$,
    'if p_pessoa_a_id is null or p_pessoa_b_id is null or p_pessoa_a_id=p_pessoa_b_id then'
  );
  execute source;
end;
$$;

commit;
