-- Migration M.1 — aplicar somente após revisão do backend/site.
-- Aplicada no projeto live via Management API em 2026-12-09.
-- Não cria policies: tabelas novas ficam sem acesso anon até existir auth server-side.

begin;

create table if not exists public.billing_plans (
  code text primary key,
  name text not null,
  capacity_bytes bigint,
  max_members integer not null,
  is_shared boolean not null default false,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint billing_plans_capacity_ck check (capacity_bytes is null or capacity_bytes > 0),
  constraint billing_plans_members_ck check (max_members between 1 and 10),
  constraint billing_plans_share_ck check ((is_shared and max_members > 1) or (not is_shared and max_members = 1))
);

create table if not exists public.billing_plan_prices (
  id bigint generated always as identity primary key,
  plan_code text not null references public.billing_plans(code) on delete restrict,
  billing_interval text not null,
  currency text not null default 'BRL',
  amount_cents integer not null,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint billing_plan_prices_interval_ck check (billing_interval in ('month', 'year')),
  constraint billing_plan_prices_currency_ck check (currency = 'BRL'),
  constraint billing_plan_prices_amount_ck check (amount_cents >= 0),
  unique (plan_code, billing_interval, currency)
);

create table if not exists public.billing_spaces (
  id bigint generated always as identity primary key,
  owner_pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  plan_code text not null references public.billing_plans(code) on delete restrict,
  subscription_id bigint,
  storage_state text not null default 'normal',
  billing_state text not null default 'active',
  capacity_bytes bigint,
  consumption_bytes bigint not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint billing_spaces_storage_state_ck check (storage_state in ('normal', 'near_limit', 'at_limit', 'preservation', 'suspended', 'closed')),
  constraint billing_spaces_billing_state_ck check (billing_state in ('active', 'canceled', 'expired', 'grace', 'refunded', 'revoked')),
  constraint billing_spaces_capacity_ck check (capacity_bytes is null or capacity_bytes > 0),
  constraint billing_spaces_consumption_ck check (consumption_bytes >= 0)
);

create unique index if not exists billing_spaces_one_open_owner_idx
  on public.billing_spaces(owner_pessoa_id)
  where storage_state <> 'closed';

create table if not exists public.billing_subscriptions (
  id bigint generated always as identity primary key,
  space_id bigint not null references public.billing_spaces(id) on delete restrict,
  plan_code text not null references public.billing_plans(code) on delete restrict,
  status text not null default 'pending',
  billing_interval text,
  provider text,
  provider_product_id text,
  provider_subscription_id text,
  current_period_start timestamptz,
  current_period_end timestamptz,
  cancel_at_period_end boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint billing_subscriptions_status_ck check (status in ('pending', 'active', 'grace', 'canceled', 'expired', 'refunded', 'revoked')),
  constraint billing_subscriptions_interval_ck check (billing_interval is null or billing_interval in ('month', 'year')),
  unique (provider, provider_subscription_id)
);

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'billing_spaces_subscription_fk'
      and conrelid = 'public.billing_spaces'::regclass
  ) then
    alter table public.billing_spaces
      add constraint billing_spaces_subscription_fk
      foreign key (subscription_id) references public.billing_subscriptions(id) on delete restrict;
  end if;
end
$$;

create table if not exists public.billing_space_members (
  id bigint generated always as identity primary key,
  space_id bigint not null references public.billing_spaces(id) on delete restrict,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  role text not null,
  status text not null default 'invited',
  joined_at timestamptz,
  removed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint billing_space_members_role_ck check (role in ('owner', 'member')),
  constraint billing_space_members_status_ck check (status in ('invited', 'active', 'removed')),
  constraint billing_space_members_dates_ck check (removed_at is null or joined_at is null or removed_at >= joined_at),
  unique (space_id, pessoa_id)
);

create unique index if not exists billing_space_members_one_active_person_idx
  on public.billing_space_members(pessoa_id)
  where status = 'active';

create unique index if not exists billing_space_members_one_owner_idx
  on public.billing_space_members(space_id)
  where role = 'owner' and status <> 'removed';

create table if not exists public.billing_space_invitations (
  id bigint generated always as identity primary key,
  space_id bigint not null references public.billing_spaces(id) on delete restrict,
  invited_pessoa_id bigint references public.pessoas(id) on delete restrict,
  invited_email text,
  token_hash text not null unique,
  status text not null default 'pending',
  expires_at timestamptz not null,
  accepted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint billing_space_invitations_recipient_ck check (invited_pessoa_id is not null or invited_email is not null),
  constraint billing_space_invitations_status_ck check (status in ('pending', 'accepted', 'expired', 'revoked'))
);

create table if not exists public.billing_storage_objects (
  id bigint generated always as identity primary key,
  space_id bigint not null references public.billing_spaces(id) on delete restrict,
  owner_pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  bucket text not null,
  object_path text not null,
  byte_size bigint not null,
  mime_type text,
  content_type text not null,
  content_id bigint,
  visibility_state text not null default 'visible',
  selected_for_free_quota boolean not null default true,
  checksum text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint billing_storage_objects_size_ck check (byte_size >= 0),
  constraint billing_storage_objects_visibility_ck check (visibility_state in ('visible', 'preserved_hidden')),
  unique (bucket, object_path)
);

