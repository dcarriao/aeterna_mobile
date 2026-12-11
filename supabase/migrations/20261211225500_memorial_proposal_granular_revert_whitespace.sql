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
  prefixo text;
  sufixo text;
  removido text;
begin
  select * into proposta from public.memorial_biography_proposals where id=p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial from public.memoriais where id=proposta.memorial_id for update;
  if memorial.usuario_id is distinct from actor then raise exception 'memorial_owner_required' using errcode='42501'; end if;
  if proposta.status <> 'aprovada' or proposta.trecho_aplicado is null then raise exception 'proposal_not_revertible'; end if;
  atual := coalesce(memorial.biografia, ''); trecho := trim(proposta.trecho_aplicado); pos := strpos(atual, trecho);
  if pos = 0 then raise exception 'applied_text_not_found'; end if;
  prefixo := rtrim(substring(atual from 1 for pos - 1), E' \t\r\n');
  sufixo := ltrim(substring(atual from pos + length(trecho)), E' \t\r\n');
  removido := prefixo || case when sufixo <> '' then E'\n\n' || sufixo else '' end;
  update public.memoriais set biografia=nullif(removido,'') where id=memorial.id;
  update public.memorial_biography_proposals set status='revertida', avaliado_por=actor, avaliado_em=now(), atualizado_em=now() where id=proposta.id returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(proposta_id,alterado_por,acao,texto_anterior,texto_novo) values(proposta.id,actor,'revertida',atual,removido);
  return proposta;
end;
$$;

commit;
