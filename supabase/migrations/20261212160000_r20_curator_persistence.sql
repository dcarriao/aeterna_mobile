begin;

-- Sessões modernas ficam ligadas ao Memorial sem alterar sessões legadas.
alter table public.curador_sessoes
  add column if not exists memorial_id bigint references public.memoriais(id) on delete set null;

create table if not exists public.curador_operacoes (
  id bigint generated always as identity primary key,
  sessao_id bigint not null references public.curador_sessoes(id) on delete cascade,
  memorial_id bigint not null references public.memoriais(id) on delete cascade,
  participante_id bigint not null references public.pessoas(id) on delete restrict,
  chave_idempotencia text not null,
  estado text not null default 'recebida' check (estado in (
    'recebida', 'mensagem_persistida', 'resposta_pendente',
    'resposta_gerada', 'resposta_persistida', 'processamento_pendente',
    'proposta_registrada', 'concluida', 'falha_recuperavel', 'falha_definitiva'
  )),
  tentativa integer not null default 1 check (tentativa > 0),
  erro_codigo text,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  bloqueado_ate timestamptz,
  unique (sessao_id, chave_idempotencia)
);

alter table public.curador_mensagens
  add column if not exists chave_idempotencia text,
  add column if not exists autor_id bigint references public.pessoas(id) on delete set null,
  add column if not exists operacao_id bigint references public.curador_operacoes(id) on delete set null,
  add column if not exists proveniencia text,
  add column if not exists estado_processamento text not null default 'persistida',
  add column if not exists erro_processamento text;

update public.curador_mensagens
set chave_idempotencia = 'legado:curador_mensagens:' || id::text
where chave_idempotencia is null;

alter table public.curador_mensagens
  alter column chave_idempotencia set not null;

create unique index if not exists curador_mensagens_sessao_idempotencia_idx
  on public.curador_mensagens(sessao_id, chave_idempotencia);
create index if not exists curador_operacoes_participante_idx
  on public.curador_operacoes(participante_id, atualizado_em desc);
create index if not exists curador_operacoes_memorial_idx
  on public.curador_operacoes(memorial_id, atualizado_em desc);
create index if not exists curador_sessoes_memorial_participante_idx
  on public.curador_sessoes(memorial_id, usuario_id, atualizado_em desc);

alter table public.memorial_biography_proposals
  add column if not exists operacao_id bigint references public.curador_operacoes(id) on delete set null;
create unique index if not exists memorial_biography_proposals_operacao_idx
  on public.memorial_biography_proposals(operacao_id)
  where operacao_id is not null;

drop index if exists public.uq_curador_sessoes_em_andamento_por_usuario;
create unique index if not exists curador_sessoes_legacy_active_idx
  on public.curador_sessoes(usuario_id)
  where status = 'em_andamento' and memorial_id is null;
create unique index if not exists curador_sessoes_memorial_active_idx
  on public.curador_sessoes(memorial_id, usuario_id)
  where status = 'em_andamento' and memorial_id is not null;

create or replace function public.curador_criar_sessao(
  p_titulo text default null,
  p_contexto_inicial text default '',
  p_data_evento date default null,
  p_pessoas jsonb default '[]'::jsonb,
  p_memoria_id bigint default null,
  p_memorial_id bigint default null
)
returns bigint
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); session_id bigint;
begin
  if actor is null then raise exception 'authenticated_person_required' using errcode='42501'; end if;
  if p_memorial_id is not null and not public.pessoa_pode_acessar_memorial(p_memorial_id) then
    raise exception 'memorial_access_denied' using errcode='42501';
  end if;
  insert into public.curador_sessoes(
    titulo, contexto_inicial, contexto_atual, status, data_evento,
    pessoas_json, memoria_id, memorial_id, usuario_id
  ) values (
    nullif(trim(p_titulo), ''), coalesce(p_contexto_inicial, ''), '',
    'em_andamento', p_data_evento, coalesce(p_pessoas, '[]'::jsonb),
    p_memoria_id, p_memorial_id, actor
  ) returning id into session_id;
  return session_id;
end;
$$;

