begin;
drop function if exists public.list_community_moderation_reports(bigint);
create function public.list_community_moderation_reports(p_community_id bigint)
returns table(id bigint,target_pessoa_id bigint,target_type text,target_id bigint,reason text,details text,status text,created_at timestamptz,updated_at timestamptz)
language sql stable security definer set search_path=public,pg_temp as $$
select r.id,r.target_pessoa_id,r.target_type,r.target_id,r.reason,r.details,r.status,r.created_at,r.updated_at
from public.content_reports r
where public.community_member_role(p_community_id) in ('owner','administrator','moderator')
  and ((r.target_type='community' and r.target_id=p_community_id)
    or (r.target_type='memory' and exists(select 1 from public.community_memory_publications cmp where cmp.community_id=p_community_id and cmp.memoria_id=r.target_id))
    or (r.target_type='media' and (exists(select 1 from public.community_memory_publications cmp join public.memoria_fotos mf on mf.memoria_id=cmp.memoria_id where cmp.community_id=p_community_id and mf.foto_id=r.target_id) or exists(select 1 from public.community_memory_publications cmp join public.memoria_videos mv on mv.memoria_id=cmp.memoria_id where cmp.community_id=p_community_id and mv.video_id=r.target_id)))
  )
order by r.created_at desc;
$$;
revoke all on function public.list_community_moderation_reports(bigint) from public,anon;
grant execute on function public.list_community_moderation_reports(bigint) to authenticated,service_role;
commit;
