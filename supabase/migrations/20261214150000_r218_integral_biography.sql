begin;

alter table public.memorial_biography_proposals
  add column if not exists proposta_tipo text not null default 'conhecimento',
  add column if not exists biografia_base text,
  add column if not exists biografia_base_versao integer,
  add column if not exists chave_idempotencia text;

alter table public.memorial_biography_proposals
  drop constraint if exists memorial_biography_proposals_proposta_tipo_check;
alter table public.memorial_biography_proposals
  add constraint memorial_biography_proposals_proposta_tipo_check
  check (proposta_tipo in ('conhecimento', 'biografia_integral'));

create unique index if not exists memorial_biography_proposals_memorial_idempotency_idx
  on public.memorial_biography_proposals(memorial_id, chave_idempotencia)
  where chave_idempotencia is not null;

create or replace function public.criar_proposta_biografia_integral(
  p_memorial_id bigint,
  p_biografia text,
  p_evidencias text default null,
  p_fontes jsonb default '[]'::jsonb,
  p_perguntas_complementares jsonb default '[]'::jsonb,
  p_lacunas jsonb default '[]'::jsonb,
  p_duplicidades jsonb default '[]'::jsonb,
  p_contradicoes jsonb default '[]'::jsonb,
  p_chave_idempotencia text default null
)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  memorial public.memoriais;
  proposta public.memorial_biography_proposals;
  base_versao integer;
  chave text := nullif(trim(p_chave_idempotencia), '');
begin
  if actor is null then
    raise exception 'authenticated_person_required' using errcode = '42501';
  end if;
  if not public.pessoa_pode_acessar_memorial(p_memorial_id) then
    raise exception 'memorial_access_denied' using errcode = '42501';
  end if;
  if nullif(trim(coalesce(p_biografia, '')), '') is null then
    raise exception 'integral_biography_required';
  end if;
  if chave is null then
    raise exception 'idempotency_key_required';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended('biografia-integral:' || p_memorial_id::text || ':' || chave, 0)
  );

  select * into proposta
  from public.memorial_biography_proposals
  where memorial_id = p_memorial_id and chave_idempotencia = chave
  for update;
  if found then return proposta; end if;

  select * into memorial
  from public.memoriais
  where id = p_memorial_id
  for update;
  if not found then raise exception 'memorial_not_found'; end if;

  select coalesce(max(v.versao), 0)::integer
    into base_versao
  from public.memorial_biography_versions v
  where v.memorial_id = p_memorial_id;

  insert into public.memorial_biography_proposals(
    memorial_id, proposto_por, biografia_proposta, biografia_base,
    biografia_base_versao, proposta_tipo, chave_idempotencia,
    evidencias, fontes, perguntas_complementares, lacunas,
    duplicidades, contradicoes
  ) values (
    p_memorial_id, actor, trim(p_biografia), memorial.biografia,
    base_versao, 'biografia_integral', chave,
    p_evidencias, coalesce(p_fontes, '[]'::jsonb),
    coalesce(p_perguntas_complementares, '[]'::jsonb),
    coalesce(p_lacunas, '[]'::jsonb),
    coalesce(p_duplicidades, '[]'::jsonb),
    coalesce(p_contradicoes, '[]'::jsonb)
  ) returning * into proposta;
  return proposta;
end;
$$;

create or replace function public.curator_memorial_context(p_memorial_id bigint)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  memorial_row public.memoriais;
  canonical_id bigint;
  context jsonb;
