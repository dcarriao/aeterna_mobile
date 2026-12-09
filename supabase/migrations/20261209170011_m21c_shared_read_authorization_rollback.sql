begin;
drop function if exists public.pessoa_pode_acessar_memoria(bigint);
drop policy if exists m21c_conteudo_permissoes_select on public.conteudo_permissoes;
drop policy if exists m21c_memoria_fotos_select on public.memoria_fotos;
drop policy if exists m21c_memoria_videos_select on public.memoria_videos;
drop policy if exists m21c_fotos_select on public.fotos;
drop policy if exists m21c_videos_select on public.videos;
drop policy if exists m21c_storage_authenticated_select on storage.objects;
commit;
