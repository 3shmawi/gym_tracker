-- Tests for Azm Desk N3a (pgTAP, migrations 0037 and 0038): the lookup indexes and
-- public.report_range (money reports by date range).
-- Run: supabase test db   (docs/designs/money_reports.md §6.1, §8; docs/features/desk.md)
-- The rows and the expected numbers come from supabase/tests/fixtures/money_cases.json
-- (embedded below; dashboard/test/money-fixture.test.ts fails if the two differ), the
-- file the desk's own report (N3b) is checked against.
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: owner (01), captain with desk_reports (02), captain with the four training
--           permissions only (03), trainee (04); gym G2: owner (05), no desk data.
insert into auth.users (id, email, is_anonymous) values
  ('a0000000-0000-4000-8000-000000000001', 'rr-owner@example.test', false),
  ('a0000000-0000-4000-8000-000000000002', 'rr-captain@example.test', false),
  ('a0000000-0000-4000-8000-000000000003', 'rr-captain-plain@example.test', false),
  ('a0000000-0000-4000-8000-000000000004', 'rr-trainee@example.test', false),
  ('a0000000-0000-4000-8000-000000000005', 'rr-other-owner@example.test', false);
insert into public.gyms (id, name, is_demo) values
  ('d0000000-0000-4000-8000-000000000001', 'Range Gym One', false),
  ('d0000000-0000-4000-8000-000000000002', 'Range Gym Two', false);
