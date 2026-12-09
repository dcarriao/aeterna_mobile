begin;

create table if not exists public.security_access_audit (
  id bigint generated always as identity primary key,
  actor_user_id uuid,
  actor_pessoa_id bigint,
  action text not null,
  resource text not null,
  resource_id text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
alter table public.security_access_audit enable row level security;
revoke all on public.security_access_audit from public, anon, authenticated;

create or replace function public.record_storage_access()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.security_access_audit
    (actor_user_id, actor_pessoa_id, action, resource, resource_id, metadata)
  values
    (auth.uid(), public.pessoa_autenticada_id(), tg_op,
     'storage.objects', coalesce(new.id::text, old.id::text),
     jsonb_build_object('bucket_id', coalesce(new.bucket_id, old.bucket_id),
                        'name', coalesce(new.name, old.name)));
  return coalesce(new, old);
end;
$$;

drop trigger if exists security_access_storage_objects on storage.objects;
create trigger security_access_storage_objects
after insert or update or delete on storage.objects
for each row execute function public.record_storage_access();

drop policy if exists m21c_storage_authenticated_select on storage.objects;
drop policy if exists m21c_storage_authenticated_insert on storage.objects;
drop policy if exists m21c_storage_authenticated_update on storage.objects;
drop policy if exists m21c_storage_authenticated_delete on storage.objects;

create policy m21c_storage_authenticated_select on storage.objects
for select to authenticated
using (
  owner_id = auth.uid()::text
  or exists (
    select 1 from public.fotos f
    join public.memoria_fotos mf on mf.foto_id = f.id
    join public.conteudo_permissoes cp
      on cp.tipo_conteudo = 'memoria' and cp.conteudo_id = mf.memoria_id
    where f.caminho_arquivo = storage.objects.name
      and cp.pessoa_id = public.pessoa_autenticada_id()
  )
  or exists (
    select 1 from public.videos v
    join public.memoria_videos mv on mv.video_id = v.id
    join public.conteudo_permissoes cp
      on cp.tipo_conteudo = 'memoria' and cp.conteudo_id = mv.memoria_id
    where v.caminho_arquivo = storage.objects.name
      and cp.pessoa_id = public.pessoa_autenticada_id()
  )
);

create policy m21c_storage_authenticated_insert on storage.objects
for insert to authenticated
with check (owner_id = auth.uid()::text);

create policy m21c_storage_authenticated_update on storage.objects
for update to authenticated
using (owner_id = auth.uid()::text)
with check (owner_id = auth.uid()::text);

create policy m21c_storage_authenticated_delete on storage.objects
for delete to authenticated
using (owner_id = auth.uid()::text);

commit;
