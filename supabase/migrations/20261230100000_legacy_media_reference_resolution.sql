begin;

-- Resolve legacy Storage references without rewriting persisted domain values.
-- The resolver is exact: it never searches by basename or fuzzy filename.
create or replace function public.storage_url_decode(p_value text)
returns text
language plpgsql
immutable
strict
set search_path = public, pg_temp
as $$
declare
  i integer := 1;
  j integer;
  value_length integer := length(p_value);
  result text := '';
  encoded text;
  hex_bytes text;
  decoded text;
  current_char text;
begin
  while i <= value_length loop
    current_char := substr(p_value, i, 1);
    if current_char = '%' and i + 2 <= value_length
       and substr(p_value, i + 1, 2) ~ '^[0-9A-Fa-f]{2}$' then
      j := i;
      encoded := '';
      hex_bytes := '';
      while j + 2 <= value_length
        and substr(p_value, j, 1) = '%'
        and substr(p_value, j + 1, 2) ~ '^[0-9A-Fa-f]{2}$' loop
        encoded := encoded || substr(p_value, j, 3);
        hex_bytes := hex_bytes || substr(p_value, j + 1, 2);
        j := j + 3;
      end loop;
      begin
        decoded := convert_from(decode(hex_bytes, 'hex'), 'UTF8');
        result := result || decoded;
      exception when others then
        result := result || encoded;
      end;
      i := j;
    else
      result := result || current_char;
      i := i + 1;
    end if;
  end loop;
  return result;
end;
$$;

