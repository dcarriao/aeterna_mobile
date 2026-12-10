create or replace function public.set_minor_responsibility_status(p_request_id bigint,p_status text,p_verification_reference text default null,p_expires_at timestamptz default null)
returns public.minor_responsibility_requests language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.minor_responsibility_requests;
begin
  if not public.is_platform_moderator() then raise exception 'responsibility_verification_not_authorized' using errcode='42501'; end if;
  if p_status not in('approved','revoked','expired','rejected','verification_pending') then raise exception 'invalid_responsibility_status'; end if;
  if p_status='approved' and nullif(trim(coalesce(p_verification_reference,'')),'') is null then raise exception 'responsibility_verification_required' using errcode='42501'; end if;
  update public.minor_responsibility_requests set status=p_status,verification_reference=coalesce(p_verification_reference,verification_reference),approved_by_id=case when p_status='approved' then actor else approved_by_id end,approved_at=case when p_status='approved' then now() else approved_at end,revoked_at=case when p_status='revoked' then now() else revoked_at end,expires_at=coalesce(p_expires_at,expires_at),updated_at=now() where id=p_request_id returning * into result;
  if result.id is null then raise exception 'responsibility_request_not_found'; end if;
  insert into public.minor_protection_audit(actor_pessoa_id,action,minor_pessoa_id,responsibility_id,metadata) values(actor,'responsibility_status_changed',result.minor_pessoa_id,result.id,jsonb_build_object('status',p_status)); return result;
end; $$;