create or replace function public.curator_listar_sessoes(
  p_memorial_id bigint,
  p_limit integer default 20,
  p_before timestamptz default null
)
returns table(
  id bigint, memorial_id bigint, usuario_id bigint, titulo text,
  status text, etapa text, total_turnos integer,
  criado_em timestamp without time zone, atualizado_em timestamp without time zone
)
language sql security definer set search_path = public, pg_temp
as $$
  select s.id, s.memorial_id, s.usuario_id, s.titulo, s.status, s.etapa,
    s.total_turnos, s.criado_em, s.atualizado_em
  from public.curador_sessoes s
  where s.memorial_id = p_memorial_id
    and s.usuario_id = public.pessoa_autenticada_id()
    and (p_before is null or s.atualizado_em < p_before at time zone 'UTC')
  order by s.atualizado_em desc, s.id desc
  limit greatest(1, least(coalesce(p_limit, 20), 100));
$$;

create or replace function public.curator_obter_sessao(p_sessao_id bigint)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare s public.curador_sessoes; actor bigint := public.pessoa_autenticada_id();
begin
  select * into s from public.curador_sessoes where id=p_sessao_id and usuario_id=actor;
  if not found then raise exception 'session_not_found' using errcode='42501'; end if;
  return to_jsonb(s);
end;
$$;

create or replace function public.curator_sessao_contexto(p_sessao_id bigint)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare s public.curador_sessoes; actor bigint := public.pessoa_autenticada_id();
begin
  select * into s from public.curador_sessoes where id=p_sessao_id and usuario_id=actor;
  if not found then raise exception 'session_not_found' using errcode='42501'; end if;
  if s.memorial_id is null then raise exception 'session_memorial_required'; end if;
  if not public.pessoa_pode_acessar_memorial(s.memorial_id) then
    raise exception 'memorial_access_denied' using errcode='42501';
  end if;
  return jsonb_build_object(
    'session', to_jsonb(s),
    'messages', coalesce((
      select jsonb_agg(to_jsonb(m) order by m.ordem, m.id)
      from public.curador_mensagens m where m.sessao_id=s.id
    ), '[]'::jsonb),
    'memorial_context', public.curator_memorial_context(s.memorial_id)
  );
end;
$$;

create or replace function public.curator_listar_mensagens_page(
  p_sessao_id bigint,
  p_limit integer default 50,
  p_before_id bigint default null
)
returns table(
  id bigint, sessao_id bigint, role text, conteudo text, ordem integer,
  tipo text, criado_em timestamp without time zone, autor_id bigint,
  operacao_id bigint, proveniencia text, estado_processamento text
)
language sql security definer set search_path = public, pg_temp
as $$
  select m.id,m.sessao_id,m.role,m.conteudo,m.ordem,m.tipo,m.criado_em,
    m.autor_id,m.operacao_id,m.proveniencia,m.estado_processamento
  from public.curador_mensagens m
  join public.curador_sessoes s on s.id=m.sessao_id
  where m.sessao_id=p_sessao_id
    and s.usuario_id=public.pessoa_autenticada_id()
    and (p_before_id is null or m.id < p_before_id)
  order by m.id desc
  limit greatest(1, least(coalesce(p_limit, 50), 100));
$$;

-- Wrapper compatível com o Curador contextual existente.
create or replace function public.curador_salvar_mensagem(
  p_sessao_id bigint, p_role text, p_conteudo text,
  p_tipo text default null, p_chave_idempotencia text default null
)
returns bigint
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); s public.curador_sessoes;
  v_id bigint; v_ordem integer; key text;