create or replace function public.storage_canonical_reference(
  p_reference text,
  p_bucket_hint text default null
)
returns table(bucket_id text, object_path text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  value text;
  marker integer;
  bucket text;
  path text;
  segment text;
  decoded_path text := '';
  first_segment text;
begin
  if p_reference is null or btrim(p_reference) = '' then
    return;
  end if;

  value := btrim(split_part(split_part(p_reference, '?', 1), '#', 1));
  value := replace(value, chr(92), '/');
  value := regexp_replace(value, '^/+', '');

  marker := strpos(lower(value), '/storage/v1/object/');
  if marker > 0 then
    value := substr(value, marker + length('/storage/v1/object/'));
    value := regexp_replace(
      value,
      '^(public|authenticated|sign|download)/',
      '',
      1,
      1,
      'i'
    );
  else
    value := regexp_replace(
      value,
      '^storage/v1/object/(public|authenticated|sign|download)/',
      '',
      1,
      1,
      'i'
    );
  end if;

  value := regexp_replace(value, '^/+', '');
  first_segment := split_part(value, '/', 1);
  if first_segment in ('fotos', 'videos', 'perfis') then
    bucket := first_segment;
    path := substr(value, length(first_segment) + 2);
  else
    bucket := nullif(lower(btrim(p_bucket_hint)), '');
    path := value;
  end if;

  if bucket is null or bucket not in ('fotos', 'videos', 'perfis') then
    return;
  end if;

  path := regexp_replace(path, '^/+', '');
  path := regexp_replace(path, '/+$', '');
  if path = '' then
    return;
  end if;

  foreach segment in array regexp_split_to_array(path, '/') loop
    if decoded_path <> '' then
      decoded_path := decoded_path || '/';
    end if;
    decoded_path := decoded_path || public.storage_url_decode(segment);
  end loop;

  if decoded_path = '' then
    return;
  end if;

  bucket_id := bucket;
  object_path := decoded_path;
  return next;
end;
$$;

create or replace function public.storage_reference_matches(
  p_bucket text,
  p_path text,
  p_reference text,
  p_bucket_hint text default null
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.storage_canonical_reference(p_reference, coalesce(p_bucket_hint, p_bucket)) r
    where r.bucket_id = p_bucket
      and r.object_path = p_path
  );
$$;

create or replace function public.pessoa_pode_acessar_midia(
  p_bucket text,
  p_path text
)
returns boolean
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  actor bigint := public.pessoa_autenticada_id();
begin
  if actor is null or public.pessoa_esta_suspensa(actor) then
    return false;
  end if;

  -- Media owned directly by the canonical person. This is required for old
  -- objects whose Storage owner_id was never populated.
  if exists (
    select 1
    from public.fotos f
    where f.usuario_id = actor
      and public.storage_reference_matches(p_bucket, p_path, f.caminho_arquivo, 'fotos')
      and public.minor_content_access_allowed('media', f.id, actor)
  ) or exists (
    select 1
    from public.videos v
    where v.usuario_id = actor
      and public.storage_reference_matches(p_bucket, p_path, v.caminho_arquivo, 'videos')
      and public.minor_content_access_allowed('media', v.id, actor)
  ) then
    return true;
  end if;

  -- Memory ownership, individual sharing and community publication continue
  -- to use the existing centralized memory authorization contract.
  if exists (
    select 1
    from public.memorias m
    join public.memoria_fotos mf on mf.memoria_id = m.id
    join public.fotos f on f.id = mf.foto_id
    where public.storage_reference_matches(p_bucket, p_path, f.caminho_arquivo, 'fotos')
      and public.pessoa_pode_acessar_memoria(m.id)
      and public.minor_content_access_allowed('media', f.id, actor)
  ) or exists (
    select 1
    from public.memorias m
    join public.memoria_videos mv on mv.memoria_id = m.id
    join public.videos v on v.id = mv.video_id
    where public.storage_reference_matches(p_bucket, p_path, v.caminho_arquivo, 'videos')
      and public.pessoa_pode_acessar_memoria(m.id)
      and public.minor_content_access_allowed('media', v.id, actor)
  ) then
    return true;
  end if;

  -- Direct media permissions are separate from participation in a memory.
  if exists (
    select 1
    from public.fotos f
    join public.conteudo_permissoes cp
      on cp.tipo_conteudo = 'foto'
     and cp.conteudo_id = f.id
     and cp.pessoa_id = actor
     and cp.papel in ('participante', 'compartilhado')
    where public.storage_reference_matches(p_bucket, p_path, f.caminho_arquivo, 'fotos')
      and not public.pessoa_bloqueou(f.usuario_id, actor)
      and public.minor_content_access_allowed('media', f.id, actor)
  ) or exists (
    select 1
    from public.videos v
    join public.conteudo_permissoes cp
      on cp.tipo_conteudo = 'video'
     and cp.conteudo_id = v.id
     and cp.pessoa_id = actor
     and cp.papel in ('participante', 'compartilhado')
    where public.storage_reference_matches(p_bucket, p_path, v.caminho_arquivo, 'videos')
      and not public.pessoa_bloqueou(v.usuario_id, actor)
      and public.minor_content_access_allowed('media', v.id, actor)
  ) then
    return true;
  end if;

  -- Person avatars follow the existing people visibility graph. A path is
  -- never treated as proof of ownership.
  if exists (
    select 1
    from public.pessoas p
    where public.storage_reference_matches(p_bucket, p_path, p.foto_perfil, p_bucket)
      and (
        p.id = actor
        or p.criado_por_id = actor
        or exists (
          select 1
          from public.pessoas_relacionamentos pr
          where (pr.pessoa_a_id = actor and pr.pessoa_b_id = p.id)
             or (pr.pessoa_b_id = actor and pr.pessoa_a_id = p.id)
        )
      )
      and not public.pessoa_bloqueou(p.id, actor)
      and not public.pessoa_bloqueou(actor, p.id)
  ) then
    return true;
  end if;

  -- Memorial photos are visible only through an owner, an explicit memorial
  -- collaboration, or a canonical person linked to that memorial.
  if exists (
    select 1
    from public.memoriais m
    where public.storage_reference_matches(p_bucket, p_path, m.foto_perfil, p_bucket)
      and (
        m.usuario_id = actor
        or exists (
          select 1
          from public.conteudo_colaboradores cc
          where cc.tipo_conteudo = 'memorial'
            and cc.conteudo_id = m.id
            and cc.usuario_id = actor
            and cc.papel in ('editor', 'colaborador', 'leitor')
        )
        or exists (
          select 1
          from public.memorial_pessoas mp
          where mp.memorial_id = m.id
            and mp.pessoa_id = actor
        )
      )
  ) then
    return true;
  end if;

  -- Approved contribution media inherits memorial access. Direct owner
  -- contributions remain tied to the canonical owner column.
  if exists (
    select 1
    from public.contribuicoes c
    where public.storage_reference_matches(
            p_bucket,
            p_path,
            coalesce(nullif(c.storage_path, ''), nullif(c.arquivo_url, '')),
            coalesce(nullif(c.storage_bucket, ''), p_bucket)
          )
      and c.status = 'aprovado'
      and (
        c.usuario_dono_id = actor
        or c.dono_pessoa_id = actor
        or (
          c.memorial_id is not null
          and exists (
            select 1
            from public.memoriais m
            where m.id = c.memorial_id
              and (
                m.usuario_id = actor
                or exists (
                  select 1
                  from public.conteudo_colaboradores cc
                  where cc.tipo_conteudo = 'memorial'
                    and cc.conteudo_id = m.id
                    and cc.usuario_id = actor
                    and cc.papel in ('editor', 'colaborador', 'leitor')
                )
                or exists (
                  select 1
                  from public.memorial_pessoas mp
                  where mp.memorial_id = m.id
                    and mp.pessoa_id = actor
                )
              )
          )
        )
      )
  ) then
    return true;
  end if;

  return false;
end;
$$;

revoke all on function public.storage_url_decode(text) from public, anon;
revoke all on function public.storage_canonical_reference(text, text) from public, anon;
revoke all on function public.storage_reference_matches(text, text, text, text) from public, anon;
revoke all on function public.pessoa_pode_acessar_midia(text, text) from public, anon;
grant execute on function public.storage_url_decode(text) to authenticated, service_role;
grant execute on function public.storage_canonical_reference(text, text) to authenticated, service_role;
grant execute on function public.storage_reference_matches(text, text, text, text) to authenticated, service_role;
grant execute on function public.pessoa_pode_acessar_midia(text, text) to authenticated, service_role;

commit;
