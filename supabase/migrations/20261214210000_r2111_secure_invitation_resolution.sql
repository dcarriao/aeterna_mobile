begin;

alter table public.convites_familiares
  alter column email_destino drop not null;

alter table public.convites_familiares
  add column if not exists token_digest text,
  add column if not exists expira_em timestamptz,
  add column if not exists revogado_em timestamptz,
  add column if not exists canal text not null default 'email';

alter table public.convites_familiares
  drop constraint if exists convites_familiares_canal_ck;
alter table public.convites_familiares
  add constraint convites_familiares_canal_ck
  check (canal in ('email', 'whatsapp', 'manual'));

create unique index if not exists convites_familiares_token_digest_unique_idx
  on public.convites_familiares(token_digest)
  where token_digest is not null;

create table if not exists public.convites_familiares_confirmacoes (
  id bigint generated always as identity primary key,
  convite_id bigint not null references public.convites_familiares(id) on delete cascade,
  solicitante_id bigint not null references public.pessoas(id) on delete restrict,
  solicitante_auth_user_id uuid not null,
  estado text not null default 'pendente',
  expira_em timestamptz not null default (now() + interval '24 hours'),
  criado_em timestamptz not null default now(),
  confirmado_por_id bigint references public.pessoas(id) on delete restrict,
  confirmado_em timestamptz,
  constraint convites_confirmacoes_estado_ck check (estado in ('pendente','confirmada','recusada','expirada'))
);

alter table public.convites_familiares_confirmacoes
  add column if not exists solicitante_auth_user_id uuid;
alter table public.convites_familiares_confirmacoes
  alter column solicitante_auth_user_id set not null;

create unique index if not exists convites_confirmacoes_pendente_unique_idx
  on public.convites_familiares_confirmacoes(convite_id, solicitante_id)
  where estado = 'pendente';
create index if not exists convites_confirmacoes_responsavel_idx
  on public.convites_familiares_confirmacoes(convite_id, estado, criado_em desc);

alter table public.convites_familiares_confirmacoes enable row level security;
revoke all on table public.convites_familiares_confirmacoes from anon, authenticated;

create or replace function public.r2111_convite_public_base_url()
returns text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select nullif(trim(valor), '')
  from public.configuracoes
  where chave = 'convites_public_base_url'
  limit 1;
$$;

create or replace function public.criar_convite_familiar_transacional(
  p_email_destino text default null,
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
  email_limpo text := nullif(lower(trim(coalesce(p_email_destino, ''))), '');
  pessoa_alvo bigint := p_pessoa_id;
  destino bigint;
  token_atual text;
  base_url text;
  convite public.convites_familiares;
  retorno jsonb;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  if email_limpo is null and pessoa_alvo is null then raise exception 'invite_recipient_required'; end if;
  if email_limpo is not null and (position('@' in email_limpo) < 2 or length(email_limpo) > 320) then raise exception 'invite_email_required'; end if;
  if email_limpo is not null and exists (select 1 from public.pessoas where id=actor and lower(trim(email))=email_limpo) then raise exception 'invite_self_forbidden'; end if;
  if p_papel_sugerido is not null and p_papel_sugerido not in ('editor','colaborador','leitor') then raise exception 'invalid_collaboration_role'; end if;
  if p_tipo_conteudo_alvo is not null and p_tipo_conteudo_alvo not in ('memoria','memorial','foto','video') then raise exception 'invalid_invite_content_type'; end if;
  if (p_tipo_conteudo_alvo is null) <> (p_conteudo_id_alvo is null) then raise exception 'invite_content_pair_required'; end if;

  if pessoa_alvo is null then
    select p.id into pessoa_alvo from public.pessoas p
    where lower(trim(p.email))=email_limpo and p.tipo='humano' and not p.falecido
      and p.situacao <> 'inativo' and public.r219_pessoa_pode_administrar_relacionamento(p.id)
    order by (p.situacao='ativo') desc,p.id limit 1;
  else
    if not public.r219_pessoa_pode_administrar_relacionamento(pessoa_alvo)
       or exists (select 1 from public.pessoas where id=pessoa_alvo and (tipo<>'humano' or falecido or situacao='inativo')) then
      raise exception 'invite_person_not_eligible' using errcode='42501';
    end if;
  end if;

  if p_conteudo_id_alvo is not null then
    if p_tipo_conteudo_alvo='memoria' and not exists(select 1 from public.memorias where id=p_conteudo_id_alvo and usuario_id=actor) then raise exception 'invite_content_not_owned'; end if;
    if p_tipo_conteudo_alvo='memorial' and not exists(select 1 from public.memoriais where id=p_conteudo_id_alvo and usuario_id=actor) then raise exception 'invite_content_not_owned'; end if;
    if p_tipo_conteudo_alvo='foto' and not exists(select 1 from public.fotos where id=p_conteudo_id_alvo and usuario_id=actor) then raise exception 'invite_content_not_owned'; end if;
    if p_tipo_conteudo_alvo='video' and not exists(select 1 from public.videos where id=p_conteudo_id_alvo and usuario_id=actor) then raise exception 'invite_content_not_owned'; end if;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('family-invite:'||actor::text||':'||coalesce(email_limpo,pessoa_alvo::text,''),0));
  select p.id into destino from public.pessoas p where p.id=pessoa_alvo and p.situacao='ativo' and (p.auth_user_id is not null or p.auth_id is not null) limit 1;
  select * into convite from public.convites_familiares c
  where c.usuario_origem_id=actor and c.email_destino is not distinct from email_limpo and c.pessoa_id is not distinct from pessoa_alvo
    and c.status='pendente' and c.tipo_conteudo_alvo is not distinct from p_tipo_conteudo_alvo
    and c.conteudo_id_alvo is not distinct from p_conteudo_id_alvo and c.papel_sugerido is not distinct from p_papel_sugerido
  order by c.criado_em desc limit 1;

  if not found then
    token_atual := encode(extensions.gen_random_bytes(24), 'hex');
    insert into public.convites_familiares(email_destino,status,token,token_digest,papel_sugerido,tipo_conteudo_alvo,conteudo_id_alvo,usuario_origem_id,pessoa_id,usuario_destino_id,expira_em,canal)
    values(email_limpo,'pendente',token_atual,encode(extensions.digest(token_atual::bytea,'sha256'),'hex'),p_papel_sugerido,p_tipo_conteudo_alvo,p_conteudo_id_alvo,actor,pessoa_alvo,destino,now()+interval '7 days',case when email_limpo is null then 'whatsapp' else 'email' end)
    returning * into convite;
  else
    token_atual := convite.token;
  end if;

  select public.r2111_convite_public_base_url() into base_url;
  retorno := jsonb_build_object('id',convite.id,'pessoa_id',convite.pessoa_id,'status',convite.status,'canal',convite.canal,'expira_em',convite.expira_em,'link_mobile','aeterna://convite?token='||token_atual);
  if base_url is not null then retorno := retorno || jsonb_build_object('link',rtrim(base_url,'/')||'?token='||token_atual); end if;
  return retorno;
