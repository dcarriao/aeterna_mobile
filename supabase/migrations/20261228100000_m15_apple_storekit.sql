begin;

create table if not exists public.apple_app_account_links (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  app_account_token uuid not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(pessoa_id)
);

create table if not exists public.apple_notification_events (
  id bigint generated always as identity primary key,
  notification_uuid uuid not null unique,
  notification_type text not null,
  subtype text,
  environment text not null check(environment in ('sandbox','production')),
  bundle_id text not null,
  original_transaction_id text,
  transaction_id text,
  payload_hash text not null,
  status text not null default 'received' check(status in ('received','processed','ignored','failed')),
  error_message text,
  received_at timestamptz not null default now(),
  processed_at timestamptz,
  payload jsonb not null default '{}'
);

create table if not exists public.apple_storekit_control (
  id boolean primary key default true check(id),
  bundle_id text not null default 'br.com.aeternalegado.app',
  app_store_app_id text not null default '6784800243',
  subscription_group_id text not null default 'aeterna_subscriptions',
  production_processing_enabled boolean not null default false,
  sandbox_processing_enabled boolean not null default false,
  notifications_recording_enabled boolean not null default true,
  updated_at timestamptz not null default now()
);
insert into public.apple_storekit_control(id) values(true) on conflict(id) do nothing;

with products(product_id,plan_code,billing_interval) as (
  values
    ('aeterna_200mb_monthly','mb_200','month'),
    ('aeterna_200mb_yearly','mb_200','year'),
    ('aeterna_500mb_monthly','mb_500','month'),
    ('aeterna_500mb_yearly','mb_500','year'),
    ('aeterna_1gb_monthly','gb_1','month'),
    ('aeterna_1gb_yearly','gb_1','year'),
    ('aeterna_2gb_monthly','gb_2','month'),
    ('aeterna_2gb_yearly','gb_2','year'),
    ('aeterna_unlimited_monthly','unlimited','month'),
    ('aeterna_unlimited_yearly','unlimited','year')
), environments(environment) as (values ('sandbox'),('production'))
insert into public.billing_provider_products(provider,environment,external_product_id,plan_code,price_id,active,metadata)
select 'apple',e.environment,p.product_id,p.plan_code,pp.id,false,jsonb_build_object('subscription_group_id','aeterna_subscriptions','requires_app_store_connect',true)
from products p join public.billing_plan_prices pp on pp.plan_code=p.plan_code and pp.billing_interval=p.billing_interval and pp.active cross join environments e
on conflict(provider,environment,external_product_id) do nothing;

create index if not exists apple_notification_events_transaction_idx on public.apple_notification_events(environment,original_transaction_id,transaction_id);
create index if not exists apple_app_account_links_pessoa_idx on public.apple_app_account_links(pessoa_id);

create or replace function public.apple_get_app_account_token()
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); token uuid;
begin
  if actor is null then raise exception 'apple_account_required' using errcode='42501'; end if;
  select app_account_token into token from public.apple_app_account_links where pessoa_id=actor;
  if token is null then
    insert into public.apple_app_account_links(pessoa_id,app_account_token) values(actor,gen_random_uuid()) returning app_account_token into token;
  end if;
  return token;
end; $$;

create or replace function public.apple_claim_notification(
  p_notification_uuid uuid,
  p_notification_type text,
  p_subtype text,
  p_environment text,
  p_bundle_id text,
  p_original_transaction_id text,
  p_transaction_id text,
  p_payload_hash text,
  p_payload jsonb
)
returns table(notification_id bigint,duplicate boolean)
language plpgsql security definer set search_path=public,pg_temp as $$
declare row_id bigint;
begin
  select id into row_id from public.apple_notification_events where notification_uuid=p_notification_uuid;
  if row_id is not null then return query select row_id,true; return; end if;
  insert into public.apple_notification_events(notification_uuid,notification_type,subtype,environment,bundle_id,original_transaction_id,transaction_id,payload_hash,payload)
  values(p_notification_uuid,p_notification_type,p_subtype,p_environment,p_bundle_id,p_original_transaction_id,p_transaction_id,p_payload_hash,coalesce(p_payload,'{}')) returning id into row_id;
  return query select row_id,false;
end; $$;

create or replace function public.apple_finish_notification(p_notification_id bigint,p_status text,p_error_message text default null)
returns public.apple_notification_events language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.apple_notification_events;
begin
  if p_status not in ('processed','ignored','failed') then raise exception 'apple_notification_status_invalid' using errcode='22023'; end if;
  update public.apple_notification_events set status=p_status,error_message=p_error_message,processed_at=now() where id=p_notification_id returning * into result;
  if not found then raise exception 'apple_notification_not_found' using errcode='P0002'; end if;
  return result;
end; $$;

alter table public.apple_app_account_links enable row level security;
alter table public.apple_notification_events enable row level security;
alter table public.apple_storekit_control enable row level security;
create policy apple_app_account_links_owner_select on public.apple_app_account_links for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());
revoke all on public.apple_notification_events,public.apple_storekit_control from public,anon,authenticated;
revoke all on function public.apple_claim_notification(uuid,text,text,text,text,text,text,text,jsonb),public.apple_finish_notification(bigint,text,text) from public,anon,authenticated;
revoke all on function public.apple_get_app_account_token() from public,anon;
grant execute on function public.apple_get_app_account_token() to authenticated;
grant execute on function public.apple_claim_notification(uuid,text,text,text,text,text,text,text,jsonb),public.apple_finish_notification(bigint,text,text) to service_role;

commit;
