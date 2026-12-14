begin;

create temp table r216_fixture (
  owner_uuid uuid not null,
  outsider_uuid uuid not null,
  owner_id bigint,
  second_id bigint,
  outsider_id bigint,
  memorial_id bigint,
  source_key text,
  proposal_id bigint,
  relation_type text,
  invitation_id bigint
) on commit drop;
create temp table r216_owner_id(id bigint) on commit drop;
create temp table r216_second_id(id bigint) on commit drop;
create temp table r216_outsider_id(id bigint) on commit drop;
create temp table r216_memorial_id(id bigint) on commit drop;
create temp table r216_invitation_id(id bigint) on commit drop;
grant all on r216_fixture,r216_owner_id,r216_second_id,r216_outsider_id,r216_memorial_id,r216_invitation_id to authenticated;

insert into r216_fixture(owner_uuid, outsider_uuid)
values ('10000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000003');
insert into public.pessoas(nome,sobrenome,email,tipo,situacao,auth_user_id)
values ('R216 Fixture Owner','Synthetic','r216-owner@example.invalid','humano','ativo','10000000-0000-0000-0000-000000000001');
insert into r216_owner_id
select id from public.pessoas where auth_user_id='10000000-0000-0000-0000-000000000001';
update r216_fixture set owner_id=(select id from r216_owner_id);
insert into public.pessoas(nome,sobrenome,tipo,situacao,criado_por_id)
select 'R216 Fixture Contact','Synthetic','humano','pendente',owner_id from r216_fixture;
insert into r216_second_id
select id from public.pessoas where nome='R216 Fixture Contact' and sobrenome='Synthetic' order by id desc limit 1;
update r216_fixture set second_id=(select id from r216_second_id);
insert into public.pessoas(nome,sobrenome,tipo,situacao,auth_user_id)
values ('R216 Fixture Outsider','Synthetic','humano','ativo','10000000-0000-0000-0000-000000000003');
insert into r216_outsider_id
select id from public.pessoas where auth_user_id='10000000-0000-0000-0000-000000000003';
update r216_fixture set outsider_id=(select id from r216_outsider_id);
insert into public.memoriais(nome,usuario_id,biografia,conversa_curador)
select 'R216 Synthetic Memorial',owner_id,'Original synthetic biography.',
  '[{"role":"user","content":"The synthetic memory happened in an afternoon."},{"role":"assistant","content":"Understood."}]'::jsonb
from r216_fixture;
insert into r216_memorial_id
select id from public.memoriais where nome='R216 Synthetic Memorial' order by id desc limit 1;
update r216_fixture set memorial_id=(select id from r216_memorial_id);

select set_config('request.jwt.claim.sub',(select owner_uuid::text from r216_fixture),true);
set local role authenticated;
update r216_fixture
set source_key=(select public.curator_memorial_history_pending(memorial_id,20)->0->>'source_key');
update r216_fixture
set proposal_id=((public.registrar_curator_history_extraction(
  memorial_id,source_key,'user',owner_id,'The synthetic afternoon mattered.',
  jsonb_build_object(
    'evidencias','Controlled synthetic source.',
    'fontes',jsonb_build_array(source_key),
    'perguntas_complementares','[]'::jsonb,
    'lacunas','[]'::jsonb,
    'duplicidades','[]'::jsonb,
    'contradicoes','[]'::jsonb
  ),'processado'
)->>'proposal_id')::bigint);
select public.registrar_curator_history_extraction(
  memorial_id,source_key,'user',owner_id,'Competing text must not create another proposal.', '{}'::jsonb,'processado'
) from r216_fixture;

set local role postgres;
do $$
begin
  if (select count(*) from public.memorial_curator_history_processing where memorial_id=(select memorial_id from r216_fixture)) <> 1 then raise exception 'history_not_idempotent'; end if;
  if (select count(*) from public.memorial_biography_proposals where memorial_id=(select memorial_id from r216_fixture)) <> 1 then raise exception 'proposal_not_idempotent'; end if;
  if (select biografia from public.memoriais where id=(select memorial_id from r216_fixture)) <> 'Original synthetic biography.' then raise exception 'unexpected_initial_biography'; end if;
