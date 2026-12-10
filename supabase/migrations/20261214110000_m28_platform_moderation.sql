begin;

create table if not exists public.platform_moderators (
  pessoa_id bigint primary key references public.pessoas(id) on delete restrict,
  granted_by_id bigint references public.pessoas(id) on delete restrict,
  granted_at timestamptz not null default now(),
  active boolean not null default true
);

create table if not exists public.moderation_suspensions (
  id bigint generated always as identity primary key,
  actor_pessoa_id bigint references public.pessoas(id) on delete restrict,
  actor_kind text not null check (actor_kind in ('community','platform')),
  community_id bigint references public.communities(id) on delete set null,
  target_type text not null check (target_type in ('user','community','memory','media')),
  target_id bigint not null,
  active boolean not null default true,
  reason text not null,
  created_at timestamptz not null default now(),
  restored_at timestamptz
);
create index if not exists moderation_suspensions_target_idx on public.moderation_suspensions(target_type,target_id,active);

create or replace function public.is_platform_moderator()
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.platform_moderators where pessoa_id=public.pessoa_autenticada_id() and active);
$$;

create or replace function public.set_platform_suspension(p_target_type text,p_target_id bigint,p_active boolean,p_reason text)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint := public.pessoa_autenticada_id();
begin
  if not public.is_platform_moderator() then raise exception 'platform_moderator_required' using errcode='42501'; end if;
  if p_active then insert into public.moderation_suspensions(actor_pessoa_id,actor_kind,target_type,target_id,reason) values(actor,'platform',p_target_type,p_target_id,p_reason);
  else update public.moderation_suspensions set active=false,restored_at=now() where target_type=p_target_type and target_id=p_target_id and active; end if;
  insert into public.moderation_actions(actor_pessoa_id,actor_kind,target_type,target_id,action,reason) values(actor,'platform',p_target_type,p_target_id,case when p_active then 'suspend' else 'restore' end,p_reason);
end; $$;

create or replace function public.list_moderation_reports()
returns setof public.content_reports language sql stable security definer set search_path=public,pg_temp as $$
select r.* from public.content_reports r where public.is_platform_moderator() or exists(select 1 from public.community_members cm where cm.community_id=r.target_id and r.target_type='community' and cm.pessoa_id=public.pessoa_autenticada_id() and cm.role in ('owner','administrator','moderator')) order by r.created_at desc;
$$;

alter table public.platform_moderators enable row level security;
alter table public.moderation_suspensions enable row level security;
revoke all on public.platform_moderators,public.moderation_suspensions from anon;
create policy platform_moderators_self_select on public.platform_moderators for select to authenticated using (pessoa_id=public.pessoa_autenticada_id());
create policy suspensions_moderator_select on public.moderation_suspensions for select to authenticated using (public.is_platform_moderator() or actor_pessoa_id=public.pessoa_autenticada_id());
revoke all on function public.is_platform_moderator(),public.set_platform_suspension(text,bigint,boolean,text),public.list_moderation_reports() from public,anon;
grant execute on function public.is_platform_moderator(),public.set_platform_suspension(text,bigint,boolean,text),public.list_moderation_reports() to authenticated,service_role;
commit;
