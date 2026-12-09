begin;
drop function if exists public.pessoa_pode_acessar_midia(text, text);
drop policy if exists cp_delete on public.conteudo_permissoes;
drop policy if exists m21c_storage_authenticated_select on storage.objects;
commit;
drop function if exists public.pessoa_pode_acessar_midia(text, text);
commit;
