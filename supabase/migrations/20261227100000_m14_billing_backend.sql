begin;

alter table public.billing_events
  add column if not exists environment text,
  add column if not exists provider_event_id text,
  add column if not exists provider_transaction_id text,
  add column if not exists original_transaction_id text,
  add column if not exists provider_subscription_id text,
  add column if not exists pessoa_id bigint,
  add column if not exists space_id bigint,
  add column if not exists provider_product_id text,
  add column if not exists plan_code text,
  add column if not exists price_id bigint,
  add column if not exists amount_cents integer,
  add column if not exists currency text,
  add column if not exists billing_interval text,
  add column if not exists verification_status text not null default 'unverified',
  add column if not exists simulated boolean not null default false,
  add column if not exists event_sequence bigint,
  add column if not exists effective_at timestamptz,
  add column if not exists verified_at timestamptz;

alter table public.billing_subscriptions
  add column if not exists environment text not null default 'production',
  add column if not exists original_transaction_id text,
  add column if not exists auto_renew_status text,
  add column if not exists grace_until timestamptz,
  add column if not exists canceled_at timestamptz,
  add column if not exists ended_at timestamptz,
  add column if not exists last_event_at timestamptz,
  add column if not exists last_event_sequence bigint not null default 0,
  add column if not exists provider_account_ref text;

create table if not exists public.billing_provider_products (
  id bigint generated always as identity primary key,
  provider text not null check(provider in ('apple','google','web','fixture')),
  environment text not null check(environment in ('sandbox','production')),
  external_product_id text not null,
  plan_code text not null references public.billing_plans(code) on delete restrict,
  price_id bigint not null references public.billing_plan_prices(id) on delete restrict,
  active boolean not null default true,
  metadata jsonb not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(provider,environment,external_product_id)
);

create table if not exists public.billing_payment_transactions (
  id bigint generated always as identity primary key,
  provider text not null check(provider in ('apple','google','web','fixture')),
  environment text not null check(environment in ('sandbox','production')),
  provider_transaction_id text not null,
  original_transaction_id text,
  provider_subscription_id text,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  space_id bigint not null references public.billing_spaces(id) on delete restrict,
  subscription_id bigint references public.billing_subscriptions(id) on delete restrict,
  provider_product_id text,
  plan_code text not null references public.billing_plans(code) on delete restrict,
  price_id bigint references public.billing_plan_prices(id) on delete restrict,
  transaction_status text not null check(transaction_status in ('pending','paid','canceled','expired','refunded','failed','restored')),
  amount_cents integer not null check(amount_cents >= 0),
  currency text not null,
  occurred_at timestamptz not null,
  period_start timestamptz,
  period_end timestamptz,
  raw_payload jsonb not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(provider,environment,provider_transaction_id)
);

create table if not exists public.billing_reconciliation_runs (
  id bigint generated always as identity primary key,
  provider text not null check(provider in ('apple','google','web','fixture')),
  environment text not null check(environment in ('sandbox','production')),
  status text not null default 'running' check(status in ('running','completed','failed','needs_review')),
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  received_count integer not null default 0,
  matched_count integer not null default 0,
  mismatch_count integer not null default 0,
  error_message text,
  metadata jsonb not null default '{}'
);

create table if not exists public.billing_reconciliation_items (
  id bigint generated always as identity primary key,
  run_id bigint not null references public.billing_reconciliation_runs(id) on delete cascade,
  provider_transaction_id text not null,
  local_transaction_id bigint references public.billing_payment_transactions(id) on delete set null,
  result text not null check(result in ('matched','missing_local','missing_provider','mismatch','ignored')),
  details jsonb not null default '{}',
  created_at timestamptz not null default now(),
  unique(run_id,provider_transaction_id)
);

create table if not exists public.billing_execution_control (
  id boolean primary key default true check(id),
  real_provider_processing_enabled boolean not null default false,
  simulated_processing_enabled boolean not null default true,
  sandbox_benefits_enabled boolean not null default false,
  automatic_reconciliation_enabled boolean not null default false,
  updated_at timestamptz not null default now()
);
insert into public.billing_execution_control(id) values(true) on conflict(id) do nothing;

alter table public.billing_events
  add constraint billing_events_environment_ck check(environment is null or environment in ('sandbox','production')),
  add constraint billing_events_verification_ck check(verification_status in ('unverified','verified','rejected'));

create index if not exists billing_events_provider_event_idx on public.billing_events(provider,environment,provider_event_id);
create index if not exists billing_events_transaction_idx on public.billing_events(provider,environment,provider_transaction_id);
create unique index if not exists billing_subscriptions_active_space_uq on public.billing_subscriptions(space_id) where status in ('active','grace');
create unique index if not exists billing_subscriptions_provider_original_uq on public.billing_subscriptions(provider,environment,original_transaction_id) where original_transaction_id is not null;
create index if not exists billing_payment_transactions_pessoa_idx on public.billing_payment_transactions(pessoa_id,created_at desc);
create index if not exists billing_payment_transactions_space_idx on public.billing_payment_transactions(space_id,occurred_at desc);

