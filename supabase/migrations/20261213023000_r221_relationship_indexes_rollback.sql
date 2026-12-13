begin;

drop index if exists public.pessoas_relacionamentos_pessoa_a_idx;
drop index if exists public.pessoas_relacionamentos_pessoa_b_idx;

commit;
