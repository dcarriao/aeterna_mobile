begin;

create or replace function public.pessoa_pode_acessar_memoria(p_memoria_id bigint)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.memorias m where m.id=p_memoria_id and not public.pessoa_esta_suspensa(public.pessoa_autenticada_id()) and (m.usuario_id=public.pessoa_autenticada_id() or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in('participante','compartilhado') and not public.pessoa_bloqueou(m.usuario_id,public.pessoa_autenticada_id())) or exists(select 1 from public.community_memory_publications cmp join public.community_members cm on cm.community_id=cmp.community_id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active' where cmp.memoria_id=m.id and cmp.publication_state='published' and not public.conteudo_esta_suspenso('community',cmp.community_id) and not public.conteudo_esta_suspenso('memory',m.id,cmp.community_id))));
$$;
create or replace function public.pessoa_pode_acessar_midia(p_bucket text,p_path text)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.memorias m left join public.memoria_fotos mf on mf.memoria_id=m.id left join public.fotos f on f.id=mf.foto_id left join public.memoria_videos mv on mv.memoria_id=m.id left join public.videos v on v.id=mv.video_id where ((p_bucket='fotos' and f.caminho_arquivo=p_path) or (p_bucket='videos' and v.caminho_arquivo=p_path)) and public.pessoa_pode_acessar_memoria(m.id));
$$;
drop function if exists public.minor_content_access_allowed(text,bigint,bigint),public.classify_minor_subject(bigint,boolean,boolean,text,text),public.request_minor_responsibility(bigint,bigint,text),public.set_minor_responsibility_status(bigint,text,text,timestamptz),public.classify_minor_content(bigint,text,bigint,text),public.set_minor_content_authorization(bigint,bigint,boolean,timestamptz);
drop table if exists public.minor_protection_audit,public.minor_content_authorizations,public.minor_protected_content,public.minor_responsibility_requests,public.minor_subjects;
alter table public.content_reports drop column if exists minor_safety;
alter table public.content_reports drop column if exists priority;
commit;
