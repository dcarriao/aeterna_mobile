begin;

do $$
declare
  run uuid := 'c4f87472-9b04-4dd7-a98a-0f24d2122318';
  audit_row public.r2123_historic_relationship_audit;
begin
  for audit_row in
    select * from public.r2123_historic_relationship_audit where run_id = run
  loop
    update public.pessoas_relacionamentos
    set tipo = audit_row.old_tipo,
        relacao_a_para_b = audit_row.old_relacao_a_para_b,
        relacao_b_para_a = audit_row.old_relacao_b_para_a,
        atualizado_em = now()
    where id = audit_row.relationship_id
      and tipo = audit_row.new_tipo
      and pessoa_a_id = audit_row.pessoa_a_id
      and pessoa_b_id = audit_row.pessoa_b_id;
    if not found then
      raise exception 'r2123_historic_rollback_precondition:%', audit_row.relationship_id;
    end if;
  end loop;
end;
$$;

commit;
