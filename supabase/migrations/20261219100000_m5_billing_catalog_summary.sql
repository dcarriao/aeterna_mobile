begin;

create or replace function public.billing_catalog()
returns table(
  plan_code text,
  plan_name text,
  capacity_bytes bigint,
  max_members integer,
  is_shared boolean,
  billing_interval text,
  currency text,
  amount_cents integer
)
language sql
stable
security definer
set search_path=public,pg_temp
as $$
select p.code,p.name,p.capacity_bytes,p.max_members,p.is_shared,
       pp.billing_interval,pp.currency,pp.amount_cents
from public.billing_plans p
left join public.billing_plan_prices pp
  on pp.plan_code=p.code and pp.active
where p.active
order by case p.code
  when 'free' then 1 when 'mb_200' then 2 when 'mb_500' then 3
  when 'gb_1' then 4 when 'gb_2' then 5 when 'unlimited' then 6 else 99 end,
  pp.billing_interval;
$$;

create or replace function public.billing_current_space()
returns table(
  space_id bigint,
  owner_pessoa_id bigint,
  plan_code text,
  plan_name text,
  capacity_bytes bigint,
  consumption_bytes bigint,
  reserved_bytes bigint,
  available_bytes bigint,
  storage_state text,
  billing_state text,
  member_count bigint,
  member_limit integer,
  is_owner boolean
)
language sql
stable
security definer
set search_path=public,pg_temp
as $$
select s.id,s.owner_pessoa_id,s.plan_code,p.name,s.capacity_bytes,s.consumption_bytes,
  coalesce((select sum(r.reserved_bytes) from public.billing_storage_reservations r where r.space_id=s.id and r.status='reserved' and r.expires_at>now()),0),
  case when s.capacity_bytes is null then null else greatest(s.capacity_bytes-s.consumption_bytes-coalesce((select sum(r.reserved_bytes) from public.billing_storage_reservations r where r.space_id=s.id and r.status='reserved' and r.expires_at>now()),0),0) end,
  s.storage_state,s.billing_state,
  (select count(*) from public.billing_space_members m2 where m2.space_id=s.id and m2.status='active'),
  p.max_members,
  m.role='owner'
from public.billing_space_members m
join public.billing_spaces s on s.id=m.space_id
join public.billing_plans p on p.code=s.plan_code
where m.pessoa_id=public.pessoa_autenticada_id() and m.status='active'
limit 1;
$$;

revoke all on function public.billing_catalog(),public.billing_current_space() from public,anon;
grant execute on function public.billing_catalog(),public.billing_current_space() to authenticated,service_role;

commit;