create or replace function public.billing_ingest_provider_event(
  p_provider text,
  p_environment text,
  p_provider_event_id text,
  p_event_type text,
  p_provider_transaction_id text,
  p_original_transaction_id text,
  p_provider_subscription_id text,
  p_pessoa_id bigint,
  p_space_id bigint,
  p_plan_code text,
  p_price_id bigint,
  p_amount_cents integer,
  p_currency text,
  p_payload jsonb,
  p_verification_status text,
  p_simulated boolean,
  p_event_sequence bigint,
  p_occurred_at timestamptz default now()
)
returns bigint language plpgsql security definer set search_path=public,pg_temp as $$
declare event_id bigint; actor bigint;
begin
  if p_provider not in ('apple','google','web','fixture') or p_environment not in ('sandbox','production') then raise exception 'billing_provider_or_environment_invalid' using errcode='22023'; end if;
  if p_event_type not in ('purchase','pending','renewal','cancel','expire','upgrade','downgrade','refund','grace','restore') then raise exception 'billing_event_type_invalid' using errcode='22023'; end if;
  if nullif(trim(p_provider_event_id),'') is null or nullif(trim(p_provider_transaction_id),'') is null then raise exception 'billing_provider_identity_required' using errcode='22023'; end if;
  if p_pessoa_id is null or p_space_id is null or not exists(select 1 from public.billing_spaces where id=p_space_id and owner_pessoa_id=p_pessoa_id) then raise exception 'billing_account_space_mismatch' using errcode='42501'; end if;
  if p_original_transaction_id is not null and exists(select 1 from public.billing_subscriptions where provider=p_provider and environment=p_environment and original_transaction_id=p_original_transaction_id and space_id<>p_space_id) then raise exception 'billing_transaction_already_owned' using errcode='23505'; end if;
  if p_verification_status not in ('unverified','verified','rejected') then raise exception 'billing_verification_status_invalid' using errcode='22023'; end if;
  if p_price_id is not null and not exists(select 1 from public.billing_plan_prices where id=p_price_id and plan_code=p_plan_code and active) then raise exception 'billing_catalog_price_invalid' using errcode='22023'; end if;
  select id into event_id from public.billing_events where provider=p_provider and environment=p_environment and provider_event_id=p_provider_event_id;
  if event_id is not null then return event_id; end if;
  insert into public.billing_events(idempotency_key,provider,event_type,aggregate_type,aggregate_id,payload,status,occurred_at,
    environment,provider_event_id,provider_transaction_id,original_transaction_id,provider_subscription_id,pessoa_id,space_id,provider_product_id,plan_code,price_id,
    amount_cents,currency,verification_status,simulated,event_sequence,effective_at,verified_at)
  values(p_provider||':'||p_environment||':'||p_provider_event_id,p_provider,p_event_type,'subscription',null,coalesce(p_payload,'{}'),'received',p_occurred_at,
    p_environment,p_provider_event_id,p_provider_transaction_id,p_original_transaction_id,p_provider_subscription_id,p_pessoa_id,p_space_id,p_payload->>'product_id',p_plan_code,p_price_id,
    p_amount_cents,p_currency,p_verification_status,p_simulated,p_event_sequence,p_occurred_at,case when p_verification_status='verified' then now() end)
  returning id into event_id;
  return event_id;
end; $$;

