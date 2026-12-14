begin;

create or replace function public.reverter_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  proposta public.memorial_biography_proposals;
  memorial public.memoriais;
  pos integer;
  trecho text;
  atual text;
  removido text;
  nova_versao integer;
begin
  select * into proposta
  from public.memorial_biography_proposals
  where id=p_proposta_id
  for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial
  from public.memoriais
  where id=proposta.memorial_id
  for update;
  if memorial.usuario_id is distinct from actor then
    raise exception 'memorial_owner_required' using errcode='42501';
  end if;
  if proposta.status <> 'aprovada' or proposta.publicada_em is null
     or proposta.trecho_aplicado is null then
    raise exception 'proposal_not_revertible';
  end if;
  if exists (
    select 1 from public.memorial_biography_versions v
    where v.memorial_id=memorial.id
      and v.publicado_em > proposta.publicada_em
  ) then
    raise exception 'newer_biography_version_exists';
  end if;

  atual := coalesce(memorial.biografia, '');
  trecho := trim(proposta.trecho_aplicado);
  pos := strpos(atual, trecho);
  if pos = 0 then raise exception 'applied_text_not_found'; end if;
  removido := nullif(
    btrim(
      substring(atual from 1 for pos - 1) || ' ' || substring(atual from pos + length(trecho)),
      E' \n\r\t'
    ),
    ''
  );
  select coalesce(max(v.versao), 0) + 1
    into nova_versao
  from public.memorial_biography_versions v
  where v.memorial_id=memorial.id;

  update public.memoriais set biografia=removido where id=memorial.id;
  insert into public.memorial_biography_versions(
    memorial_id, proposta_id, biografia, versao, publicado_por
  ) values (memorial.id, null, coalesce(removido, ''), nova_versao, actor);
  update public.memorial_biography_proposals
  set status='revertida', avaliado_por=actor, avaliado_em=now(), atualizado_em=now()
  where id=proposta.id
  returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(
    proposta_id, alterado_por, acao, texto_anterior, texto_novo
  ) values (proposta.id, actor, 'revertida', atual, removido);
  return proposta;
end;
$$;

revoke all on function public.reverter_proposta_biografia(bigint) from public, anon;
grant execute on function public.reverter_proposta_biografia(bigint) to authenticated, service_role;

commit;
