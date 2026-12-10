begin;
drop function if exists public.moderate_content_report(bigint,text,text);
drop function if exists public.list_my_content_reports();
drop function if exists public.set_pessoa_block(bigint,boolean);
drop function if exists public.create_content_report(text,bigint,text,text,bigint);
drop table if exists public.moderation_actions;
drop table if exists public.pessoa_blocks;
drop table if exists public.content_reports;
commit;
