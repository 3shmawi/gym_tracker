-- "Contacted" marks of the renewals follow-up (N2a, docs/designs/renewals_followup.md
-- 6.2). Append-only and synced like every desk table (the server mirror is
-- desk_reminders, supabase/migrations/0040_desk_reminders.sql). A mark is never
-- edited or deleted. Foreign keys are deferred, as in 0002.
CREATE TABLE IF NOT EXISTS reminders (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  customer_id TEXT NOT NULL REFERENCES customers (id) DEFERRABLE INITIALLY DEFERRED,
  list TEXT NOT NULL CHECK (list IN ('expiring', 'expired', 'debt')),
  subscription_id TEXT REFERENCES subscriptions (id) DEFERRABLE INITIALLY DEFERRED,
  channel TEXT NOT NULL CHECK (channel IN ('whatsapp', 'other')),
  business_date TEXT NOT NULL CHECK (date(business_date) IS business_date)
) STRICT;
CREATE INDEX IF NOT EXISTS reminders_customer_list_idx ON reminders (customer_id, list);
