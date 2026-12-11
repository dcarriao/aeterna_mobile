begin;

-- The original memorial sharing flow stored recipients in contatos.memorial_id.
-- Materialize those historical grants against the migrated pessoa records so
-- the current authorization path does not depend on legacy tables.
insert into public.conteudo_colaboradores (
  tipo_conteudo,
  conteudo_id,
  papel,
  criado_em,
  usuario_id,
  concedido_por
)
select
  'memorial',
  c.memorial_id,
  'leitor',
  coalesce(c.data_criacao, now()),
  map.nova_pessoa_id,
  memorial.usuario_id
from public.contatos c
join public.migracao_pessoas_map map
  on map.origem_tabela = 'contatos'
 and map.origem_id = c.id
join public.memoriais memorial
  on memorial.id = c.memorial_id
where c.memorial_id is not null
  and map.nova_pessoa_id is not null
  and memorial.usuario_id is not null
  and map.nova_pessoa_id <> memorial.usuario_id
  and not exists (
    select 1
    from public.conteudo_colaboradores existing
    where existing.tipo_conteudo = 'memorial'
      and existing.conteudo_id = c.memorial_id
      and existing.usuario_id = map.nova_pessoa_id
  );

commit;
