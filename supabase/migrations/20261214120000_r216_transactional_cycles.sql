begin;

-- A history item is claimed exactly once. The proposal created by that claim
-- is kept on the processing row so a concurrent retry returns the same result.
alter table public.memorial_curator_history_processing
  add column if not exists proposta_id bigint
    references public.memorial_biography_proposals(id) on delete set null;

create index if not exists memorial_curator_history_processing_proposal_idx
  on public.memorial_curator_history_processing(proposta_id);

-- Existing published rows receive stable per-memorial version numbers.
alter table public.memorial_biography_versions
  add column if not exists versao integer;

with ranked as (
  select id,
         row_number() over (partition by memorial_id order by publicado_em, id)::integer as numero
  from public.memorial_biography_versions
  where versao is null
)
update public.memorial_biography_versions v
set versao = ranked.numero
from ranked
where v.id = ranked.id;

alter table public.memorial_biography_versions
  alter column versao set not null;

alter table public.memorial_biography_versions
  drop constraint if exists memorial_biography_versions_versao_check;
alter table public.memorial_biography_versions
  add constraint memorial_biography_versions_versao_check check (versao > 0);

create unique index if not exists memorial_biography_versions_memorial_version_idx
  on public.memorial_biography_versions(memorial_id, versao);

create unique index if not exists memorial_biography_versions_proposal_idx
  on public.memorial_biography_versions(proposta_id)
  where proposta_id is not null;

-- Prevent duplicate copies of either direction. Existing rows are not changed;
-- the index intentionally fails instead of silently deleting real relationships.
create unique index if not exists pessoas_relacionamentos_direction_idx
  on public.pessoas_relacionamentos(pessoa_a_id, pessoa_b_id)
  where pessoa_a_id is not null and pessoa_b_id is not null;

create or replace function public.registrar_curator_history_extraction(
  p_memorial_id bigint,
  p_source_key text,
  p_source_role text,
  p_source_person_id bigint,
  p_fact text,
  p_resultado jsonb,
  p_status text default 'processado'
)
returns jsonb
language plpgsql security definer set search_path=public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  processing_id bigint;
  v_proposal_id bigint;
  existing_status text;
begin
  if not exists (
    select 1 from public.memoriais
    where id=p_memorial_id and usuario_id=actor
  ) then
    raise exception 'memorial_owner_required' using errcode='42501';
  end if;
  if nullif(trim(coalesce(p_source_key, '')), '') is null then
    raise exception 'source_key_required';
  end if;
  if p_status not in ('processado','sem_fato','erro') then
    raise exception 'invalid_processing_status';
  end if;

  insert into public.memorial_curator_history_processing(
    memorial_id, source_key, source_role, source_person_id, status,
    resultado, processado_por
  )
  values(
    p_memorial_id, trim(p_source_key), coalesce(nullif(trim(p_source_role), ''), 'user'),
    p_source_person_id, p_status, p_resultado, actor
  )
  on conflict (memorial_id, source_key) do nothing
  returning id into processing_id;

  -- A competing request already owns the source. Return its durable result and
  -- never create a second proposal.
  if processing_id is null then
    select h.status, h.proposta_id
      into existing_status, v_proposal_id
    from public.memorial_curator_history_processing h
    where h.memorial_id=p_memorial_id and h.source_key=trim(p_source_key);
    return jsonb_build_object(
      'proposal_id', v_proposal_id,
      'status', existing_status,
      'source_key', trim(p_source_key),
      'already_processed', true
    );
  end if;

  if p_status='processado' and nullif(trim(coalesce(p_fact,'')),'') is not null then
    insert into public.memorial_biography_proposals(
      memorial_id, proposto_por, biografia_proposta, evidencias, fontes,
      perguntas_complementares, lacunas, duplicidades, contradicoes
    )
    values(
      p_memorial_id,
      coalesce(p_source_person_id, actor),
      trim(p_fact),
      p_resultado->>'evidencias',
      case when jsonb_typeof(p_resultado->'fontes')='array'
        and jsonb_array_length(p_resultado->'fontes') > 0
        then p_resultado->'fontes'
        else jsonb_build_array(trim(p_source_key)) end,
      case when jsonb_typeof(p_resultado->'perguntas_complementares')='array'
        then p_resultado->'perguntas_complementares' else '[]'::jsonb end,
      case when jsonb_typeof(p_resultado->'lacunas')='array'
        then p_resultado->'lacunas' else '[]'::jsonb end,
      case when jsonb_typeof(p_resultado->'duplicidades')='array'
        then p_resultado->'duplicidades' else '[]'::jsonb end,
      case when jsonb_typeof(p_resultado->'contradicoes')='array'
        then p_resultado->'contradicoes' else '[]'::jsonb end
    )
    returning id into v_proposal_id;

    update public.memorial_curator_history_processing
    set proposta_id=v_proposal_id
    where id=processing_id;
  end if;

  return jsonb_build_object(
    'proposal_id', v_proposal_id,
    'status', p_status,
    'source_key', trim(p_source_key),
    'already_processed', false
  );