create or replace function public.billing_process_provider_event(p_event_id bigint)
returns public.billing_events language plpgsql security definer set search_path=public,pg_temp as $$
declare e public.billing_events; sub public.billing_subscriptions; plan public.billing_plans; price public.billing_plan_prices; control public.billing_execution_control; benefits boolean; new_status text; event_at timestamptz; period_start timestamptz; period_end timestamptz;
begin
  select * into e from public.billing_events where id=p_event_id for update;
  if not found then raise exception 'billing_event_not_found' using errcode='P0002'; end if;
  if e.status in ('processed','ignored') then return e; end if;
  if e.verification_status<>'verified' then update public.billing_events set status='failed',error_message='provider_verification_required',processed_at=now() where id=e.id returning * into e; return e; end if;
  select * into control from public.billing_execution_control where id=true;
  if (e.simulated and not control.simulated_processing_enabled) or (not e.simulated and not control.real_provider_processing_enabled) then
    update public.billing_events set status='failed',error_message='billing_processing_disabled',processed_at=now() where id=e.id returning * into e; return e;
  end if;
  select * into plan from public.billing_plans where code=e.plan_code and active;
  select * into price from public.billing_plan_prices where id=e.price_id and plan_code=e.plan_code and active;
  if plan.code is null or price.id is null or price.amount_cents<>e.amount_cents or price.currency<>e.currency then
    update public.billing_events set status='failed',error_message='catalog_snapshot_mismatch',processed_at=now() where id=e.id returning * into e; return e;
  end if;
  if not exists(select 1 from public.billing_provider_products where provider=e.provider and environment=e.environment and external_product_id=e.provider_product_id and plan_code=e.plan_code and price_id=e.price_id and active) then
    update public.billing_events set status='failed',error_message='provider_product_mapping_missing',processed_at=now() where id=e.id returning * into e; return e;
  end if;
  select * into sub from public.billing_subscriptions where provider=e.provider and environment=e.environment and provider_subscription_id=e.provider_subscription_id for update;
  if not found and e.original_transaction_id is not null then select * into sub from public.billing_subscriptions where provider=e.provider and environment=e.environment and original_transaction_id=e.original_transaction_id for update; end if;
  if not found then select * into sub from public.billing_subscriptions where space_id=e.space_id and status in ('active','grace','pending') order by id desc limit 1 for update; end if;
  event_at:=coalesce(e.effective_at,e.occurred_at,now());
  if sub.id is not null and (coalesce(e.event_sequence,0)<sub.last_event_sequence or (coalesce(e.event_sequence,0)=sub.last_event_sequence and event_at<coalesce(sub.last_event_at,'epoch'))) then
    update public.billing_events set status='ignored',error_message='event_out_of_order',processed_at=now() where id=e.id returning * into e; return e;
  end if;
  period_start:=coalesce(nullif(e.payload->>'period_start','')::timestamptz,event_at);
  period_end:=coalesce(nullif(e.payload->>'period_end','')::timestamptz,period_start+case when price.billing_interval='year' then interval '1 year' else interval '1 month' end);
  new_status:=case when e.event_type in ('purchase','renewal','restore','upgrade','downgrade') then 'active' when e.event_type='pending' then 'pending' when e.event_type='grace' then 'grace' when e.event_type='cancel' then coalesce(sub.status,'active') when e.event_type='expire' then 'expired' when e.event_type='refund' then 'refunded' else 'active' end;
  if sub.id is null then
    if e.event_type in ('cancel','expire','refund') then update public.billing_events set status='failed',error_message='subscription_not_found',processed_at=now() where id=e.id returning * into e; return e; end if;
    insert into public.billing_subscriptions(space_id,plan_code,status,billing_interval,provider,provider_product_id,provider_subscription_id,current_period_start,current_period_end,environment,original_transaction_id,last_event_at,last_event_sequence)
    values(e.space_id,e.plan_code,new_status,price.billing_interval,e.provider,e.provider_product_id,e.provider_subscription_id,period_start,period_end,e.environment,e.original_transaction_id,event_at,coalesce(e.event_sequence,0)) returning * into sub;
  else
    update public.billing_subscriptions set plan_code=e.plan_code,status=new_status,billing_interval=price.billing_interval,current_period_start=case when e.event_type in ('purchase','renewal','restore','upgrade','downgrade') then period_start else current_period_start end,current_period_end=case when e.event_type in ('purchase','renewal','restore','upgrade','downgrade','grace') then period_end else current_period_end end,cancel_at_period_end=case when e.event_type='cancel' then true when e.event_type in ('renewal','purchase','restore','upgrade','downgrade') then false else cancel_at_period_end end,canceled_at=case when e.event_type='cancel' then now() else canceled_at end,ended_at=case when e.event_type in ('expire','refund') then now() else ended_at end,grace_until=case when e.event_type='grace' then period_end else grace_until end,last_event_at=event_at,last_event_sequence=coalesce(e.event_sequence,0),updated_at=now() where id=sub.id returning * into sub;
  end if;
  insert into public.billing_payment_transactions(provider,environment,provider_transaction_id,original_transaction_id,provider_subscription_id,pessoa_id,space_id,subscription_id,provider_product_id,plan_code,price_id,transaction_status,amount_cents,currency,occurred_at,period_start,period_end,raw_payload)
  values(e.provider,e.environment,e.provider_transaction_id,e.original_transaction_id,e.provider_subscription_id,e.pessoa_id,e.space_id,sub.id,e.provider_product_id,e.plan_code,e.price_id,case when e.event_type='restore' then 'restored' else case when e.event_type='pending' then 'pending' when e.event_type='refund' then 'refunded' when e.event_type='expire' then 'expired' when e.event_type='cancel' then 'canceled' else 'paid' end end,e.amount_cents,e.currency,event_at,period_start,period_end,e.payload)
  on conflict(provider,environment,provider_transaction_id) do update set transaction_status=excluded.transaction_status,subscription_id=excluded.subscription_id,updated_at=now();
  benefits:=e.environment='production' and (e.simulated or control.real_provider_processing_enabled);
  if benefits and e.event_type in ('purchase','renewal','restore','upgrade','downgrade','grace') then
    update public.billing_spaces set plan_code=e.plan_code,subscription_id=sub.id,billing_state=case when e.event_type='grace' then 'grace' else 'active' end,capacity_bytes=plan.capacity_bytes,updated_at=now() where id=e.space_id;
    insert into public.billing_entitlements(space_id,pessoa_id,entitlement_code,status,starts_at,ends_at,source_event_id) values(sub.space_id,e.pessoa_id,'storage','active',period_start,period_end,e.id) on conflict(space_id,pessoa_id,entitlement_code,starts_at) do update set status='active',ends_at=excluded.ends_at,source_event_id=e.id,updated_at=now();
    if plan.is_shared then
      insert into public.billing_entitlements(space_id,pessoa_id,entitlement_code,status,starts_at,ends_at,source_event_id) values(sub.space_id,e.pessoa_id,'shared_space','active',period_start,period_end,e.id) on conflict(space_id,pessoa_id,entitlement_code,starts_at) do update set status='active',ends_at=excluded.ends_at,source_event_id=e.id,updated_at=now();
    end if;
  elsif benefits and e.event_type in ('expire','refund') then
    update public.billing_entitlements set status=case when e.event_type='refund' then 'revoked' else 'expired' end,ends_at=now(),updated_at=now() where space_id=sub.space_id and pessoa_id=e.pessoa_id and status='active';
    update public.billing_spaces set plan_code='free',subscription_id=null,billing_state=case when e.event_type='refund' then 'refunded' else 'expired' end,capacity_bytes=(select capacity_bytes from public.billing_plans where code='free'),updated_at=now() where id=e.space_id;
  end if;
  update public.billing_events set status='processed',processed_at=now(),aggregate_id=sub.id where id=e.id returning * into e;
  return e;
