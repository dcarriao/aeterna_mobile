begin;
create or replace function public.list_community_moderation_reports(p_community_id bigint)
returns setof public.content_reports language sql stable security definer set search_path=public,pg_temp as $$
select r from public.content_reports r where public.community_member_role(p_community_id) in('owner','administrator','moderator') and ((r.target_type='community' and r.target_id=p_community_id) or (r.target_type='memory' and exists(select 1 from public.community_memory_publications cmp where cmp.community_id=p_community_id and cmp.memoria_id=r.target_id)) or (r.target_type='media' and exists(select 1 from public.community_memory_publications cmp join public.memoria_fotos mf on mf.memoria_id=cmp.memoria_id where cmp.community_id=p_community_id and mf.foto_id=r.target_id) or exists(select 1 from public.community_memory_publications cmp join public.memoria_videos mv on mv.memoria_id=cmp.memoria_id where cmp.community_id=p_community_id and mv.video_id=r.target_id))) order by r.created_at desc;
$$;

create or replace function public.set_community_content_suspension(p_community_id bigint,p_target_type text,p_target_id bigint,p_active boolean,p_reason text)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id();
begin
  if public.community_member_role(p_community_id) not in('owner','administrator','moderator') then raise exception 'community_moderator_required' using errcode='42501'; end if;
  if p_active then insert into public.moderation_suspensions(actor_pessoa_id,actor_kind,community_id,target_type,target_id,reason) values(actor,'community',p_community_id,p_target_type,p_target_id,p_reason);
  else update public.moderation_suspensions set active=false,restored_at=now() where community_id=p_community_id and target_type=p_target_type and target_id=p_target_id and active; end if;
  insert into public.moderation_actions(actor_pessoa_id,actor_kind,community_id,target_type,target_id,action,reason) values(actor,'community',p_community_id,p_target_type,p_target_id,case when p_active then 'suspend' else 'restore' end,p_reason);
end; $$;
revoke all on function public.list_community_moderation_reports(bigint),public.set_community_content_suspension(bigint,text,bigint,boolean,text) from public,anon;
grant execute on function public.list_community_moderation_reports(bigint),public.set_community_content_suspension(bigint,text,bigint,boolean,text) to authenticated,service_role;
commit;
