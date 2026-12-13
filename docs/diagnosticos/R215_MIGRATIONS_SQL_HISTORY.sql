-- R215 remote migration history, recovered read-only from
-- supabase_migrations.schema_migrations on 2026-12-13.
-- This file is documentary only. It is not under supabase/migrations and must
-- not be applied again.

-- version: 20261213203123
-- name: r215_memory_session_operations
begin;

alter table public.curador_operacoes
  alter column memorial_id drop not null;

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
  if p_memoria_id is not null and not public.pessoa_pode_acessar_memoria(p_memoria_id) then
    raise exception 'memory_access_denied' using errcode='42501';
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

create or replace function public.curator_sessao_contexto(p_sessao_id bigint)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  s public.curador_sessoes;
  actor bigint := public.pessoa_autenticada_id();
  context jsonb;
  options jsonb;
  perspective text;
  instructions text;
  actor_row jsonb;
  author_id bigint;
begin
  select * into s from public.curador_sessoes
  where id = p_sessao_id and usuario_id = actor;
  if not found then raise exception 'session_not_found' using errcode='42501'; end if;
  if s.memorial_id is not null then
    if not public.pessoa_pode_acessar_memorial(s.memorial_id) then
      raise exception 'memorial_access_denied' using errcode='42501';
    end if;
    context := public.curator_memorial_context(s.memorial_id);
  else
    if s.memoria_id is not null and not public.pessoa_pode_acessar_memoria(s.memoria_id) then
      raise exception 'memory_access_denied' using errcode='42501';
    end if;
    context := jsonb_build_object(
      'version', 2,
      'memorial', '{}'::jsonb,
      'pessoa_canonica', '{}'::jsonb,
      'participantes', case when jsonb_typeof(s.pessoas_json) = 'array' then s.pessoas_json else '[]'::jsonb end,
      'relacionamentos', '[]'::jsonb,
      'memorias', coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'titulo',m.titulo,'conteudo',m.conteudo,'usuario_id',m.usuario_id)) from public.memorias m where m.id=s.memoria_id), '[]'::jsonb),
      'contribuicoes_aprovadas', '[]'::jsonb,
      'enriquecimentos_aprovados', '[]'::jsonb,
      'conhecimento_biografico_aprovado', '[]'::jsonb,
      'conversa_historica', '[]'::jsonb,
      'editor', jsonb_build_object('titulo',s.titulo,'contexto_inicial',s.contexto_inicial,'contexto_atual',s.contexto_atual,'data_evento',s.data_evento)
    );
  end if;

  options := case when jsonb_typeof(s.pessoas_json) = 'object' then s.pessoas_json else '{}'::jsonb end;
  perspective := coalesce(nullif(trim(options->>'perspectiva'), ''), 'nao_informada');
  instructions := coalesce(options->>'instrucoes_editoriais', '');
  author_id := coalesce(s.usuario_id, actor);
  select jsonb_build_object('id',p.id,'nome',p.nome,'sobrenome',p.sobrenome,'tipo',p.tipo) into actor_row from public.pessoas p where p.id=actor;

  context := jsonb_set(context, '{contrato_semantico}', jsonb_build_object(
    'versao', 1,
    'usuario_autenticado', coalesce(actor_row, '{}'::jsonb),
    'autor_original_id', author_id,
    'narrador_id', coalesce(nullif(options->>'narrador_id','')::bigint, author_id),
    'perspectiva_narrativa', perspective,
    'participantes', coalesce(context->'participantes','[]'::jsonb),
    'pessoas_mencionadas', '[]'::jsonb,
    'atribuicoes_acoes', '[]'::jsonb,
    'respostas_anteriores', coalesce((select jsonb_agg(jsonb_build_object('role',m.role,'content',m.conteudo,'autor_id',m.autor_id) order by m.ordem,m.id) from public.curador_mensagens m where m.sessao_id=s.id), '[]'::jsonb),
    'correcoes_factuais', '[]'::jsonb,
    'instrucoes_editoriais', instructions,
    'metadados_administrativos', jsonb_build_object('titulo_sessao',s.titulo,'data_evento',s.data_evento,'memorial_id',s.memorial_id,'memoria_id',s.memoria_id),
    'regras', jsonb_build_array('participante nao implica autoria ou executor de acao','respostas da IA nao sao evidencia factual','metadados administrativos nao pertencem ao corpo narrativo','preservar a perspectiva narrativa declarada')
  ), true);

  return jsonb_build_object(
    'session', to_jsonb(s),
    'messages', coalesce((select jsonb_agg(to_jsonb(m) order by m.ordem,m.id) from public.curador_mensagens m where m.sessao_id=s.id), '[]'::jsonb),
    'memorial_context', context
  );
