begin;

create or replace function public.pessoa_pode_acessar_midia(
  p_bucket text,
  p_path text
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.memorias m
    left join public.memoria_fotos mf on mf.memoria_id = m.id
    left join public.fotos f on f.id = mf.foto_id
    left join public.memoria_videos mv on mv.memoria_id = m.id
    left join public.videos v on v.id = mv.video_id
    where (
      (p_bucket = 'fotos' and f.caminho_arquivo = p_path)
      or (p_bucket = 'videos' and v.caminho_arquivo = p_path)
    )
    and (
      m.usuario_id = public.pessoa_autenticada_id()
      or exists (
        select 1 from public.conteudo_permissoes cp
        where cp.tipo_conteudo = 'memoria'
          and cp.conteudo_id = m.id
          and cp.pessoa_id = public.pessoa_autenticada_id()
          and cp.papel in ('participante', 'compartilhado')
      )
    )
  );
$$;

revoke all on function public.pessoa_pode_acessar_midia(text, text) from public, anon;
grant execute on function public.pessoa_pode_acessar_midia(text, text) to authenticated, service_role;

drop policy if exists m21c_storage_authenticated_select on storage.objects;
create policy m21c_storage_authenticated_select on storage.objects
for select to authenticated
using (
  owner_id = auth.uid()::text
  or public.pessoa_pode_acessar_midia(bucket_id, name)
);

drop policy if exists cp_delete on public.conteudo_permissoes;
create policy cp_delete on public.conteudo_permissoes
for delete to public
using (
  pessoa_id = public.pessoa_autenticada_id()
  or exists (
    select 1 from public.memorias m
    where m.id = conteudo_id
      and m.usuario_id = public.pessoa_autenticada_id()
  )
);

commit;