insert into public.people (id, auth_user_id, display_name)
select ('c0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('a0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Person ' || n
  from generate_series(1, 5) as n;
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001', 'Owner', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000002', 'Captain Reports', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000003', 'Captain Plain', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000004', 'Trainee', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000005', 'd0000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000005', 'Other owner', 'owner', 'active', now());
update public.memberships set staff_permissions = array['desk_reports'] where id = 'e0000000-0000-4000-8000-000000000002';
update public.memberships set staff_permissions = array['templates_exercises', 'members_view'] where id = 'e0000000-0000-4000-8000-000000000003';

create temp sequence sq;
create temp table fx (j jsonb);
create temp table rep (k text primary key, v jsonb);
grant all on fx, rep to authenticated, anon;
insert into fx values ($fixture$
{
 "time_zone": "Africa/Cairo",
 "cash_diff_alert": 500,
 "customers": ["k1", "k2", "k3", "k4", "k5", "k6", "k7", "k8"],
 "packages": [
  {"id": "pk1", "name": "Monthly", "days": 30, "sessions": null, "price": 30000},
  {"id": "pk2", "name": "Ten sessions", "days": 30, "sessions": 10, "price": 25000}
 ],
 "products": [
  {"id": "pr1", "name": "Water", "price": 1000},
  {"id": "pr2", "name": "Protein bar", "price": 7000},
  {"id": "pr3", "name": "Gum", "price": 500}
 ],
 "staff": [
  {"id": "st1", "name": "Mona"},
  {"id": "st2", "name": "Sara <b>"}
 ],
 "subscriptions": [
  {"id": "s1", "customer": "k1", "package": "pk1", "name": "Monthly", "days": 30, "sessions": null, "start": "2026-11-03", "created_at": 1793692800000, "price": 30000},
  {"id": "s2", "customer": "k2", "package": "pk1", "name": "Monthly", "days": 30, "sessions": null, "start": "2026-11-01", "created_at": 1793485800000, "price": 30000},
  {"id": "s3", "customer": "k3", "package": "pk1", "name": "Monthly", "days": 30, "sessions": null, "start": "2026-11-30", "created_at": 1796074200000, "price": 30000},
  {"id": "s4", "customer": "k3", "package": "pk1", "name": "Monthly", "days": 30, "sessions": null, "start": "2026-12-01", "created_at": 1796077800000, "price": 30000},
  {"id": "s5", "customer": "k1", "package": "pk2", "name": "Ten sessions", "days": 30, "sessions": 10, "start": "2026-11-15", "created_at": 1794736800000, "price": 25000},
  {"id": "s6", "customer": "k4", "package": "pk1", "name": "Monthly", "days": 30, "sessions": null, "start": "2026-11-10", "created_at": 1794304800000, "price": 99999},
  {"id": "s7", "customer": "k4", "package": "pk1", "name": "Monthly", "days": 30, "sessions": null, "start": "2026-11-12", "created_at": 1794477600000, "price": 30000},
  {"id": "s8", "customer": "k5", "package": "pk1", "name": "Monthly", "days": 30, "sessions": null, "start": "2026-10-20", "created_at": 1792479600000, "price": 30000},
  {"id": "s9", "customer": "k6", "package": "pk1", "name": "Monthly", "days": 30, "sessions": null, "start": "2026-10-31", "created_at": 1793482200000, "price": 30000},
  {"id": "s10", "customer": "k7", "package": "pk1", "name": "Monthly", "days": 30, "sessions": null, "start": "2026-03-05", "created_at": 1772697600000, "price": 30000},
  {"id": "s11", "customer": "k8", "package": "pk2", "name": "Ten sessions", "days": 30, "sessions": 10, "start": "2026-02-10", "created_at": 1770710400000, "price": 25000}
 ],
 "subscription_events": [
  {"id": "ev1", "subscription": "s6", "kind": "voided", "created_at": 1794306600000}
 ],
 "sales": [
  {"id": "sa1", "kind": "sale", "void_of": null, "customer": null, "on_credit": 0, "date": "2026-11-05", "tx": "tx-sa1"},
  {"id": "sa2", "kind": "sale", "void_of": null, "customer": "k1", "on_credit": 1, "date": "2026-11-06", "tx": "tx-sa2"},
  {"id": "sa3", "kind": "sale", "void_of": null, "customer": null, "on_credit": 0, "date": "2026-11-07", "tx": "tx-sa3"},
  {"id": "sa3v", "kind": "sale_void", "void_of": "sa3", "customer": null, "on_credit": 0, "date": "2026-11-07", "tx": "tx-sa3v"}
 ],
 "sale_lines": [
  {"id": "l1", "sale": "sa1", "product": "pr1", "qty": 3, "unit": 1000, "discount": 0},
  {"id": "l2", "sale": "sa1", "product": "pr2", "qty": 1, "unit": 7000, "discount": 1000},
  {"id": "l3", "sale": "sa2", "product": "pr1", "qty": 2, "unit": 1000, "discount": 0},
  {"id": "l4", "sale": "sa3", "product": "pr1", "qty": 10, "unit": 1000, "discount": 0}
 ],
 "payments": [
  {"id": "p1", "tx": "tx-s1", "kind": "payment", "amount": 30000, "method": "cash", "date": "2026-11-03", "subscription": "s1", "sale": null, "refund_of": null, "customer": null, "created_at": 1793700000000},
  {"id": "p2", "tx": "tx-s5", "kind": "payment", "amount": 15000, "method": "card", "date": "2026-11-15", "subscription": "s5", "sale": null, "refund_of": null, "customer": null, "created_at": 1794736800000},
  {"id": "p3", "tx": "tx-col1", "kind": "payment", "amount": 10000, "method": "cash", "date": "2026-11-20", "subscription": "s5", "sale": null, "refund_of": null, "customer": null, "created_at": 1795168800000},
  {"id": "p4", "tx": "tx-sa1", "kind": "payment", "amount": 7000, "method": "cash", "date": "2026-11-05", "subscription": null, "sale": "sa1", "refund_of": null, "customer": null, "created_at": 1793872800000},
  {"id": "p5", "tx": "tx-col2", "kind": "payment", "amount": 2000, "method": "transfer", "date": "2026-11-08", "subscription": null, "sale": "sa2", "refund_of": null, "customer": null, "created_at": 1794132000000},
  {"id": "p6", "tx": "tx-sa3", "kind": "payment", "amount": 10000, "method": "cash", "date": "2026-11-07", "subscription": null, "sale": "sa3", "refund_of": null, "customer": null, "created_at": 1794045600000},
  {"id": "r1", "tx": "tx-sa3v", "kind": "refund", "amount": 10000, "method": "cash", "date": "2026-11-07", "subscription": null, "sale": "sa3", "refund_of": "p6", "customer": null, "created_at": 1794045600000},
  {"id": "p7", "tx": "tx-sa1", "kind": "payment", "amount": 1000, "method": "wallet", "date": "2026-11-05", "subscription": "s7", "sale": null, "refund_of": null, "customer": null, "created_at": 1793872800000},
  {"id": "p8", "tx": "tx-s7", "kind": "payment", "amount": 30000, "method": "cash", "date": "2026-11-12", "subscription": "s7", "sale": null, "refund_of": null, "customer": null, "created_at": 1794477600000},
  {"id": "p9", "tx": "tx-misc", "kind": "payment", "amount": 700, "method": "transfer", "date": "2026-11-30", "subscription": null, "sale": null, "refund_of": null, "customer": null, "created_at": 1796032800000},
  {"id": "p10", "tx": "tx-old1", "kind": "payment", "amount": 5000, "method": "cash", "date": "2026-10-31", "subscription": null, "sale": null, "refund_of": null, "customer": null, "created_at": 1793440800000},
  {"id": "p11", "tx": "tx-dec", "kind": "payment", "amount": 4000, "method": "cash", "date": "2026-12-01", "subscription": null, "sale": null, "refund_of": null, "customer": null, "created_at": 1796119200000},
  {"id": "p12", "tx": "tx-s8", "kind": "payment", "amount": 30000, "method": "cash", "date": "2026-10-20", "subscription": "s8", "sale": null, "refund_of": null, "customer": null, "created_at": 1792486800000},
  {"id": "r2", "tx": "tx-ref2", "kind": "refund", "amount": 1000, "method": "cash", "date": "2026-10-25", "subscription": "s8", "sale": null, "refund_of": "p12", "customer": null, "created_at": 1792918800000},
  {"id": "p14", "tx": "tx-s9", "kind": "payment", "amount": 30000, "method": "card", "date": "2026-10-31", "subscription": "s9", "sale": null, "refund_of": null, "customer": null, "created_at": 1793482200000},
  {"id": "p15", "tx": "tx-late", "kind": "payment", "amount": 700, "method": "cash", "date": "2026-10-31", "subscription": null, "sale": null, "refund_of": null, "customer": null, "created_at": 1793485800000},
  {"id": "p16", "tx": "tx-s10", "kind": "payment", "amount": 40000, "method": "cash", "date": "2026-03-01", "subscription": null, "sale": null, "refund_of": null, "customer": null, "created_at": 1772359200000},
  {"id": "p17", "tx": "tx-feb", "kind": "payment", "amount": 20000, "method": "cash", "date": "2026-02-28", "subscription": null, "sale": null, "refund_of": null, "customer": null, "created_at": 1772272800000}
 ],
 "expenses": [
  {"id": "e1", "category": "Rent", "amount": 100000, "kind": "expense", "void_of": null, "date": "2026-11-02"},
  {"id": "e2", "category": "rent", "amount": 20000, "kind": "expense", "void_of": null, "date": "2026-11-20"},
  {"id": "e2b", "category": "Rent ", "amount": 5000, "kind": "expense", "void_of": null, "date": "2026-11-21"},
  {"id": "e3", "category": "stock_purchase", "amount": 40000, "kind": "expense", "void_of": null, "date": "2026-11-10"},
  {"id": "e4", "category": "cleaning", "amount": 2500, "kind": "expense", "void_of": null, "date": "2026-11-11"},
  {"id": "e4v", "category": "cleaning", "amount": 2500, "kind": "expense_void", "void_of": "e4", "date": "2026-11-11"},
  {"id": "e5", "category": "=HYPERLINK(\"http://x\")", "amount": 1500, "kind": "expense", "void_of": null, "date": "2026-11-12"},
  {"id": "e6", "category": "salary Ahmed", "amount": 30000, "kind": "expense", "void_of": null, "date": "2026-11-28"},
  {"id": "e7", "category": "rent", "amount": 100000, "kind": "expense", "void_of": null, "date": "2026-10-05"},
  {"id": "e8", "category": "rent", "amount": 5000, "kind": "expense", "void_of": null, "date": "2026-12-01"}
 ],
 "cash_events": [
  {"id": "cs1", "session": "cs1", "kind": "opened", "staff": "st1", "created_at": 1793858400000, "float": 5000, "expected": null, "counted": null, "note": null},
  {"id": "c1", "session": "cs1", "kind": "closed", "staff": "st1", "created_at": 1793901600000, "float": null, "expected": 50000, "counted": 49800, "note": "short coins"},
  {"id": "cs2", "session": "cs2", "kind": "opened", "staff": "st2", "created_at": 1793995200000, "float": 5000, "expected": null, "counted": null, "note": null},
  {"id": "c2", "session": "cs2", "kind": "closed", "staff": "st1", "created_at": 1794009600000, "float": null, "expected": 30000, "counted": 29000, "note": "<b>x</b> =1+1"},
  {"id": "cs3", "session": "cs3", "kind": "opened", "staff": "st1", "created_at": 1794294000000, "float": 0, "expected": null, "counted": null, "note": null},
  {"id": "c3", "session": "cs3", "kind": "closed", "staff": "st1", "created_at": 1794322800000, "float": null, "expected": null, "counted": null, "note": null},
  {"id": "cs4", "session": "cs4", "kind": "opened", "staff": "st1", "created_at": 1794466800000, "float": 5000, "expected": null, "counted": null, "note": null},
  {"id": "cs5", "session": "cs5", "kind": "opened", "staff": "st1", "created_at": 1793469600000, "float": 5000, "expected": null, "counted": null, "note": null},
  {"id": "c5", "session": "cs5", "kind": "closed", "staff": "st1", "created_at": 1793487600000, "float": null, "expected": 7000, "counted": 7000, "note": null},
  {"id": "cs6", "session": "cs6", "kind": "opened", "staff": "st2", "created_at": 1795158000000, "float": 5000, "expected": null, "counted": null, "note": null},
  {"id": "c6", "session": "cs6", "kind": "closed", "staff": "st2", "created_at": 1795420800000, "float": null, "expected": 10000, "counted": 12000, "note": "forgot to close"},
  {"id": "cs7", "session": "cs7", "kind": "opened", "staff": "st1", "created_at": 1796077800000, "float": 5000, "expected": null, "counted": null, "note": null},
  {"id": "c7", "session": "cs7", "kind": "closed", "staff": "st1", "created_at": 1796104800000, "float": null, "expected": 5000, "counted": 5000, "note": null}
 ],
 "cases": {
  "november": {"from": "2026-11-01", "to": "2026-11-30", "prev_from": "2026-10-01", "prev_to": "2026-10-31", "money_in": {"total": 105700, "subscriptions": 75000, "sales": 17000, "collections": 13700, "by_method": {"cash": 87000, "card": 15000, "wallet": 1000, "transfer": 2700}}, "refunds": {"total": 10000, "by_method": {"cash": 10000, "card": 0, "wallet": 0, "transfer": 0}}, "money_out": {"total": 196500, "stock_purchases": 40000, "by_category": [{"category": "Rent", "amount": 125000}, {"category": "stock_purchase", "amount": 40000}, {"category": "salary Ahmed", "amount": 30000}, {"category": "=HYPERLINK(\"http://x\")", "amount": 1500}]}, "net": -100800, "subscriptions": {"count": 5, "new": 4, "renewals": 1, "value": 145000, "by_package": [{"package": "Monthly", "count": 4, "value": 120000}, {"package": "Ten sessions", "count": 1, "value": 25000}]}, "products": [{"name": "Protein bar", "qty": 1, "revenue": 6000}, {"name": "Water", "qty": 5, "revenue": 5000}], "cash_sessions": [{"staff_name": "Sara <b>", "expected": 10000, "counted": 12000, "difference": 2000, "flagged": true, "business_date": "2026-11-20", "note": "forgot to close"}, {"staff_name": "Mona", "expected": 0, "counted": 0, "difference": 0, "flagged": false, "business_date": "2026-11-10", "note": null}, {"staff_name": "Sara <b>", "expected": 30000, "counted": 29000, "difference": -1000, "flagged": true, "business_date": "2026-11-06", "note": "<b>x</b> =1+1"}, {"staff_name": "Mona", "expected": 50000, "counted": 49800, "difference": -200, "flagged": false, "business_date": "2026-11-05", "note": "short coins"}], "previous": {"from": "2026-10-01", "to": "2026-10-31", "money_in": 65700, "refunds": 1000, "money_out": 100000, "net": -35300, "subscriptions": 2}, "days": {"2026-11-02": {"in": 0, "refunds": 0, "out": 100000, "net": -100000}, "2026-11-05": {"in": 8000, "refunds": 0, "out": 0, "net": 8000}, "2026-11-07": {"in": 10000, "refunds": 10000, "out": 0, "net": 0}, "2026-11-25": {"in": 0, "refunds": 0, "out": 0, "net": 0}}},
  "march": {"from": "2026-03-01", "to": "2026-03-31", "prev_from": "2026-02-01", "prev_to": "2026-02-28", "money_in_total": 40000, "subscriptions_count": 1, "previous": {"from": "2026-02-01", "to": "2026-02-28", "money_in": 20000, "refunds": 0, "money_out": 0, "net": 20000, "subscriptions": 1}}
 }
}
$fixture$::jsonb);

insert into public.gym_desks (id, gym_id, device_name, key_hash, status, last_seen_at) values
  ('f0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001', 'Reception PC', repeat('a', 64), 'active', now() - interval '5 minutes');

-- The common columns of every mirror row (gym, desk, sequence).
insert into public.desk_settings (id, created_at, staff_id, tx_id, time_zone, discount_limit_pct, cash_diff_alert, receipt_header, wa_templates, updated_at, gym_id, desk_id, server_seq)
select 'gym', 1, 'st1', 'tx-set', j->>'time_zone', 10, (j->>'cash_diff_alert')::bigint, '', '{}', 1,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq') from fx;
insert into public.desk_desk_staff (id, created_at, staff_id, tx_id, name, role, permissions, active, updated_at, gym_id, desk_id, server_seq)
select s.id, 1, 'st1', 'tx-' || s.id, s.name, 'owner', '[]', 1, 1, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_to_recordset(j->'staff') as s (id text, name text);
insert into public.desk_customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, updated_at, gym_id, desk_id, server_seq)
select k, 1, 'st1', 'tx-c-' || k, 'Zainab Hassanein ' || k, '01012345678', 'bc-' || k, 'desk', 1,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_array_elements_text(j->'customers') as k;
insert into public.desk_packages (id, created_at, staff_id, tx_id, name, days, sessions, list_price, "private", active, updated_at, gym_id, desk_id, server_seq)
select p.id, 1, 'st1', 'tx-' || p.id, p.name, p.days, p.sessions, p.price, 0, 1, 1,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_to_recordset(j->'packages') as p (id text, name text, days bigint, sessions bigint, price bigint);
insert into public.desk_products (id, created_at, staff_id, tx_id, name, price, active, updated_at, gym_id, desk_id, server_seq)
select p.id, 1, 'st1', 'tx-' || p.id, p.name, p.price, 1, 1,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_to_recordset(j->'products') as p (id text, name text, price bigint);
insert into public.desk_cash_session_events (id, created_at, staff_id, tx_id, session_id, kind, "float", counted, expected, note, gym_id, desk_id, server_seq)
select e.id, e.created_at, e.staff, 'tx-' || e.id, e.session, e.kind, e."float", e.counted, e.expected, e.note,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_to_recordset(j->'cash_events') as e (id text, created_at bigint, staff text, session text, kind text, "float" bigint, counted bigint, expected bigint, note text)
 order by e.created_at;
