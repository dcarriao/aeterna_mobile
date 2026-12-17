begin;

-- Associação autorizada pelo proprietário. Idempotente e sem copiar a memória
-- nem ampliar o papel para compartilhado.
insert into public.conteudo_permissoes(tipo_conteudo,conteudo_id,pessoa_id,papel)
select 'memoria',38,20,'participante'
where exists (select 1 from public.memorias where id=38 and usuario_id=5)
  and exists (select 1 from public.pessoas where id=20 and tipo='pet' and falecido=true)
  and not exists (
    select 1 from public.conteudo_permissoes
    where tipo_conteudo='memoria' and conteudo_id=38
      and pessoa_id=20 and papel='participante'
  );

insert into public.memoria_memoriais(memoria_id,memorial_id,origem)
select 38,2,'automatica_participacao'
where exists (
  select 1 from public.conteudo_permissoes
  where tipo_conteudo='memoria' and conteudo_id=38
    and pessoa_id=20 and papel='participante'
)
and exists (select 1 from public.memorial_pessoas where memorial_id=2 and pessoa_id=20)
on conflict (memoria_id,memorial_id) do nothing;

commit;