begin
  select * into s from public.curador_sessoes where id=p_sessao_id and usuario_id=actor for update;
  if not found then raise exception 'session_not_found' using errcode='42501'; end if;
  if p_role not in ('user','assistant','system') then raise exception 'invalid_message_role'; end if;
  key := coalesce(nullif(trim(p_chave_idempotencia), ''),
    'legacy:' || p_sessao_id::text || ':' || md5(coalesce(p_role,'') || ':' || coalesce(p_conteudo,'')) || ':' || clock_timestamp()::text);
  select id into v_id from public.curador_mensagens where sessao_id=p_sessao_id and chave_idempotencia=key;
  if v_id is not null then return v_id; end if;
  select coalesce(max(ordem),0)+1 into v_ordem from public.curador_mensagens where sessao_id=p_sessao_id;
  insert into public.curador_mensagens(sessao_id,role,conteudo,ordem,tipo,chave_idempotencia,autor_id,proveniencia)
  values(p_sessao_id,p_role,p_conteudo,v_ordem,p_tipo,key,case when p_role='user' then actor end,'sessao');
  returning id into v_id;
  if p_role='user' then
    update public.curador_sessoes set contexto_atual=p_conteudo,total_turnos=total_turnos+1 where id=p_sessao_id;
  end if;
  return v_id;
end;
$$;

create or replace function public.curador_salvar_mensagem(
  p_sessao_id bigint, p_role text, p_conteudo text, p_tipo text default null
)
returns bigint
language sql security definer set search_path = public, pg_temp
as $$
  select public.curador_salvar_mensagem(p_sessao_id, p_role, p_conteudo, p_tipo, null);
$$;

create or replace function public.curador_finalizar_sessao(
  p_sessao_id bigint, p_contexto_atual text, p_status text default 'concluida'
)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not exists(select 1 from public.curador_sessoes where id=p_sessao_id and usuario_id=public.pessoa_autenticada_id()) then
    raise exception 'session_not_found' using errcode='42501';
  end if;
  if p_status not in ('concluida','cancelada') then raise exception 'invalid_session_status'; end if;
  update public.curador_sessoes set status=p_status, contexto_atual=coalesce(p_contexto_atual, '') where id=p_sessao_id;
end; $$;

create or replace function public.curador_cancelar_sessao(p_sessao_id bigint)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  perform public.curador_finalizar_sessao(p_sessao_id, '', 'cancelada');
end; $$;

create or replace function public.curator_begin_operation(
  p_sessao_id bigint, p_chave_idempotencia text, p_conteudo text
)
returns jsonb
language plpgsql security definer set search_path=public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); s public.curador_sessoes;
  op public.curador_operacoes; v_id bigint; v_ordem integer;
begin
  if actor is null then raise exception 'authenticated_person_required' using errcode='42501'; end if;
  if nullif(trim(p_chave_idempotencia),'') is null or nullif(trim(p_conteudo),'') is null then
    raise exception 'operation_key_and_content_required';
  end if;
  select * into s from public.curador_sessoes where id=p_sessao_id and usuario_id=actor for update;
  if not found then raise exception 'session_not_found' using errcode='42501'; end if;
  if s.memorial_id is null then raise exception 'session_memorial_required'; end if;
  select * into op from public.curador_operacoes where sessao_id=s.id and chave_idempotencia=trim(p_chave_idempotencia) for update;
  if found then
    if op.estado in ('concluida','proposta_registrada','resposta_persistida') then
      return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state',op.estado,'retry',false);
    end if;
    if op.bloqueado_ate is not null and op.bloqueado_ate>now() then
      return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state','em_andamento','retry',false);
    end if;
    update public.curador_operacoes set estado='resposta_pendente',tentativa=tentativa+1,bloqueado_ate=now()+interval '90 seconds',atualizado_em=now() where id=op.id returning * into op;
    return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state',op.estado,'retry',true);
  end if;
  insert into public.curador_operacoes(sessao_id,memorial_id,participante_id,chave_idempotencia,estado,bloqueado_ate)
  values(s.id,s.memorial_id,actor,trim(p_chave_idempotencia),'recebida',now()+interval '90 seconds') returning * into op;
  select coalesce(max(ordem),0)+1 into v_ordem from public.curador_mensagens where sessao_id=s.id;
  insert into public.curador_mensagens(sessao_id,role,conteudo,ordem,chave_idempotencia,autor_id,operacao_id,proveniencia,estado_processamento)
  values(s.id,'user',p_conteudo,v_ordem,'operation:user:'||op.id::text,actor,op.id,'sessao','persistida') returning id into v_id;
  update public.curador_operacoes set estado='resposta_pendente',atualizado_em=now() where id=op.id returning * into op;
  update public.curador_sessoes set contexto_atual=p_conteudo,total_turnos=total_turnos+1 where id=s.id;
  return jsonb_build_object('operation_id',op.id,'session_id',s.id,'human_message_id',v_id,'state',op.estado,'retry',false);
