begin;
drop table if exists public.community_invitations;
drop function if exists public.create_community(text,text,text);
drop function if exists public.transfer_community_ownership(bigint,bigint);
drop function if exists public.leave_community(bigint);
drop function if exists public.create_community_invitation(bigint,bigint,integer);
drop function if exists public.accept_community_invitation(text);
commit;
