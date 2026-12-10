begin;
drop function if exists public.publish_memory_to_community(bigint,bigint);
drop function if exists public.revoke_memory_publication(bigint);
drop function if exists public.pessoa_pode_acessar_memoria(bigint);
drop table if exists public.community_memory_publications;
commit;
