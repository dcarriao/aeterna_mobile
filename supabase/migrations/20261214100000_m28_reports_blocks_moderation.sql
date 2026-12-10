begin;

create table if not exists public.content_reports (
  id bigint generated always as identity primary key,
  reporter_pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  target_pessoa_id bigint references public.pessoas(id) on delete restrict,
  target_type text not null check (target_type in ('user','community','memory','media')),
  target_id bigint not null,
  reason text not null check (reason in ('spam','harassment','hate','sexual','violence','privacy','fraud','copyright','other')),
  details text,
  status text not null default 'open' check (status in ('open','reviewing','resolved','dismissed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists content_reports_reporter_idx on public.content_reports(reporter_pessoa_id,created_at desc);
create index if not exists content_reports_target_idx on public.content_reports(target_type,target_id,status);

create table if not exists public.pessoa_blocks (
  blocker_pessoa_id bigint not null references public.pessoas(id) on delete cascade,
  blocked_pessoa_id bigint not null references public.pessoas(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_pessoa_id,blocked_pessoa_id),
  check (blocker_pessoa_id <> blocked_pessoa_id)
);

create table if not exists public.moderation_actions (
  id bigint generated always as identity primary key,
  actor_pessoa_id bigint references public.pessoas(id) on delete restrict,
  actor_kind text not null check (actor_kind in ('community','platform')),
  community_id bigint references public.communities(id) on delete set null,
  target_type text not null check (target_type in ('user','community','memory','media')),
  target_id bigint not null,
  action text not null check (action in ('review','suspend','restore','dismiss','resolve')),
  reason text,
  created_at timestamptz not null default now()
);

create or replace function public.create_content_report(p_target_type text,p_target_id bigint,p_reason text,p_details text default null,p_target_pessoa_id bigint default null)
returns public.content_reports language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint := public.pessoa_autenticada_id(); result public.content_reports;
begin
  if actor is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_target_type not in ('user','community','memory','media') or p_reason not in ('spam','harassment','hate','sexual','violence','privacy','fraud','copyright','other') then raise exception 'invalid_report'; end if;
  insert into public.content_reports(reporter_pessoa_id,target_pessoa_id,target_type,target_id,reason,details) values(actor,p_target_pessoa_id,p_target_type,p_target_id,p_reason,p_details) returning * into result;
  return result;
end; $$;

create or replace function public.set_pessoa_block(p_blocked_pessoa_id bigint,p_blocked boolean)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint := public.pessoa_autenticada_id();
begin
  if actor is null or actor=p_blocked_pessoa_id then raise exception 'invalid_block_target' using errcode='42501'; end if;
  if p_blocked then insert into public.pessoa_blocks(blocker_pessoa_id,blocked_pessoa_id) values(actor,p_blocked_pessoa_id) on conflict do nothing;
  else delete from public.pessoa_blocks where blocker_pessoa_id=actor and blocked_pessoa_id=p_blocked_pessoa_id; end if;
end; $$;

create or replace function public.list_my_content_reports()
returns setof public.content_reports language sql stable security definer set search_path=public,pg_temp as $$
select * from public.content_reports where reporter_pessoa_id=public.pessoa_autenticada_id() order by created_at desc;
$$;

create or replace function public.moderate_content_report(p_report_id bigint,p_action text,p_reason text default null)
returns public.content_reports language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint := public.pessoa_autenticada_id(); report public.content_reports; role_name text;
begin
  select * into report from public.content_reports where id=p_report_id for update;
  if not found then raise exception 'report_not_found'; end if;
  select public.community_member_role(report.target_id) into role_name where report.target_type='community';
  if role_name not in ('owner','administrator','moderator') then raise exception 'moderator_required' using errcode='42501'; end if;
  if p_action not in ('review','suspend','restore','dismiss','resolve') then raise exception 'invalid_moderation_action'; end if;
  update public.content_reports set status=case when p_action='review' then 'reviewing' when p_action='resolve' then 'resolved' when p_action='dismiss' then 'dismissed' else status end,updated_at=now() where id=p_report_id returning * into report;
  insert into public.moderation_actions(actor_pessoa_id,actor_kind,community_id,target_type,target_id,action,reason) values(actor,'community',case when report.target_type='community' then report.target_id else null end,report.target_type,report.target_id,p_action,p_reason);
  return report;
end; $$;

alter table public.content_reports enable row level security;
alter table public.pessoa_blocks enable row level security;
alter table public.moderation_actions enable row level security;
revoke all on public.content_reports,public.pessoa_blocks,public.moderation_actions from anon;
create policy content_reports_reporter_select on public.content_reports for select to authenticated using (reporter_pessoa_id=public.pessoa_autenticada_id());
create policy pessoa_blocks_owner_all on public.pessoa_blocks for all to authenticated using (blocker_pessoa_id=public.pessoa_autenticada_id()) with check (blocker_pessoa_id=public.pessoa_autenticada_id());
create policy moderation_actions_actor_select on public.moderation_actions for select to authenticated using (actor_pessoa_id=public.pessoa_autenticada_id());
revoke all on function public.create_content_report(text,bigint,text,text,bigint),public.set_pessoa_block(bigint,boolean),public.list_my_content_reports(),public.moderate_content_report(bigint,text,text) from public,anon;
grant execute on function public.create_content_report(text,bigint,text,text,bigint),public.set_pessoa_block(bigint,boolean),public.list_my_content_reports(),public.moderate_content_report(bigint,text,text) to authenticated,service_role;
commit;
