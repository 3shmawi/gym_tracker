-- Azm Desk, phase W1a-1: the server side of desk sync (docs/designs/gym_desk.md
-- §6.2, §6.4, §6.5, §6.7). One paired PC per gym pushes its writes as
-- hash-chained transactions; this migration holds the ledger, the mirror
-- tables, the owner RPCs and the functions the Edge Function `desk_api`
-- calls with the secret key.
--
-- Rules of this file
--   * Every table has RLS on and no grants for anon / authenticated, and no
--     policies: only the definer functions below (and the service role) touch
--     them. The owner reads desk data through owner RPCs, never directly.
--   * Every function sets search_path = '' and uses qualified names.
--   * Functions for desk_api: execute for service_role only. Owner RPCs:
--     execute for authenticated, and they check private.i_own inside.
--   * Every write path for desk data takes private.lock_gym(gym) first, so
--     server_seq values are committed in order per gym.

-- ---------------------------------------------------------------------------
-- Desks, pairing, ledger
-- ---------------------------------------------------------------------------
create table public.gym_desks (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  device_name text not null check (char_length(device_name) between 1 and 80),
  -- hex SHA-256 of the desk key; the key itself is never stored
  key_hash text not null unique check (key_hash ~ '^[0-9a-f]{64}$'),
  status text not null default 'active' check (status in ('active', 'retired', 'revoked')),
  paired_at timestamptz not null default now(),
  retired_at timestamptz,
  revoked_at timestamptz,
  last_seen_at timestamptz,
  -- the last verified link of the desk's op chain (docs/designs/gym_desk.md R2)
  chain_seq bigint not null default 0 check (chain_seq >= 0),
  chain_hash text not null default repeat('0', 64) check (chain_hash ~ '^[0-9a-f]{64}$'),
  last_clock_alert date
);
create unique index gym_desks_one_active_idx on public.gym_desks (gym_id) where status = 'active';
create index gym_desks_gym_idx on public.gym_desks (gym_id, status);

-- The per-gym counter behind server_seq. The row appears on the first pairing.
create table public.desk_gym_state (
  gym_id uuid primary key references public.gyms (id) on delete cascade,
  server_seq bigint not null default 0 check (server_seq >= 0)
);

create table public.desk_pairings (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  -- hex of the HMAC (private.review_code_hmac); the code itself is not stored
  code_hmac text not null unique check (code_hmac ~ '^[0-9a-f]{64}$'),
  created_by uuid,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '10 minutes',
  used_at timestamptz,
  desk_id uuid references public.gym_desks (id) on delete set null
);
create index desk_pairings_gym_idx on public.desk_pairings (gym_id, used_at);

create table public.desk_pairing_attempts (
  id bigint generated always as identity primary key,
  ip_hash text not null,
  ok boolean not null,
  at timestamptz not null default now()
);
create index desk_pairing_attempts_ip_idx on public.desk_pairing_attempts (ip_hash, at);
create index desk_pairing_attempts_fail_idx on public.desk_pairing_attempts (at) where not ok;

-- The ledger: one row per tx. payload is kept (90 days) only for rejected,
-- held, blocked and dropped txs.
create table public.desk_txs (
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null references public.gym_desks (id) on delete cascade,
  first_seq bigint not null,
  last_seq bigint not null,
  last_hash text not null,
  payload_hash text not null check (payload_hash ~ '^[0-9a-f]{64}$'),
  status text not null check (status in ('applied', 'rejected', 'held', 'blocked', 'dropped')),
  code text,
  blocked_by text,
  received_at timestamptz not null default now(),
  payload jsonb,
  primary key (gym_id, tx_id)
);
create index desk_txs_desk_seq_idx on public.desk_txs (desk_id, last_seq);
create index desk_txs_open_idx on public.desk_txs (gym_id, status)
  where status in ('held', 'blocked', 'rejected');
create index desk_txs_blocked_by_idx on public.desk_txs (gym_id, blocked_by) where status = 'blocked';

-- Row ids written by txs that are NOT applied (rejected, held, blocked): a
-- later tx that references one of them is blocked (R6).
create table public.desk_tx_rows (
  gym_id uuid not null references public.gyms (id) on delete cascade,
  row_id text not null,
  tx_id text not null,
  primary key (gym_id, row_id, tx_id)
);

create table public.desk_chain_events (
  id bigint generated always as identity primary key,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null references public.gym_desks (id) on delete cascade,
  at timestamptz not null default now(),
  kind text not null check (kind in ('gap', 'break', 'rollback', 'local_restore')),
  at_seq bigint not null,
  expected bigint not null,
  details jsonb not null default '{}'::jsonb
);
create index desk_chain_events_gym_idx on public.desk_chain_events (gym_id, at desc);

create table public.gym_alerts (
  id bigint generated always as identity primary key,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  at timestamptz not null default now(),
  kind text not null check (kind in (
    'void', 'refund', 'check_in_void', 'override', 'discount_over_limit',
    'extended', 'owner_pin_used', 'pin_lockout', 'cash_difference',
    'ops_gap', 'ops_break', 'ops_rollback', 'restore_from_local',
    'desk_conflict', 'late_ops', 'clock_wrong', 'desk_silent', 'desk_paired',
    'app_checkin_pending', 'app_checkin_far'
  )),
  staff_name text check (char_length(staff_name) <= 80),
  amount bigint,
  reason text check (char_length(reason) <= 200),
  -- ids and counters only, never personal data
  refs jsonb not null default '{}'::jsonb check (jsonb_typeof(refs) = 'object'),
  seen_at timestamptz
);
create index gym_alerts_gym_at_idx on public.gym_alerts (gym_id, at desc);

-- Never deleted while the gym exists: an old snapshot or USB copy must
-- always open (docs/designs/gym_desk.md §6.7).
create table private.gym_backup_keys (
  gym_id uuid not null references public.gyms (id) on delete cascade,
  key_id uuid not null default gen_random_uuid(),
  -- base64 of 32 random bytes
  key text not null default encode(extensions.gen_random_bytes(32), 'base64'),
  created_at timestamptz not null default now(),
  rotated_at timestamptz,
  primary key (gym_id, key_id)
);
create unique index gym_backup_keys_current_idx on private.gym_backup_keys (gym_id)
  where rotated_at is null;

create function private.gym_backup_keys_keep()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- Allowed only while the gym itself is being deleted (the FK cascade).
  if exists (select 1 from public.gyms g where g.id = old.gym_id) then
    raise exception 'backup keys are kept for as long as the gym exists' using errcode = '42501';
  end if;
  return old;
end;
$$;

create trigger gym_backup_keys_keep
  before delete on private.gym_backup_keys
  for each row execute function private.gym_backup_keys_keep();

-- Service role only. No row = allowed (the pilot).
create table public.gym_licenses (
  gym_id uuid primary key references public.gyms (id) on delete cascade,
  license text not null check (license in ('none', 'trial', 'perpetual')),
  trial_until timestamptz,
  cloud_until timestamptz,
  needs_full_upload boolean not null default false,
  updated_at timestamptz not null default now()
);

create table public.desk_push_limits (
  desk_id uuid not null references public.gym_desks (id) on delete cascade,
  minute timestamptz not null,
  calls int not null default 0,
  primary key (desk_id, minute)
);

alter table public.gym_desks enable row level security;
revoke all on table public.gym_desks from anon, authenticated;
alter table public.desk_gym_state enable row level security;
revoke all on table public.desk_gym_state from anon, authenticated;
alter table public.desk_pairings enable row level security;
revoke all on table public.desk_pairings from anon, authenticated;
alter table public.desk_pairing_attempts enable row level security;
revoke all on table public.desk_pairing_attempts from anon, authenticated;
alter table public.desk_txs enable row level security;
revoke all on table public.desk_txs from anon, authenticated;
alter table public.desk_tx_rows enable row level security;
revoke all on table public.desk_tx_rows from anon, authenticated;
alter table public.desk_chain_events enable row level security;
revoke all on table public.desk_chain_events from anon, authenticated;
alter table public.gym_alerts enable row level security;
revoke all on table public.gym_alerts from anon, authenticated;
alter table public.gym_licenses enable row level security;
revoke all on table public.gym_licenses from anon, authenticated;
alter table public.desk_push_limits enable row level security;
revoke all on table public.desk_push_limits from anon, authenticated;
alter table private.gym_backup_keys enable row level security;
revoke all on table private.gym_backup_keys from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Mirror tables: one per synced desk table (Appendix A). The desk columns
-- plus gym_id, desk_id (the writer), server_seq and received_at. The FKs
-- between them are composite (gym_id, x_id), the pattern of 0028, and
-- cascade so deleting a gym removes everything in one statement. staff_id is
-- deliberately not an FK (staff rows may arrive later).
-- ---------------------------------------------------------------------------

