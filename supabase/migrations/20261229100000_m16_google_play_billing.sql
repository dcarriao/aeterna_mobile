begin;

alter table public.billing_provider_products
  add column if not exists google_product_id text,
  add column if not exists google_base_plan_id text,
  add column if not exists google_offer_id text;

alter table public.billing_provider_products drop constraint if exists billing_provider_products_provider_environment_external_product_id_key;
create unique index if not exists billing_provider_products_google_base_plan_uq on public.billing_provider_products(provider,environment,google_product_id,google_base_plan_id) where provider='google';

create table if not exists public.google_app_account_links (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  obfuscated_account_id text not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(pessoa_id)
);

create table if not exists public.google_play_transactions (
  id bigint generated always as identity primary key,
  purchase_token text not null unique,
  package_name text not null,
  google_product_id text not null,
  google_base_plan_id text not null,
  google_offer_id text,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  space_id bigint not null references public.billing_spaces(id) on delete restrict,
  subscription_id bigint references public.billing_subscriptions(id) on delete restrict,
  linked_purchase_token text,
  purchase_state text not null check(purchase_state in ('pending','active','grace','hold','paused','canceled','expired','revoked','test','invalid')),
  acknowledgement_state text not null check(acknowledgement_state in ('pending','acknowledged','not_required','failed')) default 'pending',
  test_purchase boolean not null default false,
  expiry_time timestamptz,
  latest_order_id text,
  last_event_at timestamptz not null default now(),
  raw_state jsonb not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.google_rtdn_events (
  id bigint generated always as identity primary key,
  message_id text not null unique,
  package_name text not null,
  event_type text not null,
  purchase_token text,
  event_time timestamptz,
  payload jsonb not null default '{}',
  status text not null default 'received' check(status in ('received','processed','ignored','failed')),
  error_message text,
  received_at timestamptz not null default now(),
  processed_at timestamptz
);

create table if not exists public.google_play_control (
  id boolean primary key default true check(id),
  package_name text not null default 'br.com.aeternalegado.app',
  production_processing_enabled boolean not null default false,
  test_processing_enabled boolean not null default false,
  rtdn_recording_enabled boolean not null default true,
  updated_at timestamptz not null default now()
);
insert into public.google_play_control(id) values(true) on conflict(id) do nothing;

with products(product_id,plan_code) as (
  values ('aeterna_200mb','mb_200'),('aeterna_500mb','mb_500'),('aeterna_1gb','gb_1'),('aeterna_2gb','gb_2'),('aeterna_unlimited','unlimited')
), base_plans(base_plan_id,billing_interval) as (values ('monthly','month'),('yearly','year'))
insert into public.billing_provider_products(provider,environment,external_product_id,plan_code,price_id,active,metadata,google_product_id,google_base_plan_id)
select 'google','production',p.product_id||':'||b.base_plan_id,p.plan_code,pp.id,false,jsonb_build_object('product_id',p.product_id,'base_plan_id',b.base_plan_id,'requires_play_console',true),p.product_id,b.base_plan_id
from products p cross join base_plans b join public.billing_plan_prices pp on pp.plan_code=p.plan_code and pp.billing_interval=b.billing_interval and pp.active
on conflict(provider,environment,external_product_id) do nothing;

create index if not exists google_play_transactions_pessoa_idx on public.google_play_transactions(pessoa_id,updated_at desc);
create index if not exists google_play_transactions_linked_idx on public.google_play_transactions(linked_purchase_token);
create index if not exists google_rtdn_events_token_idx on public.google_rtdn_events(purchase_token,event_time desc);

create or replace function public.google_get_obfuscated_account_id()
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare actor bigint:=public.pessoa_autenticada_id(); result text;
begin
  if actor is null then raise exception 'google_account_required' using errcode='42501'; end if;
  select obfuscated_account_id into result from public.google_app_account_links where pessoa_id=actor;
  if result is null then
    insert into public.google_app_account_links(pessoa_id,obfuscated_account_id) values(actor,replace(gen_random_uuid()::text,'-','')) returning obfuscated_account_id into result;
  end if;
  return result;
end; $$;

create or replace function public.google_claim_rtdn(p_message_id text,p_package_name text,p_event_type text,p_purchase_token text,p_event_time timestamptz,p_payload jsonb)
returns table(event_id bigint,duplicate boolean) language plpgsql security definer set search_path=public,pg_temp as $$
declare result_id bigint;
begin
  select id into result_id from public.google_rtdn_events where message_id=p_message_id;
  if result_id is not null then return query select result_id,true; return; end if;
  insert into public.google_rtdn_events(message_id,package_name,event_type,purchase_token,event_time,payload) values(p_message_id,p_package_name,p_event_type,p_purchase_token,p_event_time,coalesce(p_payload,'{}')) returning id into result_id;
  return query select result_id,false;
end; $$;

create or replace function public.google_finish_rtdn(p_event_id bigint,p_status text,p_error_message text default null)
returns public.google_rtdn_events language plpgsql security definer set search_path=public,pg_temp as $$
declare result public.google_rtdn_events;
begin
  if p_status not in ('processed','ignored','failed') then raise exception 'google_rtdn_status_invalid' using errcode='22023'; end if;
  update public.google_rtdn_events set status=p_status,error_message=p_error_message,processed_at=now() where id=p_event_id returning * into result;
  if not found then raise exception 'google_rtdn_not_found' using errcode='P0002'; end if;
  return result;
end; $$;

create or replace function public.google_purchase_readiness()
returns table(enabled boolean,reason text,active_provider text)
language sql security definer set search_path=public,pg_temp as $$
select c.production_processing_enabled and exists(select 1 from public.billing_provider_products p where p.provider='google' and p.environment='production' and p.active)
  and not exists(select 1 from public.billing_subscriptions s join public.billing_spaces sp on sp.id=s.space_id where sp.owner_pessoa_id=public.pessoa_autenticada_id() and s.status in ('active','grace') and coalesce(s.provider,'')<>'google'),
case when exists(select 1 from public.billing_subscriptions s join public.billing_spaces sp on sp.id=s.space_id where sp.owner_pessoa_id=public.pessoa_autenticada_id() and s.status in ('active','grace') and coalesce(s.provider,'')<>'google') then 'active_other_provider' when not c.production_processing_enabled then 'google_processing_disabled' when not exists(select 1 from public.billing_provider_products p where p.provider='google' and p.environment='production' and p.active) then 'google_products_not_enabled' else 'ready' end,
(select s.provider from public.billing_subscriptions s join public.billing_spaces sp on sp.id=s.space_id where sp.owner_pessoa_id=public.pessoa_autenticada_id() and s.status in ('active','grace') order by s.id desc limit 1)
from public.google_play_control c where c.id=true;
$$;

alter table public.google_app_account_links enable row level security;
alter table public.google_play_transactions enable row level security;
alter table public.google_rtdn_events enable row level security;
alter table public.google_play_control enable row level security;
create policy google_app_account_links_owner_select on public.google_app_account_links for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());
create policy google_play_transactions_owner_select on public.google_play_transactions for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());
revoke all on public.google_rtdn_events,public.google_play_control from public,anon,authenticated;
revoke all on function public.google_claim_rtdn(text,text,text,text,timestamptz,jsonb),public.google_finish_rtdn(bigint,text,text) from public,anon,authenticated;
revoke all on function public.google_get_obfuscated_account_id() from public,anon;
grant execute on function public.google_get_obfuscated_account_id(),public.google_purchase_readiness() to authenticated;
grant execute on function public.google_claim_rtdn(text,text,text,text,timestamptz,jsonb),public.google_finish_rtdn(bigint,text,text) to service_role;

commit;
