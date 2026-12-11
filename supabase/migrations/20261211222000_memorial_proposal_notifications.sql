begin;

create or replace function public.notificar_proposta_biografia()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  dono bigint;
  nome_memorial text;
begin
  select m.usuario_id, m.nome into dono, nome_memorial
  from public.memoriais m
  where m.id = new.memorial_id;

  if dono is not null and dono <> new.proposto_por then
    insert into public.notificacoes (
      pessoa_id, tipo, titulo, corpo, dados, conteudo_id, conteudo_tipo
    ) values (
      dono,
      'atualizacao_conteudo',
      'Nova proposta para a biografia',
      'Há uma proposta de enriquecimento para o memorial "' || nome_memorial || '".',
      jsonb_build_object('kind', 'memorial_biography_proposal', 'memorial_id', new.memorial_id, 'proposal_id', new.id),
      new.memorial_id,
      'memorial'
    );
  end if;
  return new;
end;
$$;

drop trigger if exists memorial_biography_proposal_notify on public.memorial_biography_proposals;
create trigger memorial_biography_proposal_notify
after insert on public.memorial_biography_proposals
for each row execute function public.notificar_proposta_biografia();

create or replace function public.notificar_avaliacao_proposta_biografia()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  nome_memorial text;
  texto_status text;
begin
  if old.status = 'pendente' and new.status in ('aprovada', 'rejeitada', 'revertida') then
    select nome into nome_memorial from public.memoriais where id = new.memorial_id;
    texto_status := case new.status
      when 'aprovada' then 'aprovada'
      when 'rejeitada' then 'rejeitada'
      else 'revertida'
    end;
    if new.proposto_por <> new.avaliado_por then
      insert into public.notificacoes (
        pessoa_id, tipo, titulo, corpo, dados, conteudo_id, conteudo_tipo
      ) values (
        new.proposto_por,
        'atualizacao_conteudo',
        'Atualização da proposta biográfica',
        'Sua proposta para o memorial "' || nome_memorial || '" foi ' || texto_status || '.',
        jsonb_build_object('kind', 'memorial_biography_proposal_reviewed', 'memorial_id', new.memorial_id, 'proposal_id', new.id, 'status', new.status),
        new.memorial_id,
        'memorial'
      );
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists memorial_biography_proposal_review_notify on public.memorial_biography_proposals;
create trigger memorial_biography_proposal_review_notify
after update of status on public.memorial_biography_proposals
for each row execute function public.notificar_avaliacao_proposta_biografia();

commit;
