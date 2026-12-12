begin;

drop trigger if exists proteger_historico_curador_memorial on public.memoriais;
drop function if exists public.proteger_historico_curador_memorial();
drop function if exists public.substituir_permissoes_memoria(bigint, bigint[], text);

commit;