end;
$$;

create or replace function public.curator_begin_operation(
  p_sessao_id bigint, p_chave_idempotencia text, p_conteudo text
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); s public.curador_sessoes;
  op public.curador_operacoes; v_id bigint; v_ordem integer;
begin
  if actor is null then raise exception 'authenticated_person_required' using errcode='42501'; end if;
  if nullif(trim(p_chave_idempotencia),'') is null or nullif(trim(p_conteudo),'') is null then
    raise exception 'operation_key_and_content_required';
  end if;
  select * into s from public.curador_sessoes where id=sessao_id and usuario_id=actor for update;
  if not found then raise exception 'session_not_found' using errcode='42501'; end if;
  if s.memorial_id is not null and not public.pessoa_pode_acessar_memorial(s.memorial_id) then raise exception 'memorial_access_denied' using errcode='42501'; end if;
  if s.memorial_id is null and s.memoria_id is not null and not public.pessoa_pode_acessar_memoria(s.memoria_id) then raise exception 'memory_access_denied' using errcode='42501'; end if;
  select * into op from public.curador_operacoes where sessao_id=s.id and chave_idempotencia=trim(p_chave_idempotencia) for update;
  if found then
    if op.estado in ('concluida','proposta_registrada','resposta_persistida') then return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state',op.estado,'retry',false); end if;
    if op.bloqueado_ate is not null and op.bloqueado_ate>now() then return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state','em_andamento','retry',false); end if;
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

revoke all on function public.curador_criar_sessao(text,text,date,jsonb,bigint,bigint), public.curator_sessao_contexto(bigint), public.curator_begin_operation(bigint,text,text) from public, anon;
grant execute on function public.curador_criar_sessao(text,text,date,jsonb,bigint,bigint), public.curator_sessao_contexto(bigint), public.curator_begin_operation(bigint,text,text) to authenticated;

commit;

-- version: 20261213203153
-- name: r215_memory_session_operations_fix
begin;
create or replace function public.curator_begin_operation(
  p_sessao_id bigint, p_chave_idempotencia text, p_conteudo text
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); s public.curador_sessoes;
  op public.curador_operacoes; v_id bigint; v_ordem integer;
