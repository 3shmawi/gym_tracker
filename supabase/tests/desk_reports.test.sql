-- Tests for Azm Desk W4a (pgTAP, migration 0036): the `desk_reports` permission,
-- report_today, gym_alerts_list, gym_alert_seen and private.desk_sub_end.
-- Run: supabase test db   (docs/designs/gym_desk.md §6.4, §6.8; docs/features/desk.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: owner (01), captain with desk_reports (02), captain with the four
--           training permissions only (03), trainee (04), captain for set_staff_access (06)
--   gym G2: owner (05)
-- auth users a0..0NN, people c0..0NN, memberships e0..0NN.
insert into auth.users (id, email, is_anonymous) values
  ('a0000000-0000-4000-8000-000000000001', 'rep-owner@example.test', false),
  ('a0000000-0000-4000-8000-000000000002', 'rep-captain@example.test', false),
  ('a0000000-0000-4000-8000-000000000003', 'rep-captain-plain@example.test', false),
  ('a0000000-0000-4000-8000-000000000004', 'rep-trainee@example.test', false),
  ('a0000000-0000-4000-8000-000000000005', 'rep-other-owner@example.test', false),
  ('a0000000-0000-4000-8000-000000000006', 'rep-captain-edit@example.test', false);

insert into public.gyms (id, name, is_demo) values
  ('d0000000-0000-4000-8000-000000000001', 'Reports Gym One', false),
  ('d0000000-0000-4000-8000-000000000002', 'Reports Gym Two', false);

insert into public.people (id, auth_user_id, display_name)
select ('c0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('a0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Person ' || n
  from generate_series(1, 6) as n;

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001', 'Owner', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000002', 'Captain Reports', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000003', 'Captain Plain', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000004', 'Trainee', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000005', 'd0000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000005', 'Other owner', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000006', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000006', 'Captain Edit', 'captain', 'active', now());

-- The captain with the permission (the owner does this with set_staff_access in the app).
update public.memberships
   set staff_permissions = array['desk_reports']
 where id = 'e0000000-0000-4000-8000-000000000002';


-- Desk mirror fixture (gym G1; the gym clock is Etc/GMT-2, UTC+2 with no DST) ----------
--   today T = the gym's business date now.
--   customers: k1 Zainab (sub s1: end T+5 after a 3-day extension), k2 (s2: closed freeze, ends T),
--     k3 (s3: open freeze), k4 (s4 + renewal s5 today), k5 archived (s7), k6 (new today: s6,
--     partial payments, a refund, a credit sale), k7 (voided s8), k8 (s9: no sessions left).
create temp sequence sq;
create temp table fx (today date);
insert into fx select (now() at time zone 'Etc/GMT-2')::date;
create temp table ids (k text primary key, id bigint);
create temp table rep (k text primary key, v jsonb);
grant all on fx, ids, rep to authenticated, anon;

-- the epoch ms of local date d at time t in the gym clock
create function pg_temp.ms(d date, t time) returns bigint language sql as $$
  select (extract(epoch from ((d + t) at time zone 'Etc/GMT-2')) * 1000)::bigint $$;

insert into public.gym_desks (id, gym_id, device_name, key_hash, status, last_seen_at) values
  ('f0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001', 'Reception PC', repeat('a', 64), 'active', now() - interval '5 minutes');

insert into public.desk_settings (id, created_at, staff_id, tx_id, time_zone, discount_limit_pct, cash_diff_alert,
  receipt_header, wa_templates, updated_at, gym_id, desk_id, server_seq)
values ('gym', 1, 'st1', 'tx-set', 'Etc/GMT-2', 10, 0, '', '{}', 1, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));

insert into public.desk_desk_staff (id, created_at, staff_id, tx_id, name, role, permissions, active, updated_at, gym_id, desk_id, server_seq)
values ('st1', 1, 'st1', 'tx-st', 'Mona', 'owner', '[]', 1, 1, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));

insert into public.desk_customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, updated_at, archived_at, gym_id, desk_id, server_seq)
select k.id, 1, 'st1', 'tx-c-' || k.id, k.name, k.phone, 'bc-' || k.id, 'desk', 1, k.archived, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from (values
    ('k1', 'Zainab Hassanein', '01012345678', null::bigint),
    ('k2', 'Omar Farouk', '01122334455', null),
    ('k3', 'Layla Mansour', '01233445566', null),
    ('k4', 'Hassan Ali', '01544556677', null),
    ('k5', 'Archived Person', '01655667788', 5),
    ('k6', 'Debt Dan', '01766778899', null),
    ('k7', 'Voided Vic', '01877889900', null),
    ('k8', 'Sess Sam', '01988990011', null)) as k (id, name, phone, archived);

