-- Rollback da homologacao V82. Nao remove dados.

drop policy if exists memorial_pessoas_select_authorized on public.memorial_pessoas;
drop policy if exists conteudo_colaboradores_select_authorized
  on public.conteudo_colaboradores;

drop policy if exists mem_select on public.memoriais;
create policy mem_select on public.memoriais
for select using (usuario_id = public.pessoa_autenticada_id());

drop policy if exists contrib_select on public.contribuicoes;
create policy contrib_select on public.contribuicoes
for select using (
  usuario_dono_id = public.pessoa_autenticada_id()
  or avaliado_por = public.pessoa_autenticada_id()
);

drop function if exists public.pessoa_pode_acessar_memorial(bigint);

create or replace function public.memorial_da_pessoa(pessoa_id bigint)
returns table (memorial_id bigint, nome text)
language sql
security definer
set search_path = public, pg_temp
as $$
  select m.id, m.nome
  from public.memorial_pessoas mp
  join public.memoriais m on m.id = mp.memorial_id
  where mp.pessoa_id = $1
  order by m.id
  limit 1;
$$;

grant execute on function public.memorial_da_pessoa(bigint) to anon;
