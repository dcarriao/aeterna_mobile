begin;

create extension if not exists pgcrypto;

create unique index if not exists convites_familiares_token_unique_idx
  on public.convites_familiares(token)
  where token is not null;

create or replace function public.criar_convite_familiar_transacional(
  p_email_destino text,
  p_pessoa_id bigint default null,
  p_tipo_conteudo_alvo text default null,
  p_conteudo_id_alvo bigint default null,
  p_papel_sugerido text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  email_limpo text := lower(trim(coalesce(p_email_destino, '')));
  pessoa_alvo bigint := p_pessoa_id;
  destino bigint;
  token_atual text;
  convite public.convites_familiares;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode = '42501'; end if;
  if email_limpo = '' or position('@' in email_limpo) < 2 then raise exception 'invite_email_required'; end if;
  if exists (select 1 from public.pessoas where id = actor and lower(trim(email)) = email_limpo) then
    raise exception 'invite_self_forbidden';
  end if;
  if p_papel_sugerido is not null and p_papel_sugerido not in ('editor', 'colaborador', 'leitor') then
    raise exception 'invalid_collaboration_role';
  end if;
  if p_tipo_conteudo_alvo is not null and p_tipo_conteudo_alvo not in ('memoria', 'memorial', 'foto', 'video') then
    raise exception 'invalid_invite_content_type';
  end if;
  if (p_tipo_conteudo_alvo is null) <> (p_conteudo_id_alvo is null) then
    raise exception 'invite_content_pair_required';
  end if;

  if pessoa_alvo is null then
    select p.id into pessoa_alvo
    from public.pessoas p
    where lower(trim(p.email)) = email_limpo
      and p.tipo = 'humano'
      and p.falecido = false
      and p.situacao <> 'inativo'
      and public.r219_pessoa_pode_administrar_relacionamento(p.id)
    order by p.situacao = 'ativo' desc, p.id
    limit 1;
  else
    if not public.r219_pessoa_pode_administrar_relacionamento(pessoa_alvo)
       or exists (select 1 from public.pessoas where id = pessoa_alvo and (tipo <> 'humano' or falecido = true or situacao = 'inativo')) then
      raise exception 'invite_person_not_eligible' using errcode = '42501';
    end if;
  end if;

  if p_conteudo_id_alvo is not null then
    if p_tipo_conteudo_alvo = 'memoria' and not exists (
      select 1 from public.memorias where id = p_conteudo_id_alvo and usuario_id = actor
    ) then raise exception 'invite_content_not_owned'; end if;
    if p_tipo_conteudo_alvo = 'memorial' and not exists (
      select 1 from public.memoriais where id = p_conteudo_id_alvo and usuario_id = actor
    ) then raise exception 'invite_content_not_owned'; end if;
    if p_tipo_conteudo_alvo = 'foto' and not exists (
      select 1 from public.fotos where id = p_conteudo_id_alvo and usuario_id = actor
    ) then raise exception 'invite_content_not_owned'; end if;
    if p_tipo_conteudo_alvo = 'video' and not exists (
      select 1 from public.videos where id = p_conteudo_id_alvo and usuario_id = actor
    ) then raise exception 'invite_content_not_owned'; end if;
  end if;

  select p.id into destino
  from public.pessoas p
  where p.id = pessoa_alvo
    and p.situacao = 'ativo'
    and (p.auth_user_id is not null or p.auth_id is not null)
  limit 1;

  select * into convite
  from public.convites_familiares c
  where c.usuario_origem_id = actor
    and c.email_destino = email_limpo
    and c.status = 'pendente'
    and c.pessoa_id is not distinct from pessoa_alvo
    and c.tipo_conteudo_alvo is not distinct from p_tipo_conteudo_alvo
    and c.conteudo_id_alvo is not distinct from p_conteudo_id_alvo
    and c.papel_sugerido is not distinct from p_papel_sugerido
  order by c.criado_em desc
  limit 1;
  if found then
    return jsonb_build_object(
      'id', convite.id, 'email_destino', convite.email_destino,
      'pessoa_id', convite.pessoa_id, 'usuario_destino_id', convite.usuario_destino_id,
      'status', convite.status, 'token', convite.token,
      'link', 'aeterna://convite?token=' || convite.token
    );
  end if;

  token_atual := encode(extensions.gen_random_bytes(24), 'hex');
  insert into public.convites_familiares(
    email_destino, status, token, papel_sugerido, tipo_conteudo_alvo,
    conteudo_id_alvo, usuario_origem_id, pessoa_id, usuario_destino_id
  ) values (
    email_limpo, 'pendente', token_atual, p_papel_sugerido, p_tipo_conteudo_alvo,
    p_conteudo_id_alvo, actor, pessoa_alvo, destino
  ) returning * into convite;

  return jsonb_build_object(
    'id', convite.id, 'email_destino', convite.email_destino,
    'pessoa_id', convite.pessoa_id, 'usuario_destino_id', convite.usuario_destino_id,
    'status', convite.status, 'token', convite.token,
    'link', 'aeterna://convite?token=' || convite.token
  );
end;
$$;

create or replace function public.listar_convites_familiares_autenticado()
returns table(
  id bigint,
  usuario_origem_id bigint,
  pessoa_id bigint,
  email_destino text,
  usuario_destino_id bigint,
  status text,
  token text,
  papel_sugerido text,
  tipo_conteudo_alvo text,
  conteudo_id_alvo bigint,
  criado_em timestamp without time zone,
  aceito_em timestamp without time zone
)
language sql
security definer
set search_path = public, pg_temp
as $$
  select c.id, c.usuario_origem_id, c.pessoa_id, c.email_destino,
    c.usuario_destino_id, c.status, c.token, c.papel_sugerido,
    c.tipo_conteudo_alvo, c.conteudo_id_alvo, c.criado_em, c.aceito_em
  from public.convites_familiares c
  cross join lateral (select public.pessoa_autenticada_id() as actor) a
  left join public.pessoas me on me.id = a.actor
  where a.actor is not null
    and (
      c.usuario_origem_id = a.actor
      or c.usuario_destino_id = a.actor
      or lower(trim(c.email_destino)) = lower(trim(me.email))
    )
  order by c.criado_em desc;
$$;

create or replace function public.recusar_convite_familiar_transacional(
  p_convite_id bigint
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  email_actor text;
  convite public.convites_familiares;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode = '42501'; end if;
  select lower(trim(email)) into email_actor from public.pessoas where id = actor;
  select * into convite from public.convites_familiares where id = p_convite_id for update;
  if not found then raise exception 'family_invitation_not_found'; end if;
  if convite.status <> 'pendente' then raise exception 'family_invitation_not_pending'; end if;
  if convite.usuario_origem_id is distinct from actor
     and convite.usuario_destino_id is distinct from actor
     and lower(trim(convite.email_destino)) is distinct from email_actor then
    raise exception 'family_invitation_recipient_required' using errcode = '42501';
  end if;
  update public.convites_familiares
  set status = 'recusado'
  where id = p_convite_id
  returning * into convite;
  return jsonb_build_object('convite_id', convite.id, 'status', convite.status);
end;
$$;

create or replace function public.status_memorial_da_pessoa(
  p_pessoa_id bigint
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  pessoa_row public.pessoas;
  memorial_row public.memoriais;
  acessivel boolean;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode = '42501'; end if;
  select * into pessoa_row from public.pessoas where id = p_pessoa_id;
  if not found then raise exception 'person_not_found'; end if;
  if pessoa_row.id <> actor
     and pessoa_row.criado_por_id is distinct from actor
     and not exists (
       select 1 from public.pessoas_relacionamentos r
       where r.confirmado = true and r.usuario_id = actor
         and (r.pessoa_a_id = p_pessoa_id or r.pessoa_b_id = p_pessoa_id)
     ) then
    raise exception 'person_authorization_required' using errcode = '42501';
  end if;
  select m.* into memorial_row
  from public.memorial_pessoas mp
  join public.memoriais m on m.id = mp.memorial_id
  where mp.pessoa_id = p_pessoa_id
  order by m.criado_em, m.id
  limit 1;
  if not found then
    return jsonb_build_object('status', 'inexistente', 'memorial_id', null, 'nome', null);
  end if;
  acessivel := public.pessoa_pode_acessar_memorial(memorial_row.id);
  return jsonb_build_object(
    'status', case when acessivel then 'acessivel' else 'inacessivel' end,
    'memorial_id', memorial_row.id,
    'nome', memorial_row.nome
  );
end;
$$;

grant execute on function public.criar_convite_familiar_transacional(text, bigint, text, bigint, text) to authenticated, service_role;
grant execute on function public.listar_convites_familiares_autenticado() to authenticated, service_role;
grant execute on function public.recusar_convite_familiar_transacional(bigint) to authenticated, service_role;
grant execute on function public.status_memorial_da_pessoa(bigint) to authenticated, service_role;

commit;
