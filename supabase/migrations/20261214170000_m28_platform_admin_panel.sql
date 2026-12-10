begin;
create or replace function public.list_platform_moderation_history()
returns setof public.moderation_actions language sql stable security definer set search_path=public,pg_temp as $$
select a.* from public.moderation_actions a where public.is_platform_moderator() order by a.created_at desc;
$$;
revoke all on function public.list_platform_moderation_history() from public,anon;
grant execute on function public.list_platform_moderation_history() to authenticated,service_role;
commit;
