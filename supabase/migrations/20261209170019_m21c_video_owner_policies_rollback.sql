begin;
drop policy if exists m21c_videos_insert on public.videos;
drop policy if exists m21c_videos_update on public.videos;
drop policy if exists m21c_videos_delete on public.videos;
drop policy if exists m21c_memoria_videos_insert on public.memoria_videos;
drop policy if exists m21c_memoria_videos_delete on public.memoria_videos;
commit;
