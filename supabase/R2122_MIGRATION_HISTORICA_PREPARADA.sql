-- R21.12.3 — historical regularization proposal; NOT APPLIED.
-- Requires explicit owner approval. Running this file is read-only because the
-- final statement is ROLLBACK. The update block is deliberately commented.
begin;

create temporary table r2123_historic_proposals(
  direct_id bigint primary key,
  inverse_id bigint not null,
  direct_old_type text not null,
  direct_new_type text not null,
  inverse_old_type text not null,
  inverse_new_type text not null,
  rationale text not null
) on commit drop;

insert into r2123_historic_proposals values
  (480,481,'FILHO','PAI','PAI','FILHO','Denis is explicitly child of Dionir; the role-of-B genealogy contract requires the parent type on the direct row.'),
  (466,467,'MAE','FILHO','FILHA','MAE','Douglas is explicitly child of Domair; the direct and inverse types are swapped relative to the role-of-B contract.'),
  (482,483,'FILHA','MAE','MAE','FILHO','Denis is explicitly child of Domair; the direct and inverse types are swapped relative to the role-of-B contract.');

-- 1056/1057 are intentionally excluded. Their endpoints and explicit roles
-- describe Raffaela as Delaine's mother. This is a factual conflict requiring
-- owner clarification, not an automatic type correction.

select p.*,d.tipo direct_current_type,i.tipo inverse_current_type,
       d.pessoa_a_id direct_a,d.pessoa_b_id direct_b,
       d.relacao_a_para_b direct_a_para_b,d.relacao_b_para_a direct_b_para_a,
       i.relacao_a_para_b inverse_a_para_b,i.relacao_b_para_a inverse_b_para_a
from r2123_historic_proposals p
join public.pessoas_relacionamentos d on d.id=p.direct_id
join public.pessoas_relacionamentos i on i.id=p.inverse_id
order by p.direct_id;

-- Approval preflight for the proposed values. The role labels are intentionally
-- preserved. If the current catalog cannot validate the proposed role/type
-- orientation, the application transaction must abort rather than alter data.
do $$
declare p record; d public.pessoas_relacionamentos; i public.pessoas_relacionamentos;
begin
  for p in select * from r2123_historic_proposals loop
    select * into d from public.pessoas_relacionamentos where id=p.direct_id;
    select * into i from public.pessoas_relacionamentos where id=p.inverse_id;
    if d.tipo<>p.direct_old_type or i.tipo<>p.inverse_old_type then
      raise exception 'historical_precondition_changed:%',p.direct_id;
    end if;
    if d.pessoa_a_id<>i.pessoa_b_id or d.pessoa_b_id<>i.pessoa_a_id then
      raise exception 'historical_inverse_changed:%',p.direct_id;
    end if;
    if not public.r212_catalog_pair_valido(p.direct_new_type,p.inverse_new_type,d.relacao_a_para_b,d.relacao_b_para_a) then
      raise exception 'historical_catalog_precondition:%',p.direct_id;
    end if;
  end loop;
end;
$$;

-- After owner approval, replace the following commented block with an explicit
-- execution. It preserves IDs, labels, observations and timestamps except for
-- updated_at, and remains one transaction. The central catalog validator must
-- be called before enabling the block.
-- do $$
-- declare p record;
-- begin
--   for p in select * from r2123_historic_proposals loop
--     update public.pessoas_relacionamentos set tipo=p.direct_new_type,atualizado_em=now()
--       where id=p.direct_id and tipo=p.direct_old_type;
--     if not found then raise exception 'historical_update_precondition:%',p.direct_id; end if;
--     update public.pessoas_relacionamentos set tipo=p.inverse_new_type,atualizado_em=now()
--       where id=p.inverse_id and tipo=p.inverse_old_type;
--     if not found then raise exception 'historical_inverse_precondition:%',p.inverse_id; end if;
--   end loop;
-- end;
-- $$;

rollback;