end;
$$;

create or replace function public.curator_persist_ai_response(
  p_operation_id bigint, p_conteudo text, p_proveniencia text default 'curator-ai'
)
returns jsonb
language plpgsql security definer set search_path=public,pg_temp
as $$
declare op public.curador_operacoes; v_id bigint; v_ordem integer;
begin
  select * into op from public.curador_operacoes where id=p_operation_id for update;
  if not found then raise exception 'operation_not_found'; end if;
  select id into v_id from public.curador_mensagens where operacao_id=op.id and role='assistant';
  if v_id is null then
    select coalesce(max(ordem),0)+1 into v_ordem from public.curador_mensagens where sessao_id=op.sessao_id;
    insert into public.curador_mensagens(sessao_id,role,conteudo,ordem,chave_idempotencia,operacao_id,proveniencia,estado_processamento)
    values(op.sessao_id,'assistant',p_conteudo,v_ordem,'operation:assistant:'||op.id::text,op.id,p_proveniencia,'persistida') returning id into v_id;
  end if;
  update public.curador_operacoes set estado='processamento_pendente',bloqueado_ate=null,atualizado_em=now() where id=op.id and estado not in ('concluida','proposta_registrada');
  return jsonb_build_object('operation_id',op.id,'assistant_message_id',v_id,'state','processamento_pendente');
end;
$$;

create or replace function public.curator_register_operation_result(
  p_operation_id bigint, p_fact text, p_evidencias text default null,
  p_fontes jsonb default '[]'::jsonb, p_perguntas jsonb default '[]'::jsonb,
  p_lacunas jsonb default '[]'::jsonb, p_duplicidades jsonb default '[]'::jsonb,
  p_contradicoes jsonb default '[]'::jsonb
)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare op public.curador_operacoes; proposal_id bigint;
begin
  select * into op from public.curador_operacoes where id=p_operation_id for update;
  if not found then raise exception 'operation_not_found'; end if;
  if nullif(trim(coalesce(p_fact,'')), '') is not null then
    select id into proposal_id
    from public.memorial_biography_proposals
    where operacao_id=op.id;
    if proposal_id is null then
      insert into public.memorial_biography_proposals(
        memorial_id,proposto_por,biografia_proposta,evidencias,fontes,
        perguntas_complementares,lacunas,duplicidades,contradicoes,operacao_id
      ) values(
        op.memorial_id,op.participante_id,trim(p_fact),p_evidencias,coalesce(p_fontes,'[]'::jsonb),
        coalesce(p_perguntas,'[]'::jsonb),coalesce(p_lacunas,'[]'::jsonb),
        coalesce(p_duplicidades,'[]'::jsonb),coalesce(p_contradicoes,'[]'::jsonb),op.id
      ) returning id into proposal_id;
    else
      update public.memorial_biography_proposals
      set atualizado_em=now()
      where id=proposal_id;
    end if;
    update public.curador_operacoes set estado='proposta_registrada',atualizado_em=now() where id=op.id;
  else
    update public.curador_operacoes set estado='concluida',atualizado_em=now() where id=op.id;
  end if;
  return jsonb_build_object('operation_id',op.id,'proposal_id',proposal_id,'state',case when proposal_id is null then 'concluida' else 'proposta_registrada' end);
end; $$;

create or replace function public.curator_mark_operation_failure(
  p_operation_id bigint, p_error_code text, p_retryable boolean default true
)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare state text := case when p_retryable then 'falha_recuperavel' else 'falha_definitiva' end;
begin
  update public.curador_operacoes set estado=state,erro_codigo=left(p_error_code,200),bloqueado_ate=null,atualizado_em=now() where id=p_operation_id;
  if not found then raise exception 'operation_not_found'; end if;
  return jsonb_build_object('operation_id',p_operation_id,'state',state);
end; $$;

