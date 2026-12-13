begin;

create index if not exists pessoas_relacionamentos_pessoa_a_idx
  on public.pessoas_relacionamentos (pessoa_a_id);

create index if not exists pessoas_relacionamentos_pessoa_b_idx
  on public.pessoas_relacionamentos (pessoa_b_id);

commit;
