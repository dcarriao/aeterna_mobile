begin;
drop function if exists public.cancel_community_invitation(bigint);
drop function if exists public.decline_community_invitation(bigint);
drop function if exists public.set_community_member_state(bigint,text);
drop function if exists public.set_community_member_role(bigint,text);
drop function if exists public.set_community_lifecycle(bigint,text);
commit;