end;
$$;

-- Approval is review only. It records the owner's decision but does not publish
-- anything into the memorial; publication is a separate explicit RPC.
create or replace function public.aprovar_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  proposta public.memorial_biography_proposals;
  memorial public.memoriais;
begin
  select * into proposta
  from public.memorial_biography_proposals
  where id=p_proposta_id
  for update;
  if not found then raise exception 'proposal_not_found'; end if;

  select * into memorial
  from public.memoriais
  where id=proposta.memorial_id
  for update;
  if memorial.usuario_id is distinct from actor then
    raise exception 'memorial_owner_required' using errcode='42501';
  end if;
  if proposta.status <> 'pendente' then
    raise exception 'proposal_not_pending';
  end if;

  update public.memorial_biography_proposals
  set status='aprovada',
      biografia_anterior=memorial.biografia,
      trecho_aplicado=trim(proposta.biografia_proposta),
      avaliado_por=actor,
      avaliado_em=now(),
      atualizado_em=now()
  where id=proposta.id
  returning * into proposta;

  insert into public.memorial_biography_proposal_revisions(
    proposta_id, alterado_por, acao, texto_novo, observacao
  ) values (
    proposta.id, actor, 'aprovada', proposta.biografia_proposta,
    'Aprovada pelo proprietário; publicação permanece separada.'
  );
  return proposta;
end;
$$;

create or replace function public.publicar_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  proposta public.memorial_biography_proposals;
  memorial public.memoriais;
  novo_texto text;
  nova_versao integer;
begin
  select * into proposta
  from public.memorial_biography_proposals
  where id=p_proposta_id
  for update;
  if not found then raise exception 'proposal_not_found'; end if;

  select * into memorial
  from public.memoriais
  where id=proposta.memorial_id
  for update;
  if memorial.usuario_id is distinct from actor then
    raise exception 'memorial_owner_required' using errcode='42501';
  end if;
  if proposta.status <> 'aprovada' then
    raise exception 'proposal_not_approved';
  end if;
  if proposta.publicada_em is not null then
    return proposta;
  end if;

  novo_texto := case
    when nullif(trim(memorial.biografia), '') is null
      then trim(proposta.biografia_proposta)
    else trim(memorial.biografia) || E'\n\n' || trim(proposta.biografia_proposta)
  end;
  select coalesce(max(v.versao), 0) + 1
    into nova_versao
  from public.memorial_biography_versions v
  where v.memorial_id=memorial.id;

  update public.memoriais
  set biografia=novo_texto
  where id=memorial.id;
  insert into public.memorial_biography_versions(
    memorial_id, proposta_id, biografia, versao, publicado_por
  ) values (
    memorial.id, proposta.id, novo_texto, nova_versao, actor
  );
  update public.memorial_biography_proposals
  set publicada_em=now(), publicada_por=actor,
      trecho_aplicado=trim(proposta.biografia_proposta), atualizado_em=now()
  where id=proposta.id
  returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(
    proposta_id, alterado_por, acao, texto_anterior, texto_novo
  ) values (proposta.id, actor, 'publicada', memorial.biografia, novo_texto);
  return proposta;
