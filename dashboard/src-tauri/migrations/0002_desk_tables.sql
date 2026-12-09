-- Azm Desk local schema (docs/designs/gym_desk.md Appendix A). The checks
-- mirror supabase/migrations/0035_gym_desk.sql. Foreign keys are deferred so
-- a tx's rows can be written in any order (they are checked at COMMIT).
-- JSON columns are TEXT. Money is integer piastres.

CREATE TABLE customers (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
  phone TEXT CHECK (length(phone) <= 20),
  gender TEXT CHECK (gender IN ('m', 'f')),
  birth_year INTEGER CHECK (birth_year BETWEEN 1900 AND 2100),
  photo_id TEXT CHECK (length(photo_id) <= 64),
  barcode TEXT NOT NULL CHECK (length(barcode) BETWEEN 1 AND 64),
  notes TEXT CHECK (length(notes) <= 500),
  azm_membership_id TEXT CHECK (length(azm_membership_id) <= 64),
  source TEXT NOT NULL CHECK (length(source) BETWEEN 1 AND 20),
  source_id TEXT CHECK (length(source_id) <= 64),
  archived_at INTEGER CHECK (archived_at >= 0),
  anonymized_at INTEGER CHECK (anonymized_at >= 0),
  updated_at INTEGER NOT NULL CHECK (updated_at >= 0)
) STRICT;
CREATE UNIQUE INDEX customers_barcode_idx ON customers (barcode);

CREATE TABLE packages (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
  days INTEGER NOT NULL CHECK (days BETWEEN 1 AND 3650),
  sessions INTEGER CHECK (sessions BETWEEN 1 AND 100000),
  list_price INTEGER NOT NULL CHECK (list_price BETWEEN 0 AND 50000000),
  max_freeze_days INTEGER NOT NULL DEFAULT 30 CHECK (max_freeze_days BETWEEN 0 AND 3650),
  "private" INTEGER NOT NULL CHECK ("private" IN (0, 1)),
  active INTEGER NOT NULL CHECK (active IN (0, 1)),
  updated_at INTEGER NOT NULL CHECK (updated_at >= 0)
) STRICT;

CREATE TABLE products (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
  barcode TEXT CHECK (length(barcode) <= 64),
  price INTEGER NOT NULL CHECK (price BETWEEN 0 AND 50000000),
  cost INTEGER CHECK (cost BETWEEN 0 AND 50000000),
  low_stock_level INTEGER CHECK (low_stock_level BETWEEN 0 AND 1000000),
  active INTEGER NOT NULL CHECK (active IN (0, 1)),
  updated_at INTEGER NOT NULL CHECK (updated_at >= 0)
) STRICT;

CREATE TABLE desk_staff (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
  role TEXT NOT NULL CHECK (role IN ('owner', 'staff')),
  permissions TEXT NOT NULL CHECK (json_valid(permissions) AND json_type(permissions) = 'array'),
  active INTEGER NOT NULL CHECK (active IN (0, 1)),
  updated_at INTEGER NOT NULL CHECK (updated_at >= 0)
) STRICT;

CREATE TABLE settings (
  id TEXT PRIMARY KEY NOT NULL CHECK (id = 'gym'),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  time_zone TEXT NOT NULL CHECK (length(time_zone) BETWEEN 1 AND 64),
  discount_limit_pct INTEGER NOT NULL CHECK (discount_limit_pct BETWEEN 0 AND 100),
  cash_diff_alert INTEGER NOT NULL CHECK (cash_diff_alert BETWEEN 0 AND 1000000000),
  receipt_header TEXT NOT NULL CHECK (length(receipt_header) <= 200),
  wa_templates TEXT NOT NULL CHECK (json_valid(wa_templates) AND json_type(wa_templates) = 'object'),
  updated_at INTEGER NOT NULL CHECK (updated_at >= 0)
) STRICT;