begin
  if not public.pessoa_pode_acessar_memorial(p_memorial_id) then
    raise exception 'memorial_access_denied' using errcode = '42501';
  end if;
  select * into memorial_row from public.memoriais where id = p_memorial_id;
  if not found then raise exception 'memorial_not_found'; end if;

  select candidate.id into canonical_id
  from (
    select p.id, p.falecido, mp.created_at,
      (lower(trim(p.nome)) = lower(trim(memorial_row.nome))) as same_name
    from public.memorial_pessoas mp
    join public.pessoas p on p.id = mp.pessoa_id
    where mp.memorial_id = p_memorial_id
  ) candidate
  order by candidate.same_name desc, candidate.falecido desc, candidate.created_at asc
  limit 1;

  select jsonb_build_object(
    'version', 3,
    'memorial', jsonb_build_object(
      'id', memorial_row.id, 'nome', memorial_row.nome,
      'parentesco', memorial_row.parentesco, 'biografia', coalesce(memorial_row.biografia, ''),
      'data_nascimento', memorial_row.data_nascimento, 'data_falecimento', memorial_row.data_falecimento
    ),
    'pessoa_canonica', coalesce((
      select jsonb_build_object(
        'id', p.id, 'nome', p.nome, 'sobrenome', p.sobrenome,
        'data_nascimento', p.data_nascimento, 'data_falecimento', p.data_falecimento,
        'falecido', p.falecido, 'tipo', p.tipo, 'especie', p.especie, 'raca', p.raca
      ) from public.pessoas p where p.id = canonical_id
    ), '{}'::jsonb),
    'participantes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'nome', p.nome, 'sobrenome', p.sobrenome, 'tipo', p.tipo,
        'falecido', p.falecido, 'especie', p.especie, 'raca', p.raca, 'papel', mp.papel
      ) order by p.nome, p.id)
      from public.memorial_pessoas mp
      join public.pessoas p on p.id = mp.pessoa_id
      where mp.memorial_id = p_memorial_id
    ), '[]'::jsonb),
    'relacionamentos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'pessoa_id', other_p.id, 'nome', other_p.nome, 'sobrenome', other_p.sobrenome,
        'tipo', r.tipo,
        'relacao_com_pessoa', case when r.pessoa_a_id = canonical_id then r.relacao_b_para_a else r.relacao_a_para_b end,
        'confirmado', r.confirmado
      ) order by other_p.nome)
      from (
        select distinct on (least(r.pessoa_a_id, r.pessoa_b_id), greatest(r.pessoa_a_id, r.pessoa_b_id)) r.*
        from public.pessoas_relacionamentos r
        where (r.pessoa_a_id = canonical_id or r.pessoa_b_id = canonical_id)
          and r.confirmado = true
          and exists (
            select 1 from public.memorial_pessoas linked
            where linked.memorial_id = p_memorial_id
              and linked.pessoa_id = case when r.pessoa_a_id = canonical_id then r.pessoa_b_id else r.pessoa_a_id end
          )
        order by least(r.pessoa_a_id, r.pessoa_b_id), greatest(r.pessoa_a_id, r.pessoa_b_id), r.id
      ) r
      join public.pessoas other_p on other_p.id = case when r.pessoa_a_id = canonical_id then r.pessoa_b_id else r.pessoa_a_id end
    ), '[]'::jsonb),
    'memorias', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', m.id, 'titulo', m.titulo, 'conteudo', m.conteudo,
        'data_evento', m.data_evento, 'usuario_id', m.usuario_id
      ) order by m.data_evento nulls last, m.id)
      from public.memorias m
      where (
        m.memorial_id = p_memorial_id
        or exists(select 1 from public.memoria_memoriais mm where mm.memorial_id = p_memorial_id and mm.memoria_id = m.id)
        or exists(
          select 1 from public.conteudo_permissoes cp
          where cp.tipo_conteudo = 'memoria' and cp.conteudo_id = m.id
            and cp.pessoa_id = canonical_id and cp.papel = 'participante'
        )
      )
      and (m.visibilidade <> 'privado' or m.usuario_id = memorial_row.usuario_id or actor = memorial_row.usuario_id)
    ), '[]'::jsonb),
    'contribuicoes_aprovadas', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'texto', c.texto, 'tipo', c.tipo_contribuicao,
        'autor_id', coalesce(c.contribuidor_pessoa_id, c.usuario_dono_id),
        'autor_nome', c.usuario_contribuidor_nome, 'criado_em', c.criado_em
      ) order by c.criado_em)
      from public.contribuicoes c
      where c.memorial_id = p_memorial_id and c.status = 'aprovado'
    ), '[]'::jsonb),
    'enriquecimentos_aprovados', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'tipo', p.proposta_tipo, 'texto', p.biografia_proposta,
        'autor_id', p.proposto_por, 'fontes', p.fontes,
        'evidencias', p.evidencias, 'aprovado_em', p.avaliado_em
      ) order by p.avaliado_em)
      from public.memorial_biography_proposals p
      where p.memorial_id = p_memorial_id and p.status = 'aprovada'
    ), '[]'::jsonb),
    'conhecimento_biografico_aprovado', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'texto', p.biografia_proposta,
        'fontes', p.fontes, 'evidencias', p.evidencias
      ) order by p.avaliado_em)
      from public.memorial_biography_proposals p
      where p.memorial_id = p_memorial_id
        and p.status = 'aprovada'
        and p.proposta_tipo = 'conhecimento'
    ), '[]'::jsonb),
    'conversa_historica', case
      when memorial_row.conversa_curador is null or trim(memorial_row.conversa_curador) = '' then '[]'::jsonb
      else memorial_row.conversa_curador::jsonb
    end
  ) into context;
  return context;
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
  current_version integer;
  nova_versao integer;