end; $$;

create or replace function public.billing_reconciliation_begin(p_provider text,p_environment text)
returns bigint language plpgsql security definer set search_path=public,pg_temp as $$ declare result bigint; enabled boolean; begin select automatic_reconciliation_enabled into enabled from public.billing_execution_control where id=true; if not enabled then raise exception 'billing_reconciliation_disabled' using errcode='55000'; end if; insert into public.billing_reconciliation_runs(provider,environment) values(p_provider,p_environment) returning id into result; return result; end; $$;

create or replace function public.billing_reconciliation_finish(p_run_id bigint,p_status text,p_received integer,p_matched integer,p_mismatch integer,p_error text default null)
returns public.billing_reconciliation_runs language plpgsql security definer set search_path=public,pg_temp as $$ declare result public.billing_reconciliation_runs; begin if p_status not in ('completed','failed','needs_review') then raise exception 'billing_reconciliation_status_invalid' using errcode='22023'; end if; update public.billing_reconciliation_runs set status=p_status,received_count=p_received,matched_count=p_matched,mismatch_count=p_mismatch,error_message=p_error,finished_at=now() where id=p_run_id and status='running' returning * into result; if not found then raise exception 'billing_reconciliation_run_invalid' using errcode='42501'; end if; return result; end; $$;

alter table public.billing_provider_products enable row level security;
alter table public.billing_payment_transactions enable row level security;
alter table public.billing_reconciliation_runs enable row level security;
alter table public.billing_reconciliation_items enable row level security;
alter table public.billing_execution_control enable row level security;
create policy billing_payment_transactions_owner_select on public.billing_payment_transactions for select to authenticated using(pessoa_id=public.pessoa_autenticada_id());
create policy billing_subscriptions_owner_select_m14 on public.billing_subscriptions for select to authenticated using(exists(select 1 from public.billing_spaces s where s.id=billing_subscriptions.space_id and s.owner_pessoa_id=public.pessoa_autenticada_id()));
revoke all on public.billing_provider_products,public.billing_reconciliation_runs,public.billing_reconciliation_items,public.billing_execution_control from public,anon,authenticated;
revoke all on function public.billing_ingest_provider_event(text,text,text,text,text,text,text,bigint,bigint,text,bigint,integer,text,jsonb,text,boolean,bigint,timestamptz),public.billing_process_provider_event(bigint),public.billing_reconciliation_begin(text,text),public.billing_reconciliation_finish(bigint,text,integer,integer,integer,text) from public,anon,authenticated;
grant execute on function public.billing_ingest_provider_event(text,text,text,text,text,text,text,bigint,bigint,text,bigint,integer,text,jsonb,text,boolean,bigint,timestamptz),public.billing_process_provider_event(bigint),public.billing_reconciliation_begin(text,text),public.billing_reconciliation_finish(bigint,text,integer,integer,integer,text) to service_role;

commit;
