begin;

create table if not exists public.minor_subjects (
  pessoa_id bigint primary key references public.pessoas(id) on delete cascade,
  represented_minor boolean not null default false,
  account_holder_minor boolean not null default false,
  classification_status text not null default 'unconfirmed' check (classification_status in ('unconfirmed','confirmed_minor','confirmed_adult')),
  classification_source text,
  confirmed_by_id bigint references public.pessoas(id) on delete set null,
  confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (represented_minor or account_holder_minor)
);

create table if not exists public.minor_responsibility_requests (
  id bigint generated always as identity primary key,
  minor_pessoa_id bigint not null references public.pessoas(id) on delete cascade,
  responsible_pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  requested_by_id bigint not null references public.pessoas(id) on delete restrict,
  status text not null default 'requested' check (status in ('requested','verification_pending','approved','revoked','expired','rejected')),
  verification_method text,
  verification_reference text,
  approved_by_id bigint references public.pessoas(id) on delete set null,
  requested_at timestamptz not null default now(),
  approved_at timestamptz,
  revoked_at timestamptz,
  expires_at timestamptz,
  updated_at timestamptz not null default now(),
  check (minor_pessoa_id != responsible_pessoa_id)
);
create index if not exists minor_responsibility_active_idx on public.minor_responsibility_requests(minor_pessoa_id,responsible_pessoa_id,status,expires_at);

create table if not exists public.minor_protected_content (
  id bigint generated always as identity primary key,
  minor_pessoa_id bigint not null references public.pessoas(id) on delete cascade,
  target_type text not null check (target_type in ('memory','media')),
  target_id bigint not null,
  privacy_mode text not null default 'protected' check (privacy_mode in ('protected','private')),
  sharing_policy text not null default 'responsible_only' check (sharing_policy in ('responsible_only','explicit_authorization')),
  classified_by_id bigint not null references public.pessoas(id) on delete restrict,
  created_at timestamptz not null default now(),
  revoked_at timestamptz,
  unique(minor_pessoa_id,target_type,target_id)
);
create index if not exists minor_protected_content_target_idx on public.minor_protected_content(target_type,target_id,revoked_at);

create table if not exists public.minor_content_authorizations (
  id bigint generated always as identity primary key,
  protected_content_id bigint not null references public.minor_protected_content(id) on delete cascade,
  grantee_pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  granted_by_id bigint not null references public.pessoas(id) on delete restrict,
  status text not null default 'approved' check (status in ('requested','approved','revoked','expired')),
  granted_at timestamptz not null default now(),
  expires_at timestamptz,
  revoked_at timestamptz,
  check (grantee_pessoa_id != granted_by_id)
);
create index if not exists minor_content_auth_active_idx on public.minor_content_authorizations(protected_content_id,grantee_pessoa_id,status,expires_at);