begin
  if actor is null then raise exception 'authenticated_person_required' using errcode='42501'; end if;
  if nullif(trim(p_chave_idempotencia),'') is null or nullif(trim(p_conteudo),'') is null then raise exception 'operation_key_and_content_required'; end if;
  select * into s from public.curador_sessoes cs where cs.id=p_sessao_id and cs.usuario_id=actor for update;
  if not found then raise exception 'session_not_found' using errcode='42501'; end if;
  if s.memorial_id is not null and not public.pessoa_pode_acessar_memorial(s.memorial_id) then raise exception 'memorial_access_denied' using errcode='42501'; end if;
  if s.memorial_id is null and s.memoria_id is not null and not public.pessoa_pode_acessar_memoria(s.memoria_id) then raise exception 'memory_access_denied' using errcode='42501'; end if;
  select * into op from public.curador_operacoes co where co.sessao_id=s.id and co.chave_idempotencia=trim(p_chave_idempotencia) for update;
  if found then
    if op.estado in ('concluida','proposta_registrada','resposta_persistida') then return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state',op.estado,'retry',false); end if;
    if op.bloqueado_ate is not null and op.bloqueado_ate>now() then return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state','em_andamento','retry',false); end if;
    update public.curador_operacoes set estado='resposta_pendente',tentativa=tentativa+1,bloqueado_ate=now()+interval '90 seconds',atualizado_em=now() where id=op.id returning * into op;
    return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state',op.estado,'retry',true);
  end if;
  insert into public.curador_operacoes(sessao_id,memorial_id,participante_id,chave_idempotencia,estado,bloqueado_ate)
  values(s.id,s.memorial_id,actor,trim(p_chave_idempotencia),'recebida',now()+interval '90 seconds') returning * into op;
  select coalesce(max(cm.ordem),0)+1 into v_ordem from public.curador_mensagens cm where cm.sessao_id=s.id;
  insert into public.curador_mensagens(sessao_id,role,conteudo,ordem,chave_idempotencia,autor_id,operacao_id,proveniencia,estado_processamento)
  values(s.id,'user',p_conteudo,v_ordem,'operation:user:'||op.id::text,actor,op.id,'sessao','persistida') returning id into v_id;
  update public.curador_operacoes set estado='resposta_pendente',atualizado_em=now() where id=op.id returning * into op;
  update public.curador_sessoes set contexto_atual=p_conteudo,total_turnos=total_turnos+1 where id=s.id;
  return jsonb_build_object('operation_id',op.id,'session_id',s.id,'human_message_id',v_id,'state',op.estado,'retry',false);
end;
$$;
commit;

-- version: 20261213203949
-- name: rollback_r215_memory_session_operations
begin;

alter table public.curador_operacoes alter column memorial_id set not null;

create or replace function public.curador_criar_sessao(p_titulo text default null,p_contexto_inicial text default '',p_data_evento date default null,p_pessoas jsonb default '[]'::jsonb,p_memoria_id bigint default null,p_memorial_id bigint default null)
returns bigint language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); session_id bigint;
begin
 if actor is null then raise exception 'authenticated_person_required' using errcode='42501'; end if;
 if p_memorial_id is not null and not public.pessoa_pode_acessar_memorial(p_memorial_id) then raise exception 'memorial_access_denied' using errcode='42501'; end if;
 insert into public.curador_sessoes(titulo,contexto_inicial,contexto_atual,status,data_evento,pessoas_json,memoria_id,memorial_id,usuario_id) values(nullif(trim(p_titulo),''),coalesce(p_contexto_inicial,''),'','em_andamento',p_data_evento,coalesce(p_pessoas,'[]'::jsonb),p_memoria_id,p_memorial_id,actor) returning id into session_id;
 return session_id;
end; $$;

create or replace function public.curator_sessao_contexto(p_sessao_id bigint)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare s public.curador_sessoes; actor bigint:=public.pessoa_autenticada_id();
begin
 select * into s from public.curador_sessoes where id=p_sessao_id and usuario_id=actor;
 if not found then raise exception 'session_not_found' using errcode='42501'; end if;
 if s.memorial_id is null then raise exception 'session_memorial_required'; end if;
 if not public.pessoa_pode_acessar_memorial(s.memorial_id) then raise exception 'memorial_access_denied' using errcode='42501'; end if;
 return jsonb_build_object('session',to_jsonb(s),'messages',coalesce((select jsonb_agg(to_jsonb(m) order by m.ordem,m.id) from public.curador_mensagens m where m.sessao_id=s.id),'[]'::jsonb),'memorial_context',public.curator_memorial_context(s.memorial_id));
end; $$;