-- The one list of mirror tables. ord = an insert order that respects the FKs.
create function private.desk_tables()
returns table (name text, mutable boolean, ord int)
language sql
immutable
set search_path = ''
as $$
  select * from (values
    ('customers', true, 1),
    ('packages', true, 1),
    ('products', true, 1),
    ('desk_staff', true, 1),
    ('settings', true, 1),
    ('cash_session_events', false, 1),
    ('staff_events', false, 1),
    ('sales', false, 2),
    ('expenses', false, 2),
    ('subscriptions', false, 3),
    ('subscription_events', false, 4),
    ('payments', false, 4),
    ('check_ins', false, 4),
    ('check_in_voids', false, 5),
    ('sale_lines', false, 3),
    ('stock_moves', false, 3)
  ) as t (name, mutable, ord)
$$;

create table public.desk_customers (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  name text not null check (char_length(name) between 1 and 80),
  phone text check (char_length(phone) <= 20),
  gender text check (gender in ('m', 'f')),
  birth_year bigint check (birth_year between 1900 and 2100),
  photo_id text check (char_length(photo_id) <= 64),
  barcode text not null check (char_length(barcode) between 1 and 64),
  notes text check (char_length(notes) <= 500),
  azm_membership_id text check (char_length(azm_membership_id) <= 64),
  source text not null check (char_length(source) between 1 and 20),
  source_id text check (char_length(source_id) <= 64),
  archived_at bigint check (archived_at >= 0),
  anonymized_at bigint check (anonymized_at >= 0),
  updated_at bigint not null check (updated_at >= 0),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id)
);

create index desk_customers_seq_idx on public.desk_customers (gym_id, server_seq);

create table public.desk_packages (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  name text not null check (char_length(name) between 1 and 80),
  days bigint not null check (days between 1 and 3650),
  sessions bigint check (sessions between 1 and 100000),
  list_price bigint not null check (list_price between 0 and 50000000),
  max_freeze_days bigint not null default 30 check (max_freeze_days between 0 and 3650),
  "private" smallint not null check ("private" in (0, 1)),
  active smallint not null check (active in (0, 1)),
  updated_at bigint not null check (updated_at >= 0),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id)
);

create index desk_packages_seq_idx on public.desk_packages (gym_id, server_seq);

create table public.desk_products (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  name text not null check (char_length(name) between 1 and 80),
  barcode text check (char_length(barcode) <= 64),
  price bigint not null check (price between 0 and 50000000),
  cost bigint check (cost between 0 and 50000000),
  low_stock_level bigint check (low_stock_level between 0 and 1000000),
  active smallint not null check (active in (0, 1)),
  updated_at bigint not null check (updated_at >= 0),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id)
);

create index desk_products_seq_idx on public.desk_products (gym_id, server_seq);

create table public.desk_desk_staff (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  name text not null check (char_length(name) between 1 and 80),
  role text not null check (role in ('owner', 'staff')),
  permissions jsonb not null check (jsonb_typeof(permissions) = 'array'),
  active smallint not null check (active in (0, 1)),
  updated_at bigint not null check (updated_at >= 0),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id)
);

create index desk_desk_staff_seq_idx on public.desk_desk_staff (gym_id, server_seq);

create table public.desk_settings (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  time_zone text not null check (char_length(time_zone) between 1 and 64),
  discount_limit_pct bigint not null check (discount_limit_pct between 0 and 100),
  cash_diff_alert bigint not null check (cash_diff_alert between 0 and 1000000000),
  receipt_header text not null check (char_length(receipt_header) <= 200),
  wa_templates jsonb not null check (jsonb_typeof(wa_templates) = 'object'),
  updated_at bigint not null check (updated_at >= 0),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  check (id = 'gym')
);

create index desk_settings_seq_idx on public.desk_settings (gym_id, server_seq);

create table public.desk_cash_session_events (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  session_id text not null check (char_length(session_id) between 1 and 64),
  kind text not null check (kind in ('opened', 'closed')),
  "float" bigint check ("float" between 0 and 1000000000),
  counted bigint check (counted between 0 and 1000000000),
  expected bigint check (expected between -1000000000 and 1000000000),
  note text check (char_length(note) <= 500),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id)
);

create index desk_cash_session_events_seq_idx on public.desk_cash_session_events (gym_id, server_seq);

create table public.desk_staff_events (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  kind text not null check (kind in ('pin_lockout', 'owner_pin_used')),
  details jsonb not null check (jsonb_typeof(details) = 'object'),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id)
);

create index desk_staff_events_seq_idx on public.desk_staff_events (gym_id, server_seq);

create table public.desk_sales (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  customer_id text check (char_length(customer_id) <= 64),
  kind text not null check (kind in ('sale', 'sale_void')),
  void_of text check (char_length(void_of) <= 64),
  on_credit smallint not null check (on_credit in (0, 1)),
  cash_session_id text check (char_length(cash_session_id) <= 64),
  business_date date not null,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  foreign key (gym_id, customer_id) references public.desk_customers (gym_id, id) on delete cascade,
  foreign key (gym_id, void_of) references public.desk_sales (gym_id, id) on delete cascade
);

create index desk_sales_seq_idx on public.desk_sales (gym_id, server_seq);

create table public.desk_expenses (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  category text not null check (char_length(category) between 1 and 40),
  amount bigint not null check (amount between 1 and 1000000000),
  kind text not null check (kind in ('expense', 'expense_void')),
  void_of text check (char_length(void_of) <= 64),
  paid_from_drawer smallint not null check (paid_from_drawer in (0, 1)),
  note text check (char_length(note) <= 500),
  cash_session_id text check (char_length(cash_session_id) <= 64),
  business_date date not null,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  foreign key (gym_id, void_of) references public.desk_expenses (gym_id, id) on delete cascade
);

create index desk_expenses_seq_idx on public.desk_expenses (gym_id, server_seq);

create table public.desk_subscriptions (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  customer_id text not null check (char_length(customer_id) <= 64),
  package_id text not null check (char_length(package_id) <= 64),
  pkg_name text not null check (char_length(pkg_name) between 1 and 80),
  pkg_days bigint not null check (pkg_days between 1 and 3650),
  pkg_sessions bigint check (pkg_sessions between 1 and 100000),
  start_date date not null,
  list_price bigint not null check (list_price between 0 and 50000000),
  discount bigint not null check (discount between 0 and 50000000),
  agreed_price bigint not null check (agreed_price between 0 and 50000000),
  discount_approved_by text check (char_length(discount_approved_by) <= 64),
  coach_name text check (char_length(coach_name) <= 80),
  source text not null check (char_length(source) between 1 and 20),
  source_id text check (char_length(source_id) <= 64),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  check (discount <= list_price and agreed_price = list_price - discount),
  foreign key (gym_id, customer_id) references public.desk_customers (gym_id, id) on delete cascade,
  foreign key (gym_id, package_id) references public.desk_packages (gym_id, id) on delete cascade
);

create index desk_subscriptions_seq_idx on public.desk_subscriptions (gym_id, server_seq);

create table public.desk_subscription_events (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  subscription_id text not null check (char_length(subscription_id) <= 64),
  kind text not null check (kind in ('frozen', 'unfrozen', 'extended', 'voided')),
  on_date date not null,
  days bigint check (days between 1 and 3650),
  reason text check (char_length(reason) <= 200),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  foreign key (gym_id, subscription_id) references public.desk_subscriptions (gym_id, id) on delete cascade
);

create index desk_subscription_events_seq_idx on public.desk_subscription_events (gym_id, server_seq);

