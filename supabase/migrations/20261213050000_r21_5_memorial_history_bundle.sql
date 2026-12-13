begin;

create or replace function public.curator_memorial_history_bundle(p_memorial_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
  result jsonb;
begin
  if actor is null then
    raise exception 'authenticated_person_required' using errcode='42501';
  end if;
  if not public.pessoa_pode_acessar_memorial(p_memorial_id) then
    raise exception 'memorial_access_denied' using errcode='42501';
  end if;

  select jsonb_build_object(
    'version', 1,
    'memorial_id', p_memorial_id,
    'legacy', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'source', 'legacy',
          'ordem', x.ord,
          'role', x.item->>'role',
          'content', x.item->>'content',
          'autor_id', nullif(x.item->>'usuario_id', '')::bigint,
          'autor_nome', nullif(x.item->>'usuario_nome', ''),
          'source_key', md5(
            p_memorial_id::text || ':' || x.ord::text || ':' ||
            coalesce(x.item->>'role', '') || ':' ||
            coalesce(x.item->>'content', '')
          )
        ) order by x.ord
      )
      from public.memoriais m
      cross join lateral jsonb_array_elements(
        coalesce(nullif(trim(m.conversa_curador), '')::jsonb, '[]'::jsonb)
      ) with ordinality x(item, ord)
      where m.id = p_memorial_id
    ), '[]'::jsonb),
    'modern_sessions', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'session_id', s.id,
          'memorial_id', s.memorial_id,
          'usuario_id', s.usuario_id,
          'titulo', s.titulo,
          'status', s.status,
          'etapa', s.etapa,
          'total_turnos', s.total_turnos,
          'criado_em', s.criado_em,
          'atualizado_em', s.atualizado_em,
          'messages', coalesce((
            select jsonb_agg(
              jsonb_build_object(
                'source', 'modern',
                'session_id', m.sessao_id,
                'message_id', m.id,
                'role', m.role,
                'content', m.conteudo,
                'ordem', m.ordem,
                'tipo', m.tipo,
                'autor_id', m.autor_id,
                'operacao_id', m.operacao_id,
                'proveniencia', m.proveniencia,
                'estado_processamento', m.estado_processamento,
                'criado_em', m.criado_em
              ) order by m.ordem, m.id
            )
            from public.curador_mensagens m
            where m.sessao_id = s.id
          ), '[]'::jsonb)
        ) order by s.atualizado_em, s.id
      )
      from public.curador_sessoes s
      where s.memorial_id = p_memorial_id
        and s.usuario_id = actor
    ), '[]'::jsonb)
  ) into result;

  return result;
end;
$$;

revoke all on function public.curator_memorial_history_bundle(bigint) from public, anon;
grant execute on function public.curator_memorial_history_bundle(bigint) to authenticated;

commit;
