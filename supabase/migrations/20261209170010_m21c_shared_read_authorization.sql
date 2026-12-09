begin;

create or replace function public.pessoa_pode_acessar_memoria(p_memoria_id bigint)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.memorias m
    where m.id = p_memoria_id
      and (
        m.usuario_id = public.pessoa_autenticada_id()
        or exists (
          select 1 from public.conteudo_permissoes cp
          where cp.tipo_conteudo = 'memoria'
            and cp.conteudo_id = m.id
            and cp.pessoa_id = public.pessoa_autenticada_id()
        )
      )
  );
$$;

revoke all on function public.pessoa_pode_acessar_memoria(bigint) from public, anon;
grant execute on function public.pessoa_pode_acessar_memoria(bigint) to authenticated, service_role;

drop policy if exists memorias_select on public.memorias;
create policy memorias_select on public.memorias
for select to public
using (public.pessoa_pode_acessar_memoria(id));

drop policy if exists m21c_conteudo_permissoes_select on public.conteudo_permissoes;
create policy m21c_conteudo_permissoes_select on public.conteudo_permissoes
for select to public
using (
  pessoa_id = public.pessoa_autenticada_id()
  or exists (
    select 1 from public.memorias m
    where m.id = conteudo_id
      and m.usuario_id = public.pessoa_autenticada_id()
  )
);

drop policy if exists m21c_memoria_fotos_select on public.memoria_fotos;
create policy m21c_memoria_fotos_select on public.memoria_fotos
for select to public using (public.pessoa_pode_acessar_memoria(memoria_id));

drop policy if exists m21c_memoria_videos_select on public.memoria_videos;
create policy m21c_memoria_videos_select on public.memoria_videos
for select to public using (public.pessoa_pode_acessar_memoria(memoria_id));

drop policy if exists m21c_fotos_select on public.fotos;
create policy m21c_fotos_select on public.fotos
for select to public using (
  usuario_id = public.pessoa_autenticada_id()
  or exists (
    select 1 from public.memoria_fotos mf
    where mf.foto_id = fotos.id
      and public.pessoa_pode_acessar_memoria(mf.memoria_id)
  )
);

drop policy if exists m21c_videos_select on public.videos;
create policy m21c_videos_select on public.videos
for select to public using (
  usuario_id = public.pessoa_autenticada_id()
  or exists (
    select 1 from public.memoria_videos mv
    where mv.video_id = videos.id
      and public.pessoa_pode_acessar_memoria(mv.memoria_id)
  )
);

drop policy if exists m21c_storage_authenticated_select on storage.objects;
create policy m21c_storage_authenticated_select on storage.objects
for select to authenticated
using (
  owner_id = auth.uid()::text
  or exists (
    select 1 from public.fotos f
    join public.memoria_fotos mf on mf.foto_id = f.id
    where f.caminho_arquivo = storage.objects.name
      and public.pessoa_pode_acessar_memoria(mf.memoria_id)
  )
  or exists (
    select 1 from public.videos v
    join public.memoria_videos mv on mv.video_id = v.id
    where v.caminho_arquivo = storage.objects.name
      and public.pessoa_pode_acessar_memoria(mv.memoria_id)
  )
);

commit;
