begin;

create or replace function public.billing_is_space_member(p_space_id bigint)
returns boolean
language sql
stable
security definer
set search_path=public,pg_temp
as $$
select exists(
  select 1 from public.billing_space_members
  where space_id=p_space_id
    and pessoa_id=public.pessoa_autenticada_id()
    and status='active'
);
$$;

drop policy if exists billing_space_members_authenticated_select on public.billing_space_members;
create policy billing_space_members_authenticated_select
on public.billing_space_members for select to authenticated
using (public.billing_is_space_member(space_id));

revoke all on function public.billing_is_space_member(bigint) from public,anon;
grant execute on function public.billing_is_space_member(bigint) to authenticated,service_role;

commit;