create or replace function public.curator_begin_operation(p_sessao_id bigint,p_chave_idempotencia text,p_conteudo text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); s public.curador_sessoes; op public.curador_operacoes; v_id bigint; v_ordem integer;
begin
 if actor is null then raise exception 'authenticated_person_required' using errcode='42501'; end if;
 if nullif(trim(p_chave_idempotencia),'') is null or nullif(trim(p_conteudo),'') is null then raise exception 'operation_key_and_content_required'; end if;
 select * into s from public.curador_sessoes cs where cs.id=p_sessao_id and cs.usuario_id=actor for update;
 if not found then raise exception 'session_not_found' using errcode='42501'; end if;
 if s.memorial_id is null then raise exception 'session_memorial_required'; end if;
 select * into op from public.curador_operacoes co where co.sessao_id=s.id and co.chave_idempotencia=trim(p_chave_idempotencia) for update;
 if found then
  if op.estado in ('concluida','proposta_registrada','resposta_persistida') then return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state',op.estado,'retry',false); end if;
  if op.bloqueado_ate is not null and op.bloqueado_ate>now() then return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state','em_andamento','retry',false); end if;
  update public.curador_operacoes set estado='resposta_pendente',tentativa=tentativa+1,bloqueado_ate=now()+interval '90 seconds',atualizado_em=now() where id=op.id returning * into op;
  return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state',op.estado,'retry',true);
 end if;
 insert into public.curador_operacoes(sessao_id,memorial_id,participante_id,chave_idempotencia,estado,bloqueado_ate) values(s.id,s.memorial_id,actor,trim(p_chave_idempotencia),'recebida',now()+interval '90 seconds') returning * into op;
 select coalesce(max(cm.ordem),0)+1 into v_ordem from public.curador_mensagens cm where cm.sessao_id=s.id;
 insert into public.curador_mensagens(sessao_id,role,conteudo,ordem,chave_idempotencia,autor_id,operacao_id,proveniencia,estado_processamento) values(s.id,'user',p_conteudo,v_ordem,'operation:user:'||op.id::text,actor,op.id,'sessao','persistida') returning id into v_id;
 update public.curador_operacoes set estado='resposta_pendente',atualizado_em=now() where id=op.id returning * into op;
 update public.curador_sessoes set contexto_atual=p_conteudo,total_turnos=total_turnos+1 where id=s.id;
 return jsonb_build_object('operation_id',op.id,'session_id',s.id,'human_message_id',v_id,'state',op.estado,'retry',false);
end; $$;

commit;

