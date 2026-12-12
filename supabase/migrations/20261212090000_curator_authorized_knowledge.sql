begin;

create table if not exists public.memorial_curator_history_processing (
  id bigint generated always as identity primary key,
  memorial_id bigint not null references public.memoriais(id) on delete cascade,
  source_key text not null,
  source_role text not null,
  source_person_id bigint references public.pessoas(id) on delete set null,
  status text not null check (status in ('processado', 'sem_fato', 'erro')),
  resultado jsonb,
  erro text,
  processado_por bigint references public.pessoas(id) on delete set null,
  processado_em timestamptz not null default now(),
  unique (memorial_id, source_key)
);

alter table public.memorial_curator_history_processing enable row level security;
revoke all on public.memorial_curator_history_processing from anon, authenticated;
grant select on public.memorial_curator_history_processing to authenticated;
create policy memorial_curator_history_processing_select
  on public.memorial_curator_history_processing for select to authenticated
  using (public.pessoa_pode_acessar_memorial(memorial_id));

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

  select * into memorial_row from public.memoriais where id=p_memorial_id;
  if not found then raise exception 'memorial_not_found'; end if;

  select candidate.id into canonical_id
  from (
    select p.id, p.falecido, mp.created_at,
      (lower(trim(p.nome)) = lower(trim(memorial_row.nome))) as same_name
    from public.memorial_pessoas mp
    join public.pessoas p on p.id=mp.pessoa_id
    where mp.memorial_id=p_memorial_id and p.tipo='humano'
  ) candidate
  order by candidate.same_name desc, candidate.falecido desc, candidate.created_at asc
  limit 1;

  select jsonb_build_object(
    'version', 1,
    'memorial', jsonb_build_object(
      'id', memorial_row.id,
      'nome', memorial_row.nome,
      'parentesco', memorial_row.parentesco,
      'biografia', coalesce(memorial_row.biografia, ''),
      'data_nascimento', memorial_row.data_nascimento,
      'data_falecimento', memorial_row.data_falecimento
    ),
    'pessoa_canonica', coalesce((
      select jsonb_build_object(
        'id', p.id, 'nome', p.nome, 'sobrenome', p.sobrenome,
        'data_nascimento', p.data_nascimento,
        'data_falecimento', p.data_falecimento,
        'falecido', p.falecido, 'tipo', p.tipo
      ) from public.pessoas p where p.id=canonical_id
    ), '{}'::jsonb),
    'relacionamentos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'pessoa_id', other_p.id,
        'nome', other_p.nome,
        'sobrenome', other_p.sobrenome,
        'tipo', r.tipo,
        'relacao_com_pessoa', case when r.pessoa_a_id=canonical_id
          then r.relacao_b_para_a else r.relacao_a_para_b end,
        'confirmado', r.confirmado
      ) order by other_p.nome)
      from (
        select distinct on (least(r.pessoa_a_id,r.pessoa_b_id), greatest(r.pessoa_a_id,r.pessoa_b_id)) r.*
        from public.pessoas_relacionamentos r
        where (r.pessoa_a_id=canonical_id or r.pessoa_b_id=canonical_id)
          and r.confirmado=true
          and exists (
            select 1 from public.memorial_pessoas linked
            where linked.memorial_id=p_memorial_id
              and linked.pessoa_id = case when r.pessoa_a_id=canonical_id then r.pessoa_b_id else r.pessoa_a_id end
          )
        order by least(r.pessoa_a_id,r.pessoa_b_id), greatest(r.pessoa_a_id,r.pessoa_b_id), r.id
      ) r
      join public.pessoas other_p on other_p.id=case when r.pessoa_a_id=canonical_id then r.pessoa_b_id else r.pessoa_a_id end
    ), '[]'::jsonb),
    'memorias', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', m.id, 'titulo', m.titulo, 'conteudo', m.conteudo,
        'data_evento', m.data_evento, 'usuario_id', m.usuario_id
      ) order by m.data_evento nulls last, m.id)
      from public.memorias m
      where (
        m.memorial_id=p_memorial_id
        or exists (
          select 1 from public.conteudo_permissoes cp
          where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id
            and cp.pessoa_id=canonical_id and cp.papel='participante'
        )
      )
      and (m.visibilidade <> 'privado' or m.usuario_id=memorial_row.usuario_id or actor=memorial_row.usuario_id)
    ), '[]'::jsonb),
    'contribuicoes_aprovadas', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'texto', c.texto, 'tipo', c.tipo_contribuicao,
        'autor_id', coalesce(c.contribuidor_pessoa_id,c.usuario_dono_id),
        'autor_nome', c.usuario_contribuidor_nome,
        'criado_em', c.criado_em
      ) order by c.criado_em)
      from public.contribuicoes c
      where c.memorial_id=p_memorial_id and c.status='aprovado'
    ), '[]'::jsonb),
    'enriquecimentos_aprovados', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'texto', p.biografia_proposta,
        'autor_id', p.proposto_por, 'fontes', p.fontes,
        'evidencias', p.evidencias, 'aprovado_em', p.avaliado_em
      ) order by p.avaliado_em)
      from public.memorial_biography_proposals p
      where p.memorial_id=p_memorial_id and p.status='aprovada'
    ), '[]'::jsonb),
    'conversa_historica', case
      when memorial_row.conversa_curador is null or trim(memorial_row.conversa_curador)='' then '[]'::jsonb
      else memorial_row.conversa_curador::jsonb
    end
  ) into context;
  return context;
