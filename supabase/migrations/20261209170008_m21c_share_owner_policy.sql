begin;
drop policy if exists cp_insert on public.conteudo_permissoes;
create policy cp_insert on public.conteudo_permissoes
for insert to public
with check (
  pessoa_id = public.pessoa_autenticada_id()
  or pessoa_id in (select id from public.pessoas where criado_por_id = public.pessoa_autenticada_id())
  or (
    tipo_conteudo = 'memoria'
    and exists (select 1 from public.memorias m
      where m.id = conteudo_id and m.usuario_id = public.pessoa_autenticada_id())
  )
);
commit;
