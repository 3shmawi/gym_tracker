-- Indexes for the desk's money report by date range (N3b, docs/designs/money_reports.md
-- 6.4): money in, refunds, money out, product sales and subscriptions sold are read
-- by `business_date` / `created_at` over up to 366 days. Non-unique, so the previous
-- desk binary still reads and writes the migrated database.
CREATE INDEX IF NOT EXISTS payments_business_date_idx ON payments (business_date);
CREATE INDEX IF NOT EXISTS expenses_business_date_idx ON expenses (business_date);
CREATE INDEX IF NOT EXISTS sales_business_date_idx ON sales (business_date);
CREATE INDEX IF NOT EXISTS subscriptions_created_at_idx ON subscriptions (created_at);