drop view if exists public.curador_sessao_ativa_por_usuario;
create view public.curador_sessao_ativa_por_usuario as
select s.* from public.curador_sessoes s
where s.usuario_id=public.pessoa_autenticada_id() and s.status='em_andamento'
order by s.atualizado_em desc limit 1;

alter table public.curador_operacoes enable row level security;
drop policy if exists curador_operacoes_select on public.curador_operacoes;
create policy curador_operacoes_select on public.curador_operacoes for select to authenticated
  using (participante_id=public.pessoa_autenticada_id());

drop policy if exists cs_select on public.curador_sessoes;
drop policy if exists cs_insert on public.curador_sessoes;
drop policy if exists cs_update on public.curador_sessoes;
drop policy if exists "mvp anon select curador_sessoes" on public.curador_sessoes;
drop policy if exists "mvp anon insert curador_sessoes" on public.curador_sessoes;
drop policy if exists "mvp anon update curador_sessoes" on public.curador_sessoes;
drop policy if exists "mvp anon delete curador_sessoes" on public.curador_sessoes;
create policy curador_sessoes_select_owner on public.curador_sessoes for select to authenticated
  using (usuario_id=public.pessoa_autenticada_id());
create policy curador_sessoes_insert_owner on public.curador_sessoes for insert to authenticated
  with check (usuario_id=public.pessoa_autenticada_id());
create policy curador_sessoes_update_owner on public.curador_sessoes for update to authenticated
  using (usuario_id=public.pessoa_autenticada_id()) with check (usuario_id=public.pessoa_autenticada_id());

alter table public.curador_mensagens enable row level security;
drop policy if exists "mvp anon select curador_mensagens" on public.curador_mensagens;
drop policy if exists "mvp anon insert curador_mensagens" on public.curador_mensagens;
drop policy if exists "mvp anon update curador_mensagens" on public.curador_mensagens;
drop policy if exists "mvp anon delete curador_mensagens" on public.curador_mensagens;
drop policy if exists curador_mensagens_select_owner on public.curador_mensagens;
create policy curador_mensagens_select_owner on public.curador_mensagens for select to authenticated
  using (exists(select 1 from public.curador_sessoes s where s.id=sessao_id and s.usuario_id=public.pessoa_autenticada_id()));

revoke all on public.curador_operacoes from anon, authenticated;
grant select on public.curador_operacoes to authenticated;
revoke all on function public.curador_criar_sessao(text,text,date,jsonb,bigint,bigint), public.curator_listar_sessoes(bigint,integer,timestamptz), public.curator_obter_sessao(bigint), public.curator_sessao_contexto(bigint), public.curator_listar_mensagens_page(bigint,integer,bigint), public.curador_salvar_mensagem(bigint,text,text,text), public.curador_salvar_mensagem(bigint,text,text,text,text), public.curador_finalizar_sessao(bigint,text,text), public.curador_cancelar_sessao(bigint), public.curator_begin_operation(bigint,text,text) from public, anon;
grant execute on function public.curador_criar_sessao(text,text,date,jsonb,bigint,bigint), public.curator_listar_sessoes(bigint,integer,timestamptz), public.curator_obter_sessao(bigint), public.curator_sessao_contexto(bigint), public.curator_listar_mensagens_page(bigint,integer,bigint), public.curador_salvar_mensagem(bigint,text,text,text), public.curador_salvar_mensagem(bigint,text,text,text,text), public.curador_finalizar_sessao(bigint,text,text), public.curador_cancelar_sessao(bigint), public.curator_begin_operation(bigint,text,text) to authenticated;
revoke all on function public.curator_persist_ai_response(bigint,text,text), public.curator_register_operation_result(bigint,text,text,jsonb,jsonb,jsonb,jsonb,jsonb), public.curator_mark_operation_failure(bigint,text,boolean) from public, anon, authenticated;
grant execute on function public.curator_persist_ai_response(bigint,text,text), public.curator_register_operation_result(bigint,text,text,jsonb,jsonb,jsonb,jsonb,jsonb), public.curator_mark_operation_failure(bigint,text,boolean) to service_role;

commit;
