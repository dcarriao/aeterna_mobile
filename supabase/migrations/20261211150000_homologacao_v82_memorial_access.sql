-- Homologacao V82: recupera leitura autorizada de memoriais e corrige o RPC
-- usado pelo perfil de pessoas falecidas.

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

create or replace function public.pessoa_pode_acessar_memorial(
  p_memorial_id bigint
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.memoriais m
    where m.id = p_memorial_id
      and (
        m.usuario_id = public.pessoa_autenticada_id()
        or exists (
          select 1
          from public.memorial_pessoas mp
          where mp.memorial_id = m.id
            and mp.pessoa_id = public.pessoa_autenticada_id()
        )
        or exists (
          select 1
          from public.conteudo_colaboradores cc
          where cc.tipo_conteudo = 'memorial'
            and cc.conteudo_id = m.id
            and cc.usuario_id = public.pessoa_autenticada_id()
        )
      )
  );
$$;

grant execute on function public.memorial_da_pessoa(bigint) to anon;
grant execute on function public.pessoa_pode_acessar_memorial(bigint) to anon;

drop policy if exists mem_select on public.memoriais;
create policy mem_select on public.memoriais
for select using (public.pessoa_pode_acessar_memorial(id));

drop policy if exists memorial_pessoas_select_authorized on public.memorial_pessoas;
create policy memorial_pessoas_select_authorized on public.memorial_pessoas
for select using (public.pessoa_pode_acessar_memorial(memorial_id));

drop policy if exists conteudo_colaboradores_select_authorized
  on public.conteudo_colaboradores;
create policy conteudo_colaboradores_select_authorized
on public.conteudo_colaboradores
for select using (
  (
    tipo_conteudo = 'memorial'
    and public.pessoa_pode_acessar_memorial(conteudo_id)
  )
  or usuario_id = public.pessoa_autenticada_id()
  or concedido_por = public.pessoa_autenticada_id()
);

drop policy if exists contrib_select on public.contribuicoes;
create policy contrib_select on public.contribuicoes
for select using (
  usuario_dono_id = public.pessoa_autenticada_id()
  or avaliado_por = public.pessoa_autenticada_id()
  or (
    memorial_id is not null
    and public.pessoa_pode_acessar_memorial(memorial_id)
  )
);