end;
$$;

create or replace function public.curator_memorial_history_pending(
  p_memorial_id bigint,
  p_limit integer default 20
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); result jsonb;
begin
  if not public.pessoa_pode_acessar_memorial(p_memorial_id) then
    raise exception 'memorial_access_denied' using errcode='42501';
  end if;
  if not exists (select 1 from public.memoriais where id=p_memorial_id and usuario_id=actor) then
    raise exception 'memorial_owner_required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(item order by item->>'ordem'), '[]'::jsonb) into result
  from (
    select jsonb_build_object(
      'source_key', md5(p_memorial_id::text||':'||x.ord::text||':'||coalesce(x.item->>'role','')||':'||coalesce(x.item->>'content','')),
      'ordem', x.ord,
      'role', x.item->>'role',
      'content', x.item->>'content',
      'usuario_id', nullif(x.item->>'usuario_id','')::bigint,
      'usuario_nome', x.item->>'usuario_nome'
    ) as item
    from public.memoriais m
    cross join lateral jsonb_array_elements(coalesce(m.conversa_curador::jsonb,'[]'::jsonb)) with ordinality x(item,ord)
    where m.id=p_memorial_id and x.item->>'role'='user'
      and nullif(trim(x.item->>'content'),'') is not null
      and not exists (
        select 1 from public.memorial_curator_history_processing h
        where h.memorial_id=p_memorial_id
          and h.source_key=md5(p_memorial_id::text||':'||x.ord::text||':'||coalesce(x.item->>'role','')||':'||coalesce(x.item->>'content',''))
      )
    order by x.ord
    limit greatest(1, least(coalesce(p_limit,20),100))
  ) pending;
  return result;
end;
$$;

create or replace function public.curator_memorial_history_item(
  p_memorial_id bigint,
  p_source_key text
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); result jsonb;
begin
  if not exists (select 1 from public.memoriais where id=p_memorial_id and usuario_id=actor) then
    raise exception 'memorial_owner_required' using errcode='42501';
  end if;
  select jsonb_build_object(
    'source_key', md5(p_memorial_id::text||':'||x.ord::text||':'||coalesce(x.item->>'role','')||':'||coalesce(x.item->>'content','')),
    'ordem', x.ord, 'role', x.item->>'role', 'content', x.item->>'content',
    'usuario_id', nullif(x.item->>'usuario_id','')::bigint, 'usuario_nome', x.item->>'usuario_nome'
  ) into result
  from public.memoriais m
  cross join lateral jsonb_array_elements(coalesce(m.conversa_curador::jsonb,'[]'::jsonb)) with ordinality x(item,ord)
  where m.id=p_memorial_id
    and md5(p_memorial_id::text||':'||x.ord::text||':'||coalesce(x.item->>'role','')||':'||coalesce(x.item->>'content',''))=p_source_key;
  if result is null then raise exception 'history_item_not_found'; end if;
  if exists (select 1 from public.memorial_curator_history_processing where memorial_id=p_memorial_id and source_key=p_source_key) then
    raise exception 'history_item_already_processed';
  end if;
  return result;
end;
$$;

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
declare actor bigint:=public.pessoa_autenticada_id(); proposal_id bigint;
begin
  if not exists (select 1 from public.memoriais where id=p_memorial_id and usuario_id=actor) then
    raise exception 'memorial_owner_required' using errcode='42501';
  end if;
  if p_status not in ('processado','sem_fato','erro') then raise exception 'invalid_processing_status'; end if;
  insert into public.memorial_curator_history_processing(memorial_id,source_key,source_role,source_person_id,status,resultado,processado_por)
  values(p_memorial_id,p_source_key,p_source_role,p_source_person_id,p_status,p_resultado,actor)
  on conflict (memorial_id,source_key) do nothing;
  if p_status='processado' and nullif(trim(coalesce(p_fact,'')),'') is not null then
    insert into public.memorial_biography_proposals(memorial_id,proposto_por,biografia_proposta,evidencias,fontes)
    values(p_memorial_id,coalesce(p_source_person_id,actor),trim(p_fact),p_resultado->>'evidencias',jsonb_build_array(p_source_key))
    returning id into proposal_id;
  end if;
  return jsonb_build_object('proposal_id',proposal_id,'status',p_status,'source_key',p_source_key);
end;
$$;

revoke all on function public.curator_memorial_context(bigint), public.curator_memorial_history_pending(bigint,integer), public.curator_memorial_history_item(bigint,text), public.registrar_curator_history_extraction(bigint,text,text,bigint,text,jsonb,text) from public, anon;
grant execute on function public.curator_memorial_context(bigint), public.curator_memorial_history_pending(bigint,integer), public.curator_memorial_history_item(bigint,text), public.registrar_curator_history_extraction(bigint,text,text,bigint,text,jsonb,text) to authenticated, service_role;

commit;
