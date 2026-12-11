begin;

create or replace function public.billing_delete_storage(
  p_bucket_id text,
  p_object_path text
)
returns boolean
language plpgsql
security definer
set search_path=public,storage,pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  item public.billing_storage_objects;
begin
  select * into item
  from public.billing_storage_objects
  where bucket=p_bucket_id
    and object_path=p_object_path
    and owner_pessoa_id=actor
  for update;

  if not found then
    return false;
  end if;

  if exists (
    select 1 from storage.objects
    where bucket_id=p_bucket_id and name=p_object_path
  ) then
    raise exception 'storage_object_still_present' using errcode='55000';
  end if;

  update public.billing_spaces
  set consumption_bytes=greatest(consumption_bytes-coalesce(item.byte_size,0),0),
      updated_at=now()
  where id=item.space_id;

  delete from public.billing_storage_objects where id=item.id;
  return true;
end;
$$;

revoke all on function public.billing_delete_storage(text,text) from public,anon;
grant execute on function public.billing_delete_storage(text,text) to authenticated,service_role;

commit;