insert into public.desk_sales (id, created_at, staff_id, tx_id, customer_id, kind, void_of, on_credit, business_date, gym_id, desk_id, server_seq)
select s.id, 1, 'st1', s.tx, s.customer, s.kind, s.void_of, s.on_credit, s.date,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_to_recordset(j->'sales') as s (id text, tx text, customer text, kind text, void_of text, on_credit smallint, date date)
 order by (s.void_of is not null);
insert into public.desk_sale_lines (id, created_at, staff_id, tx_id, sale_id, product_id, qty, unit_price, discount, agreed_price, gym_id, desk_id, server_seq)
select l.id, 1, 'st1', 'tx-' || l.sale, l.sale, l.product, l.qty, l.unit, l.discount, l.unit * l.qty - l.discount,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_to_recordset(j->'sale_lines') as l (id text, sale text, product text, qty bigint, unit bigint, discount bigint);
insert into public.desk_expenses (id, created_at, staff_id, tx_id, category, amount, kind, void_of, paid_from_drawer, business_date, gym_id, desk_id, server_seq)
select e.id, 1, 'st1', 'tx-' || e.id, e.category, e.amount, e.kind, e.void_of, 0, e.date,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_to_recordset(j->'expenses') as e (id text, category text, amount bigint, kind text, void_of text, date date)
 order by (e.void_of is not null);
insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, pkg_sessions, start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
select s.id, s.created_at, 'st1', 'tx-' || s.id, s.customer, s.package, s.name, s.days, s.sessions, s.start, s.price, 0, s.price, 'desk',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_to_recordset(j->'subscriptions') as s (id text, created_at bigint, customer text, package text, name text, days bigint, sessions bigint, start date, price bigint);
insert into public.desk_subscription_events (id, created_at, staff_id, tx_id, subscription_id, kind, on_date, gym_id, desk_id, server_seq)
select e.id, e.created_at, 'st1', 'tx-' || e.id, e.subscription, e.kind, date '2026-11-10',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_to_recordset(j->'subscription_events') as e (id text, created_at bigint, subscription text, kind text);
insert into public.desk_payments (id, created_at, staff_id, tx_id, customer_id, kind, amount, method, subscription_id, sale_id, refund_of, business_date, source, gym_id, desk_id, server_seq)
select p.id, p.created_at, 'st1', p.tx, p.customer, p.kind, p.amount, p.method, p.subscription, p.sale, p.refund_of, p.date, 'desk',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from fx, jsonb_to_recordset(j->'payments') as p (id text, tx text, customer text, kind text, amount bigint, method text, subscription text, sale text, refund_of text, date date, created_at bigint)
 order by (p.refund_of is not null);