end;
$$;

create or replace function public.reverter_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  proposta public.memorial_biography_proposals;
  memorial public.memoriais;
  pos integer;
  trecho text;
  atual text;
  removido text;
  nova_versao integer;
begin
  select * into proposta
  from public.memorial_biography_proposals
  where id=p_proposta_id
  for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial
  from public.memoriais
  where id=proposta.memorial_id
  for update;
  if memorial.usuario_id is distinct from actor then
    raise exception 'memorial_owner_required' using errcode='42501';
  end if;
  if proposta.status <> 'aprovada' or proposta.publicada_em is null
     or proposta.trecho_aplicado is null then
    raise exception 'proposal_not_revertible';
  end if;
  if exists (
    select 1 from public.memorial_biography_versions v
    where v.memorial_id=memorial.id
      and v.publicado_em > proposta.publicada_em
  ) then
    raise exception 'newer_biography_version_exists';
  end if;

  atual := coalesce(memorial.biografia, '');
  trecho := trim(proposta.trecho_aplicado);
  pos := strpos(atual, trecho);
  if pos = 0 then raise exception 'applied_text_not_found'; end if;
  removido := nullif(
    btrim(
      substring(atual from 1 for pos - 1) || ' ' || substring(atual from pos + length(trecho)),
      E' \n\r\t'
    ),
    ''
  );
  select coalesce(max(v.versao), 0) + 1
    into nova_versao
  from public.memorial_biography_versions v
  where v.memorial_id=memorial.id;

  update public.memoriais set biografia=removido where id=memorial.id;
  insert into public.memorial_biography_versions(
    memorial_id, proposta_id, biografia, versao, publicado_por
  ) values (memorial.id, null, coalesce(removido, ''), nova_versao, actor);
  update public.memorial_biography_proposals
  set status='revertida', avaliado_por=actor, avaliado_em=now(), atualizado_em=now()
  where id=proposta.id
  returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(
    proposta_id, alterado_por, acao, texto_anterior, texto_novo
  ) values (proposta.id, actor, 'revertida', atual, removido);
  return proposta;
end;
$$;

