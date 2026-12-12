-- Contexto único usado pelas sessões modernas do Curador.
-- A associação N:N não concede leitura: cada memória continua sujeita à
-- visibilidade e às permissões próprias.

create or replace function public.curator_memorial_context(p_memorial_id bigint)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  memorial_row public.memoriais;
  canonical_id bigint;
  context jsonb;
begin
  if not public.pessoa_pode_acessar_memorial(p_memorial_id) then
    raise exception 'memorial_access_denied' using errcode = '42501';
  end if;

  select * into memorial_row from public.memoriais where id=p_memorial_id;
  if not found then raise exception 'memorial_not_found'; end if;

  select candidate.id into canonical_id
  from (
    select p.id, p.falecido, mp.created_at,
      (lower(trim(p.nome)) = lower(trim(memorial_row.nome))) as same_name
    from public.memorial_pessoas mp
    join public.pessoas p on p.id=mp.pessoa_id
    where mp.memorial_id=p_memorial_id
  ) candidate
  order by candidate.same_name desc, candidate.falecido desc, candidate.created_at asc
  limit 1;

  select jsonb_build_object(
    'version', 2,
    'memorial', jsonb_build_object(
      'id', memorial_row.id, 'nome', memorial_row.nome,
      'parentesco', memorial_row.parentesco, 'biografia', coalesce(memorial_row.biografia,''),
      'data_nascimento', memorial_row.data_nascimento, 'data_falecimento', memorial_row.data_falecimento
    ),
    'pessoa_canonica', coalesce((
      select jsonb_build_object(
        'id',p.id,'nome',p.nome,'sobrenome',p.sobrenome,
        'data_nascimento',p.data_nascimento,'data_falecimento',p.data_falecimento,
        'falecido',p.falecido,'tipo',p.tipo,'especie',p.especie,'raca',p.raca
      ) from public.pessoas p where p.id=canonical_id
    ), '{}'::jsonb),
    'participantes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',p.id,'nome',p.nome,'sobrenome',p.sobrenome,'tipo',p.tipo,
        'falecido',p.falecido,'especie',p.especie,'raca',p.raca,'papel',mp.papel
      ) order by p.nome,p.id)
      from public.memorial_pessoas mp join public.pessoas p on p.id=mp.pessoa_id
      where mp.memorial_id=p_memorial_id
    ), '[]'::jsonb),
    'relacionamentos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'pessoa_id',other_p.id,'nome',other_p.nome,'sobrenome',other_p.sobrenome,
        'tipo',r.tipo,
        'relacao_com_pessoa',case when r.pessoa_a_id=canonical_id then r.relacao_b_para_a else r.relacao_a_para_b end,
        'confirmado',r.confirmado
      ) order by other_p.nome)
      from (
        select distinct on (least(r.pessoa_a_id,r.pessoa_b_id), greatest(r.pessoa_a_id,r.pessoa_b_id)) r.*
        from public.pessoas_relacionamentos r
        where (r.pessoa_a_id=canonical_id or r.pessoa_b_id=canonical_id)
          and r.confirmado=true
          and exists (
            select 1 from public.memorial_pessoas linked
            where linked.memorial_id=p_memorial_id
              and linked.pessoa_id=case when r.pessoa_a_id=canonical_id then r.pessoa_b_id else r.pessoa_a_id end
          )
        order by least(r.pessoa_a_id,r.pessoa_b_id),greatest(r.pessoa_a_id,r.pessoa_b_id),r.id
      ) r
      join public.pessoas other_p on other_p.id=case when r.pessoa_a_id=canonical_id then r.pessoa_b_id else r.pessoa_a_id end
    ), '[]'::jsonb),
    'memorias', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',m.id,'titulo',m.titulo,'conteudo',m.conteudo,
        'data_evento',m.data_evento,'usuario_id',m.usuario_id
      ) order by m.data_evento nulls last,m.id)
      from public.memorias m
      where (
        m.memorial_id=p_memorial_id
        or exists(select 1 from public.memoria_memoriais mm where mm.memorial_id=p_memorial_id and mm.memoria_id=m.id)
        or exists(
          select 1 from public.conteudo_permissoes cp
          where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id
            and cp.pessoa_id=canonical_id and cp.papel='participante'
        )
      )
      and (m.visibilidade <> 'privado' or m.usuario_id=memorial_row.usuario_id or actor=memorial_row.usuario_id)
    ), '[]'::jsonb),
    'contribuicoes_aprovadas', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',c.id,'texto',c.texto,'tipo',c.tipo_contribuicao,
        'autor_id',coalesce(c.contribuidor_pessoa_id,c.usuario_dono_id),
        'autor_nome',c.usuario_contribuidor_nome,'criado_em',c.criado_em
      ) order by c.criado_em)
      from public.contribuicoes c where c.memorial_id=p_memorial_id and c.status='aprovado'
    ), '[]'::jsonb),
    'enriquecimentos_aprovados', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',p.id,'texto',p.biografia_proposta,'autor_id',p.proposto_por,
        'fontes',p.fontes,'evidencias',p.evidencias,'aprovado_em',p.avaliado_em
      ) order by p.avaliado_em)
      from public.memorial_biography_proposals p
      where p.memorial_id=p_memorial_id and p.status='aprovada'
    ), '[]'::jsonb),
    'conhecimento_biografico_aprovado', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',p.id,'texto',p.biografia_proposta,'fontes',p.fontes,'evidencias',p.evidencias
      ) order by p.avaliado_em)
      from public.memorial_biography_proposals p
      where p.memorial_id=p_memorial_id and p.status='aprovada'
    ), '[]'::jsonb),
    'conversa_historica', case
      when memorial_row.conversa_curador is null or trim(memorial_row.conversa_curador)='' then '[]'::jsonb
      else memorial_row.conversa_curador::jsonb
    end
  ) into context;
  return context;
end;
$$;

revoke all on function public.curator_memorial_context(bigint) from public, anon;
grant execute on function public.curator_memorial_context(bigint) to authenticated, service_role;
