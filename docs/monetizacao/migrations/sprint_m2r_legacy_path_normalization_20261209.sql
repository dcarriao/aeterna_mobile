-- M.2.R: normalize legacy references written with Windows separators and
-- optional bucket prefixes. This does not mutate operational references.

create or replace function public.billing_m2_normalize_storage_ref(
  p_value text,
  p_default_bucket text default null
) returns table(bucket_id text, object_path text)
language plpgsql immutable parallel safe
as $$
declare
  v_value text;
  v_match text[];
begin
  if p_value is null or btrim(p_value) = '' then
    return;
  end if;

  v_value := replace(split_part(p_value, '?', 1), chr(92), '/');
  v_match := regexp_match(v_value, '/storage/v1/object/(?:public|sign|authenticated)/([^/]+)/(.*)$');
  if v_match is not null then
    bucket_id := v_match[1];
    object_path := v_match[2];
    return next;
    return;
  end if;

  if v_value ~ '^(fotos|videos|perfis)/' then
    bucket_id := split_part(v_value, '/', 1);
    object_path := substr(v_value, length(bucket_id) + 2);
    return next;
    return;
  end if;

  if p_default_bucket is not null then
    bucket_id := p_default_bucket;
    object_path := ltrim(v_value, '/');
    return next;
  end if;
end;
$$;