create or replace function public.criar_pessoas_relacionamento_transacional(
  p_pessoa_a_id bigint,
  p_pessoa_b_id bigint,
  p_tipo text,
  p_tipo_inverso text,
  p_relacao_a_para_b text,
  p_relacao_b_para_a text,
  p_confirmado boolean default true,
  p_observacoes text default null,
  p_data_inicio date default null,
  p_data_fim date default null
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  direct_id bigint;
  inverse_id bigint;
  low_id bigint := least(p_pessoa_a_id, p_pessoa_b_id);
  high_id bigint := greatest(p_pessoa_a_id, p_pessoa_b_id);
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  if p_pessoa_a_id is null or p_pessoa_b_id is null or p_pessoa_a_id=p_pessoa_b_id then
    raise exception 'invalid_relationship_endpoints';
  end if;
  if nullif(trim(coalesce(p_tipo,'')), '') is null
     or nullif(trim(coalesce(p_tipo_inverso,'')), '') is null then
    raise exception 'relationship_type_required';
  end if;
  if not exists (select 1 from public.pessoas where id=p_pessoa_a_id)
     or not exists (select 1 from public.pessoas where id=p_pessoa_b_id) then
    raise exception 'person_not_found';
  end if;
  if not exists (
    select 1 from public.pessoas p
    where p.id in (p_pessoa_a_id, p_pessoa_b_id)
      and (p.id=actor or p.criado_por_id=actor)
  ) then
    raise exception 'relationship_authorization_required' using errcode='42501';
  end if;

  -- Same pair is serialized even when two authenticated clients submit at once.
  perform pg_advisory_xact_lock(hashtextextended(low_id::text || ':' || high_id::text, 0));

  select id into direct_id
  from public.pessoas_relacionamentos
  where pessoa_a_id=p_pessoa_a_id and pessoa_b_id=p_pessoa_b_id
  order by id limit 1;
  select id into inverse_id
  from public.pessoas_relacionamentos
  where pessoa_a_id=p_pessoa_b_id and pessoa_b_id=p_pessoa_a_id
  order by id limit 1;

  if direct_id is null then
    insert into public.pessoas_relacionamentos(
      usuario_id, pessoa_a_id, pessoa_b_id, tipo,
      relacao_a_para_b, relacao_b_para_a, confirmado,
      observacoes, data_inicio, data_fim
    ) values (
      actor, p_pessoa_a_id, p_pessoa_b_id, p_tipo,
      p_relacao_a_para_b, p_relacao_b_para_a, coalesce(p_confirmado, true),
      p_observacoes, p_data_inicio, p_data_fim
    ) returning id into direct_id;
  end if;
  if inverse_id is null then
    insert into public.pessoas_relacionamentos(
      usuario_id, pessoa_a_id, pessoa_b_id, tipo,
      relacao_a_para_b, relacao_b_para_a, confirmado,
      observacoes, data_inicio, data_fim
    ) values (
      actor, p_pessoa_b_id, p_pessoa_a_id, p_tipo_inverso,
      p_relacao_b_para_a, p_relacao_a_para_b, coalesce(p_confirmado, true),
      p_observacoes, p_data_inicio, p_data_fim
    ) returning id into inverse_id;
  end if;

  return jsonb_build_object(
    'id_direta', direct_id,
    'id_inversa', inverse_id,
    'pessoa_a_id', p_pessoa_a_id,
    'pessoa_b_id', p_pessoa_b_id,
    'created_by', actor
  );
exception
  when unique_violation then
    -- A legacy writer may have won the directional unique index. Return the
    -- committed pair rather than exposing a duplicate error to an idempotent
    -- retry; the advisory lock still serializes RPC callers.
    select id into direct_id
    from public.pessoas_relacionamentos
    where pessoa_a_id=p_pessoa_a_id and pessoa_b_id=p_pessoa_b_id
    order by id limit 1;
    select id into inverse_id
    from public.pessoas_relacionamentos
    where pessoa_a_id=p_pessoa_b_id and pessoa_b_id=p_pessoa_a_id
    order by id limit 1;
    if direct_id is null or inverse_id is null then raise; end if;
    return jsonb_build_object(
      'id_direta', direct_id,
      'id_inversa', inverse_id,
      'pessoa_a_id', p_pessoa_a_id,
      'pessoa_b_id', p_pessoa_b_id,
      'already_exists', true
    );
end;
$$;

create or replace function public.listar_tipos_relacionamento_autenticado()
returns setof public.tipos_relacionamento
language sql stable security definer set search_path = public, pg_temp
as $$
  select t.*
  from public.tipos_relacionamento t
  where t.ativo=true
  order by t.categoria, t.id;
$$;

create or replace function public.aceitar_convite_familiar_transacional(p_convite_id bigint)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  actor_email text;
  convite public.convites_familiares;
begin
  if actor is null then
    raise exception 'authenticated_session_required' using errcode='42501';
  end if;

  select * into convite
  from public.convites_familiares
  where id=p_convite_id
  for update;
  if not found then raise exception 'family_invitation_not_found'; end if;
  if convite.status <> 'pendente' then raise exception 'family_invitation_not_pending'; end if;

  select lower(trim(p.email)) into actor_email
  from public.pessoas p where p.id=actor;
  if convite.usuario_destino_id is distinct from actor
     and lower(trim(coalesce(convite.email_destino, ''))) is distinct from actor_email then
    raise exception 'family_invitation_recipient_required' using errcode='42501';
  end if;

  if convite.tipo_conteudo_alvo is not null and convite.conteudo_id_alvo is not null
     and not (
       (convite.tipo_conteudo_alvo='memorial' and exists (
         select 1 from public.memoriais m
         where m.id=convite.conteudo_id_alvo and m.usuario_id=convite.usuario_origem_id
       )) or
       (convite.tipo_conteudo_alvo='memoria' and exists (
         select 1 from public.memorias m
         where m.id=convite.conteudo_id_alvo and m.usuario_id=convite.usuario_origem_id
       )) or
       (convite.tipo_conteudo_alvo='foto' and exists (
         select 1 from public.fotos f
         where f.id=convite.conteudo_id_alvo and f.usuario_id=convite.usuario_origem_id
       )) or
       (convite.tipo_conteudo_alvo='video' and exists (
         select 1 from public.videos v
         where v.id=convite.conteudo_id_alvo and v.usuario_id=convite.usuario_origem_id
       ))
     ) then
    raise exception 'family_invitation_content_not_owned';
  end if;

  update public.convites_familiares
  set status='aceito', aceito_em=now(), usuario_destino_id=actor
  where id=convite.id;

  insert into public.vinculos_familiares(usuario_id, vinculado_usuario_id, origem_convite_id)
  values (convite.usuario_origem_id, actor, convite.id)
  on conflict do nothing;
  insert into public.vinculos_familiares(usuario_id, vinculado_usuario_id, origem_convite_id)
  values (actor, convite.usuario_origem_id, convite.id)
  on conflict do nothing;

  if convite.tipo_conteudo_alvo is not null and convite.conteudo_id_alvo is not null then
    insert into public.conteudo_colaboradores(
      tipo_conteudo, conteudo_id, papel, convite_id, usuario_id, concedido_por
    ) values (
      convite.tipo_conteudo_alvo, convite.conteudo_id_alvo,
      coalesce(convite.papel_sugerido, 'colaborador'), convite.id,
      actor, convite.usuario_origem_id
    )
    on conflict (tipo_conteudo, conteudo_id, usuario_id) do update
      set papel=excluded.papel, convite_id=excluded.convite_id,
          concedido_por=excluded.concedido_por;
  end if;

  return jsonb_build_object(
    'convite_id', convite.id,
    'status', 'aceito',
    'usuario_origem_id', convite.usuario_origem_id,
    'usuario_destino_id', actor,
    'conteudo_concedido', convite.tipo_conteudo_alvo is not null
      and convite.conteudo_id_alvo is not null
  );
end;
$$;

revoke all on function public.registrar_curator_history_extraction(bigint,text,text,bigint,text,jsonb,text) from public, anon;
grant execute on function public.registrar_curator_history_extraction(bigint,text,text,bigint,text,jsonb,text) to authenticated, service_role;
revoke all on function public.aprovar_proposta_biografia(bigint), public.publicar_proposta_biografia(bigint), public.reverter_proposta_biografia(bigint) from public, anon;
grant execute on function public.aprovar_proposta_biografia(bigint), public.publicar_proposta_biografia(bigint), public.reverter_proposta_biografia(bigint) to authenticated, service_role;
revoke all on function public.criar_pessoas_relacionamento_transacional(bigint,bigint,text,text,text,text,boolean,text,date,date) from public, anon;
grant execute on function public.criar_pessoas_relacionamento_transacional(bigint,bigint,text,text,text,text,boolean,text,date,date) to authenticated, service_role;
revoke all on function public.listar_tipos_relacionamento_autenticado() from public, anon;
grant execute on function public.listar_tipos_relacionamento_autenticado() to authenticated, service_role;
revoke all on function public.aceitar_convite_familiar_transacional(bigint) from public, anon;
grant execute on function public.aceitar_convite_familiar_transacional(bigint) to authenticated, service_role;

commit;
