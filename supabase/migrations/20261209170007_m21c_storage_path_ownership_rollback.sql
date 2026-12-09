begin;
drop policy if exists m21c_storage_authenticated_insert on storage.objects;
create policy m21c_storage_authenticated_insert on storage.objects
for insert to authenticated
with check (owner_id = auth.uid()::text);
commit;
