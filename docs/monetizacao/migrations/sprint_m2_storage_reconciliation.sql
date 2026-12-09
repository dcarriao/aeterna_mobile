-- Migration M.2 - storage measurement and reconciliation.
-- Does not alter Storage, operational content, authentication, or existing policies.

begin;

create table if not exists public.billing_storage_inventory_runs (
  id bigint generated always as identity primary key,
  status text not null default 'running',
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  object_count bigint not null default 0,
  identified_bytes bigint not null default 0,
  assigned_object_count bigint not null default 0,
  assigned_bytes bigint not null default 0,
  unassigned_object_count bigint not null default 0,
  unassigned_bytes bigint not null default 0,
  issue_count bigint not null default 0,
  error_message text,
  constraint billing_storage_inventory_runs_status_ck
    check (status in ('running', 'completed', 'failed')),
  constraint billing_storage_inventory_runs_counts_ck
    check (object_count >= 0 and identified_bytes >= 0 and assigned_object_count >= 0
      and assigned_bytes >= 0 and unassigned_object_count >= 0 and unassigned_bytes >= 0
      and issue_count >= 0)
);

create table if not exists public.billing_storage_object_refs (
  id bigint generated always as identity primary key,
  inventory_run_id bigint not null references public.billing_storage_inventory_runs(id) on delete cascade,
  bucket_id text not null,
  object_path text not null,
  source_table text not null,
  source_id bigint not null,
  reference_kind text not null,
  owner_pessoa_id bigint references public.pessoas(id) on delete restrict,
  ownership_confidence text not null,
  created_at timestamptz not null default now(),
  constraint billing_storage_object_refs_confidence_ck
    check (ownership_confidence in ('confirmed', 'ambiguous', 'unresolved')),
  unique (inventory_run_id, bucket_id, object_path, source_table, source_id, reference_kind)
);

create table if not exists public.billing_storage_reconciliation_issues (
  id bigint generated always as identity primary key,
  inventory_run_id bigint not null references public.billing_storage_inventory_runs(id) on delete cascade,
  bucket_id text,
  object_path text,
  issue_code text not null,
  source_table text,
  source_id bigint,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint billing_storage_reconciliation_issues_code_ck check (issue_code in (
    'orphan_object', 'missing_object', 'missing_size', 'ambiguous_owner',
    'unresolved_owner', 'missing_space', 'duplicate_reference', 'unsupported_bucket'
  ))
);

alter table public.billing_storage_objects
  alter column space_id drop not null,
  alter column owner_pessoa_id drop not null;

alter table public.billing_storage_objects
  add column if not exists storage_object_id uuid,
  add column if not exists inventory_run_id bigint references public.billing_storage_inventory_runs(id) on delete set null,
  add column if not exists ownership_confidence text not null default 'unresolved',
  add column if not exists last_seen_at timestamptz,
  add column if not exists content_reference_count integer not null default 0;

create unique index if not exists billing_storage_objects_storage_object_uidx
  on public.billing_storage_objects(storage_object_id)
  where storage_object_id is not null;

alter table public.billing_storage_objects
  drop constraint if exists billing_storage_objects_ownership_confidence_ck;
alter table public.billing_storage_objects
  add constraint billing_storage_objects_ownership_confidence_ck
  check (ownership_confidence in ('confirmed', 'ambiguous', 'unresolved'));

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
  v_value := split_part(p_value, '?', 1);
  v_match := regexp_match(v_value, '/storage/v1/object/(?:public|sign|authenticated)/([^/]+)/(.*)$');
  if v_match is not null then
    bucket_id := v_match[1];
    object_path := v_match[2];
    return next;
    return;
  end if;
  if p_default_bucket is not null then
    bucket_id := p_default_bucket;
    object_path := ltrim(v_value, '/');
    return next;
  end if;
  return;
end;
$$;

create or replace function public.billing_m2_initialize_free_spaces()
returns bigint
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  r record;
  v_space_id bigint;
  v_created bigint := 0;
begin
  for r in
    select p.id
    from public.pessoas p
    where p.tipo = 'humano'
      and p.situacao = 'ativo'
      and not p.falecido
      and p.merged_into_id is null
      and (p.auth_user_id is not null or p.auth_id is not null or p.senha_hash is not null)
  loop
    perform pg_advisory_xact_lock(hashtextextended('billing-space:' || r.id::text, 0));
    select s.id into v_space_id
    from public.billing_spaces s
    where s.owner_pessoa_id = r.id and s.storage_state <> 'closed'
    order by s.id limit 1;
    if v_space_id is null then
      insert into public.billing_spaces(owner_pessoa_id, plan_code, capacity_bytes)
      values (r.id, 'free', 50000000)
      returning id into v_space_id;
      v_created := v_created + 1;
    end if;
    insert into public.billing_space_members(space_id, pessoa_id, role, status, joined_at)
    values (v_space_id, r.id, 'owner', 'active', now())
    on conflict (space_id, pessoa_id) do update
      set role = 'owner', status = 'active', removed_at = null, joined_at = coalesce(billing_space_members.joined_at, excluded.joined_at), updated_at = now();
  end loop;
  return v_created;
