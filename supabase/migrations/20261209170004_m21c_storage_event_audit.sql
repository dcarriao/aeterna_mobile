begin;

create or replace function public.record_storage_event(
  p_action text,
  p_bucket text,
  p_path text,
  p_metadata jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if p_action not in ('url_issued', 'access_requested', 'view_reported') then
    raise exception 'invalid_storage_event';
  end if;
  insert into public.security_access_audit
    (actor_user_id, actor_pessoa_id, action, resource, resource_id, metadata)
  values
    (auth.uid(), public.pessoa_autenticada_id(), p_action,
     'storage.objects', p_bucket || '/' || p_path,
     coalesce(p_metadata, '{}'::jsonb));
end;
$$;

revoke all on function public.record_storage_event(text, text, text, jsonb)
  from public, anon;
grant execute on function public.record_storage_event(text, text, text, jsonb)
  to authenticated;

commit;
