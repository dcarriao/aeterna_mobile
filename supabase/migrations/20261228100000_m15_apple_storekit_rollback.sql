begin;
drop function if exists public.apple_finish_notification(bigint,text,text);
drop function if exists public.apple_claim_notification(uuid,text,text,text,text,text,text,text,jsonb);
drop function if exists public.apple_get_app_account_token();
drop policy if exists apple_app_account_links_owner_select on public.apple_app_account_links;
drop table if exists public.apple_notification_events;
drop table if exists public.apple_app_account_links;
drop table if exists public.apple_storekit_control;
commit;
