drop policy if exists m21c_storage_authenticated_insert on storage.objects;
create policy m21c_storage_authenticated_insert on storage.objects for insert to authenticated
with check (owner_id=auth.uid()::text and (name not like 'usuario_%/%' or name like ('usuario_' || public.pessoa_autenticada_id()::text || '/%')) and public.billing_storage_insert_allowed(bucket_id,name,coalesce((metadata->>'size')::bigint,0)));