-- Rows dated today (the gym clock is Africa/Cairo): they must add up to report_today.
create temp table td (today date);
grant all on td to authenticated;
insert into td select (now() at time zone 'Africa/Cairo')::date;
insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
select 'ts1', (extract(epoch from now()) * 1000)::bigint, 'st1', 'tx-ts1', 'k1', 'pk1', 'Monthly', 30, today, 30000, 0, 30000, 'desk',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq') from td;
insert into public.desk_sales (id, created_at, staff_id, tx_id, customer_id, kind, void_of, on_credit, business_date, gym_id, desk_id, server_seq)
select 'tsa1', 1, 'st1', 'tx-tsa1', 'k2', 'sale', null, 1, today,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq') from td;
insert into public.desk_payments (id, created_at, staff_id, tx_id, customer_id, kind, amount, method, subscription_id, sale_id, refund_of, business_date, source, gym_id, desk_id, server_seq)
select p.id, 1, 'st1', p.tx, null, p.kind, p.amount, p.method, p.sub, p.sale, p.refund_of, td.today + p.off, 'desk',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from td, (values
    ('tp1', 'tx-ts1', 'payment', 12000, 'cash', 'ts1', null, null, 0),
    ('tp2', 'tx-tsa1', 'payment', 3000, 'card', null, 'tsa1', null, 0),
    ('tp3', 'tx-tcol', 'payment', 500, 'wallet', null, 'tsa1', null, 0),
    ('tp0', 'tx-yday', 'payment', 999, 'cash', null, null, null, -1),
    ('tr1', 'tx-tref', 'refund', 700, 'cash', 'ts1', null, 'tp1', 0)) as p (id, tx, kind, amount, method, sub, sale, refund_of, off)
 order by (p.refund_of is not null);
insert into public.desk_expenses (id, created_at, staff_id, tx_id, category, amount, kind, void_of, paid_from_drawer, business_date, gym_id, desk_id, server_seq)
select x.id, 1, 'st1', 'tx-' || x.id, x.cat, x.amount, x.kind, x.void_of, 0, td.today,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from td, (values ('te1', 'rent', 1000, 'expense', null), ('te2', 'cleaning', 400, 'expense', null), ('te2v', 'cleaning', 400, 'expense_void', 'te2')) as x (id, cat, amount, kind, void_of)
 order by (x.void_of is not null);

-- Filler for the EXPLAIN checks: two old years of rows, so a date or created_at range is selective.
insert into public.desk_payments (id, created_at, staff_id, tx_id, kind, amount, method, business_date, source, gym_id, desk_id, server_seq)
select 'fp' || n, 1, 'st1', 'tx-fp' || n, 'payment', 100, 'cash', date '2023-01-01' + (n % 700), 'desk',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq') from generate_series(1, 3000) as n;
insert into public.desk_expenses (id, created_at, staff_id, tx_id, category, amount, kind, paid_from_drawer, business_date, gym_id, desk_id, server_seq)
select 'fe' || n, 1, 'st1', 'tx-fe' || n, 'cleaning', 100, 'expense', 0, date '2023-01-01' + (n % 700),
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq') from generate_series(1, 1500) as n;
insert into public.desk_sales (id, created_at, staff_id, tx_id, kind, on_credit, business_date, gym_id, desk_id, server_seq)
select 'fs' || n, 1, 'st1', 'tx-fs' || n, 'sale', 0, date '2023-01-01' + (n % 700),
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq') from generate_series(1, 1500) as n;
insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
select 'fsub' || n, 1672531200000 + n * 86400000::bigint, 'st1', 'tx-fsub' || n, 'k6', 'pk1', 'Monthly', 30, date '2023-01-01', 100, 0, 100, 'desk',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq') from generate_series(1, 700) as n;
insert into public.desk_cash_session_events (id, created_at, staff_id, tx_id, session_id, kind, gym_id, desk_id, server_seq)
select 'fcs' || n, 1672531200000 + n * 86400000::bigint, 'st1', 'tx-fo' || n, 'fcs' || n, 'opened',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq') from generate_series(1, 700) as n;
analyze public.desk_payments, public.desk_expenses, public.desk_sales, public.desk_subscriptions, public.desk_cash_session_events;

-- the plan of a statement, as one text
create function pg_temp.plan(q text) returns text language plpgsql as $f$
declare r text; o text := '';
begin
  for r in execute 'explain ' || q loop o := o || r || E'\n'; end loop;
  return o;
end $f$;

select plan(84);

-- Grants and shape ----------------------------------------------------------------------
select ok(not has_function_privilege('anon', 'public.report_range(uuid,date,date,date,date)', 'execute'), 'anon cannot run report_range');
select ok(has_function_privilege('authenticated', 'public.report_range(uuid,date,date,date,date)', 'execute'), 'authenticated can run report_range');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'report_range'), 1, 'one report_range');
select is((select p.prosecdef and p.provolatile = 's' from pg_proc p where p.oid = 'public.report_range(uuid,date,date,date,date)'::regprocedure), true, 'report_range is security definer and stable');
select is((select p.proconfig from pg_proc p where p.oid = 'public.report_range(uuid,date,date,date,date)'::regprocedure), array['search_path=""'], 'report_range pins search_path and sets no other option');

