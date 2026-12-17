-- The follow-up lists get a fourth one, `inactive` ("stopped coming", D2a,
-- docs/designs/retention_insights.md K3): the `reminders` list CHECK now allows
-- 'inactive'. SQLite cannot change a CHECK in place, so the table is rebuilt:
-- same columns, same constraints, same index; only the list CHECK is wider.
-- Nothing references `reminders`. The previous binary still reads and writes the
-- rebuilt table and ignores the `inactive` marks, so MIN_BINARY is not raised.
CREATE TABLE reminders_new (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  staff_id TEXT CHECK (length(staff_id) <= 64),
  tx_id TEXT NOT NULL CHECK (length(tx_id) BETWEEN 1 AND 64),
  customer_id TEXT NOT NULL REFERENCES customers (id) DEFERRABLE INITIALLY DEFERRED,
  list TEXT NOT NULL CHECK (list IN ('expiring', 'expired', 'debt', 'inactive')),
  subscription_id TEXT REFERENCES subscriptions (id) DEFERRABLE INITIALLY DEFERRED,
  channel TEXT NOT NULL CHECK (channel IN ('whatsapp', 'other')),
  business_date TEXT NOT NULL CHECK (date(business_date) IS business_date)
) STRICT;
INSERT INTO reminders_new (id, created_at, staff_id, tx_id, customer_id, list, subscription_id, channel, business_date)
  SELECT id, created_at, staff_id, tx_id, customer_id, list, subscription_id, channel, business_date FROM reminders;
-- migration-lint: allow drop the old table is rebuilt with the same name, columns and data; the old binary reads and writes the new one
DROP TABLE reminders;
ALTER TABLE reminders_new RENAME TO reminders;
CREATE INDEX IF NOT EXISTS reminders_customer_list_idx ON reminders (customer_id, list);
