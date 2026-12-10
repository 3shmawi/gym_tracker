-- Indexes for the lookups the desk makes at the counter (W2a): a customer's
-- subscriptions, payments and check-ins, and today's check-ins.
CREATE INDEX IF NOT EXISTS subscriptions_customer_idx ON subscriptions (customer_id);
CREATE INDEX IF NOT EXISTS subscription_events_sub_idx ON subscription_events (subscription_id);
CREATE INDEX IF NOT EXISTS check_ins_customer_date_idx ON check_ins (customer_id, business_date);
CREATE INDEX IF NOT EXISTS check_ins_date_idx ON check_ins (business_date);
CREATE INDEX IF NOT EXISTS check_in_voids_check_in_idx ON check_in_voids (check_in_id);
CREATE INDEX IF NOT EXISTS payments_customer_idx ON payments (customer_id);
CREATE INDEX IF NOT EXISTS payments_subscription_idx ON payments (subscription_id);
CREATE INDEX IF NOT EXISTS sales_customer_idx ON sales (customer_id);
CREATE INDEX IF NOT EXISTS sale_lines_sale_idx ON sale_lines (sale_id);