create table public.desk_payments (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  customer_id text check (char_length(customer_id) <= 64),
  kind text not null check (kind in ('payment', 'refund')),
  amount bigint not null check (amount between 1 and 50000000),
  method text not null check (method in ('cash', 'card', 'wallet', 'transfer')),
  subscription_id text check (char_length(subscription_id) <= 64),
  sale_id text check (char_length(sale_id) <= 64),
  refund_of text check (char_length(refund_of) <= 64),
  cash_session_id text check (char_length(cash_session_id) <= 64),
  business_date date not null,
  source text not null check (char_length(source) between 1 and 20),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  foreign key (gym_id, customer_id) references public.desk_customers (gym_id, id) on delete cascade,
  foreign key (gym_id, subscription_id) references public.desk_subscriptions (gym_id, id) on delete cascade,
  foreign key (gym_id, sale_id) references public.desk_sales (gym_id, id) on delete cascade,
  foreign key (gym_id, refund_of) references public.desk_payments (gym_id, id) on delete cascade
);

create index desk_payments_seq_idx on public.desk_payments (gym_id, server_seq);

create table public.desk_check_ins (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  customer_id text not null check (char_length(customer_id) <= 64),
  subscription_id text check (char_length(subscription_id) <= 64),
  "at" bigint not null check ("at" >= 0),
  result text not null check (result in ('ok', 'override', 'frozen', 'expired', 'no_sessions', 'none', 'not_started', 'unknown')),
  override_reason text check (char_length(override_reason) <= 200),
  cash_session_id text check (char_length(cash_session_id) <= 64),
  business_date date not null,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  foreign key (gym_id, customer_id) references public.desk_customers (gym_id, id) on delete cascade,
  foreign key (gym_id, subscription_id) references public.desk_subscriptions (gym_id, id) on delete cascade
);

create index desk_check_ins_seq_idx on public.desk_check_ins (gym_id, server_seq);

create table public.desk_check_in_voids (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  check_in_id text not null check (char_length(check_in_id) <= 64),
  reason text not null check (char_length(reason) between 1 and 200),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  foreign key (gym_id, check_in_id) references public.desk_check_ins (gym_id, id) on delete cascade
);

create index desk_check_in_voids_seq_idx on public.desk_check_in_voids (gym_id, server_seq);

create table public.desk_sale_lines (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  sale_id text not null check (char_length(sale_id) <= 64),
  product_id text not null check (char_length(product_id) <= 64),
  qty bigint not null check (qty between 1 and 1000000),
  unit_price bigint not null check (unit_price between 0 and 50000000),
  discount bigint not null check (discount between 0 and 50000000),
  agreed_price bigint not null check (agreed_price between 0 and 50000000),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  check (agreed_price = unit_price * qty - discount),
  foreign key (gym_id, sale_id) references public.desk_sales (gym_id, id) on delete cascade,
  foreign key (gym_id, product_id) references public.desk_products (gym_id, id) on delete cascade
);

create index desk_sale_lines_seq_idx on public.desk_sale_lines (gym_id, server_seq);

create table public.desk_stock_moves (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  product_id text not null check (char_length(product_id) <= 64),
  qty bigint not null check (qty between -1000000 and 1000000),
  kind text not null check (kind in ('sale', 'sale_void', 'purchase', 'adjust')),
  unit_cost bigint check (unit_cost between 0 and 50000000),
  sale_id text check (char_length(sale_id) <= 64),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  foreign key (gym_id, product_id) references public.desk_products (gym_id, id) on delete cascade,
  foreign key (gym_id, sale_id) references public.desk_sales (gym_id, id) on delete cascade
);

create index desk_stock_moves_seq_idx on public.desk_stock_moves (gym_id, server_seq);

-- RLS on every mirror, nothing granted to anon / authenticated.
alter table public.desk_customers enable row level security;
revoke all on table public.desk_customers from anon, authenticated;
alter table public.desk_packages enable row level security;
revoke all on table public.desk_packages from anon, authenticated;
alter table public.desk_products enable row level security;
revoke all on table public.desk_products from anon, authenticated;
alter table public.desk_desk_staff enable row level security;
revoke all on table public.desk_desk_staff from anon, authenticated;
alter table public.desk_settings enable row level security;
revoke all on table public.desk_settings from anon, authenticated;
alter table public.desk_cash_session_events enable row level security;
revoke all on table public.desk_cash_session_events from anon, authenticated;
alter table public.desk_staff_events enable row level security;
revoke all on table public.desk_staff_events from anon, authenticated;
alter table public.desk_sales enable row level security;
revoke all on table public.desk_sales from anon, authenticated;
alter table public.desk_expenses enable row level security;
revoke all on table public.desk_expenses from anon, authenticated;
alter table public.desk_subscriptions enable row level security;
revoke all on table public.desk_subscriptions from anon, authenticated;
alter table public.desk_subscription_events enable row level security;
revoke all on table public.desk_subscription_events from anon, authenticated;
alter table public.desk_payments enable row level security;
revoke all on table public.desk_payments from anon, authenticated;
alter table public.desk_check_ins enable row level security;
revoke all on table public.desk_check_ins from anon, authenticated;
alter table public.desk_check_in_voids enable row level security;
revoke all on table public.desk_check_in_voids from anon, authenticated;
alter table public.desk_sale_lines enable row level security;
revoke all on table public.desk_sale_lines from anon, authenticated;
alter table public.desk_stock_moves enable row level security;
revoke all on table public.desk_stock_moves from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Storage: private buckets, no policies. All access is through signed URLs
-- that desk_api creates (secret key). Snapshots up to 50 MB, photos 5 MB.
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
values
  ('desk-snapshots', 'desk-snapshots', false, 52428800),
  ('desk-photos', 'desk-photos', false, 5242880)
on conflict (id) do nothing;

-- ---------------------------------------------------------------------------
-- gym_activity: two new kinds, logged from the owner RPCs below
-- ---------------------------------------------------------------------------
alter table public.gym_activity drop constraint gym_activity_kind_check;
alter table public.gym_activity add constraint gym_activity_kind_check check (kind in (
  'member_added', 'member_ended', 'member_renamed',
  'member_permissions_changed', 'member_role_changed',
  'staff_access_changed',
  'captain_invited', 'captain_invite_resent', 'captain_invite_revoked',
  'captain_invite_declined', 'captain_joined',
  'plan_saved', 'plan_template_applied',
  'template_created', 'template_updated', 'template_deleted',
  'exercise_pictures_saved', 'exercise_video_set', 'exercise_video_removed',
  'invite_created', 'invite_revoked',
  'gym_settings_changed',
  'desk_pairing_created', 'desk_revoked'
));

-- ---------------------------------------------------------------------------
-- Small helpers (private: callable only from the definer functions)
-- ---------------------------------------------------------------------------

-- Same alphabet and unbiased sampling as private.generate_review_code, with a length.
create function private.generate_code(p_len int)
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  c_alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_code text := '';
  v_bytes bytea;
  v_byte int;
  i int;
begin
  while char_length(v_code) < p_len loop
    v_bytes := extensions.gen_random_bytes(16);
    for i in 0 .. 15 loop
      v_byte := get_byte(v_bytes, i);
      if v_byte < 248 and char_length(v_code) < p_len then
        v_code := v_code || substr(c_alphabet, (v_byte % 31) + 1, 1);
      end if;
    end loop;
  end loop;
  return v_code;
end;
$$;

-- Every write path for desk data takes this first (transaction-scoped).
create function private.lock_gym(p_gym_id uuid)
returns void
language sql
volatile
set search_path = ''
as $$
  select pg_advisory_xact_lock(hashtextextended('desk_gym:' || p_gym_id::text, 0))
$$;

create function private.desk_alert(
  p_gym uuid,
  p_kind text,
  p_staff_name text default null,
  p_amount bigint default null,
  p_reason text default null,
  p_refs jsonb default '{}'::jsonb
)
returns void
language sql
volatile
set search_path = ''
as $$
  insert into public.gym_alerts (gym_id, kind, staff_name, amount, reason, refs)
  values (p_gym, p_kind, left(p_staff_name, 80), p_amount, left(p_reason, 200),
          coalesce(jsonb_strip_nulls(p_refs), '{}'::jsonb))
$$;

-- Makes a new current backup key; the old current one is marked rotated.
-- Old keys are never deleted.
create function private.rotate_backup_key(p_gym_id uuid)
returns uuid
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_id uuid;
begin
  update private.gym_backup_keys
     set rotated_at = now()
   where gym_id = p_gym_id and rotated_at is null;
  insert into private.gym_backup_keys (gym_id) values (p_gym_id)
  returning key_id into v_id;
  return v_id;
end;
$$;

