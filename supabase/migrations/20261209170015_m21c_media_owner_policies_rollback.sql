begin;
drop policy if exists m21c_fotos_insert on public.fotos;
drop policy if exists m21c_fotos_update on public.fotos;
drop policy if exists m21c_fotos_delete on public.fotos;
drop policy if exists m21c_memoria_fotos_insert on public.memoria_fotos;
drop policy if exists m21c_memoria_fotos_delete on public.memoria_fotos;
commit;