CREATE TABLE subscriptions (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  customer_id TEXT NOT NULL REFERENCES customers (id) DEFERRABLE INITIALLY DEFERRED,
  package_id TEXT NOT NULL REFERENCES packages (id) DEFERRABLE INITIALLY DEFERRED,
  pkg_name TEXT NOT NULL CHECK (length(pkg_name) BETWEEN 1 AND 80),
  pkg_days INTEGER NOT NULL CHECK (pkg_days BETWEEN 1 AND 3650),
  pkg_sessions INTEGER CHECK (pkg_sessions BETWEEN 1 AND 100000),
  start_date TEXT NOT NULL CHECK (date(start_date) IS start_date),
  list_price INTEGER NOT NULL CHECK (list_price BETWEEN 0 AND 50000000),
  discount INTEGER NOT NULL CHECK (discount BETWEEN 0 AND 50000000),
  agreed_price INTEGER NOT NULL CHECK (agreed_price BETWEEN 0 AND 50000000),
  discount_approved_by TEXT CHECK (length(discount_approved_by) <= 64),
  coach_name TEXT CHECK (length(coach_name) <= 80),
  source TEXT NOT NULL CHECK (length(source) BETWEEN 1 AND 20),
  source_id TEXT CHECK (length(source_id) <= 64),
  CHECK (discount <= list_price AND agreed_price = list_price - discount)
) STRICT;

CREATE TABLE subscription_events (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  subscription_id TEXT NOT NULL REFERENCES subscriptions (id) DEFERRABLE INITIALLY DEFERRED,
  kind TEXT NOT NULL CHECK (kind IN ('frozen', 'unfrozen', 'extended', 'voided')),
  on_date TEXT NOT NULL CHECK (date(on_date) IS on_date),
  days INTEGER CHECK (days BETWEEN 1 AND 3650),
  reason TEXT CHECK (length(reason) <= 200)
) STRICT;

CREATE TABLE sales (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  customer_id TEXT REFERENCES customers (id) DEFERRABLE INITIALLY DEFERRED,
  kind TEXT NOT NULL CHECK (kind IN ('sale', 'sale_void')),
  void_of TEXT REFERENCES sales (id) DEFERRABLE INITIALLY DEFERRED,
  on_credit INTEGER NOT NULL CHECK (on_credit IN (0, 1)),
  cash_session_id TEXT CHECK (length(cash_session_id) <= 64),
  business_date TEXT NOT NULL CHECK (date(business_date) IS business_date)
) STRICT;

CREATE TABLE payments (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  customer_id TEXT REFERENCES customers (id) DEFERRABLE INITIALLY DEFERRED,
  kind TEXT NOT NULL CHECK (kind IN ('payment', 'refund')),
  amount INTEGER NOT NULL CHECK (amount BETWEEN 1 AND 50000000),
  method TEXT NOT NULL CHECK (method IN ('cash', 'card', 'wallet', 'transfer')),
  subscription_id TEXT REFERENCES subscriptions (id) DEFERRABLE INITIALLY DEFERRED,
  sale_id TEXT REFERENCES sales (id) DEFERRABLE INITIALLY DEFERRED,
  refund_of TEXT REFERENCES payments (id) DEFERRABLE INITIALLY DEFERRED,
  cash_session_id TEXT CHECK (length(cash_session_id) <= 64),
  business_date TEXT NOT NULL CHECK (date(business_date) IS business_date),
  source TEXT NOT NULL CHECK (length(source) BETWEEN 1 AND 20)
) STRICT;

CREATE TABLE check_ins (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  customer_id TEXT NOT NULL REFERENCES customers (id) DEFERRABLE INITIALLY DEFERRED,
  subscription_id TEXT REFERENCES subscriptions (id) DEFERRABLE INITIALLY DEFERRED,
  at INTEGER NOT NULL CHECK (at >= 0),
  result TEXT NOT NULL CHECK (result IN ('ok', 'override', 'frozen', 'expired', 'no_sessions', 'none', 'not_started', 'unknown')),
  override_reason TEXT CHECK (length(override_reason) <= 200),
  cash_session_id TEXT CHECK (length(cash_session_id) <= 64),
  business_date TEXT NOT NULL CHECK (date(business_date) IS business_date)
) STRICT;