-- jsonb value of the keyring: [{key_id, key}], oldest first.
create function private.desk_keyring(p_gym_id uuid)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select coalesce(
    jsonb_agg(jsonb_build_object('key_id', k.key_id, 'key', k.key) order by k.created_at, k.key_id),
    '[]'::jsonb
  )
  from private.gym_backup_keys k
  where k.gym_id = p_gym_id
$$;

-- The tx as stored in the ledger: the received json without the hash_ok flags.
create function private.desk_tx_payload(p_tx jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'tx_id', p_tx->>'tx_id',
    'ops', coalesce(
      (select jsonb_agg(o.value - 'hash_ok' order by o.n)
         from jsonb_array_elements(p_tx->'ops') with ordinality as o(value, n)),
      '[]'::jsonb)
  )
$$;

-- Ids of the rows a tx creates (insert ops). An update changes a row that
-- already exists, so later txs do not have to wait for it.
create function private.desk_tx_row_ids(p_tx jsonb)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select coalesce(array_agg(distinct o.value->'row'->>'id'), '{}'::text[])
    from jsonb_array_elements(coalesce(p_tx->'ops', '[]'::jsonb)) as o(value)
   where jsonb_typeof(o.value->'row'->'id') = 'string'
     and o.value->>'action' = 'insert'
$$;

-- Ids a tx references through the FK columns of Appendix A.
create function private.desk_tx_refs(p_tx jsonb)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select coalesce(array_agg(distinct x.v), '{}'::text[])
    from jsonb_array_elements(coalesce(p_tx->'ops', '[]'::jsonb)) as o(value),
         unnest(array['customer_id', 'package_id', 'subscription_id', 'sale_id',
                      'product_id', 'check_in_id', 'refund_of', 'void_of']) as k(name),
         lateral (select o.value->'row'->>k.name as v) as x
   where jsonb_typeof(o.value->'row'->k.name) = 'string'
$$;

-- R6: the tx (not applied) that a tx depends on, or null.
create function private.desk_blocker(p_gym uuid, p_tx_id text, p_tx jsonb)
returns text
language sql
stable
set search_path = ''
as $$
  select r.tx_id
    from public.desk_tx_rows r
   where r.gym_id = p_gym
     and r.tx_id <> p_tx_id
     and r.row_id = any (private.desk_tx_refs(p_tx))
   order by r.tx_id
   limit 1
$$;

