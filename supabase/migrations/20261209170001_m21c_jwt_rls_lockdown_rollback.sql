begin;

do $do$
declare
  b record;
  roles_sql text;
begin
  for b in select * from public.m21c_policy_backup order by id loop
    roles_sql := array_to_string(array(select quote_ident(x) from unnest(b.policy_roles) x), ', ');
    execute format(
      'create policy %I on %I.%I as permissive for %s to %s%s%s',
      b.policy_name,
      b.schema_name,
      b.table_name,
      b.policy_cmd,
      roles_sql,
      case when b.policy_qual is not null then ' using (' || b.policy_qual || ')' else '' end,
      case when b.policy_check is not null then ' with check (' || b.policy_check || ')' else '' end
    );
    execute format('grant all on table %I.%I to anon', b.schema_name, b.table_name);
  end loop;
end
$do$;

drop table public.m21c_policy_backup;

commit;
