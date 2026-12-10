begin;

create or replace function public.pessoa_pode_acessar_memoria(p_memoria_id bigint)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.memorias m where m.id=p_memoria_id and not public.pessoa_esta_suspensa(public.pessoa_autenticada_id()) and not public.conteudo_esta_suspenso('memory',m.id) and (m.usuario_id=public.pessoa_autenticada_id() or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in('participante','compartilhado') and not public.pessoa_bloqueou(m.usuario_id,public.pessoa_autenticada_id())) or exists(select 1 from public.community_memory_publications cmp join public.community_members cm on cm.community_id=cmp.community_id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active' where cmp.memoria_id=m.id and cmp.publication_state='published' and not public.conteudo_esta_suspenso('community',cmp.community_id) and not public.conteudo_esta_suspenso('memory',m.id,cmp.community_id))));
$$;

create or replace function public.pessoa_pode_acessar_midia(p_bucket text,p_path text)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.memorias m left join public.memoria_fotos mf on mf.memoria_id=m.id left join public.fotos f on f.id=mf.foto_id left join public.memoria_videos mv on mv.memoria_id=m.id left join public.videos v on v.id=mv.video_id where ((p_bucket='fotos' and f.caminho_arquivo=p_path) or (p_bucket='videos' and v.caminho_arquivo=p_path)) and public.pessoa_pode_acessar_memoria(m.id));
$$;

create or replace function public.create_community_invitation(p_community_id bigint,p_target_pessoa_id bigint,p_expires_in_seconds integer default 604800)
returns table(invitation_id bigint,raw_token text,expires_at timestamptz) language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); raw text; expiry timestamptz;
begin
  if actor is null or public.pessoa_esta_suspensa(actor) then raise exception 'account_suspended' using errcode='42501'; end if;
  if public.community_member_role(p_community_id) not in('owner','administrator','moderator') then raise exception 'community_admin_required' using errcode='42501'; end if;
  if p_expires_in_seconds not between 300 and 2592000 then raise exception 'invalid_expiration'; end if;
  raw:=gen_random_uuid()::text||'-'||gen_random_uuid()::text; expiry:=now()+make_interval(secs=>p_expires_in_seconds);
  return query insert into public.community_invitations(community_id,target_pessoa_id,invited_by_id,token_hash,expires_at) values(p_community_id,p_target_pessoa_id,actor,encode(extensions.digest(raw::bytea,'sha256'),'hex'),expiry) returning community_invitations.id,raw,community_invitations.expires_at;
end; $$;

create or replace function public.accept_community_invitation(p_raw_token text)
returns public.community_members language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); inv public.community_invitations; result public.community_members;
begin
  if actor is null or public.pessoa_esta_suspensa(actor) then raise exception 'account_suspended' using errcode='42501'; end if;
  select * into inv from public.community_invitations where token_hash=encode(extensions.digest(p_raw_token::bytea,'sha256'),'hex') for update;
  if not found or inv.status<>'pending' or inv.expires_at<=now() then raise exception 'invitation_invalid_or_expired'; end if;
  if inv.target_pessoa_id is not null and inv.target_pessoa_id<>actor then raise exception 'invitation_target_mismatch' using errcode='42501'; end if;
  insert into public.community_members(community_id,pessoa_id,role,membership_state,invited_by_id,joined_at) values(inv.community_id,actor,'member','active',inv.invited_by_id,now()) on conflict(community_id,pessoa_id) where membership_state in('invited','active','suspended') do update set membership_state='active',updated_at=now() returning * into result;
  update public.community_invitations set status='accepted',accepted_at=now(),accepted_by_id=actor,updated_at=now() where id=inv.id; return result;
end; $$;

create or replace function public.publish_memory_to_community(p_memory_id bigint,p_community_id bigint)
returns public.community_memory_publications language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.community_memory_publications;
begin
  if actor is null or public.pessoa_esta_suspensa(actor) then raise exception 'account_suspended' using errcode='42501'; end if;
  if public.conteudo_esta_suspenso('memory',p_memory_id,p_community_id) or public.conteudo_esta_suspenso('community',p_community_id) then raise exception 'content_suspended' using errcode='42501'; end if;
  if not exists(select 1 from public.memorias where id=p_memory_id and usuario_id=actor) then raise exception 'memory_owner_required' using errcode='42501'; end if;
  if not exists(select 1 from public.community_members where community_id=p_community_id and pessoa_id=actor and membership_state='active') then raise exception 'active_membership_required' using errcode='42501'; end if;
  insert into public.community_memory_publications(memoria_id,community_id,published_by_id) values(p_memory_id,p_community_id,actor) on conflict(memoria_id,community_id) do update set publication_state='published',updated_at=now() returning * into result; return result;
end; $$;

revoke all on function public.create_community_invitation(bigint,bigint,integer),public.accept_community_invitation(text),public.publish_memory_to_community(bigint,bigint) from public,anon;
grant execute on function public.create_community_invitation(bigint,bigint,integer),public.accept_community_invitation(text),public.publish_memory_to_community(bigint,bigint) to authenticated,service_role;
commit;