-- who may read -------------------------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30') $$, '42501', null, 'anon cannot read report_range');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30') $$, '42501', 'forbidden', 'a trainee cannot read report_range');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30') $$, '42501', 'forbidden', 'a captain without desk_reports cannot read report_range');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30') $$, '42501', 'forbidden', 'the owner of another gym cannot read report_range');
insert into rep select 'g2', public.report_range('d0000000-0000-4000-8000-000000000002', date '2026-11-01', date '2026-11-30');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000099', date '2026-11-01', date '2026-11-30') $$, '42501', 'forbidden', 'an unknown gym is forbidden');
select throws_ok($$ select public.report_range(null, date '2026-11-01', date '2026-11-30') $$, '42501', 'forbidden', 'a null gym is forbidden');

-- range checks (owner): every bad range is invalid_range, NULLs included
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-30', date '2026-11-01') $$, '22023', 'invalid_range', 'from after to');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', null, date '2026-11-30') $$, '22023', 'invalid_range', 'null from');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', null) $$, '22023', 'invalid_range', 'null to');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', null, null) $$, '22023', 'invalid_range', 'both null');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2025-11-30', date '2026-12-01') $$, '22023', 'invalid_range', '367 days');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2019-12-31', date '2020-01-05') $$, '22023', 'invalid_range', 'before 2020');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', (now() at time zone 'Africa/Cairo')::date + 2) $$, '22023', 'invalid_range', 'more than a day in the future');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30', date '2026-10-01', null) $$, '22023', 'invalid_range', 'only the previous from');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30', null, date '2026-10-31') $$, '22023', 'invalid_range', 'only the previous to');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30', date '2026-10-15', date '2026-11-01') $$, '22023', 'invalid_range', 'the previous range overlaps');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30', date '2026-10-31', date '2026-10-01') $$, '22023', 'invalid_range', 'the previous range runs backwards');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30', date '2025-10-01', date '2026-10-31') $$, '22023', 'invalid_range', 'a previous range of 396 days');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30', date '2019-12-01', date '2019-12-31') $$, '22023', 'invalid_range', 'a previous range before 2020');
select lives_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2025-12-01', date '2026-12-01') $$, '366 days is allowed');
select lives_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000001', date '2020-01-01', date '2020-01-01') $$, 'the first valid day, with no room for a previous range');

-- the replies
insert into rep select 'owner', public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30', date '2026-10-01', date '2026-10-31');
insert into rep select 'owner_default', public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30');
insert into rep select 'owner_march', public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-03-01', date '2026-03-31', date '2026-02-01', date '2026-02-28');
insert into rep select 'owner_first', public.report_range('d0000000-0000-4000-8000-000000000001', date '2020-01-01', date '2020-01-01');
insert into rep select 'owner_today', public.report_range('d0000000-0000-4000-8000-000000000001', (select today from td), (select today from td));
insert into rep select 'today', public.report_today('d0000000-0000-4000-8000-000000000001');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
insert into rep select 'captain', public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30', date '2026-10-01', date '2026-10-31');
select throws_ok($$ select public.report_range('d0000000-0000-4000-8000-000000000002', date '2026-11-01', date '2026-11-30') $$, '42501', 'forbidden', 'a captain with desk_reports cannot read another gym');
reset role;
reset request.jwt.claims;

select is((select jsonb_typeof(v) from rep where k = 'owner'), 'object', 'the owner gets the report');
select is((select jsonb_typeof(v) from rep where k = 'captain'), 'object', 'a captain with desk_reports gets the report');
select is((select v->>'from' || ' ' || (v->>'to') || ' ' || (v->>'time_zone') from rep where k = 'owner'), '2026-11-01 2026-11-30 Africa/Cairo', 'the range and the gym zone are echoed');
select ok((select v->>'as_of' is not null from rep where k = 'owner'), 'as_of is the desk last_seen_at');
select is((select v->'as_of' from rep where k = 'g2'), 'null'::jsonb, 'a gym without a desk: as_of is null');

