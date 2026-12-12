begin;

-- A curator conversation is append-only from the client perspective. Updates
-- that omit an existing message are rejected instead of silently deleting it.
create or replace function public.proteger_historico_curador_memorial()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  anterior jsonb;
  novo jsonb;
begin
  if new.conversa_curador is not distinct from old.conversa_curador then
    return new;
  end if;

  begin
    anterior := coalesce(nullif(trim(old.conversa_curador), ''), '[]')::jsonb;
    novo := coalesce(nullif(trim(new.conversa_curador), ''), '[]')::jsonb;
  exception when others then
    raise exception 'curator_history_invalid_json';
  end;

  if jsonb_typeof(anterior) <> 'array' or jsonb_typeof(novo) <> 'array' then
    raise exception 'curator_history_must_be_array';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(anterior) as old_item(item)
    where not exists (
      select 1
      from jsonb_array_elements(novo) as new_item(item)
      where new_item.item = old_item.item
    )
  ) then
    raise exception 'curator_history_removal_requires_explicit_operation';
  end if;

  return new;
end;
$$;

drop trigger if exists proteger_historico_curador_memorial on public.memoriais;
create trigger proteger_historico_curador_memorial
before update of conversa_curador on public.memoriais
for each row
execute function public.proteger_historico_curador_memorial();

-- Replace exactly one permission role atomically. The caller must be the
-- memory owner; the other role is never touched.
create or replace function public.substituir_permissoes_memoria(
  p_memoria_id bigint,
  p_pessoa_ids bigint[] default '{}'::bigint[],
  p_papel text default 'participante'
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  owner_id bigint;
  ids bigint[] := coalesce(p_pessoa_ids, '{}'::bigint[]);
  inserted_count integer := 0;
begin
  if p_papel not in ('participante', 'compartilhado') then
    raise exception 'invalid_permission_role';
  end if;

  select m.usuario_id into owner_id
  from public.memorias m
  where m.id = p_memoria_id
  for update;

  if owner_id is null then
    raise exception 'memory_not_found';
  end if;
  if owner_id is distinct from actor then
    raise exception 'memory_owner_required' using errcode = '42501';
  end if;

  if exists (
    select 1
    from unnest(ids) candidate(id)
    where candidate.id is null
       or not exists (select 1 from public.pessoas p where p.id = candidate.id)
  ) then
    raise exception 'permission_person_not_found';
  end if;

  delete from public.conteudo_permissoes
  where tipo_conteudo = 'memoria'
    and conteudo_id = p_memoria_id
    and papel = p_papel;

  insert into public.conteudo_permissoes(tipo_conteudo, conteudo_id, pessoa_id, papel)
  select 'memoria', p_memoria_id, distinct_ids.id, p_papel
  from (select distinct id from unnest(ids) candidate(id)) distinct_ids;

  get diagnostics inserted_count = row_count;
  return jsonb_build_object(
    'memoria_id', p_memoria_id,
    'papel', p_papel,
    'quantidade', inserted_count
  );
end;
$$;

revoke all on function public.proteger_historico_curador_memorial() from public, anon;
revoke all on function public.substituir_permissoes_memoria(bigint, bigint[], text) from public, anon;
grant execute on function public.substituir_permissoes_memoria(bigint, bigint[], text) to authenticated, service_role;

commit;
