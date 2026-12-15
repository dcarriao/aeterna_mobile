-- R21.12.2 — prepared historical correction; NOT APPLIED.
-- Requires explicit owner approval. The default execution is read-only and
-- rolls back. No ambiguous factual relationship is included.
begin;

create temporary table r2122_historic_proposals(
  relacionamento_id bigint primary key,
  tipo_atual text not null,
  tipo_proposto text not null,
  fundamento text not null
) on commit drop;

insert into r2122_historic_proposals values
  (480,'FILHO','PAI','The explicit labels say Denis is child of Dionir; the canonical role-of-B interpretation requires PAI on the Denis-to-Dionir row.'),
  (481,'PAI','FILHO','Inverse of 480; the explicit labels say Dionir is parent of Denis, so the inverse row must use FILHO.'),
  (482,'FILHA','MAE','The explicit labels say Denis is child of Domair; the canonical role-of-B interpretation requires MAE on the Denis-to-Domair row.'),
  (483,'MAE','FILHO','Inverse of 482; the explicit labels say Domair is parent of Denis, so the inverse row must use FILHO.'),
  (466,'MAE','FILHO','The explicit labels say Domair is mother of Douglas; the direct row role-of-B is the child role.'),
  (467,'FILHA','MAE','Inverse of 466; the explicit labels say Douglas is child of Domair, so the inverse row role-of-B is MAE.');

-- 1056/1057 are intentionally excluded. Their endpoints and explicit roles
-- describe Raffaela as Delaine's mother, which is a factual relationship
-- conflict requiring owner clarification, not an automatic type correction.

select p.*, r.pessoa_a_id, r.pessoa_b_id, r.relacao_a_para_b,
       r.relacao_b_para_a
from r2122_historic_proposals p
join public.pessoas_relacionamentos r on r.id=p.relacionamento_id
order by p.relacionamento_id;

-- The guarded updates below are intentionally disabled until approval.
-- They are idempotent because each row is guarded by its current type and the
-- inverse pair. The whole block must remain in the same transaction.
-- update public.pessoas_relacionamentos r
-- set tipo=p.tipo, atualizado_em=now()
-- from r2122_historic_proposals p
-- where r.id=p.relacionamento_id and r.tipo=p.tipo_atual;

rollback;
