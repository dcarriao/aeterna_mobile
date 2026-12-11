begin;

drop trigger if exists memorial_biography_proposal_review_notify on public.memorial_biography_proposals;
drop trigger if exists memorial_biography_proposal_notify on public.memorial_biography_proposals;
drop function if exists public.notificar_avaliacao_proposta_biografia();
drop function if exists public.notificar_proposta_biografia();

commit;
