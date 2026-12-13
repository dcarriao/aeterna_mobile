begin;
drop function if exists public.publicar_proposta_biografia(bigint);
drop table if exists public.memorial_biography_versions;
alter table public.memorial_biography_proposal_revisions drop constraint if exists memorial_biography_proposal_revisions_acao_check;
alter table public.memorial_biography_proposal_revisions add constraint memorial_biography_proposal_revisions_acao_check check (acao in ('editada','esclarecimento_solicitado','esclarecimento_respondido','aprovada','rejeitada','revertida'));
alter table public.memorial_biography_proposals drop column if exists publicada_por, drop column if exists publicada_em;
create or replace function public.aprovar_proposta_biografia(p_proposta_id bigint)
returns public.memorial_biography_proposals
language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); proposta public.memorial_biography_proposals; memorial public.memoriais; novo_texto text;
begin
  select * into proposta from public.memorial_biography_proposals where id=p_proposta_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  select * into memorial from public.memoriais where id=proposta.memorial_id for update;
  if memorial.usuario_id is distinct from actor then raise exception 'memorial_owner_required' using errcode='42501'; end if;
  if proposta.status<>'pendente' then raise exception 'proposal_not_pending'; end if;
  novo_texto:=case when nullif(trim(memorial.biografia),'') is null then trim(proposta.biografia_proposta) else trim(memorial.biografia)||E'\n\n'||trim(proposta.biografia_proposta) end;
  update public.memoriais set biografia=novo_texto where id=memorial.id;
  update public.memorial_biography_proposals set status='aprovada',biografia_anterior=memorial.biografia,trecho_aplicado=trim(proposta.biografia_proposta),avaliado_por=actor,avaliado_em=now(),atualizado_em=now() where id=proposta.id returning * into proposta;
  insert into public.memorial_biography_proposal_revisions(proposta_id,alterado_por,acao,texto_novo) values(proposta.id,actor,'aprovada',proposta.biografia_proposta);
  return proposta;
end;
$$;
revoke all on function public.aprovar_proposta_biografia(bigint) from public,anon;
grant execute on function public.aprovar_proposta_biografia(bigint) to authenticated,service_role;
commit;