-- permissions on the content: a captain gets no categories and no notes
select ok((select not (v->'money_out' ? 'by_category') from rep where k = 'captain'), 'a captain reply has no by_category key');
select ok((select not (v::text ~ '"note"') from rep where k = 'captain'), 'a captain reply has no note key');
select ok((select v->'money_out' ? 'by_category' from rep where k = 'owner'), 'the owner reply has by_category');
select ok((select (v->'cash_sessions'->0) ? 'note' from rep where k = 'owner'), 'the owner reply has the notes');
select is((select jsonb_build_object('a', c.v - 'cash_sessions' #- '{money_out,by_category}') from rep c where c.k = 'captain'),
          (select jsonb_build_object('a', o.v - 'cash_sessions' #- '{money_out,by_category}') from rep o where o.k = 'owner'), 'otherwise the captain sees the same numbers as the owner');
select is((select jsonb_agg(s - 'opened_at' - 'closed_at') from rep, jsonb_array_elements(v->'cash_sessions') s where k = 'captain'),
          (select jsonb_agg(e - 'note') from fx, jsonb_array_elements(j->'cases'->'november'->'cash_sessions') e), 'the captain cash sessions are the owner ones without notes');

-- correctness on the shared fixture (November, previous = October)
select is((select v->'money_in' from rep where k = 'owner'), (select j->'cases'->'november'->'money_in' from fx), 'money in: by kind and by method, a voided sale still counted, a payment in another kind''s tx a collection');
select is((select v->'refunds' from rep where k = 'owner'), (select j->'cases'->'november'->'refunds' from fx), 'refunds by method');
select is((select v->'money_out' from rep where k = 'owner'), (select j->'cases'->'november'->'money_out' from fx), 'money out: a voided expense left out, stock purchases counted, Rent and rent grouped, hostile text kept as text');
select is((select (v->>'net')::bigint from rep where k = 'owner'), (select (j->'cases'->'november'->>'net')::bigint from fx), 'net = in - refunds - out, negative here');
select is((select v->'subscriptions' from rep where k = 'owner'), (select j->'cases'->'november'->'subscriptions' from fx), 'subscriptions sold: the Cairo midnight edges, a renewal, a voided one out, a new one after a voided one');
select is((select v->'products' from rep where k = 'owner'), (select j->'cases'->'november'->'products' from fx), 'top products: a voided sale out, the discount spread');
select is((select jsonb_agg(s - 'opened_at' - 'closed_at') from rep, jsonb_array_elements(v->'cash_sessions') s where k = 'owner'),
          (select j->'cases'->'november'->'cash_sessions' from fx), 'cash sessions: opened in range, newest closing first, null counted as 0, past midnight and forgotten shifts on their opening day, an open one left out');
select is((select v->'cash_sessions_truncated' from rep where k = 'owner'), 'false'::jsonb, 'not truncated');
select is((select v->'previous' from rep where k = 'owner'), (select j->'cases'->'november'->'previous' from fx), 'the previous period (October, a shift past midnight stays on its day)');
select is((select jsonb_array_length(v->'days') from rep where k = 'owner'), 30, 'one row per day');
select is((select count(*)::int from fx, jsonb_each(j->'cases'->'november'->'days') e, rep r, jsonb_array_elements(r.v->'days') d
            where r.k = 'owner' and d->>'date' = e.key and (d - 'date') = e.value), 4, 'sample days match, a gap day is all zeros');
select is((select (sum((d->>'in')::bigint) - (v->'money_in'->>'total')::bigint) + (sum((d->>'out')::bigint) - (v->'money_out'->>'total')::bigint) + (sum((d->>'refunds')::bigint) - (v->'refunds'->>'total')::bigint)
             from rep, jsonb_array_elements(v->'days') d where k = 'owner' group by v), 0::numeric, 'the days add up to the totals');
select is((select v->'previous' from rep where k = 'owner_default'), '{"from": "2026-10-02", "to": "2026-10-31", "money_in": 65700, "refunds": 1000, "money_out": 100000, "net": -35300, "subscriptions": 2}'::jsonb, 'no previous given: the same number of days right before');
select is((select v->'previous' from rep where k = 'owner_first'), 'null'::jsonb, 'no room before 2020-01-01: previous is null');
select is((select (v->'money_in'->>'total')::bigint from rep where k = 'owner_march'), (select (j->'cases'->'march'->>'money_in_total')::bigint from fx), 'March money in');
select is((select v->'previous' from rep where k = 'owner_march'), (select j->'cases'->'march'->'previous' from fx), 'a calendar previous month (March against February)');
select is((select (v->'subscriptions'->>'count')::int from rep where k = 'owner_march'), (select (j->'cases'->'march'->>'subscriptions_count')::int from fx), 'March subscriptions');
select is((select v->'money_in'->>'total' from rep where k = 'g2'), '0', 'a gym with no data: no money in');
select is((select jsonb_array_length(v->'days') from rep where k = 'g2'), 30, 'a gym with no data: zero days still listed');
select is((select v->'cash_sessions' from rep where k = 'g2'), '[]'::jsonb, 'a gym with no data: no sessions');
select is((select v->'time_zone' from rep where k = 'g2'), '"Africa/Cairo"'::jsonb, 'a gym with no settings: Africa/Cairo');

-- today's range is exactly report_today
select is((select v->'money_in' from rep where k = 'owner_today'), (select v->'money_in' from rep where k = 'today'), 'range today..today: money in (total, kinds, methods) equals report_today');
select is((select v->'money_in'->>'total' from rep where k = 'owner_today'), '15500', 'range today..today: the fixture rows add up');
select is((select (v->'refunds'->>'total')::bigint from rep where k = 'owner_today'), (select (v->>'refunds')::bigint from rep where k = 'today'), 'range today..today: refunds equal report_today');
select is((select (v->'money_out'->>'total')::bigint from rep where k = 'owner_today'), (select (v->>'money_out')::bigint from rep where k = 'today'), 'range today..today: money out equals report_today');
select is((select (v->'subscriptions'->>'count')::int from rep where k = 'owner_today'), (select (v->'new_subscriptions'->>'total')::int from rep where k = 'today'), 'range today..today: subscriptions sold equal report_today');

-- no personal data
select ok((select not (v::text ~ '"(phone|customer_id|customer|customers|barcode)"') from rep where k = 'owner'), 'no phone, customer or id key anywhere');
select ok((select not (v::text ~ '(Zainab|01012345678)') from rep where k = 'owner'), 'no customer name or phone value');
select ok((select not ((v - 'products')::text ~ '"name"') from rep where k = 'owner'), 'name only appears inside products');

-- more than 12 categories: the rest as other
insert into public.desk_expenses (id, created_at, staff_id, tx_id, category, amount, kind, paid_from_drawer, business_date, gym_id, desk_id, server_seq)
select 'xc' || n, 1, 'st1', 'tx-xc' || n, 'cat' || lpad(n::text, 2, '0'), n * 100, 'expense', 0, date '2026-09-10',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq') from generate_series(1, 14) as n;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
insert into rep select 'owner_sept', public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-09-01', date '2026-09-30');
reset role;
reset request.jwt.claims;
select is((select jsonb_array_length(v->'money_out'->'by_category') from rep where k = 'owner_sept'), 13, '12 categories and an other');
select is((select v->'money_out'->'by_category'->12 from rep where k = 'owner_sept'), '{"category": "other", "amount": 300}'::jsonb, 'the rest is summed as other');
select is((select v->'money_out'->'by_category'->0 from rep where k = 'owner_sept'), '{"category": "cat14", "amount": 1400}'::jsonb, 'the largest first');
select is((select (v->'money_out'->>'total')::bigint from rep where k = 'owner_sept'), 10500::bigint, 'the total counts them all');

-- the alert threshold is the current setting
update public.desk_settings set cash_diff_alert = 1500 where gym_id = 'd0000000-0000-4000-8000-000000000001';
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
insert into rep select 'owner_alert', public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-01', date '2026-11-30');
reset role;
reset request.jwt.claims;
select is((select jsonb_agg(s->'flagged') from rep, jsonb_array_elements(v->'cash_sessions') s where k = 'owner_alert'), '[true, false, false, false]'::jsonb, 'flagged follows the current cash_diff_alert');
-- more than 200 sessions: truncated
insert into public.desk_cash_session_events (id, created_at, staff_id, tx_id, session_id, kind, gym_id, desk_id, server_seq)
select case k when 'opened' then 'ms' || n else 'mc' || n end, 1796083200000 + n, 'st1', 'tx-m' || k || n, 'ms' || n, k, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from generate_series(1, 201) as n, (values ('opened'), ('closed')) as t (k) order by n, k desc;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
insert into rep select 'owner_many', public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-12-01', date '2026-12-01');
reset role;
reset request.jwt.claims;
select is((select jsonb_array_length(v->'cash_sessions') from rep where k = 'owner_many'), 200, 'at most 200 cash sessions');
select is((select v->'cash_sessions_truncated' from rep where k = 'owner_many'), 'true'::jsonb, 'and it says so');

-- indexes: with sequential scans off, the filters of each part of the report use the named indexes
set local enable_seqscan = off;
select alike(pg_temp.plan($$ select amount from public.desk_payments p where p.gym_id = 'd0000000-0000-4000-8000-000000000001' and p.kind = 'payment' and p.business_date between date '2026-11-01' and date '2026-11-30' $$), '%desk_payments_date_idx%'::text, 'payments by business_date use desk_payments_date_idx'::text);
select alike(pg_temp.plan($$ select amount from public.desk_expenses x where x.gym_id = 'd0000000-0000-4000-8000-000000000001' and x.kind = 'expense' and x.business_date between date '2026-11-01' and date '2026-11-30' $$), '%desk_expenses_date_idx%'::text, 'expenses by business_date use desk_expenses_date_idx'::text);
select alike(pg_temp.plan($$ select id from public.desk_sales s where s.gym_id = 'd0000000-0000-4000-8000-000000000001' and s.kind = 'sale' and s.business_date between date '2026-11-01' and date '2026-11-30' $$), '%desk_sales_date_idx%'::text, 'sales by business_date use desk_sales_date_idx'::text);
select alike(pg_temp.plan($$ select id from public.desk_subscriptions s where s.gym_id = 'd0000000-0000-4000-8000-000000000001' and s.created_at >= 1793476800000 and s.created_at < 1796068800000 $$), '%desk_subscriptions_created_idx%'::text, 'subscriptions by created_at ms bounds use desk_subscriptions_created_idx'::text);
select alike(pg_temp.plan($$ select id from public.desk_cash_session_events o where o.gym_id = 'd0000000-0000-4000-8000-000000000001' and o.kind = 'opened' and o.created_at >= 1793476800000 and o.created_at < 1796068800000 $$), '%desk_cash_events_kind_created_idx%'::text, 'opened cash sessions by created_at use desk_cash_events_kind_created_idx'::text);
select alike(pg_temp.plan($$ select id from public.desk_cash_session_events c where c.gym_id = 'd0000000-0000-4000-8000-000000000001' and c.session_id = 'cs1' and c.kind = 'closed' $$), '%desk_cash_events_session_idx%'::text, 'the closing of a session uses desk_cash_events_session_idx'::text);
select alike(pg_temp.plan($$ select id from public.desk_expenses v where v.gym_id = 'd0000000-0000-4000-8000-000000000001' and v.kind = 'expense_void' and v.void_of = 'e4' $$), '%desk_expenses_void_idx%'::text, 'the void of an expense uses desk_expenses_void_idx'::text);
select alike(pg_temp.plan($$ select id from public.desk_payments p where p.gym_id = 'd0000000-0000-4000-8000-000000000001' and p.subscription_id = 's1' $$), '%desk_payments_sub_idx%'::text, 'the N2 lookup index on payments is used'::text);
reset enable_seqscan;

-- the time limit rests on the role, not on the function
select ok((select exists (select 1 from pg_roles r, unnest(r.rolconfig) c where r.rolname = 'authenticated' and c like 'statement_timeout=%')), 'the authenticated role has a statement_timeout');
select ok((select not exists (select 1 from pg_proc p where p.proname = 'report_range' and p.proconfig::text ilike '%statement_timeout%')), 'the function sets no statement_timeout of its own');

select * from finish();
rollback;
