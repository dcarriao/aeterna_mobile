begin;

create table if not exists public.m21c_policy_backup (
  id bigint generated always as identity primary key,
  schema_name text not null,
  table_name text not null,
  policy_name text not null,
  policy_roles text[] not null,
  policy_cmd text not null,
  policy_qual text,
  policy_check text,
  captured_at timestamptz not null default now()
);

revoke all on table public.m21c_policy_backup from public, anon, authenticated;


insert into public.m21c_policy_backup
  (schema_name, table_name, policy_name, policy_roles, policy_cmd, policy_qual, policy_check)
select schemaname, tablename, policyname, roles, cmd, qual, with_check
from pg_policies
where schemaname in ('public', 'storage')
  and 'anon' = any (roles)
  and not exists (
    select 1 from public.m21c_policy_backup b
    where b.schema_name = pg_policies.schemaname
      and b.table_name = pg_policies.tablename
      and b.policy_name = pg_policies.policyname
  );

do $do$
declare
  p record;
begin
  for p in
    select schemaname, tablename, policyname
    from pg_policies
    where schemaname in ('public', 'storage')
      and 'anon' = any (roles)
  loop
    execute format('drop policy if exists %I on %I.%I', p.policyname, p.schemaname, p.tablename);
  end loop;
end
$do$;

do $do$
declare
  t record;
begin
  for t in
    select distinct schema_name, table_name
    from public.m21c_policy_backup
  loop
    execute format('revoke all on table %I.%I from anon', t.schema_name, t.table_name);
  end loop;
end
$do$;

revoke all on table storage.objects, storage.buckets from anon;

create or replace function public.pessoa_autenticada_id()
returns bigint
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select id
  from public.pessoas
  where auth_user_id = auth.uid()
     or auth_id = auth.uid()::text
  limit 1;
$$;

revoke all on function public.pessoa_autenticada_id() from public, anon;
grant execute on function public.pessoa_autenticada_id() to authenticated, service_role;
grant execute on function public.pessoa_autenticada_id() to anon;

commit;
