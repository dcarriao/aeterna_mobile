begin;
drop function if exists public.list_moderation_reports();
create function public.list_moderation_reports()
returns table(id bigint,target_pessoa_id bigint,target_type text,target_id bigint,reason text,details text,status text,created_at timestamptz,updated_at timestamptz,minor_safety boolean,priority text)
language sql stable security definer set search_path=public,pg_temp as $$
select r.id,r.target_pessoa_id,r.target_type,r.target_id,r.reason,r.details,r.status,r.created_at,r.updated_at,r.minor_safety,r.priority
from public.content_reports r
where public.is_platform_moderator() or exists(select 1 from public.community_members cm where cm.community_id=r.target_id and r.target_type='community' and cm.pessoa_id=public.pessoa_autenticada_id() and cm.role in ('owner','administrator','moderator'))
order by case when r.priority='urgent' then 0 else 1 end,r.created_at desc;
$$;
revoke all on function public.list_moderation_reports() from public,anon;
grant execute on function public.list_moderation_reports() to authenticated,service_role;
commit;