end;
$$;

create or replace function public.billing_m2_reconcile_storage()
returns bigint
language plpgsql security definer
set search_path = public, storage, pg_temp
as $$
declare
  v_run bigint;
  v_created_spaces bigint;
  v_object_count bigint;
  v_identified_bytes bigint;
  v_assigned_count bigint;
  v_assigned_bytes bigint;
  v_unassigned_count bigint;
  v_unassigned_bytes bigint;
  v_issue_count bigint;
begin
  insert into public.billing_storage_inventory_runs default values returning id into v_run;
  v_created_spaces := public.billing_m2_initialize_free_spaces();

  create temporary table m2_refs (
    bucket_id text,
    object_path text,
    source_table text,
    source_id bigint,
    reference_kind text,
    owner_pessoa_id bigint,
    ownership_confidence text
  ) on commit drop;

  insert into m2_refs(bucket_id, object_path, source_table, source_id, reference_kind, owner_pessoa_id, ownership_confidence)
  select n.bucket_id, n.object_path, 'fotos', f.id, 'foto', f.usuario_id,
         case when f.usuario_id is not null then 'confirmed' else 'unresolved' end
  from public.fotos f cross join lateral public.billing_m2_normalize_storage_ref(f.caminho_arquivo, 'fotos') n
  where f.caminho_arquivo is not null;
  insert into m2_refs select n.bucket_id,n.object_path,'videos',v.id,'video',v.usuario_id,case when v.usuario_id is not null then 'confirmed' else 'unresolved' end
  from public.videos v cross join lateral public.billing_m2_normalize_storage_ref(v.caminho_arquivo, 'fotos') n where v.caminho_arquivo is not null;
  insert into m2_refs select n.bucket_id,n.object_path,'memoriais',m.id,'memorial_photo',m.usuario_id,case when m.usuario_id is not null then 'confirmed' else 'unresolved' end
  from public.memoriais m cross join lateral public.billing_m2_normalize_storage_ref(m.foto_perfil, 'fotos') n where m.foto_perfil is not null;
  insert into m2_refs select n.bucket_id,n.object_path,'contribuicoes',c.id,'contribution_file',coalesce(c.usuario_dono_id,c.avaliado_por),case when coalesce(c.usuario_dono_id,c.avaliado_por) is not null then 'confirmed' else 'unresolved' end
  from public.contribuicoes c cross join lateral public.billing_m2_normalize_storage_ref(coalesce(c.arquivo_url,c.audio_url), 'fotos') n where coalesce(c.arquivo_url,c.audio_url) is not null;
  insert into m2_refs select n.bucket_id,n.object_path,'cofre_itens',c.id,'vault_file',c.usuario_id,case when c.usuario_id is not null then 'confirmed' else 'unresolved' end
  from public.cofre_itens c cross join lateral public.billing_m2_normalize_storage_ref(c.url_arquivo, null) n where c.url_arquivo is not null;
  insert into m2_refs select n.bucket_id,n.object_path,'pessoas',p.id,'person_photo',null,'unresolved'
  from public.pessoas p cross join lateral public.billing_m2_normalize_storage_ref(p.foto_perfil, 'fotos') n where p.foto_perfil is not null;

  insert into public.billing_storage_object_refs(inventory_run_id,bucket_id,object_path,source_table,source_id,reference_kind,owner_pessoa_id,ownership_confidence)
  select v_run,r.bucket_id,r.object_path,r.source_table,r.source_id,r.reference_kind,r.owner_pessoa_id,r.ownership_confidence
  from m2_refs r
  on conflict do nothing;

  insert into public.billing_storage_reconciliation_issues(inventory_run_id,bucket_id,object_path,issue_code,source_table,source_id,details)
  select v_run,r.bucket_id,r.object_path,'missing_object',r.source_table,r.source_id,jsonb_build_object('reference_kind',r.reference_kind)
  from m2_refs r left join storage.objects o on o.bucket_id=r.bucket_id and o.name=r.object_path where o.id is null;

  insert into public.billing_storage_reconciliation_issues(inventory_run_id,bucket_id,object_path,issue_code,details)
  select v_run,o.bucket_id,o.name,case when not (o.metadata ? 'size') then 'missing_size' else 'orphan_object' end,jsonb_build_object('storage_object_id',o.id)
  from storage.objects o left join (select distinct bucket_id,object_path from m2_refs) r on r.bucket_id=o.bucket_id and r.object_path=o.name
  where r.object_path is null;

  insert into public.billing_storage_reconciliation_issues(inventory_run_id,bucket_id,object_path,issue_code,details)
  select v_run,r.bucket_id,r.object_path,'ambiguous_owner',jsonb_build_object('reference_count',count(*))
  from m2_refs r where r.owner_pessoa_id is not null group by r.bucket_id,r.object_path having count(distinct r.owner_pessoa_id)>1;

  insert into public.billing_storage_reconciliation_issues(inventory_run_id,bucket_id,object_path,issue_code,details)
  select v_run,r.bucket_id,r.object_path,'unresolved_owner',jsonb_build_object('reference_count',count(*))
  from m2_refs r group by r.bucket_id,r.object_path having bool_and(r.owner_pessoa_id is null);

  insert into public.billing_storage_reconciliation_issues(inventory_run_id,bucket_id,object_path,issue_code,details)
  select v_run,r.bucket_id,r.object_path,'duplicate_reference',jsonb_build_object('reference_count',count(*))
  from m2_refs r group by r.bucket_id,r.object_path having count(*)>1;

  insert into public.billing_storage_objects(storage_object_id,inventory_run_id,space_id,bucket,object_path,byte_size,mime_type,content_type,content_id,visibility_state,selected_for_free_quota,owner_pessoa_id,ownership_confidence,last_seen_at,content_reference_count)
  select o.id,v_run,max(s.id),o.bucket_id,o.name,nullif(o.metadata->>'size','')::bigint,o.metadata->>'mimetype',coalesce(max(r.reference_kind),'storage_object'),case when count(distinct r.source_id)=1 then min(r.source_id) else null end,'visible',true,
         case when count(distinct r.owner_pessoa_id)=1 then min(r.owner_pessoa_id) else null end,
         case when count(distinct r.owner_pessoa_id)=1 and bool_and(r.owner_pessoa_id is not null) then 'confirmed' else 'unresolved' end,now(),count(r.*)
  from storage.objects o left join m2_refs r on r.bucket_id=o.bucket_id and r.object_path=o.name left join public.billing_spaces s on s.owner_pessoa_id=r.owner_pessoa_id and s.storage_state <> 'closed'
  group by o.id,o.bucket_id,o.name,o.metadata
  on conflict (storage_object_id) do update set inventory_run_id=excluded.inventory_run_id,bucket=excluded.bucket,object_path=excluded.object_path,byte_size=excluded.byte_size,mime_type=excluded.mime_type,content_type=excluded.content_type,content_id=excluded.content_id,owner_pessoa_id=excluded.owner_pessoa_id,ownership_confidence=excluded.ownership_confidence,last_seen_at=excluded.last_seen_at,content_reference_count=excluded.content_reference_count;

  update public.billing_storage_usage u set measured_bytes=coalesce(x.bytes,0),object_count=coalesce(x.object_count,0),measured_at=now(),source='m2_reconciliation'
  from (select s.id space_id,count(o.id) object_count,coalesce(sum(o.byte_size),0) bytes from public.billing_spaces s left join public.billing_storage_objects o on o.space_id=s.id and o.selected_for_free_quota and o.ownership_confidence='confirmed' group by s.id) x where x.space_id=u.space_id;
  insert into public.billing_storage_usage(space_id,measured_bytes,object_count,source) select s.id,coalesce(x.bytes,0),coalesce(x.object_count,0),'m2_reconciliation' from public.billing_spaces s left join (select space_id,count(*) object_count,sum(byte_size) bytes from public.billing_storage_objects where space_id is not null and selected_for_free_quota and ownership_confidence='confirmed' group by space_id) x on x.space_id=s.id on conflict (space_id) do nothing;

  select count(*),coalesce(sum(byte_size),0),count(*) filter (where owner_pessoa_id is not null and ownership_confidence='confirmed' and space_id is not null),coalesce(sum(byte_size) filter (where owner_pessoa_id is not null and ownership_confidence='confirmed' and space_id is not null),0),count(*) filter (where owner_pessoa_id is null or ownership_confidence<>'confirmed' or space_id is null),coalesce(sum(byte_size) filter (where owner_pessoa_id is null or ownership_confidence<>'confirmed' or space_id is null),0) into v_object_count,v_identified_bytes,v_assigned_count,v_assigned_bytes,v_unassigned_count,v_unassigned_bytes from public.billing_storage_objects where inventory_run_id=v_run;
  select count(*) into v_issue_count from public.billing_storage_reconciliation_issues where inventory_run_id=v_run;
  update public.billing_storage_inventory_runs set status='completed',completed_at=now(),object_count=v_object_count,identified_bytes=v_identified_bytes,assigned_object_count=v_assigned_count,assigned_bytes=v_assigned_bytes,unassigned_object_count=v_unassigned_count,unassigned_bytes=v_unassigned_bytes,issue_count=v_issue_count where id=v_run;
  return v_run;
exception when others then
  if v_run is not null then update public.billing_storage_inventory_runs set status='failed',completed_at=now(),error_message=sqlerrm where id=v_run; end if;
  raise;
end;
$$;

revoke all on table public.billing_storage_inventory_runs, public.billing_storage_object_refs, public.billing_storage_reconciliation_issues from anon, authenticated;
revoke all on function public.billing_m2_initialize_free_spaces() from public, anon, authenticated;
revoke all on function public.billing_m2_reconcile_storage() from public, anon, authenticated;
grant execute on function public.billing_m2_initialize_free_spaces() to service_role;
grant execute on function public.billing_m2_reconcile_storage() to service_role;

commit;
