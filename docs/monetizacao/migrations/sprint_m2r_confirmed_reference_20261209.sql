-- M.2.R: a confirmed owner remains valid when another reference to the same
-- physical object has no owner. The object is not assigned by path inference.

begin;

alter function public.billing_m2_reconcile_storage()
  rename to billing_m2_reconcile_storage_base;

create or replace function public.billing_m2_reconcile_storage()
returns bigint
language plpgsql security definer
set search_path = public, storage, pg_temp
as $$
declare
  v_run bigint;
begin
  v_run := public.billing_m2_reconcile_storage_base();

  update public.billing_storage_objects o
  set owner_pessoa_id = c.owner_pessoa_id,
      space_id = s.id,
      ownership_confidence = 'confirmed'
  from (
    select r.bucket_id, r.object_path, min(r.owner_pessoa_id) owner_pessoa_id
    from public.billing_storage_object_refs r
    where r.inventory_run_id = v_run
      and r.owner_pessoa_id is not null
    group by r.bucket_id, r.object_path
    having count(distinct r.owner_pessoa_id) = 1
  ) c
  join public.billing_spaces s
    on s.owner_pessoa_id = c.owner_pessoa_id
   and s.storage_state <> 'closed'
  where o.inventory_run_id = v_run
    and o.bucket = c.bucket_id
    and o.object_path = c.object_path
    and o.ownership_confidence <> 'confirmed';

  update public.billing_storage_usage u
  set measured_bytes = coalesce(x.bytes, 0),
      object_count = coalesce(x.object_count, 0),
      measured_at = now(),
      source = 'm2r_reconciliation'
  from (
    select s.id space_id, count(o.id) object_count, coalesce(sum(o.byte_size), 0) bytes
    from public.billing_spaces s
    left join public.billing_storage_objects o
      on o.space_id = s.id
     and o.selected_for_free_quota
     and o.ownership_confidence = 'confirmed'
    group by s.id
  ) x
  where x.space_id = u.space_id;

  update public.billing_storage_inventory_runs r
  set assigned_object_count = x.assigned_object_count,
      assigned_bytes = x.assigned_bytes,
      unassigned_object_count = x.unassigned_object_count,
      unassigned_bytes = x.unassigned_bytes
  from (
    select count(*) filter (where o.owner_pessoa_id is not null and o.ownership_confidence = 'confirmed' and o.space_id is not null) assigned_object_count,
           coalesce(sum(o.byte_size) filter (where o.owner_pessoa_id is not null and o.ownership_confidence = 'confirmed' and o.space_id is not null), 0) assigned_bytes,
           count(*) filter (where o.owner_pessoa_id is null or o.ownership_confidence <> 'confirmed' or o.space_id is null) unassigned_object_count,
           coalesce(sum(o.byte_size) filter (where o.owner_pessoa_id is null or o.ownership_confidence <> 'confirmed' or o.space_id is null), 0) unassigned_bytes
    from public.billing_storage_objects o
    where o.inventory_run_id = v_run
  ) x
  where r.id = v_run;

  return v_run;
end;
$$;

revoke all on function public.billing_m2_reconcile_storage_base() from public, anon, authenticated;
revoke all on function public.billing_m2_reconcile_storage() from public, anon, authenticated;
grant execute on function public.billing_m2_reconcile_storage() to service_role;

commit;
