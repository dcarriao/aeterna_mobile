-- M.2.1.B - additive identity transition structures.
-- Prepared only. Do not apply without the explicit operational authorization.

begin;

create table if not exists public.identity_civil_records (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references public.pessoas(id) on delete restrict,
  country_code text not null default 'BR',
  document_type text not null default 'cpf',
  document_ciphertext text,
  document_hmac text,
  key_version integer not null default 1,
  verification_state text not null default 'missing',
  verified_at timestamptz,
  reverification_required_at timestamptz,
  suspended_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint identity_civil_records_pessoa_uq unique (pessoa_id),
  constraint identity_civil_records_country_ck check (country_code = 'BR'),
  constraint identity_civil_records_type_ck check (document_type = 'cpf'),
  constraint identity_civil_records_state_ck check (verification_state in (
    'missing', 'informed', 'format_valid', 'verified',
    'reverification_required', 'suspended'
  )),
  constraint identity_civil_records_key_version_ck check (key_version > 0),
  constraint identity_civil_records_cipher_pair_ck check (
    (document_ciphertext is null and document_hmac is null)
    or (document_ciphertext is not null and document_hmac is not null)
  )
);

create index if not exists identity_civil_records_hmac_idx
  on public.identity_civil_records(document_hmac);

create table if not exists public.auth_identity_migration_events (
  id bigint generated always as identity primary key,
  pessoa_id bigint references public.pessoas(id) on delete restrict,
  event_type text not null,
  status text not null,
  email_hmac text,
  auth_user_id uuid,
  error_code text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint auth_identity_migration_events_type_ck check (event_type in (
    'legacy_login', 'auth_login', 'identity_link', 'identity_conflict',
    'identity_recovery', 'rate_limited'
  )),
  constraint auth_identity_migration_events_status_ck check (status in (
    'success', 'rejected', 'failed'
  ))
);

create index if not exists auth_identity_migration_events_pessoa_idx
  on public.auth_identity_migration_events(pessoa_id, created_at desc);

create table if not exists public.auth_bridge_rate_limits (
  key_hmac text primary key,
  window_started_at timestamptz not null default now(),
  attempt_count integer not null default 0,
  updated_at timestamptz not null default now(),
  constraint auth_bridge_rate_limits_count_ck check (attempt_count >= 0)
);

-- Legacy clients may still have broad UPDATE policies on pessoas. Sensitive
-- authentication fields must therefore be server-only before the bridge is
-- exposed. Non-sensitive profile updates remain governed by existing policies.
create or replace function public.protect_pessoa_auth_fields()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if current_user in ('anon', 'authenticated') and (
    new.senha_hash is distinct from old.senha_hash
    or new.salt is distinct from old.salt
    or new.auth_user_id is distinct from old.auth_user_id
    or new.auth_id is distinct from old.auth_id
  ) then
    raise exception 'identity_fields_server_only' using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists protect_pessoa_auth_fields_trigger on public.pessoas;
create trigger protect_pessoa_auth_fields_trigger
before update on public.pessoas
for each row execute function public.protect_pessoa_auth_fields();

create or replace function public.auth_bridge_consume_attempt(
  p_key_hmac text,
  p_window_seconds integer default 900,
  p_max_attempts integer default 10
) returns boolean
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_row public.auth_bridge_rate_limits%rowtype;
begin
  if p_key_hmac is null or length(p_key_hmac) < 32
     or p_window_seconds not between 60 and 3600
     or p_max_attempts not between 1 and 100 then
    return false;
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_key_hmac, 0));
  select * into v_row from public.auth_bridge_rate_limits
  where key_hmac = p_key_hmac for update;

  if not found or v_row.window_started_at + make_interval(secs => p_window_seconds) <= now() then
    insert into public.auth_bridge_rate_limits(key_hmac, window_started_at, attempt_count, updated_at)
    values (p_key_hmac, now(), 1, now())
    on conflict (key_hmac) do update
      set window_started_at = excluded.window_started_at,
          attempt_count = 1,
          updated_at = now();
    return true;
  end if;

  if v_row.attempt_count >= p_max_attempts then
    update public.auth_bridge_rate_limits set updated_at = now()
    where key_hmac = p_key_hmac;
    return false;
  end if;

  update public.auth_bridge_rate_limits
  set attempt_count = attempt_count + 1, updated_at = now()
  where key_hmac = p_key_hmac;
  return true;
end;
$$;

alter table public.identity_civil_records enable row level security;
alter table public.auth_identity_migration_events enable row level security;
alter table public.auth_bridge_rate_limits enable row level security;

revoke all on table public.identity_civil_records,
  public.auth_identity_migration_events,
  public.auth_bridge_rate_limits
from anon, authenticated;
revoke all on function public.auth_bridge_consume_attempt(text, integer, integer)
from public, anon, authenticated;
grant execute on function public.auth_bridge_consume_attempt(text, integer, integer)
to service_role;

commit;