insert into public.desk_packages (id, created_at, staff_id, tx_id, name, days, sessions, list_price, "private", active, updated_at, gym_id, desk_id, server_seq)
values ('pk1', 1, 'st1', 'tx-pk1', 'Monthly', 30, null, 30000, 0, 1, 1, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')),
       ('pk2', 1, 'st1', 'tx-pk2', 'Ten sessions', 30, 10, 25000, 0, 1, 1, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));

-- subscriptions: id, customer, package, days, sessions, start offset (days from T), created_at, agreed price
insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, pkg_sessions,
  start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
select s.id, s.created_at, 'st1', 'tx-' || s.id, s.customer, s.pkg, 'Pkg', s.days, s.sessions,
       (select today from fx) + s.start_off, s.price, 0, s.price, 'desk', 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from (values
    ('s1', 'k1', 'pk1', 30, null::bigint, -27, pg_temp.ms((select today from fx) - 27, '10:00'), 30000),
    ('s2', 'k2', 'pk1', 30, null, -35, pg_temp.ms((select today from fx) - 35, '10:00'), 30000),
    ('s3', 'k3', 'pk1', 30, null, -10, pg_temp.ms((select today from fx) - 10, '10:00'), 30000),
    ('s4', 'k4', 'pk1', 30, null, -5, pg_temp.ms((select today from fx) - 5, '10:00'), 20000),
    ('s5', 'k4', 'pk1', 30, null, 25, pg_temp.ms((select today from fx), '11:00'), 18000),
    ('s6', 'k6', 'pk2', 30, 10, 0, pg_temp.ms((select today from fx), '00:30'), 25000),
    ('s7', 'k5', 'pk1', 30, null, -27, pg_temp.ms((select today from fx) - 27, '10:00'), 20000),
    ('s8', 'k7', 'pk1', 30, null, 0, pg_temp.ms((select today from fx), '09:00'), 99999),
    ('s9', 'k8', 'pk2', 30, 2, -27, pg_temp.ms((select today from fx) - 27, '10:00'), 10000)
  ) as s (id, customer, pkg, days, sessions, start_off, created_at, price);

-- events: s1 +3 days; s2 frozen T-20 .. unfrozen T-14 (6 days); s3 frozen T-2 (open); s8 voided
insert into public.desk_subscription_events (id, created_at, staff_id, tx_id, subscription_id, kind, on_date, days, gym_id, desk_id, server_seq)
select e.id, e.created_at, 'st1', 'tx-' || e.id, e.sub, e.kind, (select today from fx) + e.off, e.days, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from (values
    ('ev1', 's1', 'extended', 0, 3, 1000),
    ('ev2', 's2', 'frozen', -20, null::bigint, 2000),
    ('ev3', 's2', 'unfrozen', -14, null, 3000),
    ('ev4', 's3', 'frozen', -2, null, 4000),
    ('ev5', 's8', 'voided', 0, null, 5000)
  ) as e (id, sub, kind, off, days, created_at);

-- payments: id, customer, kind, amount, method, subscription, sale, refund_of, session, date offset, tx
insert into public.desk_sales (id, created_at, staff_id, tx_id, customer_id, kind, void_of, on_credit, cash_session_id, business_date, gym_id, desk_id, server_seq)
values ('sa1', 1, 'st1', 'tx-sa1', 'k6', 'sale', null, 1, 'cs1', (select today from fx), 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')),
       ('sa2', 2, 'st1', 'tx-sa2', 'k6', 'sale', null, 1, 'cs1', (select today from fx), 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')),
       ('sa2v', 3, 'st1', 'tx-sa2v', 'k6', 'sale_void', 'sa2', 1, 'cs1', (select today from fx), 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));

insert into public.desk_products (id, created_at, staff_id, tx_id, name, price, active, updated_at, gym_id, desk_id, server_seq)
values ('pr1', 1, 'st1', 'tx-pr1', 'Water', 1000, 1, 1, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));

