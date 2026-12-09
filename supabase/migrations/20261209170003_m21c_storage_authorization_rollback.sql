begin;
drop trigger if exists security_access_storage_objects on storage.objects;
drop function if exists public.record_storage_access();
drop policy if exists m21c_storage_authenticated_select on storage.objects;
drop policy if exists m21c_storage_authenticated_insert on storage.objects;
drop policy if exists m21c_storage_authenticated_update on storage.objects;
drop policy if exists m21c_storage_authenticated_delete on storage.objects;
drop table if exists public.security_access_audit;
commit;
