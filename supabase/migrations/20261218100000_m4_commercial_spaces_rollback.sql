begin;

drop policy if exists billing_space_movements_authenticated_select on public.billing_space_movements;
drop policy if exists billing_space_invitations_authenticated_select on public.billing_space_invitations;
drop policy if exists billing_space_members_authenticated_select on public.billing_space_members;

drop function if exists public.billing_space_consumption(bigint);
drop function if exists public.billing_is_space_member(bigint);
drop function if exists public.billing_list_space_members(bigint);
drop function if exists public.billing_remove_space_member(bigint);
drop function if exists public.billing_leave_space();
drop function if exists public.billing_accept_space_invitation(bigint,text);
drop function if exists public.billing_move_person_between_spaces(bigint,bigint,bigint,bigint,text);
drop function if exists public.billing_decline_space_invitation(bigint,text);
drop function if exists public.billing_cancel_space_invitation(bigint);
drop function if exists public.billing_create_space_invitation(bigint,text,text,integer);
drop function if exists public.billing_expire_space_invitations();

drop table if exists public.billing_space_movements;

alter table public.billing_space_invitations
  drop constraint if exists billing_space_invitations_status_ck;
alter table public.billing_space_invitations
  add constraint billing_space_invitations_status_ck
  check (status in ('pending','accepted','expired','revoked'));
alter table public.billing_space_invitations
  drop column if exists revoked_at,
  drop column if exists responded_at,
  drop column if exists created_by_pessoa_id;

commit;