CREATE TABLE check_in_voids (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  check_in_id TEXT NOT NULL REFERENCES check_ins (id) DEFERRABLE INITIALLY DEFERRED,
  reason TEXT NOT NULL CHECK (length(reason) BETWEEN 1 AND 200)
) STRICT;

CREATE TABLE sale_lines (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  sale_id TEXT NOT NULL REFERENCES sales (id) DEFERRABLE INITIALLY DEFERRED,
  product_id TEXT NOT NULL REFERENCES products (id) DEFERRABLE INITIALLY DEFERRED,
  qty INTEGER NOT NULL CHECK (qty BETWEEN 1 AND 1000000),
  unit_price INTEGER NOT NULL CHECK (unit_price BETWEEN 0 AND 50000000),
  discount INTEGER NOT NULL CHECK (discount BETWEEN 0 AND 50000000),
  agreed_price INTEGER NOT NULL CHECK (agreed_price BETWEEN 0 AND 50000000)
) STRICT;

CREATE TABLE stock_moves (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  product_id TEXT NOT NULL REFERENCES products (id) DEFERRABLE INITIALLY DEFERRED,
  qty INTEGER NOT NULL CHECK (qty BETWEEN -1000000 AND 1000000),
  kind TEXT NOT NULL CHECK (kind IN ('sale', 'sale_void', 'purchase', 'adjust')),
  unit_cost INTEGER CHECK (unit_cost BETWEEN 0 AND 50000000),
  sale_id TEXT REFERENCES sales (id) DEFERRABLE INITIALLY DEFERRED
) STRICT;

CREATE TABLE expenses (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  category TEXT NOT NULL CHECK (length(category) BETWEEN 1 AND 40),
  amount INTEGER NOT NULL CHECK (amount BETWEEN 1 AND 1000000000),
  kind TEXT NOT NULL CHECK (kind IN ('expense', 'expense_void')),
  void_of TEXT REFERENCES expenses (id) DEFERRABLE INITIALLY DEFERRED,
  paid_from_drawer INTEGER NOT NULL CHECK (paid_from_drawer IN (0, 1)),
  note TEXT CHECK (length(note) <= 500),
  cash_session_id TEXT CHECK (length(cash_session_id) <= 64),
  business_date TEXT NOT NULL CHECK (date(business_date) IS business_date)
) STRICT;

CREATE TABLE cash_session_events (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  session_id TEXT NOT NULL CHECK (length(session_id) BETWEEN 1 AND 64),
  kind TEXT NOT NULL CHECK (kind IN ('opened', 'closed')),
  "float" INTEGER CHECK ("float" BETWEEN 0 AND 1000000000),
  counted INTEGER CHECK (counted BETWEEN 0 AND 1000000000),
  expected INTEGER CHECK (expected BETWEEN -1000000000 AND 1000000000),
  note TEXT CHECK (length(note) <= 500)
) STRICT;

CREATE TABLE staff_events (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  kind TEXT NOT NULL CHECK (kind IN ('pin_lockout', 'owner_pin_used')),
  details TEXT NOT NULL CHECK (json_valid(details) AND json_type(details) = 'object')
) STRICT;

-- Local only (never synced).
CREATE TABLE outbox (
  seq INTEGER PRIMARY KEY NOT NULL,
  tx_id TEXT NOT NULL,
  "table" TEXT NOT NULL,
  action TEXT NOT NULL CHECK (action IN ('insert', 'update')),
  "row" TEXT NOT NULL CHECK (json_valid("row")),
  prev_hash TEXT NOT NULL CHECK (length(prev_hash) = 64),
  hash TEXT NOT NULL CHECK (length(hash) = 64),
  created_at INTEGER NOT NULL,
  sent_at INTEGER,
  status TEXT,
  code TEXT
) STRICT;
CREATE INDEX outbox_status_seq_idx ON outbox (status, seq);

CREATE TABLE staff_pins (
  staff_id TEXT PRIMARY KEY NOT NULL,
  hash TEXT NOT NULL,
  failed INTEGER NOT NULL DEFAULT 0,
  locked_until INTEGER
) STRICT;
