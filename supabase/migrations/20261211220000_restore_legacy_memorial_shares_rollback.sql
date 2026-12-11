begin;

-- Roll back only grants that were materialized from the legacy contact link.
delete from public.conteudo_colaboradores target
where target.tipo_conteudo = 'memorial'
  and target.papel = 'leitor'
  and exists (
    select 1
    from public.contatos c
    join public.migracao_pessoas_map map
      on map.origem_tabela = 'contatos'
     and map.origem_id = c.id
    join public.memoriais memorial
      on memorial.id = c.memorial_id
    where c.memorial_id = target.conteudo_id
      and map.nova_pessoa_id = target.usuario_id
      and memorial.usuario_id = target.concedido_por
  );

commit;
