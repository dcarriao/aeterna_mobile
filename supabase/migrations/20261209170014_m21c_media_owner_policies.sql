begin;
create policy m21c_fotos_insert on public.fotos for insert to public
with check (usuario_id = public.pessoa_autenticada_id());
create policy m21c_fotos_update on public.fotos for update to public
using (usuario_id = public.pessoa_autenticada_id())
with check (usuario_id = public.pessoa_autenticada_id());
create policy m21c_fotos_delete on public.fotos for delete to public
using (usuario_id = public.pessoa_autenticada_id());
create policy m21c_memoria_fotos_insert on public.memoria_fotos for insert to public
with check (public.pessoa_pode_acessar_memoria(memoria_id));
create policy m21c_memoria_fotos_delete on public.memoria_fotos for delete to public
using (exists (select 1 from public.memorias m where m.id = memoria_id and m.usuario_id = public.pessoa_autenticada_id()));
commit;
