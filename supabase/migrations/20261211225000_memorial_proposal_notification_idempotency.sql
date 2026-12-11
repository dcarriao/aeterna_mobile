begin;

create or replace function public.notificar_proposta_biografia()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare dono bigint; nome_memorial text;
begin
  select m.usuario_id, m.nome into dono, nome_memorial from public.memoriais m where m.id = new.memorial_id;
  if dono is not null and dono <> new.proposto_por then
    insert into public.notificacoes(pessoa_id,tipo,titulo,corpo,dados,conteudo_id,conteudo_tipo)
    values(dono,'atualizacao_conteudo','Nova proposta para a biografia','Há uma proposta de enriquecimento para o memorial "'||nome_memorial||'"',jsonb_build_object('kind','memorial_biography_proposal','memorial_id',new.memorial_id,'proposal_id',new.id),new.memorial_id,'memorial')
    on conflict do nothing;
  end if;
  return new;
end; $$;

create or replace function public.notificar_avaliacao_proposta_biografia()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare nome_memorial text; destino bigint; titulo text; corpo text;
begin
  select nome into nome_memorial from public.memoriais where id=new.memorial_id;
  if old.status='pendente' and new.status in ('aprovada','rejeitada') then
    destino:=new.proposto_por; titulo:='Atualização da proposta biográfica'; corpo:='Sua proposta para o memorial "'||nome_memorial||'" foi '||case new.status when 'aprovada' then 'aprovada' else 'rejeitada' end||'.';
  elsif old.status='pendente' and new.status='esclarecimento_solicitado' then
    destino:=new.proposto_por; titulo:='Esclarecimento solicitado'; corpo:='O proprietário solicitou um esclarecimento sobre sua proposta no memorial "'||nome_memorial||'".';
  elsif old.status='aprovada' and new.status='revertida' then
    destino:=new.proposto_por; titulo:='Proposta biográfica revertida'; corpo:='A incorporação da sua proposta no memorial "'||nome_memorial||'" foi revertida pelo proprietário.';
  elsif old.status='esclarecimento_solicitado' and new.status='pendente' then
    select usuario_id into destino from public.memoriais where id=new.memorial_id; titulo:='Esclarecimento recebido'; corpo:='O autor respondeu ao esclarecimento solicitado no memorial "'||nome_memorial||'".';
  elsif old.biografia_proposta is distinct from new.biografia_proposta then
    destino:=new.proposto_por; titulo:='Proposta biográfica editada'; corpo:='O proprietário editou sua proposta para o memorial "'||nome_memorial||'".';
  end if;
  if destino is not null and destino <> new.avaliado_por then
    insert into public.notificacoes(pessoa_id,tipo,titulo,corpo,dados,conteudo_id,conteudo_tipo)
    values(destino,'atualizacao_conteudo',titulo,corpo,jsonb_build_object('kind','memorial_biography_proposal_update','memorial_id',new.memorial_id,'proposal_id',new.id,'status',new.status),new.memorial_id,'memorial')
    on conflict do nothing;
  end if;
  return new;
end; $$;

commit;