-- desk_staff.permissions, settings.wa_templates and staff_events.details are
-- JSON text on the desk and jsonb here.
create function private.desk_normalize_row(p_table text, p_row jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_col text;
begin
  if jsonb_typeof(p_row) is distinct from 'object' then
    raise exception 'a row must be an object' using errcode = '22023';
  end if;
  v_col := case p_table
    when 'desk_staff' then 'permissions'
    when 'settings' then 'wa_templates'
    when 'staff_events' then 'details'
  end;
  if v_col is not null and jsonb_typeof(p_row->v_col) = 'string' then
    -- invalid JSON text raises 22P02
    p_row := p_row || jsonb_build_object(v_col, (p_row->>v_col)::jsonb);
  end if;
  return p_row;
end;
$$;

-- Alerts that come from rows (Appendix C). ids only in refs.
create function private.desk_row_alerts(p_gym uuid, p_table text, p_row jsonb)
returns void
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_staff text;
  v_refs jsonb := jsonb_build_object('id', p_row->>'id');
  v_limit bigint;
  v_thr bigint;
  v_disc bigint;
  v_base bigint;
  v_diff bigint;
begin
  select s.name into v_staff
    from public.desk_desk_staff s
   where s.gym_id = p_gym and s.id = p_row->>'staff_id';

  if p_table = 'subscription_events' then
    if p_row->>'kind' = 'voided' then
      perform private.desk_alert(p_gym, 'void', v_staff, null, p_row->>'reason',
        v_refs || jsonb_build_object('subscription_id', p_row->>'subscription_id'));
    elsif p_row->>'kind' = 'extended' then
      perform private.desk_alert(p_gym, 'extended', v_staff, (p_row->>'days')::bigint,
        p_row->>'reason', v_refs || jsonb_build_object('subscription_id', p_row->>'subscription_id'));
    end if;
  elsif p_table = 'sales' then
    if p_row->>'kind' = 'sale_void' then
      perform private.desk_alert(p_gym, 'void', v_staff, null, null,
        v_refs || jsonb_build_object('void_of', p_row->>'void_of'));
    end if;
  elsif p_table = 'expenses' then
    if p_row->>'kind' = 'expense_void' then
      perform private.desk_alert(p_gym, 'void', v_staff, (p_row->>'amount')::bigint, p_row->>'note',
        v_refs || jsonb_build_object('void_of', p_row->>'void_of'));
    end if;
  elsif p_table = 'payments' then
    if p_row->>'kind' = 'refund' then
      perform private.desk_alert(p_gym, 'refund', v_staff, (p_row->>'amount')::bigint, null,
        v_refs || jsonb_build_object('refund_of', p_row->>'refund_of'));
    end if;
  elsif p_table = 'check_in_voids' then
    perform private.desk_alert(p_gym, 'check_in_void', v_staff, null, p_row->>'reason',
      v_refs || jsonb_build_object('check_in_id', p_row->>'check_in_id'));
  elsif p_table = 'check_ins' then
    if p_row->>'result' = 'override' then
      perform private.desk_alert(p_gym, 'override', v_staff, null, p_row->>'override_reason', v_refs);
    end if;
  elsif p_table in ('subscriptions', 'sale_lines') then
    v_disc := (p_row->>'discount')::bigint;
    if v_disc > 0 then
      select s.discount_limit_pct into v_limit
        from public.desk_settings s where s.gym_id = p_gym and s.id = 'gym';
      v_base := case p_table
        when 'subscriptions' then (p_row->>'list_price')::bigint
        else (p_row->>'unit_price')::bigint * (p_row->>'qty')::bigint
      end;
      if (p_table = 'subscriptions' and p_row->>'discount_approved_by' is not null)
         or (v_limit is not null and v_disc * 100 > v_base * v_limit) then
        perform private.desk_alert(p_gym, 'discount_over_limit', v_staff, v_disc, null,
          v_refs || jsonb_build_object('approved_by', p_row->>'discount_approved_by'));
      end if;
    end if;
  elsif p_table = 'staff_events' then
    if p_row->>'kind' = 'owner_pin_used' then
      perform private.desk_alert(p_gym, 'owner_pin_used', v_staff, null,
        coalesce(p_row#>>'{details,unlocked}', p_row#>>'{details,permission}', p_row#>>'{details,what}'),
        v_refs);
    elsif p_row->>'kind' = 'pin_lockout' then
      perform private.desk_alert(p_gym, 'pin_lockout', v_staff, null, null, v_refs);
    end if;
  elsif p_table = 'cash_session_events' then
    if p_row->>'kind' = 'closed' and p_row->>'counted' is not null and p_row->>'expected' is not null then
      v_diff := (p_row->>'counted')::bigint - (p_row->>'expected')::bigint;
      select s.cash_diff_alert into v_thr
        from public.desk_settings s where s.gym_id = p_gym and s.id = 'gym';
      if abs(v_diff) > coalesce(v_thr, 0) then
        perform private.desk_alert(p_gym, 'cash_difference', v_staff, v_diff, null,
          v_refs || jsonb_build_object('session_id', p_row->>'session_id'));
      end if;
    end if;
  end if;
end;
$$;

-- Writes every op of one tx (all or nothing is the caller's sub-block).
create function private.desk_apply_tx(p_gym uuid, p_desk uuid, p_tx jsonb)
returns void
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_op jsonb;
  v_table text;
  v_action text;
  v_mut boolean;
  v_mirror text;
  v_row jsonb;
  v_seq bigint;
  v_set text;
  v_n bigint;
begin
  insert into public.desk_gym_state (gym_id) values (p_gym) on conflict do nothing;

  for v_op in
    select o.value from jsonb_array_elements(p_tx->'ops') with ordinality as o(value, n) order by o.n
  loop
    v_table := v_op->>'table';
    v_action := coalesce(v_op->>'action', '');
    select t.mutable into v_mut from private.desk_tables() t where t.name = v_table;
    if not found or v_action not in ('insert', 'update') or (v_action = 'update' and not v_mut) then
      raise exception 'action not allowed' using errcode = '42501';
    end if;
    v_mirror := 'desk_' || v_table;
    v_row := private.desk_normalize_row(v_table, v_op->'row');

    update public.desk_gym_state set server_seq = server_seq + 1
     where gym_id = p_gym
    returning server_seq into v_seq;

    v_row := v_row || jsonb_build_object(
      'gym_id', p_gym, 'desk_id', p_desk, 'server_seq', v_seq, 'received_at', now());

    if v_action = 'insert' then
      execute format(
        'insert into public.%I select * from jsonb_populate_record(null::public.%I, $1)',
        v_mirror, v_mirror) using v_row;
    else
      select string_agg(format('%I = r.%I', a.attname, a.attname), ', ' order by a.attnum)
        into v_set
        from pg_attribute a
       where a.attrelid = format('public.%I', v_mirror)::regclass
         and a.attnum > 0 and not a.attisdropped
         and a.attname not in ('gym_id', 'id');
      execute format(
        'update public.%I t set %s from jsonb_populate_record(null::public.%I, $1) r '
        'where t.gym_id = $2 and t.id = $3',
        v_mirror, v_set, v_mirror) using v_row, p_gym, v_row->>'id';
      get diagnostics v_n = row_count;
      if v_n = 0 then
        raise exception 'unknown row' using errcode = 'P0002';
      end if;
    end if;

    perform private.desk_row_alerts(p_gym, v_table, v_row);
  end loop;
end;
$$;

-- Applies a tx in its own sub-block. Returns null on success, or the rejected
-- code (Appendix B). Nothing from a failed tx stays (rows, counter, alerts).
create function private.desk_try_apply(p_gym uuid, p_desk uuid, p_tx jsonb)
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_state text;
begin
  begin
    perform private.desk_apply_tx(p_gym, p_desk, p_tx);
    return null;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state = '23503' then
      return 'unknown_ref';
    elsif v_state in ('23505', '23502') then
      return 'bad_shape';
    elsif v_state in ('23514', '22P02', '22003', '22007', '22008', '22023', '22P05', '22021') then
      return 'bad_type';
    elsif v_state = 'P0002' then
      return 'unknown_row';
    elsif v_state = '42501' then
      return 'action_not_allowed';
    end if;
    -- The sqlstate only: the message may hold row data.
    raise warning 'desk apply failed (sqlstate %)', v_state;
    return 'rule_failed:apply';
  end;
end;
$$;

-- The ledger row of a tx just received (insert, or update in place on a
-- resend / release of a held tx).
create function private.desk_ledger_put(
  p_gym uuid, p_desk uuid, p_tx jsonb, p_status text, p_code text, p_blocked_by text
)
returns void
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_ops jsonb := coalesce(p_tx->'ops', '[]'::jsonb);
  v_n int := jsonb_array_length(coalesce(p_tx->'ops', '[]'::jsonb));
begin
  insert into public.desk_txs
    (tx_id, gym_id, desk_id, first_seq, last_seq, last_hash, payload_hash, status, code, blocked_by, payload)
  values (
    p_tx->>'tx_id', p_gym, p_desk,
    coalesce((v_ops->0->>'seq')::bigint, 0),
    coalesce((v_ops->(v_n - 1)->>'seq')::bigint, 0),
    coalesce(v_ops->(v_n - 1)->>'hash', repeat('0', 64)),
    p_tx->>'payload_hash', p_status, p_code, p_blocked_by,
    case when p_status = 'applied' then null else private.desk_tx_payload(p_tx) end
  )
  on conflict (gym_id, tx_id) do update
    set status = excluded.status,
        code = excluded.code,
        blocked_by = excluded.blocked_by,
        payload = excluded.payload;
end;
$$;

create function private.desk_rows_add(p_gym uuid, p_tx jsonb)
returns void
language sql
volatile
set search_path = ''
as $$
  insert into public.desk_tx_rows (gym_id, row_id, tx_id)
  select p_gym, id, p_tx->>'tx_id' from unnest(private.desk_tx_row_ids(p_tx)) as id
  on conflict do nothing
$$;

-- R6: after tx p_tx_id was applied, apply the txs that were blocked by it,
-- oldest first (their own dependents follow). Returns the applied tx ids.
create function private.desk_unblock(p_gym uuid, p_tx_id text)
returns text[]
language plpgsql
volatile
set search_path = ''
as $$
declare
  r record;
  v_by text;
  v_code text;
  v_done text[] := '{}'::text[];
begin
  for r in
    select t.tx_id, t.desk_id, t.payload
      from public.desk_txs t
     where t.gym_id = p_gym and t.status = 'blocked' and t.blocked_by = p_tx_id
     order by t.received_at, t.tx_id
  loop
    if r.payload is null then
      update public.desk_txs
         set status = 'rejected', code = 'rule_failed:payload_purged', blocked_by = null
       where gym_id = p_gym and tx_id = r.tx_id;
      continue;
    end if;
    v_by := private.desk_blocker(p_gym, r.tx_id, r.payload);
    if v_by is not null then
      update public.desk_txs set blocked_by = v_by where gym_id = p_gym and tx_id = r.tx_id;
      continue;
    end if;
    v_code := private.desk_try_apply(p_gym, r.desk_id, r.payload);
    if v_code is null then
      update public.desk_txs
         set status = 'applied', code = null, blocked_by = null, payload = null
       where gym_id = p_gym and tx_id = r.tx_id;
      delete from public.desk_tx_rows where gym_id = p_gym and tx_id = r.tx_id;
      v_done := v_done || r.tx_id || private.desk_unblock(p_gym, r.tx_id);
    else
      update public.desk_txs
         set status = 'rejected', code = v_code, blocked_by = null
       where gym_id = p_gym and tx_id = r.tx_id;
    end if;
  end loop;
  return v_done;
end;
$$;

revoke all on function
  private.gym_backup_keys_keep(), private.desk_tables(), private.generate_code(int),
  private.lock_gym(uuid), private.desk_alert(uuid, text, text, bigint, text, jsonb),
  private.rotate_backup_key(uuid), private.desk_keyring(uuid), private.desk_tx_payload(jsonb),
  private.desk_tx_row_ids(jsonb), private.desk_tx_refs(jsonb),
  private.desk_blocker(uuid, text, jsonb), private.desk_normalize_row(text, jsonb),
  private.desk_row_alerts(uuid, text, jsonb), private.desk_apply_tx(uuid, uuid, jsonb),
  private.desk_try_apply(uuid, uuid, jsonb),
  private.desk_ledger_put(uuid, uuid, jsonb, text, text, text),
  private.desk_rows_add(uuid, jsonb), private.desk_unblock(uuid, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Owner RPCs (dashboard): the owner check is inside every function
-- ---------------------------------------------------------------------------

-- Starts pairing: a single-use 8-character code, valid 10 minutes. Older
-- unused codes of the gym stop working.
create function public.desk_pairing_create(p_gym_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text;
  v_expires timestamptz;
  v_try int := 0;
begin
  if p_gym_id is null or auth.uid() is null or not private.i_own(p_gym_id) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  perform private.lock_gym(p_gym_id);

  delete from public.desk_pairings where gym_id = p_gym_id and used_at is null;

  loop
    v_try := v_try + 1;
    v_code := private.generate_code(8);
    begin
      insert into public.desk_pairings (gym_id, code_hmac, created_by)
      values (p_gym_id, private.review_code_hmac(v_code), auth.uid())
      returning expires_at into v_expires;
      exit;
    exception when unique_violation then
      if v_try >= 5 then
        raise;
      end if;
    end;
  end loop;

  perform private.log_activity(p_gym_id, 'desk_pairing_created', null, '{}'::jsonb);
  return jsonb_build_object('code', v_code, 'expires_at', v_expires);
end;
$$;

-- "This PC was stolen or lost": the key dies at once, the backup key rotates.
create function public.desk_revoke(p_gym_id uuid, p_desk_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if p_gym_id is null or auth.uid() is null or not private.i_own(p_gym_id) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  perform private.lock_gym(p_gym_id);

  update public.gym_desks
     set status = 'revoked', revoked_at = now()
   where id = p_desk_id and gym_id = p_gym_id and status <> 'revoked'
  returning id into v_id;
  if v_id is null then
    raise exception 'unknown desk' using errcode = 'P0002';
  end if;

  perform private.rotate_backup_key(p_gym_id);
  perform private.log_activity(p_gym_id, 'desk_revoked', null, jsonb_build_object('desk_id', p_desk_id));
end;
$$;

-- The gym's desks (never the key hash) with what is waiting for the owner.
create function public.gym_desk_status(p_gym_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym_id is null or auth.uid() is null or not private.i_own(p_gym_id) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', d.id,
      'device_name', d.device_name,
      'status', d.status,
      'paired_at', d.paired_at,
      'retired_at', d.retired_at,
      'revoked_at', d.revoked_at,
      'last_seen_at', d.last_seen_at,
      'chain_seq', d.chain_seq,
      'held', (select count(*) from public.desk_txs t where t.desk_id = d.id and t.status = 'held'),
      'rejected', (select count(*) from public.desk_txs t where t.desk_id = d.id and t.status = 'rejected'),
      'blocked', (select count(*) from public.desk_txs t where t.desk_id = d.id and t.status = 'blocked')
    ) order by d.paired_at desc)
    from public.gym_desks d
    where d.gym_id = p_gym_id
  ), '[]'::jsonb);
end;
$$;

-- Records from a retired PC, waiting for the owner: a summary only.
create function public.desk_held_txs(p_gym_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym_id is null or auth.uid() is null or not private.i_own(p_gym_id) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(s.x order by s.received_at, s.tx_id)
    from (
      select
        t.received_at,
        t.tx_id,
        jsonb_build_object(
          'tx_id', t.tx_id,
          'device_name', d.device_name,
          'received_at', t.received_at,
          'ops', jsonb_array_length(coalesce(t.payload->'ops', '[]'::jsonb)),
          'tables', (
            select coalesce(jsonb_object_agg(g.k, g.n), '{}'::jsonb)
              from (
                select o.value->>'table' as k, count(*) as n
                  from jsonb_array_elements(coalesce(t.payload->'ops', '[]'::jsonb)) as o(value)
                 group by 1
              ) g
          ),
          'payment_total', (
            select coalesce(sum((o.value->'row'->>'amount')::bigint), 0)
              from jsonb_array_elements(coalesce(t.payload->'ops', '[]'::jsonb)) as o(value)
             where o.value->>'table' = 'payments'
               and o.value->'row'->>'kind' = 'payment'
               and o.value->'row'->>'amount' ~ '^[0-9]{1,12}$'
          )
        ) as x
      from public.desk_txs t
      join public.gym_desks d on d.id = t.desk_id
      where t.gym_id = p_gym_id and t.status = 'held'
    ) s
  ), '[]'::jsonb);
end;
$$;

-- Accept = apply the held tx (as its original desk); reject = dropped.
-- Returns the new status.
create function public.desk_held_decide(p_tx_id text, p_accept boolean)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_t public.desk_txs;
  v_code text;
begin
  if p_tx_id is null or auth.uid() is null or p_accept is null then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select t.gym_id into v_gym
    from public.desk_txs t
   where t.tx_id = p_tx_id and private.i_own(t.gym_id)
   limit 1;
  if v_gym is null then
    raise exception 'not allowed' using errcode = '42501';
  end if;

  perform private.lock_gym(v_gym);
  select * into v_t from public.desk_txs t where t.gym_id = v_gym and t.tx_id = p_tx_id for update;
  if v_t.status <> 'held' then
    return v_t.status;
  end if;

  if not p_accept then
    update public.desk_txs set status = 'dropped', blocked_by = null
     where gym_id = v_gym and tx_id = p_tx_id;
    delete from public.desk_tx_rows where gym_id = v_gym and tx_id = p_tx_id;
    -- what was waiting for these rows can never apply
    update public.desk_txs
       set status = 'rejected', code = 'unknown_ref', blocked_by = null
     where gym_id = v_gym and status = 'blocked' and blocked_by = p_tx_id;
    return 'dropped';
  end if;

  if v_t.payload is null then
    raise exception 'payload purged' using errcode = 'P0002';
  end if;
  v_code := coalesce(v_t.code, private.desk_try_apply(v_gym, v_t.desk_id, v_t.payload));
  if v_code is not null then
    update public.desk_txs set status = 'rejected', code = v_code, blocked_by = null
     where gym_id = v_gym and tx_id = p_tx_id;
    return 'rejected';
  end if;

  update public.desk_txs set status = 'applied', code = null, blocked_by = null, payload = null
   where gym_id = v_gym and tx_id = p_tx_id;
  delete from public.desk_tx_rows where gym_id = v_gym and tx_id = p_tx_id;
  perform private.desk_unblock(v_gym, p_tx_id);
  return 'applied';
end;
$$;

-- ---------------------------------------------------------------------------
-- desk_api side (secret key only)
-- ---------------------------------------------------------------------------

-- Backup keys of a gym (0006 pattern: definer function, service role only).
create function public.desk_backup_keys(p_gym_id uuid)
returns table (key_id uuid, key text, created_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select k.key_id, k.key, k.created_at
    from private.gym_backup_keys k
   where k.gym_id = p_gym_id
   order by k.created_at, k.key_id
$$;

-- Pairs a PC. {result: ok | code_unknown | code_expired | code_used |
-- throttled | bad_request, ...}. Only failures count toward the throttle
-- (10 per IP hash and hour, 500 in total), and a throttled call records nothing.
create function public.desk_pair(p_code text, p_device_name text, p_ip text, p_key_hash text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip text := private.hash_ip(coalesce(nullif(left(p_ip, 64), ''), 'unknown'));
  v_name text := btrim(coalesce(p_device_name, ''));
  v_code text := regexp_replace(btrim(coalesce(p_code, '')), '[[:space:]-]', '', 'g');
  v_p public.desk_pairings;
  v_desk uuid;
  v_gym_name text;
begin
  if char_length(v_code) <> 8 or v_name = '' or char_length(v_name) > 80
     or p_key_hash is null or p_key_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('result', 'bad_request');
  end if;

  -- One pairing at a time: the counters below stay exact.
  perform pg_advisory_xact_lock(hashtextextended('desk_pair', 0));

  if (select count(*) from public.desk_pairing_attempts
       where ip_hash = v_ip and not ok and at > now() - interval '1 hour') >= 10
     or (select count(*) from public.desk_pairing_attempts
          where not ok and at > now() - interval '1 hour') >= 500 then
    return jsonb_build_object('result', 'throttled');
  end if;

  select * into v_p from public.desk_pairings where code_hmac = private.review_code_hmac(v_code);
  if not found then
    insert into public.desk_pairing_attempts (ip_hash, ok) values (v_ip, false);
    return jsonb_build_object('result', 'code_unknown');
  end if;
  if v_p.used_at is not null then
    insert into public.desk_pairing_attempts (ip_hash, ok) values (v_ip, false);
    return jsonb_build_object('result', 'code_used');
  end if;
  if v_p.expires_at <= now() then
    insert into public.desk_pairing_attempts (ip_hash, ok) values (v_ip, false);
    return jsonb_build_object('result', 'code_expired');
  end if;
  insert into public.desk_pairing_attempts (ip_hash, ok) values (v_ip, true);

  -- Under the lock on the gym: retire the active desk, rotate the key, add the new desk.
  perform private.lock_gym(v_p.gym_id);

  update public.gym_desks
     set status = 'retired', retired_at = now()
   where gym_id = v_p.gym_id and status = 'active';
  perform private.rotate_backup_key(v_p.gym_id);

  insert into public.gym_desks (gym_id, device_name, key_hash)
  values (v_p.gym_id, v_name, p_key_hash)
  returning id into v_desk;
  insert into public.desk_gym_state (gym_id) values (v_p.gym_id) on conflict do nothing;

  update public.desk_pairings set used_at = now(), desk_id = v_desk where id = v_p.id;
  perform private.desk_alert(v_p.gym_id, 'desk_paired', null, null, v_name,
    jsonb_build_object('desk_id', v_desk));

  select g.name into v_gym_name from public.gyms g where g.id = v_p.gym_id;
  return jsonb_build_object(
    'result', 'ok',
    'desk_id', v_desk,
    'gym_id', v_p.gym_id,
    'gym_name', v_gym_name,
    'keys', private.desk_keyring(v_p.gym_id),
    'has_snapshot', exists (
      select 1 from storage.objects o
       where o.bucket_id = 'desk-snapshots' and o.name like v_p.gym_id::text || '/%'
    )
  );
end;
$$;

-- {desk_id, gym_id, status, retired_at} for a desk key hash, or null.
create function public.desk_auth(p_key_hash text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_d public.gym_desks;
begin
  if p_key_hash is null or p_key_hash !~ '^[0-9a-f]{64}$' then
    return null;
  end if;
  select * into v_d from public.gym_desks where key_hash = p_key_hash;
  if not found then
    return null;
  end if;
  if v_d.status <> 'revoked'
     and (v_d.last_seen_at is null or v_d.last_seen_at < now() - interval '30 seconds') then
    update public.gym_desks set last_seen_at = now() where id = v_d.id;
  end if;
  return jsonb_build_object(
    'desk_id', v_d.id, 'gym_id', v_d.gym_id, 'status', v_d.status, 'retired_at', v_d.retired_at);
end;
$$;

-- What the desk needs to know. Backup keys only for the active desk.
create function public.desk_status(p_desk_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_d public.gym_desks;
  v_l public.gym_licenses;
begin
  select * into v_d from public.gym_desks where id = p_desk_id;
  if not found then
    raise exception 'unknown desk' using errcode = '28000';
  end if;
  select * into v_l from public.gym_licenses where gym_id = v_d.gym_id;
  return jsonb_build_object(
    'desk_state', v_d.status,
    'license', v_l.license,
    'cloud_until', v_l.cloud_until,
    'needs_full_upload', coalesce(v_l.needs_full_upload, false),
    'keys', case when v_d.status = 'active' then private.desk_keyring(v_d.gym_id) else '[]'::jsonb end,
    'server_time', (extract(epoch from clock_timestamp()) * 1000)::bigint,
    'unseen_alerts', (select count(*) from public.gym_alerts a
                       where a.gym_id = v_d.gym_id and a.seen_at is null)
  );
end;
$$;

-- More than 30 push calls in the current minute -> false.
create function public.desk_rate_check(p_desk_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_calls int;
begin
  insert into public.desk_push_limits (desk_id, minute, calls)
  values (p_desk_id, date_trunc('minute', now()), 1)
  on conflict (desk_id, minute) do update set calls = public.desk_push_limits.calls + 1
  returning calls into v_calls;
  delete from public.desk_push_limits
   where desk_id = p_desk_id and minute < now() - interval '1 hour';
  return v_calls <= 30;
end;
$$;

-- Rows of the desk's gym after a cursor, in server_seq order.
create function public.desk_pull(p_desk_id uuid, p_after bigint, p_include_own boolean, p_limit int)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_sql text;
  v_rows jsonb;
  v_through bigint;
  v_after bigint := greatest(coalesce(p_after, 0), 0);
  v_limit int := greatest(1, least(coalesce(p_limit, 1000), 1000));
begin
  select d.gym_id into v_gym from public.gym_desks d where d.id = p_desk_id and d.status = 'active';
  if not found then
    raise exception 'desk is not active' using errcode = '28000';
  end if;

  select string_agg(
           format('select %L::text as tbl, to_jsonb(t) as r, t.server_seq as seq, t.desk_id as did '
                  'from public.%I t where t.gym_id = $1 and t.server_seq > $2',
                  m.name, 'desk_' || m.name),
           ' union all ' order by m.ord, m.name)
    into v_sql
    from private.desk_tables() m;

  v_sql :=
    'with c as (' || v_sql || '), '
    'w as (select * from c order by seq limit $3) '
    'select coalesce(jsonb_agg(jsonb_build_object(''table'', tbl, ''row'', '
    'r - ''gym_id'' - ''desk_id'' - ''received_at'') order by seq) '
    'filter (where $5 or did <> $4), ''[]''::jsonb), coalesce(max(seq), $2) from w';

  execute v_sql into v_rows, v_through
    using v_gym, v_after, v_limit, p_desk_id, coalesce(p_include_own, false);
  return jsonb_build_object('rows', v_rows, 'through', v_through);
end;
$$;

-- ---------------------------------------------------------------------------
-- Push: desk_apply_batch (docs/designs/gym_desk.md §6.5, rules R2-R6, R8)
--   p_batch = {client_time, local_restore: null | {at, copy_seq},
--              txs: [{tx_id, resend, payload_hash, invalid_code,
--                     ops: [{seq, prev_hash, hash, hash_ok, table, action, row}]}]}
--   The Edge Function has already authenticated the key, validated shapes and
--   recomputed the hashes. Returns {chain_seq, results, extra}.
-- ---------------------------------------------------------------------------
create function public.desk_apply_batch(p_desk_id uuid, p_batch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_desk public.gym_desks;
  v_tx jsonb;
  v_op jsonb;
  v_txid text;
  v_phash text;
  v_resend boolean;
  v_inv text;
  v_restore boolean := jsonb_typeof(p_batch->'local_restore') = 'object';
  v_chain_seq bigint;
  v_chain_hash text;
  v_seq bigint;
  v_expected bigint;
  v_kind text;
  v_kinds text[];
  v_led public.desk_txs;
  v_has_led boolean;
  v_status text;
  v_code text;
  v_by text;
  v_mode text;
  v_payload jsonb;
  v_res jsonb;
  v_results jsonb := '[]'::jsonb;
  v_extra jsonb := '[]'::jsonb;
  v_unblocked text[];
  v_held_n int := 0;
  v_max_created numeric;
  v_c numeric;
  v_now_ms numeric;
  v_off numeric;
  v_skew numeric;
begin
  select d.gym_id into v_gym from public.gym_desks d where d.id = p_desk_id;
  if not found then
    raise exception 'unknown desk' using errcode = '28000';
  end if;
  perform private.lock_gym(v_gym);
  select * into v_desk from public.gym_desks where id = p_desk_id for update;
  if v_desk.status not in ('active', 'retired') then
    raise exception 'desk is not allowed to push' using errcode = '28000';
  end if;
  insert into public.desk_gym_state (gym_id) values (v_gym) on conflict do nothing;

  v_chain_seq := v_desk.chain_seq;
  v_chain_hash := v_desk.chain_hash;

  for v_tx in select t.value from jsonb_array_elements(coalesce(p_batch->'txs', '[]'::jsonb)) as t(value)
  loop
    v_txid := v_tx->>'tx_id';
    v_phash := v_tx->>'payload_hash';
    v_resend := coalesce((v_tx->>'resend')::boolean, false);
    v_inv := nullif(v_tx->>'invalid_code', '');
    v_payload := private.desk_tx_payload(v_tx);
    v_kinds := '{}'::text[];
    v_status := null;
    v_code := null;
    v_by := null;
    v_mode := null;

    select max(case when jsonb_typeof(o.value->'row'->'created_at') = 'number'
                    then (o.value->'row'->>'created_at')::numeric end)
      into v_c
      from jsonb_array_elements(coalesce(v_tx->'ops', '[]'::jsonb)) as o(value);
    if v_c is not null and (v_max_created is null or v_c > v_max_created) then
      v_max_created := v_c;
    end if;

    -- R2: the chain counts what the desk sent, except resends (already counted).
    if not v_resend then
      for v_op in
        select o.value from jsonb_array_elements(coalesce(v_tx->'ops', '[]'::jsonb)) with ordinality as o(value, n)
         order by o.n
      loop
        v_seq := (v_op->>'seq')::bigint;
        v_expected := v_chain_seq + 1;
        v_kind := null;
        if v_seq > v_expected then
          v_kind := 'gap';
        elsif v_seq <= v_chain_seq then
          v_kind := case when v_restore then 'local_restore' else 'rollback' end;
        elsif (v_op->>'prev_hash') is distinct from v_chain_hash
              or coalesce((v_op->>'hash_ok')::boolean, false) is not true then
          v_kind := 'break';
        end if;
        if v_kind is not null and not (v_kind = any (v_kinds)) then
          v_kinds := v_kinds || v_kind;
          insert into public.desk_chain_events (gym_id, desk_id, kind, at_seq, expected, details)
          values (v_gym, p_desk_id, v_kind, v_seq, v_expected, jsonb_build_object('tx_id', v_txid));
          perform private.desk_alert(
            v_gym,
            case v_kind
              when 'gap' then 'ops_gap'
              when 'break' then 'ops_break'
              when 'rollback' then 'ops_rollback'
              else 'restore_from_local'
            end,
            null, null, null,
            jsonb_build_object('desk_id', p_desk_id, 'tx_id', v_txid, 'seq', v_seq, 'expected', v_expected));
        end if;
        -- re-anchor to the incoming op; never refuse a tx because of the chain
        v_chain_seq := v_seq;
        v_chain_hash := v_op->>'hash';
      end loop;
    end if;

    -- R3: idempotency
    select * into v_led from public.desk_txs where gym_id = v_gym and tx_id = v_txid;
    v_has_led := found;
    if v_has_led then
      if v_led.payload_hash <> v_phash then
        v_status := 'conflict';
        perform private.desk_alert(v_gym, 'desk_conflict', null, null, null,
          jsonb_build_object('desk_id', p_desk_id, 'tx_id', v_txid));
      elsif v_led.status = 'held' and v_desk.status = 'active' then
        v_mode := 'go';
      elsif v_led.status = 'rejected' and v_resend then
        v_mode := 'go';
      else
        v_status := 'duplicate';
      end if;
    else
      v_mode := 'go';
    end if;

    if v_mode is not null then
      if v_desk.status = 'retired' then
        -- R8: a retired desk's txs are held for the owner
        v_status := 'held';
        perform private.desk_ledger_put(v_gym, p_desk_id, v_tx, 'held', v_inv, null);
        perform private.desk_rows_add(v_gym, v_tx);
        v_held_n := v_held_n + 1;
      elsif v_inv is not null then
        v_status := 'rejected';
        v_code := v_inv;
        perform private.desk_ledger_put(v_gym, p_desk_id, v_tx, 'rejected', v_code, null);
        perform private.desk_rows_add(v_gym, v_tx);
      else
        v_by := private.desk_blocker(v_gym, v_txid, v_payload);
        if v_by is not null then
          -- R6
          v_status := 'blocked';
          perform private.desk_ledger_put(v_gym, p_desk_id, v_tx, 'blocked', null, v_by);
          perform private.desk_rows_add(v_gym, v_tx);
        else
          v_code := private.desk_try_apply(v_gym, p_desk_id, v_payload);
          if v_code is null then
            v_status := 'applied';
            perform private.desk_ledger_put(v_gym, p_desk_id, v_tx, 'applied', null, null);
            delete from public.desk_tx_rows where gym_id = v_gym and tx_id = v_txid;
            v_unblocked := private.desk_unblock(v_gym, v_txid);
            if coalesce(array_length(v_unblocked, 1), 0) > 0 then
              v_extra := v_extra || to_jsonb(v_unblocked);
            end if;
          else
            v_status := 'rejected';
            perform private.desk_ledger_put(v_gym, p_desk_id, v_tx, 'rejected', v_code, null);
            perform private.desk_rows_add(v_gym, v_tx);
          end if;
        end if;
      end if;
    end if;

    v_res := jsonb_build_object('tx_id', v_txid, 'status', v_status);
    if v_status = 'rejected' and v_code is not null then
      v_res := v_res || jsonb_build_object('code', v_code);
    end if;
    if v_status = 'blocked' then
      v_res := v_res || jsonb_build_object('blocked_by', v_by);
    end if;
    v_results := v_results || jsonb_build_array(v_res);
  end loop;

  if v_held_n > 0 then
    perform private.desk_alert(v_gym, 'late_ops', null, v_held_n, null,
      jsonb_build_object('desk_id', p_desk_id));
  end if;

  -- R5: time is never a reason to reject; it raises clock_wrong once a day per desk.
  v_now_ms := extract(epoch from clock_timestamp()) * 1000;
  v_off := case when (p_batch->>'client_time') ~ '^-?[0-9]+(\.[0-9]+)?$'
                then (p_batch->>'client_time')::numeric - v_now_ms else 0 end;
  if (abs(v_off) > 600000 or coalesce(v_max_created, 0) > v_now_ms + 86400000)
     and v_desk.last_clock_alert is distinct from current_date then
    v_skew := case when abs(v_off) > 600000 then v_off else v_max_created - v_now_ms end;
    update public.gym_desks set last_clock_alert = current_date where id = p_desk_id;
    perform private.desk_alert(v_gym, 'clock_wrong', null, round(v_skew / 1000)::bigint, null,
      jsonb_build_object('desk_id', p_desk_id));
  end if;

  update public.gym_desks
     set chain_seq = v_chain_seq, chain_hash = v_chain_hash, last_seen_at = now()
   where id = p_desk_id;

  return jsonb_build_object('chain_seq', v_chain_seq, 'results', v_results, 'extra', v_extra);
end;
$$;

-- ---------------------------------------------------------------------------
-- Jobs (pg_cron through schedule_maintenance)
-- ---------------------------------------------------------------------------

-- One desk_silent alert per 24 hours of silence of an active desk.
create function private.desk_silent_check()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n bigint;
begin
  insert into public.gym_alerts (gym_id, kind, reason, refs)
  select d.gym_id, 'desk_silent',
         to_char(coalesce(d.last_seen_at, d.paired_at) at time zone 'UTC', 'YYYY-MM-DD HH24:MI "UTC"'),
         jsonb_build_object('desk_id', d.id)
    from public.gym_desks d
   where d.status = 'active'
     and coalesce(d.last_seen_at, d.paired_at) < now() - interval '24 hours'
     and not exists (
       select 1 from public.gym_alerts a
        where a.gym_id = d.gym_id and a.kind = 'desk_silent'
          and a.refs->>'desk_id' = d.id::text
          and a.at > now() - interval '24 hours'
     );
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;

-- Payloads kept 90 days; throttle rows, old pairings and rate buckets go too.
create function private.desk_purge()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n bigint := 0;
  v_k bigint;
begin
  update public.desk_txs set payload = null
   where payload is not null and status in ('rejected', 'held', 'blocked', 'dropped')
     and received_at < now() - interval '90 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  delete from public.desk_pairing_attempts where at < now() - interval '7 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  delete from public.desk_pairings where expires_at < now() - interval '1 day';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  delete from public.desk_push_limits where minute < now() - interval '1 hour';
  get diagnostics v_k = row_count;
  return v_n + v_k;
end;
$$;

-- The jobs of 0031 plus the two desk jobs. The deploy workflow runs
-- `select public.schedule_maintenance();` after `db push` (a job with the
-- same name is replaced).
create or replace function public.schedule_maintenance()
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    return 'pg_cron is not enabled: nothing scheduled';
  end if;
  perform cron.schedule('purge-invite-attempts', '17 3 * * *', 'select public.purge_invite_attempts()');
  perform cron.schedule('wipe-demo-data', '43 2 * * *', 'select public.wipe_demo_data()');
  perform cron.schedule('purge-gym-activity', '29 3 * * *', 'select public.purge_gym_activity()');
  perform cron.schedule('desk-silent-check', '17 * * * *', 'select private.desk_silent_check()');
  perform cron.schedule('desk-purge', '41 3 * * *', 'select private.desk_purge()');
  return 'scheduled';
end;
$$;

revoke all on function public.schedule_maintenance() from public, anon, authenticated, service_role;
revoke all on function private.desk_silent_check(), private.desk_purge()
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------
revoke all on function
  public.desk_pairing_create(uuid), public.desk_revoke(uuid, uuid), public.gym_desk_status(uuid),
  public.desk_held_txs(uuid), public.desk_held_decide(text, boolean),
  public.desk_backup_keys(uuid), public.desk_pair(text, text, text, text),
  public.desk_auth(text), public.desk_status(uuid), public.desk_rate_check(uuid),
  public.desk_pull(uuid, bigint, boolean, int), public.desk_apply_batch(uuid, jsonb)
  from public, anon, authenticated;

grant execute on function
  public.desk_pairing_create(uuid), public.desk_revoke(uuid, uuid), public.gym_desk_status(uuid),
  public.desk_held_txs(uuid), public.desk_held_decide(text, boolean)
  to authenticated;

grant execute on function
  public.desk_backup_keys(uuid), public.desk_pair(text, text, text, text),
  public.desk_auth(text), public.desk_status(uuid), public.desk_rate_check(uuid),
  public.desk_pull(uuid, bigint, boolean, int), public.desk_apply_batch(uuid, jsonb)
  to service_role;

-- Schedule the jobs now (pg_cron when enabled; otherwise a no-op that says so).
-- The migration runs as the project owner, which `cron.schedule` needs.
select public.schedule_maintenance();
