create or replace function public.account_register_effective_access(p_source text,p_session_fingerprint text default null)
returns public.account_inactivity_tracking language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); auth_id uuid:=auth.uid(); result public.account_inactivity_tracking; now_at timestamptz:=now();
begin
  if actor is null or auth_id is null or p_source not in ('mobile','site') then raise exception 'account_effective_access_invalid' using errcode='22023'; end if;
  insert into public.account_inactivity_tracking(pessoa_id,tracking_started_at,first_effective_access_at,last_effective_access_at,last_source,effective_access_count,updated_at) values(actor,now_at,now_at,now_at,p_source,1,now_at) on conflict(pessoa_id) do update set first_effective_access_at=coalesce(account_inactivity_tracking.first_effective_access_at,excluded.first_effective_access_at),last_effective_access_at=excluded.last_effective_access_at,last_source=excluded.last_source,effective_access_count=account_inactivity_tracking.effective_access_count+1,updated_at=now_at returning * into result;
  insert into public.account_effective_access_events(pessoa_id,auth_user_id,source,session_fingerprint,occurred_at) values(actor,auth_id,p_source,left(p_session_fingerprint,128),now_at);
  update public.account_freeze_accounts set status='active',updated_at=now_at where pessoa_id=actor and status in ('eligible','archiving','verifying','ready','freezing','canceled','failed');
  update public.account_freeze_operations set status='canceled',error_code='account_returned',updated_at=now_at where pessoa_id=actor and status in ('eligible','archiving','verifying','ready','freezing');
  return result;
end; $$;
