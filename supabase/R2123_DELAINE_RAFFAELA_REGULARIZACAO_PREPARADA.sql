-- R21.23 — regularização específica preparada, NÃO APLICADA.
-- Diagnóstico confirmado: 1056/1057 são as duas direções de Delaine/Raffaela.
-- A relação/tipo já está correto; os rótulos das duas linhas estão invertidos.
-- Delaine é mãe de Raffaela.
begin;

select id, pessoa_a_id, pessoa_b_id, tipo, relacao_a_para_b,
       relacao_b_para_a, confirmado, usuario_id
from public.pessoas_relacionamentos
where id in (1056, 1057)
order by id;

do $$
declare
  direct public.pessoas_relacionamentos;
  inverse public.pessoas_relacionamentos;
begin
  select * into direct from public.pessoas_relacionamentos where id = 1056;
  select * into inverse from public.pessoas_relacionamentos where id = 1057;

  if direct.id is null or inverse.id is null
     or direct.pessoa_a_id <> inverse.pessoa_b_id
     or direct.pessoa_b_id <> inverse.pessoa_a_id
     or direct.tipo <> 'MAE'
     or inverse.tipo <> 'FILHO'
     or direct.relacao_a_para_b <> 'Mãe'
     or direct.relacao_b_para_a <> 'Filho(a)'
     or inverse.relacao_a_para_b <> 'Filho(a)'
     or inverse.relacao_b_para_a <> 'Mãe' then
    raise exception 'delaine_raffaela_precondition_changed';
  end if;
end;
$$;

-- Após autorização explícita, executar dentro desta mesma transação:
-- update public.pessoas_relacionamentos
-- set relacao_a_para_b = 'Filho(a)', relacao_b_para_a = 'Mãe', atualizado_em = now()
-- where id = 1056 and tipo = 'MAE';
-- update public.pessoas_relacionamentos
-- set relacao_a_para_b = 'Mãe', relacao_b_para_a = 'Filho(a)', atualizado_em = now()
-- where id = 1057 and tipo = 'FILHO';
-- commit;

rollback;
