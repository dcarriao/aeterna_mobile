begin;

alter table public.memoria_memoriais
  add column if not exists origem text not null default 'explicita';

alter table public.memoria_memoriais
  drop constraint if exists memoria_memoriais_origem_check;

alter table public.memoria_memoriais
  add constraint memoria_memoriais_origem_check
  check (origem in ('explicita', 'automatica_participacao'));

create or replace function public.associar_memoria_memorial(
  p_memoria_id bigint,
  p_memorial_id bigint
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.pessoa_pode_gerenciar_memoria_memorial(p_memoria_id, p_memorial_id) then
    raise exception 'memoria_memorial_not_authorized' using errcode = '42501';
  end if;

  insert into public.memoria_memoriais (memoria_id, memorial_id, origem)
  values (p_memoria_id, p_memorial_id, 'explicita')
  on conflict (memoria_id, memorial_id) do update
    set origem = case
      when public.memoria_memoriais.origem = 'automatica_participacao'
        then 'explicita'
      else public.memoria_memoriais.origem
    end;
end;
$$;

create or replace function public.desassociar_memoria_memorial(
  p_memoria_id bigint,
  p_memorial_id bigint
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.pessoa_pode_gerenciar_memoria_memorial(p_memoria_id, p_memorial_id) then
    raise exception 'memoria_memorial_not_authorized' using errcode = '42501';
  end if;

  delete from public.memoria_memoriais
  where memoria_id = p_memoria_id
    and memorial_id = p_memorial_id
    and origem = 'explicita';
end;
$$;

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
  if owner_id is null then raise exception 'memory_not_found'; end if;
  if owner_id is distinct from actor then
    raise exception 'memory_owner_required' using errcode = '42501';
  end if;

  if exists (
    select 1 from unnest(ids) candidate(id)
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

  if p_papel = 'participante' then
    insert into public.memoria_memoriais(memoria_id, memorial_id, origem)
    select p_memoria_id, mp.memorial_id, 'automatica_participacao'
    from unnest(ids) selected(pessoa_id)
    join public.pessoas participant on participant.id = selected.pessoa_id
      and participant.falecido = true
    join public.memorial_pessoas mp on mp.pessoa_id = participant.id
    on conflict (memoria_id, memorial_id) do nothing;

    delete from public.memoria_memoriais mm
    where mm.memoria_id = p_memoria_id
      and mm.origem = 'automatica_participacao'
      and not exists (
        select 1
        from unnest(ids) selected(pessoa_id)
        join public.pessoas participant on participant.id = selected.pessoa_id
          and participant.falecido = true
        join public.memorial_pessoas mp on mp.pessoa_id = participant.id
        where mp.memorial_id = mm.memorial_id
      );
  end if;

  return jsonb_build_object(
    'memoria_id', p_memoria_id,
    'papel', p_papel,
    'quantidade', inserted_count
  );
end;
$$;

revoke all on function public.associar_memoria_memorial(bigint, bigint),
  public.desassociar_memoria_memorial(bigint, bigint),
  public.substituir_permissoes_memoria(bigint, bigint[], text)
  from public, anon;
grant execute on function public.associar_memoria_memorial(bigint, bigint),
  public.desassociar_memoria_memorial(bigint, bigint),
  public.substituir_permissoes_memoria(bigint, bigint[], text)
  to authenticated, service_role;

commit;