create table if not exists public.minor_protection_audit (
  id bigint generated always as identity primary key,
  actor_pessoa_id bigint references public.pessoas(id) on delete set null,
  action text not null,
  minor_pessoa_id bigint references public.pessoas(id) on delete set null,
  target_type text,
  target_id bigint,
  responsibility_id bigint references public.minor_responsibility_requests(id) on delete set null,
  authorization_id bigint references public.minor_content_authorizations(id) on delete set null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.content_reports add column if not exists minor_safety boolean not null default false;
alter table public.content_reports add column if not exists priority text not null default 'normal' check (priority in ('normal','high','urgent'));

create or replace function public.minor_content_access_allowed(p_target_type text,p_target_id bigint,p_actor_id bigint default public.pessoa_autenticada_id())
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
with protected as (
  select pc.id,pc.minor_pessoa_id,pc.sharing_policy
  from public.minor_protected_content pc
  where pc.target_type=p_target_type and pc.target_id=p_target_id and pc.revoked_at is null
)
select case when not exists(select 1 from protected) then true
  when p_actor_id is null then false
  when exists(select 1 from protected pc join public.memorias m on p_target_type='memory' and m.id=p_target_id where m.usuario_id=p_actor_id) then true
  when exists(select 1 from protected pc join public.minor_responsibility_requests rr on rr.minor_pessoa_id=pc.minor_pessoa_id and rr.responsible_pessoa_id=p_actor_id and rr.status='approved' and (rr.expires_at is null or rr.expires_at>now())) then true
  when exists(select 1 from protected pc join public.minor_content_authorizations ca on ca.protected_content_id=pc.id and ca.grantee_pessoa_id=p_actor_id and ca.status='approved' and (ca.expires_at is null or ca.expires_at>now())) then true
  else false end;
$$;

create or replace function public.pessoa_pode_acessar_memoria(p_memoria_id bigint)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.memorias m where m.id=p_memoria_id and not public.pessoa_esta_suspensa(public.pessoa_autenticada_id()) and public.minor_content_access_allowed('memory',m.id) and (m.usuario_id=public.pessoa_autenticada_id() or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in ('participante','compartilhado') and not public.pessoa_bloqueou(m.usuario_id,public.pessoa_autenticada_id())) or exists(select 1 from public.community_memory_publications cmp join public.community_members cm on cm.community_id=cmp.community_id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active' where cmp.memoria_id=m.id and cmp.publication_state='published' and not public.conteudo_esta_suspenso('community',cmp.community_id) and not public.conteudo_esta_suspenso('memory',m.id,cmp.community_id))));
$$;

create or replace function public.pessoa_pode_acessar_midia(p_bucket text,p_path text)
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
select exists(select 1 from public.memorias m left join public.memoria_fotos mf on mf.memoria_id=m.id left join public.fotos f on f.id=mf.foto_id left join public.memoria_videos mv on mv.memoria_id=m.id left join public.videos v on v.id=mv.video_id where ((p_bucket='fotos' and f.caminho_arquivo=p_path) or (p_bucket='videos' and v.caminho_arquivo=p_path)) and public.pessoa_pode_acessar_memoria(m.id) and public.minor_content_access_allowed('media',coalesce(f.id,v.id)));
$$;

create or replace function public.get_personalized_community_feed(p_limit integer default 20,p_before timestamptz default null,p_before_id bigint default null)
returns table(memoria_id bigint,titulo text,conteudo text,data_criacao timestamptz,foto_perfil text,community_id bigint,community_name text,source text)
language sql stable security definer set search_path=public,pg_temp as $$
with base as (select distinct on(m.id) m.id,m.titulo,m.conteudo,m.data_criacao::timestamptz created_at,null::text photo,c.id community_id,c.name community_name,case when c.id is null then 'own_or_individual' else 'community' end src from public.memorias m left join public.community_memory_publications cmp on cmp.memoria_id=m.id and cmp.publication_state='published' left join public.communities c on c.id=cmp.community_id and c.lifecycle_state='active' left join public.community_members cm on cm.community_id=c.id and cm.pessoa_id=public.pessoa_autenticada_id() and cm.membership_state='active' where not public.pessoa_esta_suspensa(public.pessoa_autenticada_id()) and public.minor_content_access_allowed('memory',m.id) and not public.conteudo_esta_suspenso('memory',m.id) and (m.usuario_id=public.pessoa_autenticada_id() or exists(select 1 from public.conteudo_permissoes cp where cp.tipo_conteudo='memoria' and cp.conteudo_id=m.id and cp.pessoa_id=public.pessoa_autenticada_id() and cp.papel in('participante','compartilhado') and not public.pessoa_bloqueou(m.usuario_id,public.pessoa_autenticada_id())) or (cm.pessoa_id is not null and not public.conteudo_esta_suspenso('community',c.id) and (not exists(select 1 from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id()) or exists(select 1 from public.community_feed_preferences p where p.pessoa_id=public.pessoa_autenticada_id() and (p.selected_community_ids is null or c.id=any(p.selected_community_ids)) and not(c.id=any(p.silenced_community_ids)))))) order by m.id,m.data_criacao desc,c.id nulls first)
select b.id,b.titulo,b.conteudo,b.created_at,b.photo,b.community_id,b.community_name,b.src from base b where p_before is null or b.created_at<p_before or (b.created_at=p_before and b.id<p_before_id) order by b.created_at desc,b.id desc limit greatest(1,least(coalesce(p_limit,20),100));
$$;

create or replace function public.classify_minor_subject(p_pessoa_id bigint,p_represented_minor boolean,p_account_holder_minor boolean,p_status text,p_source text)
returns public.minor_subjects language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.minor_subjects;
begin
  if not public.is_platform_moderator() and actor!=p_pessoa_id then raise exception 'minor_classification_not_authorized' using errcode='42501'; end if;
  insert into public.minor_subjects(pessoa_id,represented_minor,account_holder_minor,classification_status,classification_source,confirmed_by_id,confirmed_at) values(p_pessoa_id,p_represented_minor,p_account_holder_minor,p_status,p_source,actor,case when p_status!='unconfirmed' then now() end) on conflict(pessoa_id) do update set represented_minor=excluded.represented_minor,account_holder_minor=excluded.account_holder_minor,classification_status=excluded.classification_status,classification_source=excluded.classification_source,confirmed_by_id=excluded.confirmed_by_id,confirmed_at=excluded.confirmed_at,updated_at=now() returning * into result;
  insert into public.minor_protection_audit(actor_pessoa_id,action,minor_pessoa_id,metadata) values(actor,'classification_updated',p_pessoa_id,jsonb_build_object('status',p_status)); return result;
end; $$;

create or replace function public.request_minor_responsibility(p_minor_pessoa_id bigint,p_responsible_pessoa_id bigint,p_verification_method text default null)
returns public.minor_responsibility_requests language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.minor_responsibility_requests;
begin
  if actor is null or actor!=p_responsible_pessoa_id then raise exception 'responsibility_request_actor_mismatch' using errcode='42501'; end if;
  insert into public.minor_responsibility_requests(minor_pessoa_id,responsible_pessoa_id,requested_by_id,status,verification_method) values(p_minor_pessoa_id,p_responsible_pessoa_id,actor,'verification_pending',p_verification_method) returning * into result;
  insert into public.minor_protection_audit(actor_pessoa_id,action,minor_pessoa_id,responsibility_id) values(actor,'responsibility_requested',p_minor_pessoa_id,result.id); return result;
end; $$;

create or replace function public.set_minor_responsibility_status(p_request_id bigint,p_status text,p_verification_reference text default null,p_expires_at timestamptz default null)
returns public.minor_responsibility_requests language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.minor_responsibility_requests;
begin
  if not public.is_platform_moderator() then raise exception 'responsibility_verification_not_authorized' using errcode='42501'; end if;
  if p_status not in('approved','revoked','expired','rejected','verification_pending') then raise exception 'invalid_responsibility_status'; end if;
  if p_status='approved' and nullif(trim(coalesce(p_verification_reference,'')),'') is null then raise exception 'responsibility_verification_required' using errcode='42501'; end if;
  update public.minor_responsibility_requests set status=p_status,verification_reference=coalesce(p_verification_reference,verification_reference),approved_by_id=case when p_status='approved' then actor else approved_by_id end,approved_at=case when p_status='approved' then now() else approved_at end,revoked_at=case when p_status='revoked' then now() else revoked_at end,expires_at=coalesce(p_expires_at,expires_at),updated_at=now() where id=p_request_id returning * into result;
  if result.id is null then raise exception 'responsibility_request_not_found'; end if;
  insert into public.minor_protection_audit(actor_pessoa_id,action,minor_pessoa_id,responsibility_id,metadata) values(actor,'responsibility_status_changed',result.minor_pessoa_id,result.id,jsonb_build_object('status',p_status)); return result;
end; $$;

create or replace function public.classify_minor_content(p_minor_pessoa_id bigint,p_target_type text,p_target_id bigint,p_sharing_policy text default 'responsible_only')
returns public.minor_protected_content language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.minor_protected_content;
begin
  if p_target_type not in('memory','media') or p_sharing_policy not in('responsible_only','explicit_authorization') then raise exception 'invalid_minor_content_classification'; end if;
  if not public.is_platform_moderator() and not exists(select 1 from public.memorias m where p_target_type='memory' and m.id=p_target_id and m.usuario_id=actor) then raise exception 'minor_content_classification_not_authorized' using errcode='42501'; end if;
  insert into public.minor_protected_content(minor_pessoa_id,target_type,target_id,sharing_policy,classified_by_id) values(p_minor_pessoa_id,p_target_type,p_target_id,p_sharing_policy,actor) on conflict(minor_pessoa_id,target_type,target_id) do update set sharing_policy=excluded.sharing_policy,revoked_at=null returning * into result;
  insert into public.minor_protection_audit(actor_pessoa_id,action,minor_pessoa_id,target_type,target_id) values(actor,'content_classified',p_minor_pessoa_id,p_target_type,p_target_id); return result;
end; $$;

create or replace function public.set_minor_content_authorization(p_protected_content_id bigint,p_grantee_pessoa_id bigint,p_active boolean,p_expires_at timestamptz default null)
returns public.minor_content_authorizations language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.minor_content_authorizations;
begin
  if not public.is_platform_moderator() and not exists(select 1 from public.minor_protected_content pc join public.memorias m on pc.target_type='memory' and m.id=pc.target_id where pc.id=p_protected_content_id and m.usuario_id=actor) then raise exception 'minor_content_authorization_not_authorized' using errcode='42501'; end if;
  if p_active then insert into public.minor_content_authorizations(protected_content_id,grantee_pessoa_id,granted_by_id,status,expires_at) values(p_protected_content_id,p_grantee_pessoa_id,actor,'approved',p_expires_at) returning * into result; else update public.minor_content_authorizations set status='revoked',revoked_at=now() where protected_content_id=p_protected_content_id and grantee_pessoa_id=p_grantee_pessoa_id and status='approved' returning * into result; end if;
  insert into public.minor_protection_audit(actor_pessoa_id,action,authorization_id) values(actor,case when p_active then 'authorization_granted' else 'authorization_revoked' end,result.id); return result;
end; $$;

create or replace function public.create_content_report(p_target_type text,p_target_id bigint,p_reason text,p_details text default null,p_target_pessoa_id bigint default null)
returns public.content_reports language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result public.content_reports; is_minor boolean:=exists(select 1 from public.minor_protected_content pc where pc.target_type=p_target_type and pc.target_id=p_target_id and pc.revoked_at is null);
begin
  if actor is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_target_type not in ('user','community','memory','media') or p_reason not in ('spam','harassment','hate','sexual','violence','privacy','fraud','copyright','other') then raise exception 'invalid_report'; end if;
  insert into public.content_reports(reporter_pessoa_id,target_pessoa_id,target_type,target_id,reason,details,minor_safety,priority) values(actor,p_target_pessoa_id,p_target_type,p_target_id,p_reason,p_details,is_minor,case when is_minor then 'urgent' else 'normal' end) returning * into result; return result;
end; $$;

alter table public.minor_subjects enable row level security;
alter table public.minor_responsibility_requests enable row level security;
alter table public.minor_protected_content enable row level security;
alter table public.minor_content_authorizations enable row level security;
alter table public.minor_protection_audit enable row level security;
create policy minor_subjects_limited_select on public.minor_subjects for select to authenticated using (pessoa_id=public.pessoa_autenticada_id() or public.is_platform_moderator() or exists(select 1 from public.minor_responsibility_requests rr where rr.minor_pessoa_id=minor_subjects.pessoa_id and rr.responsible_pessoa_id=public.pessoa_autenticada_id() and rr.status='approved'));
create policy minor_responsibility_participant_select on public.minor_responsibility_requests for select to authenticated using (minor_pessoa_id=public.pessoa_autenticada_id() or responsible_pessoa_id=public.pessoa_autenticada_id() or public.is_platform_moderator());
create policy minor_content_authorized_select on public.minor_protected_content for select to authenticated using (public.minor_content_access_allowed(target_type,target_id) or public.is_platform_moderator());
create policy minor_authorization_participant_select on public.minor_content_authorizations for select to authenticated using (grantee_pessoa_id=public.pessoa_autenticada_id() or granted_by_id=public.pessoa_autenticada_id() or public.is_platform_moderator());
create policy minor_audit_platform_select on public.minor_protection_audit for select to authenticated using (actor_pessoa_id=public.pessoa_autenticada_id() or public.is_platform_moderator());

revoke all on public.minor_subjects,public.minor_responsibility_requests,public.minor_protected_content,public.minor_content_authorizations,public.minor_protection_audit from anon;
grant select on public.minor_subjects,public.minor_responsibility_requests,public.minor_protected_content,public.minor_content_authorizations,public.minor_protection_audit to authenticated;
revoke all on function public.minor_content_access_allowed(text,bigint,bigint),public.classify_minor_subject(bigint,boolean,boolean,text,text),public.request_minor_responsibility(bigint,bigint,text),public.set_minor_responsibility_status(bigint,text,text,timestamptz),public.classify_minor_content(bigint,text,bigint,text),public.set_minor_content_authorization(bigint,bigint,boolean,timestamptz) from public,anon;
grant execute on function public.minor_content_access_allowed(text,bigint,bigint),public.classify_minor_subject(bigint,boolean,boolean,text,text),public.request_minor_responsibility(bigint,bigint,text),public.set_minor_responsibility_status(bigint,text,text,timestamptz),public.classify_minor_content(bigint,text,bigint,text),public.set_minor_content_authorization(bigint,bigint,boolean,timestamptz) to authenticated,service_role;
commit;
