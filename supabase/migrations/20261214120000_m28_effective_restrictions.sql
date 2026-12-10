begin;

create or replace function public.pessoa_esta_suspensa(p_pessoa_id bigint)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.moderation_suspensions s where s.target_type='user' and s.target_id=p_pessoa_id and s.active and s.community_id is null);
$$;

create or replace function public.pessoa_bloqueou(p_blocker bigint,p_blocked bigint)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.pessoa_blocks where blocker_pessoa_id=p_blocker and blocked_pessoa_id=p_blocked);
$$;

create or replace function public.conteudo_esta_suspenso(p_target_type text,p_target_id bigint,p_community_id bigint default null)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.moderation_suspensions s where s.target_type=p_target_type and s.target_id=p_target_id and s.active and (s.community_id is null or s.community_id=p_community_id));
$$;

create or replace function public.pessoa_pode_acessar_memoria(p_memoria_id bigint)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.memorias m where m.id=p_memoria_id and not public.conteudo_esta_suspenso('memory',m.id) and not public.pessoa_esta_suspensa(public.pessoa_autenticada_id()) and (m.usuario_id=public.pessoa_autenticada_id() or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in ('participante','compartilhado') and not public.pessoa_bloqueou(m.usuario_id,public.pessoa_autenticada_id())) or exists(select 1 from public.community_memory_publications cmp join public.community_members cm on cm.community_id=cmp.community_id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active' where cmp.memoria_id=m.id and cmp.publication_state='published' and not public.conteudo_esta_suspenso('community',cmp.community_id) and not public.conteudo_esta_suspenso('memory',m.id,cmp.community_id))));
$$;

create or replace function public.pessoa_pode_acessar_midia(p_bucket text,p_path text)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.memorias m left join public.memoria_fotos mf on mf.memoria_id=m.id left join public.fotos f on f.id=mf.foto_id left join public.memoria_videos mv on mv.memoria_id=m.id left join public.videos v on v.id=mv.video_id where ((p_bucket='fotos' and f.caminho_arquivo=p_path) or (p_bucket='videos' and v.caminho_arquivo=p_path)) and public.pessoa_pode_acessar_memoria(m.id));
$$;

revoke all on function public.pessoa_esta_suspensa(bigint),public.pessoa_bloqueou(bigint,bigint),public.conteudo_esta_suspenso(text,bigint,bigint) from public,anon;
grant execute on function public.pessoa_esta_suspensa(bigint),public.pessoa_bloqueou(bigint,bigint),public.conteudo_esta_suspenso(text,bigint,bigint) to authenticated,service_role;
commit;