end;
$$;

create or replace function public.listar_convites_familiares_autenticado()
returns table(
  id bigint, usuario_origem_id bigint, pessoa_id bigint, email_destino text,
  usuario_destino_id bigint, status text, token text, papel_sugerido text,
  tipo_conteudo_alvo text, conteudo_id_alvo bigint,
  criado_em timestamp without time zone, aceito_em timestamp without time zone
)
language sql security definer set search_path=public,pg_temp
as $$
  select c.id,c.usuario_origem_id,c.pessoa_id,c.email_destino,c.usuario_destino_id,
    case when c.revogado_em is not null and c.status='pendente' then 'revogado' else c.status end,
    null::text,c.papel_sugerido,c.tipo_conteudo_alvo,c.conteudo_id_alvo,c.criado_em,c.aceito_em
  from public.convites_familiares c
  cross join lateral (select public.pessoa_autenticada_id() as actor) a
  left join public.pessoas me on me.id=a.actor
  where a.actor is not null and (c.usuario_origem_id=a.actor or c.usuario_destino_id=a.actor or (c.email_destino is not null and lower(trim(c.email_destino))=lower(trim(me.email))))
  order by c.criado_em desc;
$$;

create or replace function public.revogar_convite_familiar_transacional(p_convite_id bigint)
returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare actor bigint:=public.pessoa_autenticada_id(); c public.convites_familiares;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  select * into c from public.convites_familiares where id=p_convite_id for update;
  if not found then raise exception 'family_invitation_not_found'; end if;
  if c.usuario_origem_id is distinct from actor then raise exception 'family_invitation_sender_required' using errcode='42501'; end if;
  if c.status<>'pendente' then raise exception 'family_invitation_not_pending'; end if;
  update public.convites_familiares set revogado_em=now() where id=c.id;
  return jsonb_build_object('convite_id',c.id,'status','revogado');
end;
$$;

