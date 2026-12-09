begin;

drop policy if exists memorias_select on public.memorias;
create policy memorias_select on public.memorias
for select to public
using (
  usuario_id = public.pessoa_autenticada_id()
  or public.pessoa_pode_acessar_memoria(id)
);

commit;