end $$;

set local role authenticated;
select (public.aprovar_proposta_biografia(proposal_id)).status from r216_fixture;
set local role postgres;
do $$ begin
  if (select biografia from public.memoriais where id=(select memorial_id from r216_fixture)) <> 'Original synthetic biography.' then raise exception 'approval_published_early'; end if;
end $$;

set local role authenticated;
select (public.publicar_proposta_biografia(proposal_id)).publicada_em is not null from r216_fixture;
select (public.publicar_proposta_biografia(proposal_id)).publicada_em is not null from r216_fixture;
set local role postgres;
do $$
begin
  if (select count(*) from public.memorial_biography_versions where memorial_id=(select memorial_id from r216_fixture)) <> 1 then raise exception 'publication_not_idempotent'; end if;
  if (select versao from public.memorial_biography_versions where memorial_id=(select memorial_id from r216_fixture)) <> 1 then raise exception 'version_not_one'; end if;
end $$;

set local role authenticated;
select (public.reverter_proposta_biografia(proposal_id)).status from r216_fixture;
set local role postgres;
do $$ begin
  if (select biografia from public.memoriais where id=(select memorial_id from r216_fixture)) <> 'Original synthetic biography.' then raise exception 'revert_failed'; end if;
end $$;

update r216_fixture set relation_type=(select id from public.tipos_relacionamento where ativo order by id limit 1);
set local role authenticated;
select public.listar_tipos_relacionamento_autenticado() limit 1;
select public.criar_pessoas_relacionamento_transacional(
  owner_id,second_id,relation_type,relation_type,'Known','Known',true,null,null,null
) from r216_fixture;
select public.criar_pessoas_relacionamento_transacional(
  owner_id,second_id,relation_type,relation_type,'Known','Known',true,null,null,null
) from r216_fixture;
set local role postgres;
do $$ begin
  if (select count(*) from public.pessoas_relacionamentos
      where (pessoa_a_id=(select owner_id from r216_fixture) and pessoa_b_id=(select second_id from r216_fixture))
         or (pessoa_a_id=(select second_id from r216_fixture) and pessoa_b_id=(select owner_id from r216_fixture))) <> 2
  then raise exception 'relationship_not_bidirectional'; end if;
end $$;

set local role authenticated;
select set_config('request.jwt.claim.sub',(select outsider_uuid::text from r216_fixture),true);
do $$
begin
  begin
    perform public.criar_pessoas_relacionamento_transacional(
      (select owner_id from r216_fixture),(select second_id from r216_fixture),
      (select relation_type from r216_fixture),(select relation_type from r216_fixture),
      'x','x',true,null,null,null
    );
    raise exception 'unauthorized_relationship_accepted';
  exception when others then
    if sqlerrm not like '%relationship_authorization_required%' then raise; end if;
  end;
end $$;

set local role postgres;
insert into public.convites_familiares(usuario_origem_id,usuario_destino_id,email_destino,status)
select second_id,owner_id,'r216-owner@example.invalid','pendente' from r216_fixture;
insert into r216_invitation_id
select id from public.convites_familiares where email_destino='r216-owner@example.invalid' order by id desc limit 1;
update r216_fixture set invitation_id=(select id from r216_invitation_id);
set local role authenticated;
select set_config('request.jwt.claim.sub',(select owner_uuid::text from r216_fixture),true);
select public.aceitar_convite_familiar_transacional(invitation_id) from r216_fixture;
set local role postgres;
do $$ begin
  if (select count(*) from public.vinculos_familiares
      where (usuario_id=(select owner_id from r216_fixture) and vinculado_usuario_id=(select second_id from r216_fixture))
         or (usuario_id=(select second_id from r216_fixture) and vinculado_usuario_id=(select owner_id from r216_fixture))) <> 2
  then raise exception 'family_links_not_bidirectional'; end if;
end $$;
set local role authenticated;
do $$
begin
  begin
    perform public.aceitar_convite_familiar_transacional((select invitation_id from r216_fixture));
    raise exception 'accepted_invitation_twice';
  exception when others then
    if sqlerrm not like '%family_invitation_not_pending%' then raise; end if;
  end;
end $$;

rollback;
