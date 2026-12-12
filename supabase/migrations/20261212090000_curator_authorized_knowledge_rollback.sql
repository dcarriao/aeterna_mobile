begin;
revoke all on function public.curator_memorial_context(bigint), public.curator_memorial_history_pending(bigint,integer), public.curator_memorial_history_item(bigint,text), public.registrar_curator_history_extraction(bigint,text,text,bigint,text,jsonb,text) from public, anon, authenticated, service_role;
drop function if exists public.registrar_curator_history_extraction(bigint,text,text,bigint,text,jsonb,text);
drop function if exists public.curator_memorial_history_item(bigint,text);
drop function if exists public.curator_memorial_history_pending(bigint,integer);
drop function if exists public.curator_memorial_context(bigint);
drop table if exists public.memorial_curator_history_processing;
commit;
