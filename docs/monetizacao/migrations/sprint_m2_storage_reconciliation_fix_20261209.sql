-- Correct the inventory upsert key: PostgreSQL ON CONFLICT needs a full
-- unique index; multiple NULL storage_object_id values remain allowed.
drop index if exists public.billing_storage_objects_storage_object_uidx;
create unique index billing_storage_objects_storage_object_uidx
  on public.billing_storage_objects(storage_object_id);
