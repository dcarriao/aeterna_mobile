begin;
create policy m21c_videos_insert on public.videos for insert to public
with check (usuario_id = public.pessoa_autenticada_id());
create policy m21c_videos_update on public.videos for update to public
using (usuario_id = public.pessoa_autenticada_id())
with check (usuario_id = public.pessoa_autenticada_id());
create policy m21c_videos_delete on public.videos for delete to public
using (usuario_id = public.pessoa_autenticada_id());
create policy m21c_memoria_videos_insert on public.memoria_videos for insert to public
with check (public.pessoa_pode_acessar_memoria(memoria_id));
create policy m21c_memoria_videos_delete on public.memoria_videos for delete to public
using (exists (select 1 from public.memorias m where m.id = memoria_id and m.usuario_id = public.pessoa_autenticada_id()));
commit;
