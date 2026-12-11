begin;

grant select on public.billing_space_members,
  public.billing_space_invitations,
  public.billing_space_movements
to authenticated;

commit;