create table if not exists public.billing_storage_usage (
  space_id bigint primary key references public.billing_spaces(id) on delete restrict,
  measured_bytes bigint not null default 0,
  object_count bigint not null default 0,
  measured_at timestamptz not null default now(),
  source text not null default 'reconciliation',
  constraint billing_storage_usage_bytes_ck check (measured_bytes >= 0),
  constraint billing_storage_usage_count_ck check (object_count >= 0)
);

create table if not exists public.billing_entitlements (
  id bigint generated always as identity primary key,
  space_id bigint not null references public.billing_spaces(id) on delete restrict,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  entitlement_code text not null,
  status text not null default 'pending',
  starts_at timestamptz not null,
  ends_at timestamptz,
  source_event_id bigint,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint billing_entitlements_status_ck check (status in ('pending', 'active', 'revoked', 'expired')),
  constraint billing_entitlements_dates_ck check (ends_at is null or ends_at >= starts_at),
  unique (space_id, pessoa_id, entitlement_code, starts_at)
);

create table if not exists public.billing_preservation_cases (
  id bigint generated always as identity primary key,
  space_id bigint not null references public.billing_spaces(id) on delete restrict,
  status text not null default 'open',
  started_at timestamptz not null default now(),
  selection_deadline_at timestamptz not null default (now() + interval '90 days'),
  restored_at timestamptz,
  closed_at timestamptz,
  reason text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint billing_preservation_status_ck check (status in ('open', 'selection_required', 'restored', 'expired', 'closed')),
  constraint billing_preservation_reason_ck check (reason in ('downgrade', 'expiration', 'cancelation', 'revocation'))
);

create unique index if not exists billing_preservation_one_open_idx
  on public.billing_preservation_cases(space_id)
  where status in ('open', 'selection_required');

create table if not exists public.billing_events (
  id bigint generated always as identity primary key,
  idempotency_key text not null unique,
  provider text,
  event_type text not null,
  aggregate_type text not null,
  aggregate_id bigint,
  payload jsonb not null default '{}'::jsonb,
  status text not null default 'received',
  occurred_at timestamptz,
  processed_at timestamptz,
  error_message text,
  created_at timestamptz not null default now(),
  constraint billing_events_status_ck check (status in ('received', 'processed', 'ignored', 'failed'))
);

-- Seed idempotente do catálogo aprovado. Valores em bytes e centavos BRL.
insert into public.billing_plans (code, name, capacity_bytes, max_members, is_shared)
values
  ('free', 'Gratuito', 50000000, 1, false),
  ('mb_200', '200 MB', 200000000, 10, true),
  ('mb_500', '500 MB', 500000000, 10, true),
  ('gb_1', '1 GB', 1000000000, 10, true),
  ('gb_2', 'Premium', 2000000000, 10, true),
  ('unlimited', 'Ilimitado', null, 10, true)
on conflict (code) do update set
  name = excluded.name,
  capacity_bytes = excluded.capacity_bytes,
  max_members = excluded.max_members,
  is_shared = excluded.is_shared,
  updated_at = now();

insert into public.billing_plan_prices (plan_code, billing_interval, currency, amount_cents)
values
  ('free', 'month', 'BRL', 0), ('free', 'year', 'BRL', 0),
  ('mb_200', 'month', 'BRL', 999), ('mb_200', 'year', 'BRL', 9999),
  ('mb_500', 'month', 'BRL', 1999), ('mb_500', 'year', 'BRL', 19999),
  ('gb_1', 'month', 'BRL', 2999), ('gb_1', 'year', 'BRL', 29999),
  ('gb_2', 'month', 'BRL', 3999), ('gb_2', 'year', 'BRL', 39999),
  ('unlimited', 'month', 'BRL', 5999), ('unlimited', 'year', 'BRL', 59999)
on conflict (plan_code, billing_interval, currency) do update set
  amount_cents = excluded.amount_cents,
  updated_at = now();

-- Acesso fechado por padrão. Policies específicas dependem da identidade
-- server-side e serão propostas em M.3; não criar USING (true).
alter table public.billing_plans enable row level security;
alter table public.billing_plan_prices enable row level security;
alter table public.billing_subscriptions enable row level security;
alter table public.billing_spaces enable row level security;
alter table public.billing_space_members enable row level security;
alter table public.billing_space_invitations enable row level security;
alter table public.billing_storage_objects enable row level security;
alter table public.billing_storage_usage enable row level security;
alter table public.billing_entitlements enable row level security;
alter table public.billing_preservation_cases enable row level security;
alter table public.billing_events enable row level security;

-- O projeto possui privilégios padrão amplos para tabelas novas. Revogar
-- explicitamente nas tabelas billing evita depender somente da RLS enquanto
-- as policies server-side da M.3 ainda não existem.
revoke all on table
  public.billing_plans,
  public.billing_plan_prices,
  public.billing_subscriptions,
  public.billing_spaces,
  public.billing_space_members,
  public.billing_space_invitations,
  public.billing_storage_objects,
  public.billing_storage_usage,
  public.billing_entitlements,
  public.billing_preservation_cases,
  public.billing_events
from anon, authenticated;

commit;
