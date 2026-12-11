begin;

create or replace function public.billing_preservation_case_for_actor()
returns public.billing_preservation_cases
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare result public.billing_preservation_cases;
begin
  select c.* into result
  from public.billing_preservation_cases c
  join public.billing_space_members m on m.space_id=c.space_id
  where m.pessoa_id=public.pessoa_autenticada_id()
    and m.status='active'
    and c.status in ('open','selection_required')
  order by c.created_at desc,c.id desc
  limit 1;
  return result;
end;
$$;

create or replace function public.billing_preservation_content_catalog()
returns table(
  case_id bigint,
  memoria_id bigint,
  titulo text,
  data_evento date,
  physical_bytes bigint,
  selected boolean
)
language sql stable security definer set search_path=public,pg_temp as $$
with current_case as (
  select c.* from public.billing_preservation_cases c
  join public.billing_space_members sm on sm.space_id=c.space_id and sm.pessoa_id=public.pessoa_autenticada_id() and sm.status='active'
  where c.status in ('open','selection_required')
  order by c.created_at desc,c.id desc limit 1
), memory_objects as (
  select m.id memoria_id,m.titulo,m.data_evento,c.id case_id,
    o.id object_id,o.bucket,o.object_path,o.byte_size
  from current_case c
  join public.billing_space_members owner_member on owner_member.space_id=c.space_id and owner_member.status='active'
  join public.memorias m on m.usuario_id=owner_member.pessoa_id
    and m.usuario_id=public.pessoa_autenticada_id()
  left join public.memoria_fotos mf on mf.memoria_id=m.id
  left join public.fotos f on f.id=mf.foto_id
  left join public.memoria_videos mv on mv.memoria_id=m.id
  left join public.videos v on v.id=mv.video_id
  left join public.billing_storage_objects o on o.space_id=c.space_id
    and o.owner_pessoa_id=m.usuario_id and o.ownership_confidence='confirmed'
    and ((f.caminho_arquivo is not null and o.bucket='fotos' and o.object_path=(select n.object_path from public.billing_m2_normalize_storage_ref(f.caminho_arquivo,'fotos') n limit 1))
      or (v.caminho_arquivo is not null and o.bucket='fotos' and o.object_path=(select n.object_path from public.billing_m2_normalize_storage_ref(v.caminho_arquivo,'fotos') n limit 1)))
), unique_memory_objects as (
  select case_id,memoria_id,max(titulo) titulo,max(data_evento) data_evento,object_id,max(byte_size) byte_size
  from memory_objects where object_id is not null group by case_id,memoria_id,object_id
), grouped as (
  select case_id,memoria_id,max(titulo) titulo,max(data_evento) data_evento,
    coalesce(sum(byte_size),0)::bigint physical_bytes
  from unique_memory_objects group by case_id,memoria_id
)
select g.case_id,g.memoria_id,g.titulo,g.data_evento,g.physical_bytes,
  coalesce(ps.selected,false)
from grouped g
left join public.billing_preservation_selections ps
  on ps.case_id=g.case_id and ps.target_type='memory' and ps.target_id=g.memoria_id;
$$;

create or replace function public.billing_preservation_selection_summary()
returns table(case_id bigint,capacity_bytes bigint,consumption_selected_bytes bigint,available_bytes bigint,days_remaining integer,selection_deadline_at timestamptz)
language sql stable security definer set search_path=public,pg_temp as $$
with current_case as (
  select c.* from public.billing_preservation_cases c
  join public.billing_space_members sm on sm.space_id=c.space_id and sm.pessoa_id=public.pessoa_autenticada_id() and sm.status='active'
  where c.status in ('open','selection_required') order by c.created_at desc,c.id desc limit 1
), selected_memories as (
  select c.id case_id,ps.target_id memoria_id,c.space_id
  from current_case c join public.billing_preservation_selections ps on ps.case_id=c.id and ps.target_type='memory' and ps.selected
), selected_objects as (
  select distinct o.bucket,o.object_path,o.byte_size,sm.case_id
  from selected_memories sm
  join public.memorias m on m.id=sm.memoria_id
  left join public.memoria_fotos mf on mf.memoria_id=m.id
  left join public.fotos f on f.id=mf.foto_id
  left join public.memoria_videos mv on mv.memoria_id=m.id
  left join public.videos v on v.id=mv.video_id
  join public.billing_storage_objects o on o.space_id=sm.space_id and o.owner_pessoa_id=m.usuario_id and o.ownership_confidence='confirmed'
   and ((f.caminho_arquivo is not null and o.bucket='fotos' and o.object_path=(select n.object_path from public.billing_m2_normalize_storage_ref(f.caminho_arquivo,'fotos') n limit 1))
     or (v.caminho_arquivo is not null and o.bucket='fotos' and o.object_path=(select n.object_path from public.billing_m2_normalize_storage_ref(v.caminho_arquivo,'fotos') n limit 1)))
), totals as (
  select case_id,coalesce(sum(byte_size),0)::bigint bytes from selected_objects group by case_id
)
select c.id,e.capacity_bytes,coalesce(t.bytes,0),case when e.capacity_bytes is null then null else greatest(e.capacity_bytes-coalesce(t.bytes,0),0) end,
 greatest(ceil(extract(epoch from(c.selection_deadline_at-now()))/86400.0),0)::integer,c.selection_deadline_at
from current_case c cross join lateral public.billing_effective_capacity(c.space_id) e left join totals t on t.case_id=c.id;
$$;

create or replace function public.billing_set_preserved_memory_selection(
  p_memoria_id bigint,
  p_selected boolean
)
returns public.billing_preservation_selections
language plpgsql security definer set search_path=public,pg_temp as $$
declare
  c public.billing_preservation_cases;
  owner_id bigint;
  capacity bigint;
  selected_bytes bigint;
  result public.billing_preservation_selections;
