begin;
drop function if exists public.list_moderation_reports();
drop function if exists public.set_platform_suspension(text,bigint,boolean,text);
drop function if exists public.is_platform_moderator();
drop table if exists public.moderation_suspensions;
drop table if exists public.platform_moderators;
commit;
