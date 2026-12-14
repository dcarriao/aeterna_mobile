begin;

-- Controlled rollback for R21.6. The additive version column is retained so a
-- rollback cannot erase publication history. Remove it only in a separately
-- audited data migration after exporting memorial_biography_versions.
drop function if exists public.aceitar_convite_familiar_transacional(bigint);
drop function if exists public.listar_tipos_relacionamento_autenticado();
drop function if exists public.criar_pessoas_relacionamento_transacional(bigint,bigint,text,text,text,text,boolean,text,date,date);
drop index if exists public.pessoas_relacionamentos_direction_idx;

do $$
begin
  if exists (
    select 1 from public.memorial_curator_history_processing
    where proposta_id is not null
  ) then
    raise exception 'r216_history_proposals_exist_export_before_rollback';
  end if;
end;
$$;

alter table public.memorial_curator_history_processing
  drop column if exists proposta_id;
drop index if exists public.memorial_curator_history_processing_proposal_idx;

-- Restore the pre-R21.6 history registrar. The existing proposal review and
-- publication RPCs remain available, and their additive version metadata is
-- preserved.
create or replace function public.registrar_curator_history_extraction(
  p_memorial_id bigint,
  p_source_key text,
  p_source_role text,
  p_source_person_id bigint,
  p_fact text,
  p_resultado jsonb,
  p_status text default 'processado'
)
returns jsonb
language plpgsql security definer set search_path=public, pg_temp
as $$
declare
  actor bigint:=public.pessoa_autenticada_id();
  proposal_id bigint;
begin
  if not exists (
    select 1 from public.memoriais
    where id=p_memorial_id and usuario_id=actor
  ) then
    raise exception 'memorial_owner_required' using errcode='42501';
  end if;
  if p_status not in ('processado','sem_fato','erro') then
    raise exception 'invalid_processing_status';
  end if;
  insert into public.memorial_curator_history_processing(
    memorial_id,source_key,source_role,source_person_id,status,resultado,processado_por
  ) values (
    p_memorial_id,p_source_key,p_source_role,p_source_person_id,p_status,p_resultado,actor
  ) on conflict (memorial_id,source_key) do nothing;
  if p_status='processado' and nullif(trim(coalesce(p_fact,'')),'') is not null then
    insert into public.memorial_biography_proposals(
      memorial_id,proposto_por,biografia_proposta,evidencias,fontes
    ) values (
      p_memorial_id,coalesce(p_source_person_id,actor),trim(p_fact),
      p_resultado->>'evidencias',jsonb_build_array(p_source_key)
    ) returning id into proposal_id;
  end if;
  return jsonb_build_object('proposal_id',proposal_id,'status',p_status,'source_key',p_source_key);
end;
$$;

revoke all on function public.registrar_curator_history_extraction(bigint,text,text,bigint,text,jsonb,text) from public,anon;
grant execute on function public.registrar_curator_history_extraction(bigint,text,text,bigint,text,jsonb,text) to authenticated,service_role;

commit;
