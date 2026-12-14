-- Azm Desk: lookup indexes for the report RPCs. Design: docs/designs/money_reports.md
-- §6.1 (shared with docs/designs/renewals_followup.md §6.3, which reads the same
-- file: whichever phase lands first carries it, the other drops it).
--
-- The mirrors (0035) have only (gym_id, server_seq) indexes and their primary
-- keys, so every report read by date, customer or subscription scans the
-- gym's whole mirror. Each index adds a little write cost to desk_apply_batch;
-- a gym writes a few hundred rows a day, so it is accepted. Names are fixed.

-- N2 (renewals and follow-up) lookups.
create index desk_subscriptions_customer_idx on public.desk_subscriptions (gym_id, customer_id);
create index desk_subscription_events_sub_idx on public.desk_subscription_events (gym_id, subscription_id);
create index desk_check_ins_sub_idx on public.desk_check_ins (gym_id, subscription_id);
create index desk_payments_sub_idx on public.desk_payments (gym_id, subscription_id);
create index desk_payments_sale_idx on public.desk_payments (gym_id, sale_id);
create index desk_sale_lines_sale_idx on public.desk_sale_lines (gym_id, sale_id);
create index desk_sales_void_idx on public.desk_sales (gym_id, void_of) where kind = 'sale_void';

-- N3 (money reports by date range) lookups.
create index desk_payments_date_idx on public.desk_payments (gym_id, business_date);
create index desk_expenses_date_idx on public.desk_expenses (gym_id, business_date);
create index desk_sales_date_idx on public.desk_sales (gym_id, business_date);
create index desk_subscriptions_created_idx on public.desk_subscriptions (gym_id, created_at);
create index desk_cash_events_kind_created_idx on public.desk_cash_session_events (gym_id, kind, created_at);
create index desk_cash_events_session_idx on public.desk_cash_session_events (gym_id, session_id);
create index desk_expenses_void_idx on public.desk_expenses (gym_id, void_of) where kind = 'expense_void';
