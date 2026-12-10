begin;
create or replace function public.pessoa_pode_acessar_midia(p_bucket text, p_path text)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.memorias m
    left join public.memoria_fotos mf on mf.memoria_id=m.id
    left join public.fotos f on f.id=mf.foto_id
    left join public.memoria_videos mv on mv.memoria_id=m.id
    left join public.videos v on v.id=mv.video_id
    where ((p_bucket='fotos' and f.caminho_arquivo=p_path) or (p_bucket='videos' and v.caminho_arquivo=p_path))
      and (m.usuario_id=public.pessoa_autenticada_id()
        or exists (select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in ('participante','compartilhado'))
        or exists (select 1 from public.community_memory_publications cmp join public.community_members cm on cm.community_id=cmp.community_id where cmp.memoria_id=m.id and cmp.publication_state='published' and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active'))
  );
$$;
commit;