begin
  select pc.* into c
  from public.billing_preservation_cases pc
  join public.billing_space_members sm on sm.space_id=pc.space_id and sm.pessoa_id=public.pessoa_autenticada_id() and sm.status='active'
  where pc.status in ('open','selection_required')
  order by pc.created_at desc,pc.id desc
  limit 1
  for update;
  if c.id is null then raise exception 'preservation_case_not_active' using errcode='42501'; end if;
  perform 1 from public.billing_spaces where id=c.space_id for update;
  select m.usuario_id into owner_id from public.memorias m where m.id=p_memoria_id;
  if owner_id is null or owner_id<>public.pessoa_autenticada_id() then raise exception 'preserved_memory_not_owned' using errcode='42501'; end if;
  if not exists(select 1 from public.billing_space_members sm where sm.space_id=c.space_id and sm.pessoa_id=owner_id and sm.status='active') then raise exception 'preserved_memory_not_in_space' using errcode='42501'; end if;
  select effective.capacity_bytes into capacity from public.billing_effective_capacity(c.space_id) effective;
  insert into public.billing_preservation_selections(case_id,target_type,target_id,selected,selected_at,selected_by_pessoa_id)
  values(c.id,'memory',p_memoria_id,p_selected,case when p_selected then now() else null end,public.pessoa_autenticada_id())
  on conflict(case_id,target_type,target_id) do update set selected=excluded.selected,selected_at=excluded.selected_at,selected_by_pessoa_id=excluded.selected_by_pessoa_id,updated_at=now()
  returning * into result;
  select coalesce(sum(x.byte_size),0)::bigint into selected_bytes
  from (select distinct o.bucket,o.object_path,o.byte_size
  from public.billing_preservation_selections ps
  join public.memorias m on m.id=ps.target_id
  left join public.memoria_fotos mf on mf.memoria_id=m.id
  left join public.fotos f on f.id=mf.foto_id
  left join public.memoria_videos mv on mv.memoria_id=m.id
  left join public.videos v on v.id=mv.video_id
  join public.billing_storage_objects o on o.space_id=c.space_id and o.owner_pessoa_id=m.usuario_id and o.ownership_confidence='confirmed'
   and ((f.caminho_arquivo is not null and o.bucket='fotos' and o.object_path=(select n.object_path from public.billing_m2_normalize_storage_ref(f.caminho_arquivo,'fotos') n limit 1))
     or (v.caminho_arquivo is not null and o.bucket='fotos' and o.object_path=(select n.object_path from public.billing_m2_normalize_storage_ref(v.caminho_arquivo,'fotos') n limit 1)))
  where ps.case_id=c.id and ps.target_type='memory' and ps.selected) x;
  if capacity is not null and selected_bytes>capacity then raise exception 'preservation_selection_exceeds_capacity' using errcode='53100'; end if;
  return result;
end;
$$;

create table if not exists public.billing_preservation_deletion_runs (
  id bigint generated always as identity primary key,
  case_id bigint not null references public.billing_preservation_cases(id) on delete restrict,
  status text not null default 'disabled',
  requested_by_pessoa_id bigint references public.pessoas(id) on delete restrict,
  created_at timestamptz not null default now(),
  details jsonb not null default '{}'::jsonb,
  constraint billing_preservation_deletion_status_ck check(status in ('disabled','dry_run','executed','failed'))
);

create or replace function public.billing_delete_preservation_excess(p_case_id bigint)
returns public.billing_preservation_deletion_runs
language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.billing_preservation_deletion_runs;
begin
  insert into public.billing_preservation_deletion_runs(case_id,status,requested_by_pessoa_id,details)
  values(p_case_id,'disabled',public.pessoa_autenticada_id(),jsonb_build_object('reason','etr_export_required','production_enabled',false))
  returning * into result;
  return result;
end;
$$;

create or replace function public.billing_memory_access_allowed(
  p_memoria_id bigint,
  p_actor_id bigint default public.pessoa_autenticada_id()
)
returns boolean
language sql stable security definer set search_path=public,pg_temp as $$
with owner_space as (
  select m.usuario_id,s.id space_id
  from public.memorias m join public.billing_space_members sm on sm.pessoa_id=m.usuario_id and sm.status='active' join public.billing_spaces s on s.id=sm.space_id
  where m.id=p_memoria_id
), active_case as (
  select c.* from public.billing_preservation_cases c join owner_space os on os.space_id=c.space_id where c.status in ('open','selection_required') order by c.created_at desc,c.id desc limit 1
), any_selection as (
  select exists(select 1 from public.billing_preservation_selections ps join active_case c on c.id=ps.case_id) has_selection
)
select not exists(select 1 from active_case)
  or exists(select 1 from active_case c where now()<=c.selection_deadline_at and not (select has_selection from any_selection))
  or exists(select 1 from active_case c join public.billing_preservation_selections ps on ps.case_id=c.id and ps.target_type='memory' and ps.target_id=p_memoria_id and ps.selected)
  or exists(select 1 from owner_space os where os.usuario_id=p_actor_id and not exists(select 1 from active_case));
$$;

revoke all on function public.billing_preservation_case_for_actor(),public.billing_preservation_content_catalog(),public.billing_preservation_selection_summary(),public.billing_set_preserved_memory_selection(bigint,boolean),public.billing_delete_preservation_excess(bigint) from public,anon;
grant execute on function public.billing_preservation_content_catalog(),public.billing_preservation_selection_summary(),public.billing_set_preserved_memory_selection(bigint,boolean) to authenticated,service_role;

commit;
