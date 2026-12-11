begin;

revoke all on function public.editar_proposta_biografia(bigint,text,text), public.solicitar_esclarecimento_proposta(bigint,text), public.responder_esclarecimento_proposta(bigint,text) from public, anon, authenticated, service_role;
drop function if exists public.editar_proposta_biografia(bigint,text,text);
drop function if exists public.solicitar_esclarecimento_proposta(bigint,text);
drop function if exists public.responder_esclarecimento_proposta(bigint,text);
drop table if exists public.memorial_biography_proposal_revisions;

commit;
