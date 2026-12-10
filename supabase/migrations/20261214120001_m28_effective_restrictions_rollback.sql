begin;
drop function if exists public.conteudo_esta_suspenso(text,bigint,bigint);
drop function if exists public.pessoa_bloqueou(bigint,bigint);
drop function if exists public.pessoa_esta_suspensa(bigint);
commit;
