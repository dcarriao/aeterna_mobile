begin;

create table if not exists public.r2123_historic_relationship_audit (
  run_id uuid not null,
  relationship_id bigint not null,
  pessoa_a_id bigint not null,
  pessoa_b_id bigint not null,
  old_tipo text not null,
  old_relacao_a_para_b text not null,
  old_relacao_b_para_a text not null,
  new_tipo text not null,
  new_relacao_a_para_b text not null,
  new_relacao_b_para_a text not null,
  applied_at timestamptz not null default now(),
  primary key (run_id, relationship_id)
);

do $$
declare
  run uuid := 'c4f87472-9b04-4dd7-a98a-0f24d2122318';
  r public.pessoas_relacionamentos;
begin
  if exists (
    select 1 from public.r2123_historic_relationship_audit where run_id = run
  ) then
    return;
  end if;

  if not exists (select 1 from public.pessoas_relacionamentos where id=480 and tipo='FILHO')
     or not exists (select 1 from public.pessoas_relacionamentos where id=481 and tipo='PAI')
     or not exists (select 1 from public.pessoas_relacionamentos where id=466 and tipo='MAE')
     or not exists (select 1 from public.pessoas_relacionamentos where id=467 and tipo='FILHA')
     or not exists (select 1 from public.pessoas_relacionamentos where id=482 and tipo='FILHA')
     or not exists (select 1 from public.pessoas_relacionamentos where id=483 and tipo='MAE')
     or not exists (select 1 from public.pessoas_relacionamentos where id=1056 and tipo='MAE')
     or not exists (select 1 from public.pessoas_relacionamentos where id=1057 and tipo='FILHO') then
    raise exception 'r2123_historic_precondition_changed';
  end if;

  for r in
    select * from public.pessoas_relacionamentos
    where id in (480,481,466,467,482,483,1056,1057)
    order by id
  loop
    insert into public.r2123_historic_relationship_audit(
      run_id, relationship_id, pessoa_a_id, pessoa_b_id,
      old_tipo, old_relacao_a_para_b, old_relacao_b_para_a,
      new_tipo, new_relacao_a_para_b, new_relacao_b_para_a
    ) values (
      run, r.id, r.pessoa_a_id, r.pessoa_b_id,
      r.tipo, r.relacao_a_para_b, r.relacao_b_para_a,
      case r.id
        when 480 then 'PAI' when 481 then 'FILHO'
        when 466 then 'FILHO' when 467 then 'MAE'
        when 482 then 'MAE' when 483 then 'FILHO'
        else r.tipo
      end,
      case when r.id=1056 then 'Filho(a)' when r.id=1057 then 'Mãe' else r.relacao_a_para_b end,
      case when r.id=1056 then 'Mãe' when r.id=1057 then 'Filho(a)' else r.relacao_b_para_a end
    );
  end loop;

  update public.pessoas_relacionamentos
  set tipo = case id
      when 480 then 'PAI' when 481 then 'FILHO'
      when 466 then 'FILHO' when 467 then 'MAE'
      when 482 then 'MAE' when 483 then 'FILHO'
      else tipo end,
    relacao_a_para_b = case when id=1056 then 'Filho(a)' when id=1057 then 'Mãe' else relacao_a_para_b end,
    relacao_b_para_a = case when id=1056 then 'Mãe' when id=1057 then 'Filho(a)' else relacao_b_para_a end,
    atualizado_em = now()
  where id in (480,481,466,467,482,483,1056,1057);

  if exists (
    select 1
    from public.pessoas_relacionamentos r
    where r.id in (480,481,466,467,482,483,1056,1057)
      and not (
        (r.id=480 and r.tipo='PAI' and r.relacao_a_para_b='Filho(a)' and r.relacao_b_para_a='Pai') or
        (r.id=481 and r.tipo='FILHO' and r.relacao_a_para_b='Pai' and r.relacao_b_para_a='Filho(a)') or
        (r.id=466 and r.tipo='FILHO' and r.relacao_a_para_b=(select rotulo_a_para_b from public.tipos_relacionamento where id='MAE') and r.relacao_b_para_a=(select rotulo_a_para_b from public.tipos_relacionamento where id='FILHO')) or
        (r.id=467 and r.tipo='MAE' and r.relacao_a_para_b=(select rotulo_a_para_b from public.tipos_relacionamento where id='FILHO') and r.relacao_b_para_a=(select rotulo_a_para_b from public.tipos_relacionamento where id='MAE')) or
        (r.id=482 and r.tipo='MAE' and r.relacao_a_para_b=(select rotulo_a_para_b from public.tipos_relacionamento where id='FILHO') and r.relacao_b_para_a=(select rotulo_a_para_b from public.tipos_relacionamento where id='MAE')) or
        (r.id=483 and r.tipo='FILHO' and r.relacao_a_para_b=(select rotulo_a_para_b from public.tipos_relacionamento where id='MAE') and r.relacao_b_para_a=(select rotulo_a_para_b from public.tipos_relacionamento where id='FILHO')) or
        (r.id=1056 and r.tipo='MAE' and r.relacao_a_para_b=(select rotulo_a_para_b from public.tipos_relacionamento where id='FILHO') and r.relacao_b_para_a=(select rotulo_a_para_b from public.tipos_relacionamento where id='MAE')) or
        (r.id=1057 and r.tipo='FILHO' and r.relacao_a_para_b=(select rotulo_a_para_b from public.tipos_relacionamento where id='MAE') and r.relacao_b_para_a=(select rotulo_a_para_b from public.tipos_relacionamento where id='FILHO'))
      )
  ) then
    raise exception 'r2123_historic_semantic_postcondition_failed';
  end if;
end;
$$;

commit;
