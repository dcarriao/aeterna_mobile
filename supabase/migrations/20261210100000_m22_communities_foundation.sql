begin;

create table if not exists public.community_types (
  id text primary key,
  label text not null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.communities (
  id bigint generated always as identity primary key,
  type_id text not null references public.community_types(id),
  name text not null check (length(trim(name)) between 1 and 160),
  description text,
  visibility text not null default 'private' check (visibility = 'private'),
  lifecycle_state text not null default 'active'
    check (lifecycle_state in ('draft','active','suspended','archived')),
  created_by_id bigint not null references public.pessoas(id) on delete restrict,
  responsible_pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (created_by_id = responsible_pessoa_id)
);

create table if not exists public.community_members (
  id bigint generated always as identity primary key,
  community_id bigint not null references public.communities(id) on delete cascade,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  role text not null default 'member'
    check (role in ('owner','administrator','moderator','member')),
  membership_state text not null default 'active'
    check (membership_state in ('invited','active','suspended','left','removed')),
  invited_by_id bigint references public.pessoas(id) on delete restrict,
  joined_at timestamptz,
  left_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists community_members_active_uq
  on public.community_members(community_id, pessoa_id)
  where membership_state in ('invited','active','suspended');
create index if not exists community_members_person_idx
  on public.community_members(pessoa_id, membership_state);
create index if not exists community_members_community_idx
  on public.community_members(community_id, membership_state, role);

create table if not exists public.community_admin_events (
  id bigint generated always as identity primary key,
  community_id bigint not null references public.communities(id) on delete cascade,
  actor_pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  target_pessoa_id bigint references public.pessoas(id) on delete restrict,
  event_type text not null check (event_type in (
    'created','membership_invited','membership_approved','membership_suspended',
    'membership_removed','role_changed','community_suspended','community_archived',
    'community_restored'
  )),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists community_admin_events_community_idx
  on public.community_admin_events(community_id, created_at desc);

insert into public.community_types(id, label) values
  ('family','Família'), ('friends_circle','Círculo de amigos'),
  ('school','Escola'), ('university','Universidade'), ('company','Empresa'),
  ('church','Igreja'), ('entity','Entidade'), ('club','Clube'),
  ('association','Associação'), ('supporters','Torcida'), ('other','Outros')
on conflict (id) do update set label = excluded.label, active = true;

create or replace function public.community_member_role(p_community_id bigint, p_person_id bigint default null)
returns text language sql stable security definer
set search_path = public, pg_temp
as $$
  select cm.role from public.community_members cm
  where cm.community_id = p_community_id
    and cm.pessoa_id = coalesce(p_person_id, public.pessoa_autenticada_id())
    and cm.membership_state = 'active'
  order by case cm.role when 'owner' then 1 when 'administrator' then 2 when 'moderator' then 3 else 4 end
  limit 1
$$;
revoke all on function public.community_member_role(bigint,bigint) from public, anon;
grant execute on function public.community_member_role(bigint,bigint) to authenticated, service_role;

create or replace function public.guard_community_membership()
returns trigger language plpgsql security definer
set search_path = public, pg_temp
as $$
declare actor bigint := public.pessoa_autenticada_id(); owner_id bigint; actor_role text;
begin
  select created_by_id into owner_id from public.communities where id = new.community_id;
  actor_role := public.community_member_role(new.community_id, actor);
  if new.role = 'owner' then
    if new.pessoa_id <> owner_id or actor <> owner_id then raise exception 'community_owner_assignment_denied' using errcode='42501'; end if;
  elsif actor <> owner_id and actor_role not in ('owner','administrator') then
    raise exception 'community_role_assignment_denied' using errcode='42501';
  end if;
  return new;
end;
$$;
drop trigger if exists guard_community_membership on public.community_members;
create trigger guard_community_membership before insert or update on public.community_members
for each row execute function public.guard_community_membership();

alter table public.community_types enable row level security;
alter table public.communities enable row level security;
alter table public.community_members enable row level security;
alter table public.community_admin_events enable row level security;
revoke all on public.community_types, public.communities, public.community_members, public.community_admin_events from anon;

create policy community_types_authenticated_select on public.community_types
for select to authenticated using (active);
create policy communities_member_select on public.communities
for select to authenticated using (
  created_by_id = public.pessoa_autenticada_id()
  or exists (select 1 from public.community_members cm where cm.community_id = communities.id and cm.pessoa_id = public.pessoa_autenticada_id() and cm.membership_state = 'active')
);
create policy communities_creator_insert on public.communities
for insert to authenticated with check (created_by_id = public.pessoa_autenticada_id() and responsible_pessoa_id = public.pessoa_autenticada_id());
create policy communities_admin_update on public.communities
for update to authenticated using (public.community_member_role(id) in ('owner','administrator'))
with check (public.community_member_role(id) in ('owner','administrator'));

create policy community_members_member_select on public.community_members
for select to authenticated using (
  pessoa_id = public.pessoa_autenticada_id()
  or public.community_member_role(community_id) in ('owner','administrator','moderator')
);
create policy community_members_admin_insert on public.community_members
for insert to authenticated with check (
  pessoa_id = public.pessoa_autenticada_id()
  or public.community_member_role(community_id) in ('owner','administrator')
);
create policy community_members_admin_update on public.community_members
for update to authenticated using (public.community_member_role(community_id) in ('owner','administrator'))
with check (public.community_member_role(community_id) in ('owner','administrator'));
create policy community_members_admin_delete on public.community_members
for delete to authenticated using (public.community_member_role(community_id) in ('owner','administrator'));

create policy community_admin_events_member_select on public.community_admin_events
for select to authenticated using (public.community_member_role(community_id) in ('owner','administrator','moderator'));
create policy community_admin_events_admin_insert on public.community_admin_events
for insert to authenticated with check (
  actor_pessoa_id = public.pessoa_autenticada_id()
  and public.community_member_role(community_id) in ('owner','administrator')
);

commit;