-- version: 20261213204517
-- name: r215_memory_session_operations_reapply
begin;
alter table public.curador_operacoes alter column memorial_id drop not null;
create or replace function public.curador_criar_sessao(p_titulo text default null,p_contexto_inicial text default '',p_data_evento date default null,p_pessoas jsonb default '[]'::jsonb,p_memoria_id bigint default null,p_memorial_id bigint default null) returns bigint language plpgsql security definer set search_path=public,pg_temp as $$ declare actor bigint:=public.pessoa_autenticada_id(); sid bigint; begin if actor is null then raise exception 'authenticated_person_required' using errcode='42501'; end if; if p_memorial_id is not null and not public.pessoa_pode_acessar_memorial(p_memorial_id) then raise exception 'memorial_access_denied' using errcode='42501'; end if; if p_memoria_id is not null and not public.pessoa_pode_acessar_memoria(p_memoria_id) then raise exception 'memory_access_denied' using errcode='42501'; end if; insert into public.curador_sessoes(titulo,contexto_inicial,contexto_atual,status,data_evento,pessoas_json,memoria_id,memorial_id,usuario_id) values(nullif(trim(p_titulo),''),coalesce(p_contexto_inicial,''),'','em_andamento',p_data_evento,coalesce(p_pessoas,'[]'::jsonb),p_memoria_id,p_memorial_id,actor) returning id into sid; return sid; end; $$;
create or replace function public.curator_sessao_contexto(p_sessao_id bigint) returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$ declare s public.curador_sessoes; actor bigint:=public.pessoa_autenticada_id(); context jsonb; options jsonb; perspective text; instructions text; actor_row jsonb; begin select * into s from public.curador_sessoes cs where cs.id=p_sessao_id and cs.usuario_id=actor; if not found then raise exception 'session_not_found' using errcode='42501'; end if; if s.memorial_id is not null then if not public.pessoa_pode_acessar_memorial(s.memorial_id) then raise exception 'memorial_access_denied' using errcode='42501'; end if; context:=public.curator_memorial_context(s.memorial_id); else if s.memoria_id is not null and not public.pessoa_pode_acessar_memoria(s.memoria_id) then raise exception 'memory_access_denied' using errcode='42501'; end if; context:=jsonb_build_object('version',2,'memorial','{}'::jsonb,'pessoa_canonica','{}'::jsonb,'participantes',case when jsonb_typeof(s.pessoas_json)='array' then s.pessoas_json else '[]'::jsonb end,'relacionamentos','[]'::jsonb,'memorias',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'titulo',m.titulo,'conteudo',m.conteudo,'usuario_id',m.usuario_id)) from public.memorias m where m.id=s.memoria_id),'[]'::jsonb),'contribuicoes_aprovadas','[]'::jsonb,'enriquecimentos_aprovados','[]'::jsonb,'conhecimento_biografico_aprovado','[]'::jsonb,'conversa_historica','[]'::jsonb,'editor',jsonb_build_object('titulo',s.titulo,'contexto_inicial',s.contexto_inicial,'contexto_atual',s.contexto_atual,'data_evento',s.data_evento)); end if; options:=case when jsonb_typeof(s.pessoas_json)='object' then s.pessoas_json else '{}'::jsonb end; perspective:=coalesce(nullif(trim(options->>'perspectiva'),''),'nao_informada'); instructions:=coalesce(options->>'instrucoes_editoriais',''); select jsonb_build_object('id',p.id,'nome',p.nome,'sobrenome',p.sobrenome,'tipo',p.tipo) into actor_row from public.pessoas p where p.id=actor; context:=jsonb_set(context,'{contrato_semantico}',jsonb_build_object('versao',1,'usuario_autenticado',coalesce(actor_row,'{}'::jsonb),'autor_original_id',s.usuario_id,'narrador_id',coalesce(nullif(options->>'narrador_id','')::bigint,s.usuario_id),'perspectiva_narrativa',perspective,'participantes',coalesce(context->'participantes','[]'::jsonb),'pessoas_mencionadas','[]'::jsonb,'atribuicoes_acoes','[]'::jsonb,'respostas_anteriores',coalesce((select jsonb_agg(jsonb_build_object('role',m.role,'content',m.conteudo,'autor_id',m.autor_id) order by m.ordem,m.id) from public.curador_mensagens m where m.sessao_id=s.id),'[]'::jsonb),'correcoes_factuais','[]'::jsonb,'instrucoes_editoriais',instructions,'metadados_administrativos',jsonb_build_object('titulo_sessao',s.titulo,'data_evento',s.data_evento,'memorial_id',s.memorial_id,'memoria_id',s.memoria_id),'regras',jsonb_build_array('participante nao implica autoria ou executor de acao','respostas da IA nao sao evidencia factual','metadados administrativos nao pertencem ao corpo narrativo')),true); return jsonb_build_object('session',to_jsonb(s),'messages',coalesce((select jsonb_agg(to_jsonb(m) order by m.ordem,m.id) from public.curador_mensagens m where m.sessao_id=s.id),'[]'::jsonb),'memorial_context',context); end; $$;
create or replace function public.curator_begin_operation(p_sessao_id bigint,p_chave_idempotencia text,p_conteudo text) returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$ declare actor bigint:=public.pessoa_autenticada_id(); s public.curador_sessoes; op public.curador_operacoes; mid bigint; vord integer; begin if actor is null then raise exception 'authenticated_person_required' using errcode='42501'; end if; if nullif(trim(p_chave_idempotencia),'') is null or nullif(trim(p_conteudo),'') is null then raise exception 'operation_key_and_content_required'; end if; select * into s from public.curador_sessoes cs where cs.id=p_sessao_id and cs.usuario_id=actor for update; if not found then raise exception 'session_not_found' using errcode='42501'; end if; if s.memorial_id is null and s.memoria_id is not null and not public.pessoa_pode_acessar_memoria(s.memoria_id) then raise exception 'memory_access_denied' using errcode='42501'; end if; select * into op from public.curador_operacoes co where co.sessao_id=s.id and co.chave_idempotencia=trim(p_chave_idempotencia) for update; if found then if op.estado in ('concluida','proposta_registrada','resposta_persistida') then return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state',op.estado,'retry',false); end if; if op.bloqueado_ate is not null and op.bloqueado_ate>now() then return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state','em_andamento','retry',false); end if; update public.curador_operacoes set estado='resposta_pendente',tentativa=tentativa+1,bloqueado_ate=now()+interval '90 seconds',atualizado_em=now() where id=op.id returning * into op; return jsonb_build_object('operation_id',op.id,'session_id',s.id,'state',op.estado,'retry',true); end if; insert into public.curador_operacoes(sessao_id,memorial_id,participante_id,chave_idempotencia,estado,bloqueado_ate) values(s.id,s.memorial_id,actor,trim(p_chave_idempotencia),'recebida',now()+interval '90 seconds') returning * into op; select coalesce(max(cm.ordem),0)+1 into vord from public.curador_mensagens cm where cm.sessao_id=s.id; insert into public.curador_mensagens(sessao_id,role,conteudo,ordem,chave_idempotencia,autor_id,operacao_id,proveniencia,estado_processamento) values(s.id,'user',p_conteudo,vord,'operation:user:'||op.id::text,actor,op.id,'sessao','persistida') returning id into mid; update public.curador_operacoes set estado='resposta_pendente',atualizado_em=now() where id=op.id; update public.curador_sessoes set contexto_atual=p_conteudo,total_turnos=total_turnos+1 where id=s.id; return jsonb_build_object('operation_id',op.id,'session_id',s.id,'human_message_id',mid,'state','resposta_pendente','retry',false); end; $$;
revoke all on function public.curador_criar_sessao(text,text,date,jsonb,bigint,bigint),public.curator_sessao_contexto(bigint),public.curator_begin_operation(bigint,text,text) from public,anon;
grant execute on function public.curador_criar_sessao(text,text,date,jsonb,bigint,bigint),public.curator_sessao_contexto(bigint),public.curator_begin_operation(bigint,text,text) to authenticated;
commit;

