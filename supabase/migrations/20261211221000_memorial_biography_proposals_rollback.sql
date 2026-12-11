begin;

revoke all on function public.aprovar_proposta_biografia(bigint),
  public.rejeitar_proposta_biografia(bigint,text),
  public.reverter_proposta_biografia(bigint) from public, anon, authenticated, service_role;
drop function if exists public.aprovar_proposta_biografia(bigint);
drop function if exists public.rejeitar_proposta_biografia(bigint,text);
drop function if exists public.reverter_proposta_biografia(bigint);
drop table if exists public.memorial_biography_proposals;

commit;