begin
  select * into proposta
  from public.memorial_biography_proposals
  where id = p_proposta_id
  for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial from public.memoriais where id = proposta.memorial_id for update;
  if memorial.usuario_id is distinct from actor then
    raise exception 'memorial_owner_required' using errcode = '42501';
  end if;
  if proposta.status <> 'aprovada' then raise exception 'proposal_not_approved'; end if;
  if proposta.proposta_tipo <> 'biografia_integral' then
    raise exception 'integral_biography_proposal_required';
  end if;
  if proposta.publicada_em is not null then return proposta; end if;

  select coalesce(max(v.versao), 0)::integer into current_version
  from public.memorial_biography_versions v
  where v.memorial_id = memorial.id;
  if proposta.biografia_base_versao is distinct from current_version
     or proposta.biografia_base is distinct from memorial.biografia then
    raise exception 'biography_base_outdated';
  end if;

  select current_version + 1 into nova_versao;
  update public.memoriais set biografia = trim(proposta.biografia_proposta) where id = memorial.id;
  insert into public.memorial_biography_versions(memorial_id, proposta_id, biografia, versao, publicado_por)
  values (memorial.id, proposta.id, trim(proposta.biografia_proposta), nova_versao, actor);
  update public.memorial_biography_proposals
  set publicada_em = now(), publicada_por = actor,
      trecho_aplicado = trim(proposta.biografia_proposta), atualizado_em = now()
  where id = proposta.id
  returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(
    proposta_id, alterado_por, acao, texto_anterior, texto_novo
  ) values (proposta.id, actor, 'publicada', memorial.biografia, trim(proposta.biografia_proposta));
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
  current_version integer;
  nova_versao integer;
begin
  select * into proposta from public.memorial_biography_proposals where id = p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial from public.memoriais where id = proposta.memorial_id for update;
  if memorial.usuario_id is distinct from actor then
    raise exception 'memorial_owner_required' using errcode = '42501';
  end if;
  if proposta.status <> 'aprovada' or proposta.publicada_em is null then
    raise exception 'proposal_not_revertible';
  end if;
  if exists (
    select 1 from public.memorial_biography_versions v
    where v.memorial_id = memorial.id and v.publicado_em > proposta.publicada_em
  ) then raise exception 'newer_biography_version_exists'; end if;

  select coalesce(max(v.versao), 0)::integer into current_version
  from public.memorial_biography_versions v where v.memorial_id = memorial.id;
  if proposta.proposta_tipo = 'biografia_integral' then
    if proposta.biografia_anterior is null then raise exception 'proposal_not_revertible'; end if;
    update public.memoriais set biografia = proposta.biografia_anterior where id = memorial.id;
    insert into public.memorial_biography_versions(memorial_id, proposta_id, biografia, versao, publicado_por)
    values (memorial.id, null, proposta.biografia_anterior, current_version + 1, actor);
    update public.memorial_biography_proposals
    set status = 'revertida', avaliado_por = actor, avaliado_em = now(), atualizado_em = now()
    where id = proposta.id returning * into proposta;
    insert into public.memorial_biography_proposal_revisions(
      proposta_id, alterado_por, acao, texto_anterior, texto_novo
    ) values (proposta.id, actor, 'revertida', memorial.biografia, proposta.biografia_anterior);
    return proposta;
  end if;

  atual := coalesce(memorial.biografia, '');
  trecho := trim(proposta.trecho_aplicado);
  pos := strpos(atual, trecho);
  if pos = 0 then raise exception 'applied_text_not_found'; end if;
  removido := nullif(btrim(substring(atual from 1 for pos - 1) || ' ' || substring(atual from pos + length(trecho)), E' \n\r\t'), '');
  update public.memoriais set biografia = removido where id = memorial.id;
  insert into public.memorial_biography_versions(memorial_id, proposta_id, biografia, versao, publicado_por)
  values (memorial.id, null, coalesce(removido, ''), current_version + 1, actor);
  update public.memorial_biography_proposals
  set status = 'revertida', avaliado_por = actor, avaliado_em = now(), atualizado_em = now()
  where id = proposta.id returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(
    proposta_id, alterado_por, acao, texto_anterior, texto_novo
  ) values (proposta.id, actor, 'revertida', atual, removido);
  return proposta;
end;
$$;

revoke all on function public.criar_proposta_biografia_integral(bigint,text,text,jsonb,jsonb,jsonb,jsonb,jsonb,text) from public, anon;
grant execute on function public.criar_proposta_biografia_integral(bigint,text,text,jsonb,jsonb,jsonb,jsonb,jsonb,text) to authenticated, service_role;

commit;