insert into public.desk_sale_lines (id, created_at, staff_id, tx_id, sale_id, product_id, qty, unit_price, discount, agreed_price, gym_id, desk_id, server_seq)
values ('l1', 1, 'st1', 'tx-sa1', 'sa1', 'pr1', 3, 1000, 0, 3000, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')),
       ('l2', 1, 'st1', 'tx-sa1', 'sa1', 'pr1', 2, 1000, 0, 2000, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')),
       ('l3', 1, 'st1', 'tx-sa2', 'sa2', 'pr1', 7, 1111, 0, 7777, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));

insert into public.desk_payments (id, created_at, staff_id, tx_id, customer_id, kind, amount, method, subscription_id, sale_id,
  refund_of, cash_session_id, business_date, source, gym_id, desk_id, server_seq)
select p.id, 1, 'st1', p.tx, p.customer, p.kind, p.amount, p.method, p.sub, p.sale, p.refund_of, p.session,
       (select today from fx) + p.off, 'desk', 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from (values
    -- today
    ('p1', 'tx-s6', 'k6', 'payment', 10000, 'cash', 's6', null, null, 'cs1', 0),
    ('p2', 'tx-col0', 'k6', 'payment', 5000, 'card', 's6', null, null, null, 0),
    ('p3', 'tx-sa1', 'k6', 'payment', 500, 'cash', null, 'sa1', null, 'cs1', 0),
    ('p4', 'tx-col', 'k6', 'payment', 1000, 'transfer', null, 'sa1', null, null, 0),
    ('p5', 'tx-s5', 'k4', 'payment', 18000, 'wallet', 's5', null, null, null, 0),
    ('p6', 'tx-misc', null, 'payment', 700, 'cash', null, null, null, 'cs1', 0),
    ('r1', 'tx-ref', 'k6', 'refund', 2000, 'cash', 's6', null, 'p1', 'cs1', 0),
    -- not today
    ('r0', 'tx-ref0', 'k6', 'refund', 999, 'cash', 's6', null, 'p1', null, -1),
    ('p10', 'tx-s1', 'k1', 'payment', 30000, 'cash', 's1', null, null, null, -27),
    ('p11', 'tx-s2', 'k2', 'payment', 35000, 'cash', 's2', null, null, null, -35),
    ('p12', 'tx-s3', 'k3', 'payment', 12000, 'cash', 's3', null, null, null, -10),
    ('p13', 'tx-s4', 'k4', 'payment', 20000, 'cash', 's4', null, null, null, -5),
    ('p14', 'tx-s9', 'k8', 'payment', 10000, 'cash', 's9', null, null, null, -27)
  ) as p (id, tx, customer, kind, amount, method, sub, sale, refund_of, session, off)
 order by (p.refund_of is not null), p.id;

-- expenses: e1 1500 drawer, e2 4000 stock purchase, e3 2500 drawer voided by e3v, e4 yesterday
insert into public.desk_expenses (id, created_at, staff_id, tx_id, category, amount, kind, void_of, paid_from_drawer, cash_session_id, business_date, gym_id, desk_id, server_seq)
select x.id, 1, 'st1', 'tx-' || x.id, x.cat, x.amount, x.kind, x.void_of, x.drawer, x.session,
       (select today from fx) + x.off, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from (values
    ('e1', 'cleaning', 1500, 'expense', null, 1, 'cs1', 0),
    ('e2', 'stock_purchase', 4000, 'expense', null, 0, null, 0),
    ('e3', 'maintenance', 2500, 'expense', null, 1, 'cs1', 0),
    ('e3v', 'maintenance', 2500, 'expense_void', 'e3', 1, 'cs1', 0),
    ('e4', 'cleaning', 800, 'expense', null, 0, null, -1)
  ) as x (id, cat, amount, kind, void_of, drawer, session, off)
 order by (x.void_of is not null), x.id;

-- cash sessions: cs1 open (float 20000, by Mona); cs0 opened and closed yesterday
insert into public.desk_cash_session_events (id, created_at, staff_id, tx_id, session_id, kind, "float", gym_id, desk_id, server_seq)
values ('cs0', pg_temp.ms((select today from fx) - 1, '08:00'), 'st1', 'tx-cs0', 'cs0', 'opened', 5000, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')),
       ('cs0c', pg_temp.ms((select today from fx) - 1, '20:00'), 'st1', 'tx-cs0c', 'cs0', 'closed', null, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')),
       ('cs1', pg_temp.ms((select today from fx), '08:00'), 'st1', 'tx-cs1', 'cs1', 'opened', 20000, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));

-- check-ins: ci1/ci2/ci3/ci4 count today, ci5 duplicates k1, ci6 is voided, ci7 is refused;
-- yesterday: k8 and k1; two older ones use up s9's two sessions
insert into public.desk_check_ins (id, created_at, staff_id, tx_id, customer_id, subscription_id, "at", result, business_date, gym_id, desk_id, server_seq)
select c.id, 1, 'st1', 'tx-' || c.id, c.customer, c.sub, pg_temp.ms((select today from fx) + c.off, c.t), c.result,
       (select today from fx) + c.off, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from (values
    ('ci1', 'k1', 's1', 0, time '10:30', 'ok'),
    ('ci2', 'k2', 's2', 0, time '10:45', 'ok'),
    ('ci3', 'k4', 's4', 0, time '17:05', 'ok'),
    ('ci4', 'k6', 's6', 0, time '00:40', 'override'),
    ('ci5', 'k1', 's1', 0, time '11:00', 'override'),
    ('ci6', 'k3', 's3', 0, time '12:00', 'ok'),
    ('ci7', 'k8', 's9', 0, time '12:30', 'frozen'),
    ('ciy1', 'k8', 's9', -1, time '09:00', 'ok'),
    ('ciy2', 'k1', 's1', -1, time '09:30', 'ok'),
    ('cio1', 'k8', 's9', -2, time '09:00', 'ok')
  ) as c (id, customer, sub, off, t, result);
insert into public.desk_check_in_voids (id, created_at, staff_id, tx_id, check_in_id, reason, gym_id, desk_id, server_seq)
values ('v1', 1, 'st1', 'tx-v1', 'ci6', 'wrong member', 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));

-- alerts of G1: the oldest is 3 days old, the second is seen, the third carries a customer id in refs
insert into public.gym_alerts (gym_id, at, kind, staff_name, amount, reason, refs, seen_at) values
  ('d0000000-0000-4000-8000-000000000001', now() - interval '3 days', 'void', 'Mona', 100, 'old', '{}', null),
  ('d0000000-0000-4000-8000-000000000001', now(), 'refund', 'Mona', 2000, null, '{}', now()),
  ('d0000000-0000-4000-8000-000000000001', now(), 'void', 'Mona', null, 'typo', '{"customer_id": "k1", "void_of": "s1"}', null),
  ('d0000000-0000-4000-8000-000000000001', now(), 'override', 'Mona', null, 'friend', '{}', null),
  ('d0000000-0000-4000-8000-000000000001', now(), 'cash_difference', 'Mona', -300, null, '{}', null),
  ('d0000000-0000-4000-8000-000000000001', now(), 'extended', 'Mona', 3, 'sick', '{}', null),
  ('d0000000-0000-4000-8000-000000000001', now(), 'pin_lockout', 'Mona', null, null, '{}', null),
  ('d0000000-0000-4000-8000-000000000001', now(), 'owner_pin_used', 'Mona', null, 'unlocked refund', '{}', null);
insert into public.gym_alerts (gym_id, kind) values ('d0000000-0000-4000-8000-000000000002', 'void');

insert into ids select 'first', min(id) from public.gym_alerts where gym_id = 'd0000000-0000-4000-8000-000000000001';
insert into ids select 'void_refs', id from public.gym_alerts where gym_id = 'd0000000-0000-4000-8000-000000000001' and reason = 'typo';
insert into ids select 'other_gym', id from public.gym_alerts where gym_id = 'd0000000-0000-4000-8000-000000000002';
insert into ids select 'newest', max(id) from public.gym_alerts where gym_id = 'd0000000-0000-4000-8000-000000000001';

-- one held record from the old PC (what desk_held_txs counts)
insert into public.desk_txs (tx_id, gym_id, desk_id, first_seq, last_seq, last_hash, payload_hash, status, payload)
values ('tx-held', 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', 1, 1, repeat('0', 64), repeat('0', 64), 'held', '{"ops": []}');

select plan(124);

-- Grants ------------------------------------------------------------------------------
select is(
  (select count(*)::int
     from unnest(array[
       'public.report_today(uuid)', 'public.gym_alerts_list(uuid,bigint,integer)',
       'public.gym_alert_seen(uuid,bigint[])']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute')
       or not has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the report RPCs run for authenticated only');
select is(
  (select count(*)::int
     from unnest(array[
       'private.desk_zone(uuid)', 'private.desk_sub_voided(uuid,text)', 'private.desk_sub_end(uuid,text)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the private report helpers are closed to anon and authenticated');
select ok(not has_function_privilege('anon', 'private.can_reports(uuid)', 'execute'), 'anon cannot run can_reports');

-- anon ----------------------------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.report_today('d0000000-0000-4000-8000-000000000001') $$, '42501', null, 'anon cannot read report_today');
select throws_ok($$ select public.gym_alerts_list('d0000000-0000-4000-8000-000000000001') $$, '42501', null, 'anon cannot read gym_alerts_list');
select throws_ok($$ select public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', array[1]::bigint[]) $$, '42501', null, 'anon cannot call gym_alert_seen');
reset role;
reset request.jwt.claims;

-- who may read ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.report_today('d0000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'a trainee cannot read report_today');
select throws_ok($$ select public.gym_alerts_list('d0000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'a trainee cannot read gym_alerts_list');
select throws_ok($$ select public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', array[1]::bigint[]) $$, '42501', 'forbidden', 'a trainee cannot call gym_alert_seen');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.report_today('d0000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'a captain without desk_reports cannot read report_today');
select throws_ok($$ select public.gym_alerts_list('d0000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'a captain without desk_reports cannot read gym_alerts_list');
select throws_ok($$ select public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', array[1]::bigint[]) $$, '42501', 'forbidden', 'a captain without desk_reports cannot call gym_alert_seen');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.report_today('d0000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'the owner of another gym cannot read report_today');
select throws_ok($$ select public.gym_alerts_list('d0000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'the owner of another gym cannot read gym_alerts_list');
select throws_ok($$ select public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', array[1]::bigint[]) $$, '42501', 'forbidden', 'the owner of another gym cannot call gym_alert_seen');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.report_today('d0000000-0000-4000-8000-000000000099') $$, '42501', 'forbidden', 'an unknown gym is forbidden');
select throws_ok($$ select public.report_today(null) $$, '42501', 'forbidden', 'a null gym is forbidden');
insert into rep select 'owner', public.report_today('d0000000-0000-4000-8000-000000000001');
insert into rep select 'owner_alerts', public.gym_alerts_list('d0000000-0000-4000-8000-000000000001');
insert into rep select 'owner_alerts3', public.gym_alerts_list('d0000000-0000-4000-8000-000000000001', null, 3);
insert into rep select 'owner_page2', public.gym_alerts_list('d0000000-0000-4000-8000-000000000001', (select id from ids where k = 'void_refs'), 100);
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
insert into rep select 'captain', public.report_today('d0000000-0000-4000-8000-000000000001');
insert into rep select 'captain_alerts', public.gym_alerts_list('d0000000-0000-4000-8000-000000000001');
select throws_ok($$ select public.report_today('d0000000-0000-4000-8000-000000000002') $$, '42501', 'forbidden', 'a captain with desk_reports cannot read another gym');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
insert into rep select 'g2', public.report_today('d0000000-0000-4000-8000-000000000002');
reset role;
reset request.jwt.claims;
select is((select jsonb_typeof(v) from rep where k = 'captain'), 'object', 'a captain with desk_reports gets the report');
select is((select jsonb_typeof(v->'alerts') from rep where k = 'captain_alerts'), 'array', 'a captain with desk_reports gets the alerts');
select is((select v from rep where k = 'captain') - 'attention', (select v from rep where k = 'owner') - 'attention', 'the captain sees the same numbers as the owner');
select is((select jsonb_typeof(v) from rep where k = 'owner'), 'object', 'the owner gets the report');

-- report_today (owner) -------------------------------------------------------------------
select is((select v->>'date' from rep where k = 'owner'), (select today::text from fx), 'the date is the gym business date');
select is((select v->'desk'->>'state' from rep where k = 'owner'), 'active', 'the desk is active');
select is((select v->'desk'->>'device_name' from rep where k = 'owner'), 'Reception PC', 'the device name');
select ok((select v->>'as_of' is not null and v->>'as_of' = v->'desk'->>'last_seen_at' from rep where k = 'owner'), 'as_of is the desk last_seen_at');
select is((select v->'money_in' from rep where k = 'owner'),
  '{"total": 35200, "sales": 500, "collections": 6700, "subscriptions": 28000,
    "by_method": {"cash": 11200, "card": 5000, "wallet": 18000, "transfer": 1000}}'::jsonb,
  'money in by type and by method');
select is((select (v->>'refunds')::int from rep where k = 'owner'), 2000, 'refunds of today only');
select is((select (v->>'money_out')::int from rep where k = 'owner'), 5500, 'money out: voided and old expenses left out, stock purchase counted');
select is((select (v->'cash'->>'open')::boolean from rep where k = 'owner'), true, 'a cash session is open');
select is((select (v->'cash'->>'expected')::int from rep where k = 'owner'), 27700, 'expected cash: float + cash in - cash refunds - drawer expenses net of voids');
select is((select v->'cash'->>'staff_name' from rep where k = 'owner'), 'Mona', 'the session opener');
select ok((select v->'cash'->>'opened_at' is not null from rep where k = 'owner'), 'opened_at is set');
select is((select (v->'check_ins'->>'today')::int from rep where k = 'owner'), 4, 'check-ins today: one per customer, no void, no refused result');
select is((select (v->'check_ins'->>'yesterday')::int from rep where k = 'owner'), 2, 'check-ins yesterday');
select is((select v->'check_ins'->'by_hour' from rep where k = 'owner'),
  '[1,0,0,0,0,0,0,0,0,0,2,0,0,0,0,0,0,1,0,0,0,0,0,0]'::jsonb, 'check-ins by hour in the gym zone');
select is((select v->'new_subscriptions' from rep where k = 'owner'),
  '{"total": 2, "renewals": 1, "new": 1}'::jsonb, 'new subscriptions: a renewal, a new one, no voided');
select is((select (v->>'expiring_week')::int from rep where k = 'owner'), 2, 'expiring this week: extension and closed freeze count, open freeze, archived, no-sessions and voided do not');
select is((select v->'debts' from rep where k = 'owner'), '{"total": 54499, "customers": 3}'::jsonb,
  'debts: partial payments, a refund, a credit sale; paid-ahead, voided and paid are not debts');
select is((select jsonb_array_length(v->'attention') from rep where k = 'owner'), 3, 'attention holds at most 3 alerts');
select is((select jsonb_agg(a->>'kind' order by ord) from rep, jsonb_array_elements(v->'attention') with ordinality as t(a, ord) where k = 'owner'),
  '["owner_pin_used", "pin_lockout", "extended"]'::jsonb, 'attention: the newest unseen alerts of today');
select is((select jsonb_array_length(v->'check_ins'->'by_hour') from rep where k = 'g2'), 24, 'by_hour always has 24 entries');
select is((select v->'desk'->>'state' from rep where k = 'g2'), 'none', 'a gym without a desk: state none');
select is((select v->'as_of' from rep where k = 'g2'), 'null'::jsonb, 'a gym without a desk: as_of is null');
select is((select v->'cash' from rep where k = 'g2'), '{"open": false, "expected": null, "opened_at": null, "staff_name": null}'::jsonb, 'a gym without a desk: no cash session');
select is((select v->'money_in'->>'total' from rep where k = 'g2'), '0', 'an empty gym has no money in');
select is((select v->'debts' from rep where k = 'g2'), '{"total": 0, "customers": 0}'::jsonb, 'an empty gym has no debts');
select is(private.desk_zone('d0000000-0000-4000-8000-000000000001'), 'Etc/GMT-2', 'the gym zone comes from desk_settings');
select is(private.desk_zone('d0000000-0000-4000-8000-000000000002'), 'Africa/Cairo', 'the default zone is Africa/Cairo');

-- private.desk_sub_end ---------------------------------------------------------------------
select is(private.desk_sub_end('d0000000-0000-4000-8000-000000000001', 's4'), (select today + 24 from fx), 'end = start + days - 1');
select is(private.desk_sub_end('d0000000-0000-4000-8000-000000000001', 's1'), (select today + 5 from fx), 'an extension moves the end date');
select is(private.desk_sub_end('d0000000-0000-4000-8000-000000000001', 's2'), (select today from fx), 'a closed freeze moves the end date by its days');
select is(private.desk_sub_end('d0000000-0000-4000-8000-000000000001', 's3'), null::date, 'an open freeze has no end date');
select is(private.desk_sub_end('d0000000-0000-4000-8000-000000000001', 'nope'), null::date, 'an unknown subscription has no end date');
select is(private.desk_sub_end('d0000000-0000-4000-8000-000000000002', 's1'), null::date, 'another gym''s subscription is not found');
select is(private.desk_sub_voided('d0000000-0000-4000-8000-000000000001', 's8'), true, 'a voided subscription is voided');
select is(private.desk_sub_voided('d0000000-0000-4000-8000-000000000001', 's1'), false, 'a normal subscription is not voided');

-- personal data ------------------------------------------------------------------------------
select ok((select v::text !~* '(zainab|hassanein|omar|farouk|layla|debt dan|01012345678|01122334455|01766778899)' from rep where k = 'captain'),
  'a captain''s report has no customer name or phone');
select ok((select v::text !~* '(zainab|hassanein|omar|farouk|layla|debt dan|01012345678|01122334455|01766778899)' from rep where k = 'captain_alerts'),
  'a captain''s alerts have no customer name or phone');
select ok((select v::text !~* '(zainab|hassanein|omar|farouk|layla|debt dan|01012345678|01122334455|01766778899)' from rep where k = 'owner'),
  'the report has no customer name or phone even for the owner');
select ok((select v::text !~* '(zainab|hassanein|omar|farouk|layla|debt dan|01012345678|01122334455|01766778899)' from rep where k = 'owner_alerts'),
  'the alerts have no customer name or phone');
select ok((select a->'refs' ? 'customer_id' from rep, jsonb_array_elements(v->'alerts') a where k = 'owner_alerts' and a->>'reason' = 'typo'),
  'the owner sees the ids in refs');
select ok((select not (a->'refs' ? 'customer_id') and a->'refs' ? 'void_of' from rep, jsonb_array_elements(v->'alerts') a where k = 'captain_alerts' and a->>'reason' = 'typo'),
  'a captain gets refs without the customer id');

-- gym_alerts_list ------------------------------------------------------------------------------
select is((select jsonb_array_length(v->'alerts') from rep where k = 'owner_alerts'), 8, 'all 8 alerts');
select is((select (v->>'unseen')::int from rep where k = 'owner_alerts'), 7, '7 alerts are unseen');
select is((select (v->>'held')::int from rep where k = 'owner_alerts'), 1, 'the owner sees the held records count');
select is((select (v->>'held')::int from rep where k = 'captain_alerts'), 0, 'a captain gets held = 0');
select is((select (v->>'unseen')::int from rep where k = 'captain_alerts'), 7, 'a captain gets the unseen count');
select is((select v->>'has_more' from rep where k = 'owner_alerts'), 'false', 'no more pages when everything fits');
select is((select (v->'alerts'->0->>'id')::bigint from rep where k = 'owner_alerts'), (select id from ids where k = 'newest'), 'newest first');
select is((select v->'alerts'->0->>'kind' from rep where k = 'owner_alerts'), 'owner_pin_used', 'the newest alert');
select is((select (v->'alerts'->7->>'id')::bigint from rep where k = 'owner_alerts'), (select id from ids where k = 'first'), 'the oldest is last');
select is((select v->'alerts'->6->>'seen' from rep where k = 'owner_alerts'), 'true', 'a seen alert says so');
select is((select jsonb_array_length(v->'alerts') from rep where k = 'owner_alerts3'), 3, 'the limit is respected');
select is((select v->>'has_more' from rep where k = 'owner_alerts3'), 'true', 'more pages after a short page');
select is((select jsonb_array_length(v->'alerts') from rep where k = 'owner_page2'), 2, 'keyset pagination: only ids below p_before');
select ok((select (v->'alerts'->0->>'id')::bigint < (select id from ids where k = 'void_refs') from rep where k = 'owner_page2'), 'the next page starts below the cursor');
select is((select count(*)::int from rep, jsonb_object_keys(v->'alerts'->0) where k = 'owner_alerts'), 8, 'an alert has exactly 8 keys');
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is(jsonb_array_length((public.gym_alerts_list('d0000000-0000-4000-8000-000000000001', null, 0))->'alerts'), 1, 'a limit of 0 is clamped to 1');
select is(jsonb_array_length((public.gym_alerts_list('d0000000-0000-4000-8000-000000000001', null, -5))->'alerts'), 1, 'a negative limit is clamped to 1');
select is(jsonb_array_length((public.gym_alerts_list('d0000000-0000-4000-8000-000000000001', null, 1000))->'alerts'), 8, 'a huge limit is clamped to 100');
select is(jsonb_array_length((public.gym_alerts_list('d0000000-0000-4000-8000-000000000001', null, null))->'alerts'), 8, 'a null limit means the default');
select is(jsonb_array_length((public.gym_alerts_list('d0000000-0000-4000-8000-000000000001', 0, 10))->'alerts'), 0, 'a cursor of 0 gives an empty page');
reset role;
reset request.jwt.claims;

-- gym_alert_seen ---------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is(public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', array[(select id from ids where k = 'void_refs'), (select id from ids where k = 'first')]), 2, 'two alerts marked seen');
select is(public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', array[(select id from ids where k = 'void_refs'), (select id from ids where k = 'first')]), 0, 'marking again changes nothing');
select is((public.gym_alerts_list('d0000000-0000-4000-8000-000000000001'))->>'unseen', '5', 'the unseen count went down');
select is(public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', array[(select id from ids where k = 'other_gym')]), 0, 'an alert of another gym is not touched');
select is(public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', '{}'::bigint[]), 0, 'an empty list marks nothing');
select throws_ok($$ select public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', (select array_agg(g::bigint) from generate_series(1, 201) g)) $$, '22023', 'invalid_ids', 'more than 200 ids are refused');
select lives_ok($$ select public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', (select array_agg(g::bigint) from generate_series(1, 200) g)) $$, '200 ids are fine');
select throws_ok($$ select public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', null) $$, '22023', 'invalid_ids', 'a null list is refused');
select throws_ok($$ select public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', array[1, null]::bigint[]) $$, '22023', 'invalid_ids', 'a null id is refused');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select is(public.gym_alert_seen('d0000000-0000-4000-8000-000000000002', array[(select id from ids where k = 'first')]), 0, 'the other owner cannot mark G1 alerts (wrong gym id for them)');
reset role;
reset request.jwt.claims;
select is((select seen_at is null from public.gym_alerts where id = (select id from ids where k = 'other_gym')), true, 'the other gym alert is still unseen');
select is((select seen_at is not null from public.gym_alerts where id = (select id from ids where k = 'first')), true, 'the first alert is seen');
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.gym_alert_seen('d0000000-0000-4000-8000-000000000001', array[(select id from ids where k = 'newest')]) $$, 'a captain with desk_reports can mark alerts');
reset role;
reset request.jwt.claims;
select is((select seen_at is not null from public.gym_alerts where id = (select id from ids where k = 'newest')), true, 'the captain''s mark is stored');
select is((select count(*)::int from public.gym_alerts where gym_id = 'd0000000-0000-4000-8000-000000000001' and seen_at is not null and id > (select id from ids where k = 'first') + 100), 0, 'only the asked alerts changed');

-- cash session closed ------------------------------------------------------------------------------
insert into public.desk_cash_session_events (id, created_at, staff_id, tx_id, session_id, kind, counted, expected, gym_id, desk_id, server_seq)
values ('cs1c', 2, 'st1', 'tx-cs1c', 'cs1', 'closed', 27700, 27700, 'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((public.report_today('d0000000-0000-4000-8000-000000000001'))->'cash'->>'open', 'false', 'a closed session is no longer open');
reset role;
reset request.jwt.claims;

-- permission list ----------------------------------------------------------------------------------
select is((select staff_permissions from public.memberships where id = 'e0000000-0000-4000-8000-000000000003'),
  array['templates_exercises', 'members_view', 'members_plans', 'members_manage'], 'a new captain still gets the four training permissions by default');
select is((select staff_permissions from public.memberships where id = 'e0000000-0000-4000-8000-000000000002'),
  array['desk_reports'], 'desk_reports can stand alone');
select throws_ok($$ update public.memberships set staff_permissions = array['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports', 'members_view', 'members_view'] where id = 'e0000000-0000-4000-8000-000000000003' $$,
  '23514', null, 'seven entries break the shape check (six fit since 0054 added members_body)');
select throws_ok($$ update public.memberships set staff_permissions = array['desk_report'] where id = 'e0000000-0000-4000-8000-000000000003' $$,
  '23514', null, 'an unknown permission breaks the shape check');
select lives_ok($$ update public.memberships set staff_permissions = array['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports'] where id = 'e0000000-0000-4000-8000-000000000003' $$,
  'all five permissions fit the shape check');
update public.memberships set staff_permissions = array['templates_exercises', 'members_view', 'members_plans', 'members_manage'] where id = 'e0000000-0000-4000-8000-000000000003';
select is(private.clean_staff_permissions(array['desk_reports', 'members_view']), array['members_view', 'desk_reports'], 'clean_staff_permissions accepts desk_reports in canonical order');
select throws_ok($$ select private.clean_staff_permissions(array['desk_reports', 'money']) $$, '22023', 'invalid_permissions', 'clean_staff_permissions refuses an unknown value');
select throws_ok($$ select private.can('d0000000-0000-4000-8000-000000000001', 'desk_report') $$, '22023', 'invalid_permission', 'private.can refuses an unknown permission');
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000006', array['members_view', 'desk_reports'], true, null) $$, 'set_staff_access accepts desk_reports');
select is((select staff_permissions from public.memberships where id = 'e0000000-0000-4000-8000-000000000006'), array['members_view', 'desk_reports'], 'the permission is stored in canonical order');
select lives_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000006', array['desk_reports', 'members_manage', 'members_plans', 'members_view', 'templates_exercises'], true, null) $$, 'set_staff_access accepts all five');
select is((select cardinality(staff_permissions) from public.memberships where id = 'e0000000-0000-4000-8000-000000000006'), 5, 'a captain can hold five permissions');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000006', array['desk_reports', 'members_manage', 'members_plans', 'members_view', 'templates_exercises', 'nope'], true, null) $$,
  '22023', 'invalid_permissions', 'six permissions (one unknown) are refused');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000006', array['desk_report'], true, null) $$,
  '22023', 'invalid_permissions', 'an unknown permission is refused');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000006', array['members_manage', 'desk_reports'], true, null) $$,
  '22023', 'invalid_permissions', 'the implications still hold: manage needs view');
select lives_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000006', array['desk_reports'], true, null) $$, 'set_staff_access accepts desk_reports alone');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000006","role":"authenticated","is_anonymous":false}';
select is(private.can('d0000000-0000-4000-8000-000000000001', 'desk_reports'), true, 'private.can: a captain with desk_reports');
select is(private.can('d0000000-0000-4000-8000-000000000001', 'members_view'), false, 'private.can: desk_reports does not give members_view');
select is(private.can_reports('d0000000-0000-4000-8000-000000000001'), true, 'can_reports: a captain with desk_reports');
select is(private.can_for('desk_reports', 'e0000000-0000-4000-8000-000000000004'), true, 'private.can_for accepts desk_reports');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
select is(private.can_reports('d0000000-0000-4000-8000-000000000001'), false, 'can_reports: a captain with the four training permissions');
select is(private.can_for('desk_reports', 'e0000000-0000-4000-8000-000000000004'), false, 'private.can_for: no desk_reports, no access');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is(private.can_reports('d0000000-0000-4000-8000-000000000001'), true, 'can_reports: the owner');
select is(private.can_reports('d0000000-0000-4000-8000-000000000002'), false, 'can_reports: the owner of another gym');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}';
select is(private.can_reports('d0000000-0000-4000-8000-000000000001'), false, 'can_reports: a trainee');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
