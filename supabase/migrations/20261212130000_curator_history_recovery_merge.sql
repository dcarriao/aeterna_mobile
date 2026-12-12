begin;

create or replace function public.mesclar_historico_curador_memorial(
  p_memorial_id bigint,
  p_legacy_messages jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  current_messages jsonb := '[]'::jsonb;
  legacy_messages jsonb := coalesce(p_legacy_messages, '[]'::jsonb);
  merged_messages jsonb := '[]'::jsonb;
  current_item jsonb;
  legacy_item jsonb;
  matched boolean;
  current_before integer;
  legacy_count integer;
  final_count integer;
  replaced_count integer := 0;
  appended_count integer := 0;
begin
  if jsonb_typeof(legacy_messages) <> 'array' then
    raise exception 'legacy_history_must_be_array';
  end if;

  select coalesce(nullif(trim(m.conversa_curador), ''), '[]')::jsonb
    into current_messages
  from public.memoriais m
  where m.id = p_memorial_id
  for update;

  if current_messages is null then
    raise exception 'memorial_not_found';
  end if;
  if jsonb_typeof(current_messages) <> 'array' then
    raise exception 'current_history_must_be_array';
  end if;

  current_before := jsonb_array_length(current_messages);
  legacy_count := jsonb_array_length(legacy_messages);

  -- Start with the older source. If a current message has the same role and
  -- content, keep the current object in that historical position so metadata
  -- is not discarded and the merge remains idempotent.
  for legacy_item in select value from jsonb_array_elements(legacy_messages)
  loop
    if coalesce(legacy_item->>'role', '') not in ('user', 'assistant')
       or nullif(trim(coalesce(legacy_item->>'content', '')), '') is null then
      continue;
    end if;

    matched := false;
    for current_item in select value from jsonb_array_elements(current_messages)
    loop
      if current_item->>'role' = legacy_item->>'role'
         and current_item->>'content' = legacy_item->>'content' then
        merged_messages := merged_messages || jsonb_build_array(current_item);
        matched := true;
        replaced_count := replaced_count + 1;
        exit;
      end if;
    end loop;

    if not matched then
      merged_messages := merged_messages || jsonb_build_array(legacy_item);
    end if;
  end loop;

  -- Preserve current messages that did not exist in the historical dump.
  for current_item in select value from jsonb_array_elements(current_messages)
  loop
    if not exists (
      select 1
      from jsonb_array_elements(legacy_messages) legacy(value)
      where legacy.value->>'role' = current_item->>'role'
        and legacy.value->>'content' = current_item->>'content'
    ) then
      merged_messages := merged_messages || jsonb_build_array(current_item);
      appended_count := appended_count + 1;
    end if;
  end loop;

  final_count := jsonb_array_length(merged_messages);

  if merged_messages <> current_messages then
    update public.memoriais
    set conversa_curador = merged_messages::text,
        curador_etapa = 'chat'
    where id = p_memorial_id;
  end if;

  return jsonb_build_object(
    'memorial_id', p_memorial_id,
    'current_before', current_before,
    'legacy_count', legacy_count,
    'replaced_matching_messages', replaced_count,
    'appended_current_messages', appended_count,
    'final_count', final_count,
    'changed', merged_messages <> current_messages
  );
end;
$$;

revoke all on function public.mesclar_historico_curador_memorial(bigint, jsonb) from public, anon, authenticated;

commit;
