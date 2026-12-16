begin;

-- Corrige a validação dos pares assimétricos. A linha inversa recebe os
-- rótulos trocados, enquanto o tipo inverso possui o catálogo correspondente.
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
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.tipos_relacionamento t
    join public.tipos_relacionamento ti
      on ti.id = p_tipo_inverso
     and ti.ativo = true
    where t.id = p_tipo
      and t.ativo = true
      and ti.rotulo_a_para_b = t.rotulo_b_para_a
      and ti.rotulo_b_para_a = t.rotulo_a_para_b
      and (
        (p_relacao_a_para_b = t.rotulo_a_para_b
         and p_relacao_b_para_a = t.rotulo_b_para_a)
        or
        (p_relacao_a_para_b = t.rotulo_b_para_a
         and p_relacao_b_para_a = t.rotulo_a_para_b)
      )
  );
$$;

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

  if strpos(source, 'r212_catalog_pair_valido') = 0 then
    source := replace(
      source,
      'if p_pessoa_a_id is null or p_pessoa_b_id is null or p_pessoa_a_id=p_pessoa_b_id then',
      $patch$if not public.r212_catalog_pair_valido(
      p_tipo, p_tipo_inverso, p_relacao_a_para_b, p_relacao_b_para_a
    ) then
      raise exception 'relationship_catalog_pair_invalid';
    end if;
    if p_pessoa_a_id is null or p_pessoa_b_id is null or p_pessoa_a_id=p_pessoa_b_id then$patch$
    );
    execute source;
  end if;
end;
$$;

commit;