create or replace function public.resolver_convite_familiar_autenticado(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  actor_email text;
  convite public.convites_familiares;
  autorizado boolean;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  if p_token is null or length(trim(p_token)) < 32 then raise exception 'family_invitation_not_found'; end if;
  select lower(trim(email)) into actor_email from public.pessoas where id=actor;
  select * into convite from public.convites_familiares c
  where c.token_digest=encode(extensions.digest(trim(p_token)::bytea,'sha256'),'hex')
     or (c.token_digest is null and c.token=trim(p_token))
  limit 1;
  if not found then raise exception 'family_invitation_not_found'; end if;
  if convite.status='pendente' and convite.revogado_em is not null then raise exception 'family_invitation_revoked'; end if;
  if convite.status='pendente' and convite.expira_em is not null and convite.expira_em <= now() then raise exception 'family_invitation_expired'; end if;
  autorizado := coalesce(convite.usuario_destino_id=actor,false)
    or coalesce(convite.pessoa_id=actor,false)
    or coalesce(convite.email_destino is not null and convite.email_destino=actor_email,false);
  if not autorizado and convite.email_destino is not null then raise exception 'family_invitation_recipient_required' using errcode='42501'; end if;
  if not autorizado then
    return jsonb_build_object('status','identidade_pendente','convite_id',convite.id,'requires_identity_confirmation',true,'can_request_confirmation',convite.status='pendente','can_accept',false,'can_decline',false,'expira_em',convite.expira_em);
  end if;
  return jsonb_build_object('status',convite.status,'convite_id',convite.id,'requires_identity_confirmation',false,'can_request_confirmation',false,'can_accept',convite.status='pendente','can_decline',convite.status='pendente','expira_em',convite.expira_em,'canal',convite.canal);
end;
$$;

create or replace function public.solicitar_confirmacao_identidade_convite(p_convite_id bigint)
returns jsonb
language plpgsql security definer set search_path=public,pg_temp
as $$
declare actor bigint:=public.pessoa_autenticada_id(); c public.convites_familiares; request public.convites_familiares_confirmacoes;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  select * into c from public.convites_familiares where id=p_convite_id for update;
  if not found then raise exception 'family_invitation_not_found'; end if;
  if c.status<>'pendente' or c.revogado_em is not null then raise exception 'family_invitation_not_pending'; end if;
  if c.expira_em is not null and c.expira_em<=now() then raise exception 'family_invitation_expired'; end if;
  if c.email_destino is not null or c.pessoa_id is null then raise exception 'identity_confirmation_not_required'; end if;
  insert into public.convites_familiares_confirmacoes(convite_id,solicitante_id,solicitante_auth_user_id)
  values(c.id,actor,auth.uid()) on conflict (convite_id,solicitante_id) where estado='pendente' do update set expira_em=excluded.expira_em
  returning * into request;
  return jsonb_build_object('solicitacao_id',request.id,'estado',request.estado,'expira_em',request.expira_em);
end;
$$;

create or replace function public.listar_confirmacoes_identidade_convite()
returns table(id bigint,convite_id bigint,solicitante_id bigint,estado text,criado_em timestamptz,expira_em timestamptz)
language sql security definer set search_path=public,pg_temp
as $$
  select r.id,r.convite_id,r.solicitante_id,r.estado,r.criado_em,r.expira_em
  from public.convites_familiares_confirmacoes r join public.convites_familiares c on c.id=r.convite_id
  where c.usuario_origem_id=public.pessoa_autenticada_id() and r.estado='pendente' and r.expira_em>now()
  order by r.criado_em desc;
$$;

create or replace function public.confirmar_identidade_convite(p_solicitacao_id bigint)
returns jsonb
language plpgsql security definer set search_path=public,pg_temp
as $$
declare actor bigint:=public.pessoa_autenticada_id(); r public.convites_familiares_confirmacoes; c public.convites_familiares; target public.pessoas; existing public.pessoas; uid uuid;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  select * into r from public.convites_familiares_confirmacoes where id=p_solicitacao_id for update;
  if not found then raise exception 'identity_confirmation_not_found'; end if;
  select * into c from public.convites_familiares where id=r.convite_id for update;
  if c.usuario_origem_id<>actor then raise exception 'identity_confirmation_responsible_required' using errcode='42501'; end if;
  if r.estado<>'pendente' then raise exception 'identity_confirmation_not_pending'; end if;
  if r.expira_em<=now() or c.status<>'pendente' or (c.expira_em is not null and c.expira_em<=now()) then update public.convites_familiares_confirmacoes set estado='expirada' where id=r.id; raise exception 'identity_confirmation_expired'; end if;
  select * into target from public.pessoas where id=c.pessoa_id for update;
  if not found or target.tipo<>'humano' or target.situacao='inativo' then raise exception 'invite_person_not_eligible'; end if;
  if target.auth_user_id is not null or target.auth_id is not null or target.senha_hash is not null then raise exception 'identity_already_linked'; end if;
  uid:=r.solicitante_auth_user_id;
  if uid is null then raise exception 'identity_link_conflict'; end if;
  select * into existing from public.pessoas where (auth_user_id=uid or auth_id=uid::text) and id<>target.id limit 1;
  if found and existing.id<>r.solicitante_id then raise exception 'identity_link_conflict'; end if;
  perform pg_advisory_xact_lock(hashtextextended('invite-identity:'||target.id::text,0));
  if existing.id is not null then
    update public.pessoas set auth_user_id=null,auth_id=null,situacao='inativo',merged_into_id=target.id,updated_at=now() where id=existing.id;
  end if;
  update public.pessoas set auth_user_id=uid,auth_id=uid::text,situacao='ativo',updated_at=now() where id=target.id and auth_user_id is null and auth_id is null and senha_hash is null;
  if not found then raise exception 'identity_link_conflict'; end if;
  update public.convites_familiares_confirmacoes set estado='confirmada',confirmado_por_id=actor,confirmado_em=now() where id=r.id;
  insert into public.auth_identity_migration_events(pessoa_id,event_type,status,auth_user_id,metadata) values(target.id,'identity_link','success',uid,jsonb_build_object('source','family_invitation','convite_id',c.id,'confirmation_id',r.id));
  return jsonb_build_object('solicitacao_id',r.id,'convite_id',c.id,'estado','confirmada','pessoa_id',target.id);
end;
$$;

create or replace function public.aceitar_convite_familiar_transacional(p_convite_id bigint)
returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare actor bigint:=public.pessoa_autenticada_id(); actor_email text; c public.convites_familiares;
begin
  if actor is null then raise exception 'authenticated_session_required' using errcode='42501'; end if;
  select * into c from public.convites_familiares where id=p_convite_id for update;
  if not found then raise exception 'family_invitation_not_found'; end if;
  if c.status='aceito' and c.usuario_destino_id=actor then
    return jsonb_build_object('convite_id',c.id,'status','aceito','already_accepted',true,'usuario_origem_id',c.usuario_origem_id,'usuario_destino_id',actor,'conteudo_concedido',c.tipo_conteudo_alvo is not null and c.conteudo_id_alvo is not null);
  end if;
  if c.status<>'pendente' then raise exception 'family_invitation_not_pending'; end if;
  if c.revogado_em is not null then raise exception 'family_invitation_revoked'; end if;
  if c.expira_em is not null and c.expira_em<=now() then update public.convites_familiares set status='expirado' where id=c.id; raise exception 'family_invitation_expired'; end if;
  select lower(trim(email)) into actor_email from public.pessoas where id=actor;
  if c.usuario_destino_id is distinct from actor and c.pessoa_id is distinct from actor and (c.email_destino is null or c.email_destino is distinct from actor_email) then raise exception 'family_invitation_recipient_required' using errcode='42501'; end if;
  update public.convites_familiares set status='aceito',aceito_em=now(),usuario_destino_id=actor where id=c.id;
  insert into public.vinculos_familiares(usuario_id,vinculado_usuario_id,origem_convite_id) values(c.usuario_origem_id,actor,c.id) on conflict do nothing;
  insert into public.vinculos_familiares(usuario_id,vinculado_usuario_id,origem_convite_id) values(actor,c.usuario_origem_id,c.id) on conflict do nothing;
  if c.tipo_conteudo_alvo is not null and c.conteudo_id_alvo is not null then
    insert into public.conteudo_colaboradores(tipo_conteudo,conteudo_id,papel,convite_id,usuario_id,concedido_por) values(c.tipo_conteudo_alvo,c.conteudo_id_alvo,coalesce(c.papel_sugerido,'colaborador'),c.id,actor,c.usuario_origem_id) on conflict (tipo_conteudo,conteudo_id,usuario_id) do update set papel=excluded.papel,convite_id=excluded.convite_id,concedido_por=excluded.concedido_por;
  end if;
  return jsonb_build_object('convite_id',c.id,'status','aceito','usuario_origem_id',c.usuario_origem_id,'usuario_destino_id',actor,'conteudo_concedido',c.tipo_conteudo_alvo is not null and c.conteudo_id_alvo is not null);
end;
$$;

revoke all on function public.r2111_convite_public_base_url(),public.criar_convite_familiar_transacional(text,bigint,text,bigint,text),public.listar_convites_familiares_autenticado(),public.resolver_convite_familiar_autenticado(text),public.solicitar_confirmacao_identidade_convite(bigint),public.listar_confirmacoes_identidade_convite(),public.confirmar_identidade_convite(bigint),public.revogar_convite_familiar_transacional(bigint),public.aceitar_convite_familiar_transacional(bigint) from public,anon;
grant execute on function public.r2111_convite_public_base_url(),public.criar_convite_familiar_transacional(text,bigint,text,bigint,text),public.listar_convites_familiares_autenticado(),public.resolver_convite_familiar_autenticado(text),public.solicitar_confirmacao_identidade_convite(bigint),public.listar_confirmacoes_identidade_convite(),public.confirmar_identidade_convite(bigint),public.revogar_convite_familiar_transacional(bigint),public.aceitar_convite_familiar_transacional(bigint) to authenticated,service_role;

commit;