-- version: 20261213205006
-- name: r215_memory_operation_result_fix
begin;
create or replace function public.curator_register_operation_result(p_operation_id bigint,p_fact text,p_evidencias text default null,p_fontes jsonb default '[]'::jsonb,p_perguntas jsonb default '[]'::jsonb,p_lacunas jsonb default '[]'::jsonb,p_duplicidades jsonb default '[]'::jsonb,p_contradicoes jsonb default '[]'::jsonb) returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$ declare op public.curador_operacoes; proposal_id bigint; begin select * into op from public.curador_operacoes where id=p_operation_id for update; if not found then raise exception 'operation_not_found'; end if; if op.memorial_id is not null and nullif(trim(coalesce(p_fact,'')),'') is not null then select id into proposal_id from public.memorial_biography_proposals where operacao_id=op.id; if proposal_id is null then insert into public.memorial_biography_proposals(memorial_id,proposto_por,biografia_proposta,evidencias,fontes,perguntas_complementares,lacunas,duplicidades,contradicoes,operacao_id) values(op.memorial_id,op.participante_id,trim(p_fact),p_evidencias,coalesce(p_fontes,'[]'::jsonb),coalesce(p_perguntas,'[]'::jsonb),coalesce(p_lacunas,'[]'::jsonb),coalesce(p_duplicidades,'[]'::jsonb),coalesce(p_contradicoes,'[]'::jsonb),op.id) returning id into proposal_id; else update public.memorial_biography_proposals set atualizado_em=now() where id=proposal_id; end if; update public.curador_operacoes set estado='proposta_registrada',atualizado_em=now() where id=op.id; else update public.curador_operacoes set estado='concluida',atualizado_em=now() where id=op.id; end if; return jsonb_build_object('operation_id',op.id,'proposal_id',proposal_id,'state',case when proposal_id is null then 'concluida' else 'proposta_registrada' end); end; $$;
commit;
