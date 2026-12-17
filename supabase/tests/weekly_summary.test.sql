-- Tests for Azm Desk D2b (pgTAP, migration 0047): the owner's weekly summary
-- (private.report_range_core, private.weekly_summary_build / _run, the hourly
-- hook, gym_alerts kind, weekly_summary_latest, the opt-out, push_claim's
-- `summary` and the retention).
-- Run: supabase test db   (docs/designs/retention_insights.md §5 K5-K10, §6.2)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1 (Africa/Cairo, active desk): owner (01), captain with desk_reports (02),
--           captain without it (03), trainee (04)
--   gym G2: owner (05), its desk is retired
--   gym G3: owner (06), active desk, but the gym is deleted
-- The week under test is Saturday 2026-11-07 ... Friday 2026-11-13 (Cairo is UTC+2 then);
-- the week before it is 2026-10-31 ... 2026-11-06.
insert into auth.users (id, email, is_anonymous) values
  ('a0000000-0000-4000-8000-000000000001', 'ws-owner@example.test', false),
  ('a0000000-0000-4000-8000-000000000002', 'ws-captain@example.test', false),
  ('a0000000-0000-4000-8000-000000000003', 'ws-captain-plain@example.test', false),
  ('a0000000-0000-4000-8000-000000000004', 'ws-trainee@example.test', false),
  ('a0000000-0000-4000-8000-000000000005', 'ws-other-owner@example.test', false),
  ('a0000000-0000-4000-8000-000000000006', 'ws-deleted-owner@example.test', false);
insert into public.gyms (id, name, is_demo, deleted_at) values
  ('d0000000-0000-4000-8000-000000000001', 'Summary Gym One', false, null),
  ('d0000000-0000-4000-8000-000000000002', 'Summary Gym Two', false, null),
  ('d0000000-0000-4000-8000-000000000003', 'Summary Gym Three', false, now());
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
  ('e0000000-0000-4000-8000-000000000006', 'd0000000-0000-4000-8000-000000000003', 'c0000000-0000-4000-8000-000000000006', 'Deleted owner', 'owner', 'active', now());
update public.memberships set staff_permissions = array['desk_reports'] where id = 'e0000000-0000-4000-8000-000000000002';
update public.memberships set staff_permissions = array['members_view'] where id = 'e0000000-0000-4000-8000-000000000003';

insert into public.gym_desks (id, gym_id, device_name, key_hash, status, last_seen_at) values
  ('f0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001', 'Reception PC', repeat('a', 64), 'active', timestamptz '2026-11-13 20:00+02'),
  ('f0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-000000000002', 'Old PC', repeat('b', 64), 'retired', timestamptz '2026-11-13 20:00+02'),
  ('f0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-000000000003', 'Gone PC', repeat('c', 64), 'active', timestamptz '2026-11-13 20:00+02');

create temp sequence sq;
-- G1's desk data: the common columns of every mirror row are gym, desk and sequence.
insert into public.desk_settings (id, created_at, staff_id, tx_id, time_zone, discount_limit_pct, cash_diff_alert, receipt_header, wa_templates, updated_at, gym_id, desk_id, server_seq)
values ('gym', 1, 'st1', 'tx-set', 'Africa/Cairo', 10, 500, '', '{}', 1,
        'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));
insert into public.desk_customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, updated_at, gym_id, desk_id, server_seq)
select k, 1, 'st1', 'tx-c-' || k, 'Zainab Hassanein ' || k, '01012345678', 'bc-' || k, 'desk', 1,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from unnest(array['k1', 'k2', 'k3', 'k4']) as k;
insert into public.desk_packages (id, created_at, staff_id, tx_id, name, days, sessions, list_price, "private", active, updated_at, gym_id, desk_id, server_seq)
values ('pk1', 1, 'st1', 'tx-pk1', 'Monthly', 30, null, 30000, 0, 1, 1,
        'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));
-- k2: an old subscription (before the week); k1: new on 11-08, renews on 11-12; k2 renews on 11-09;
-- k4: sold on 11-10 and voided (not counted); k3: running now and never visited (stopped coming).
insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, pkg_sessions, start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
select s.id, (extract(epoch from s.at) * 1000)::bigint, 'st1', 'tx-' || s.id, s.customer, 'pk1', 'Monthly', s.days, null, s.start, 30000, 0, 30000, 'desk',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from (values
    ('s0', 'k2', timestamptz '2026-10-20 12:00+02', date '2026-10-20', 30),
    ('s1', 'k1', timestamptz '2026-11-08 12:00+02', date '2026-11-08', 30),
    ('s2', 'k2', timestamptz '2026-11-09 12:00+02', date '2026-11-09', 30),
    ('s3', 'k1', timestamptz '2026-11-12 12:00+02', date '2026-11-12', 30),
    ('s4', 'k4', timestamptz '2026-11-10 12:00+02', date '2026-11-10', 30),
    ('s5', 'k3', now() - interval '20 days', (now() at time zone 'Africa/Cairo')::date - 20, 90)
  ) as s (id, customer, at, start, days)
 order by s.at;
insert into public.desk_subscription_events (id, created_at, staff_id, tx_id, subscription_id, kind, on_date, gym_id, desk_id, server_seq)
values ('ev1', 1794306600000, 'st1', 'tx-ev1', 's4', 'voided', date '2026-11-10',
        'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq'));
insert into public.desk_payments (id, created_at, staff_id, tx_id, customer_id, kind, amount, method, subscription_id, sale_id, refund_of, business_date, source, gym_id, desk_id, server_seq)
select p.id, 1, 'st1', 'tx-' || p.id, null, p.kind, p.amount, 'cash', p.sub, null, p.refund_of, p.date, 'desk',
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from (values
    ('p0', 'payment', 20000, null, null, date '2026-11-02'),
    ('p1', 'payment', 30000, 's1', null, date '2026-11-08'),
    ('p2', 'payment', 10000, 's2', null, date '2026-11-10'),
    ('p3', 'payment', 999, null, null, date '2026-11-14'),
    ('r1', 'refund', 2000, null, 'p1', date '2026-11-11')
  ) as p (id, kind, amount, sub, refund_of, date)
 order by (p.refund_of is not null);
insert into public.desk_expenses (id, created_at, staff_id, tx_id, category, amount, kind, void_of, paid_from_drawer, business_date, gym_id, desk_id, server_seq)
select e.id, 1, 'st1', 'tx-' || e.id, 'rent', e.amount, e.kind, e.void_of, 0, e.date,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from (values
    ('e1', 5000, 'expense', null, date '2026-11-09'),
    ('e2', 1000, 'expense', null, date '2026-11-12'),
    ('e2v', 1000, 'expense_void', 'e2', date '2026-11-12')
  ) as e (id, amount, kind, void_of, date)
 order by (e.void_of is not null);
-- Cash sessions opened 11-09 (short 1000: flagged), 11-10 (short 200: not), 11-12 (over 1000:
-- flagged) and, the week before, 11-03 (flagged, but not this week's).
insert into public.desk_cash_session_events (id, created_at, staff_id, tx_id, session_id, kind, "float", counted, expected, note, gym_id, desk_id, server_seq)
select e.id, (extract(epoch from e.at) * 1000)::bigint, 'st1', 'tx-' || e.id, e.session, e.kind, case when e.kind = 'opened' then 0 end, e.counted, e.expected, null,
       'd0000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', nextval('sq')
  from (values
    ('cs1', 'cs1', 'opened', timestamptz '2026-11-09 10:00+02', null::bigint, null::bigint),
    ('c1', 'cs1', 'closed', timestamptz '2026-11-09 18:00+02', 9000::bigint, 10000::bigint),
    ('cs2', 'cs2', 'opened', timestamptz '2026-11-10 10:00+02', null, null),
    ('c2', 'cs2', 'closed', timestamptz '2026-11-10 18:00+02', 9800, 10000),
    ('cs3', 'cs3', 'opened', timestamptz '2026-11-12 10:00+02', null, null),
    ('c3', 'cs3', 'closed', timestamptz '2026-11-12 18:00+02', 6000, 5000),
    ('cs4', 'cs4', 'opened', timestamptz '2026-11-03 10:00+02', null, null),
    ('c4', 'cs4', 'closed', timestamptz '2026-11-03 18:00+02', 1000, 3000)
  ) as e (id, session, kind, at, counted, expected)
 order by e.at;

create temp table rep (k text primary key, v jsonb);
grant all on rep to authenticated, anon;
-- Fixed-length keys (87 and 22 base64url characters)
create temp table fx (p256dh text, auth text);
insert into fx values (repeat('A', 87), repeat('B', 22));
grant select on fx to authenticated, anon, service_role;

select plan(73);

-- Structure --------------------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.gym_weekly_summaries'::regclass), 'RLS is enabled on gym_weekly_summaries');
select is((select count(*)::int from pg_policy where polrelid = 'public.gym_weekly_summaries'::regclass), 0, 'gym_weekly_summaries has no policies');
select ok(not has_table_privilege('anon', 'public.gym_weekly_summaries', 'select,insert,update,delete'), 'anon has no privileges on gym_weekly_summaries');
select ok(not has_table_privilege('authenticated', 'public.gym_weekly_summaries', 'select,insert,update,delete'), 'authenticated has no privileges on gym_weekly_summaries');
select is(
  (select count(*)::int from unnest(array[
      'private.report_range_core(uuid,date,date)', 'private.weekly_summary_build(uuid,date)',
      'private.weekly_summary_run(timestamp with time zone)']) as f(sig)
    cross join unnest(array['anon', 'authenticated', 'service_role']) as r(role)
    where has_function_privilege(r.role, f.sig, 'execute')),
  0, 'the private summary functions can be run by nobody but the owner role');
select ok(not has_function_privilege('anon', 'public.weekly_summary_latest(uuid)', 'execute'), 'anon cannot run weekly_summary_latest');
select ok(has_function_privilege('authenticated', 'public.weekly_summary_latest(uuid)', 'execute'), 'authenticated can run weekly_summary_latest');
select ok(not has_function_privilege('anon', 'public.push_set_weekly(text,boolean)', 'execute'), 'anon cannot run push_set_weekly');
select ok(has_function_privilege('authenticated', 'public.push_set_weekly(text,boolean)', 'execute'), 'authenticated can run push_set_weekly');
select ok(has_function_privilege('service_role', 'public.push_claim(integer)', 'execute')
  and not has_function_privilege('authenticated', 'public.push_claim(integer)', 'execute')
  and not has_function_privilege('anon', 'public.push_claim(integer)', 'execute'), 'push_claim is still for the service role only');
select has_column('public', 'push_subscriptions', 'weekly', 'push_subscriptions.weekly exists');
select col_not_null('public', 'push_subscriptions', 'weekly', 'push_subscriptions.weekly is not null');
select col_default_is('public', 'push_subscriptions', 'weekly', 'true', 'push_subscriptions.weekly is on by default');
select ok((select position('weekly_summary_run' in pg_get_functiondef('private.desk_silent_check()'::regprocedure)) > 0), 'the hourly desk job runs the weekly summary');

-- The core and report_range agree on the fixture week -------------------------------
select lives_ok($$ select private.report_range_core('d0000000-0000-4000-8000-000000000001', date '2026-11-07', date '2026-11-13') $$, 'the core runs');
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
insert into rep select 'range', public.report_range('d0000000-0000-4000-8000-000000000001', date '2026-11-07', date '2026-11-13');
reset role;
reset request.jwt.claims;
select is((select v #>> '{money_in,total}' from rep where k = 'range'), (private.report_range_core('d0000000-0000-4000-8000-000000000001', date '2026-11-07', date '2026-11-13') ->> 'money_in'), 'core and report_range agree on money in');
select is((select v #>> '{refunds,total}' from rep where k = 'range'), (private.report_range_core('d0000000-0000-4000-8000-000000000001', date '2026-11-07', date '2026-11-13') ->> 'refunds'), 'core and report_range agree on refunds');
select is((select v #>> '{money_out,total}' from rep where k = 'range'), (private.report_range_core('d0000000-0000-4000-8000-000000000001', date '2026-11-07', date '2026-11-13') ->> 'money_out'), 'core and report_range agree on money out');
select is((select v ->> 'net' from rep where k = 'range'), (private.report_range_core('d0000000-0000-4000-8000-000000000001', date '2026-11-07', date '2026-11-13') ->> 'net'), 'core and report_range agree on net');
select is((select v #>> '{subscriptions,new}' from rep where k = 'range'), (private.report_range_core('d0000000-0000-4000-8000-000000000001', date '2026-11-07', date '2026-11-13') ->> 'new'), 'core and report_range agree on new subscriptions');
select is((select v #>> '{subscriptions,renewals}' from rep where k = 'range'), (private.report_range_core('d0000000-0000-4000-8000-000000000001', date '2026-11-07', date '2026-11-13') ->> 'renewals'), 'core and report_range agree on renewals');
select is((select count(*)::text from rep, jsonb_array_elements(v -> 'cash_sessions') s where k = 'range' and (s ->> 'flagged')::boolean), (private.report_range_core('d0000000-0000-4000-8000-000000000001', date '2026-11-07', date '2026-11-13') ->> 'flagged'), 'core and report_range agree on flagged sessions');
select is((private.report_range_core('d0000000-0000-4000-8000-000000000001', date '2026-11-07', date '2026-11-13') ->> 'money_in')::bigint, 40000::bigint, 'money in of the week (the 999 on 11-14 is outside)');

-- When it is due ------------------------------------------------------------------
select is(private.weekly_summary_run(timestamptz '2026-11-14 08:59+02'), 0, 'Saturday 08:59 Cairo: not due');
select is((select count(*)::int from public.gym_weekly_summaries), 0, 'no summary before 09:00');
select is(private.weekly_summary_run(timestamptz '2026-11-14 09:00+02'), 1, 'Saturday 09:00 Cairo: one summary (G2 has no active desk, G3 is deleted)');
select is((select count(*)::int from public.gym_weekly_summaries where gym_id = 'd0000000-0000-4000-8000-000000000001' and week_start = date '2026-11-07'), 1, 'the summary is for the week that just ended (Saturday 11-07)');
select is(private.weekly_summary_run(timestamptz '2026-11-14 10:00+02'), 0, 'a second run adds nothing');
select is((select count(*)::int from public.gym_weekly_summaries), 1, 'still one summary after two runs');
select is((select count(*)::int from public.gym_alerts where kind = 'weekly_summary'), 1, 'and one alert');
select is((select count(*)::int from public.gym_weekly_summaries where gym_id <> 'd0000000-0000-4000-8000-000000000001'), 0, 'a retired desk or a deleted gym gets no summary');
select is(private.weekly_summary_run(timestamptz '2026-11-15 12:00+02'), 0, 'Sunday: already made, nothing more');
select is(private.weekly_summary_run(timestamptz '2026-11-17 10:00+02'), 0, 'Tuesday: nothing');

-- The payload ------------------------------------------------------------------------
select is((select payload from public.gym_weekly_summaries limit 1),
  jsonb_build_object('v', 1, 'week_start', date '2026-11-07', 'week_end', date '2026-11-13',
    'as_of', timestamptz '2026-11-13 20:00+02', 'money_in', 40000, 'prev_money_in', 20000, 'change_pct', 100,
    'net', 33000, 'new', 1, 'renewals', 2, 'inactive', 1, 'flagged', 2),
  'the payload has the week, the money, the change, the sold subscriptions, the stopped-coming count and the flagged sessions');
select is((select array_agg(k order by k) from public.gym_weekly_summaries, jsonb_object_keys(payload) as k),
  array['as_of', 'change_pct', 'flagged', 'inactive', 'money_in', 'net', 'new', 'prev_money_in', 'renewals', 'v', 'week_end', 'week_start'],
  'the payload has exactly the documented keys');
select is((select count(*)::int from public.gym_weekly_summaries where payload::text ~* '(name|phone|customer|zainab|01012345678)'), 0, 'the payload has no name, phone or customer id');

-- The alert --------------------------------------------------------------------------
select is((select amount from public.gym_alerts where kind = 'weekly_summary'), 40000::bigint, 'the alert amount is the money in');
select is((select refs from public.gym_alerts where kind = 'weekly_summary'),
  jsonb_build_object('week_start', '2026-11-07', 'change_pct', 100, 'new', 1, 'inactive', 1), 'the alert refs are the week, the change, new and stopped coming');
select ok((select seen_at is not null and staff_name is null and reason is null from public.gym_alerts where kind = 'weekly_summary'), 'the alert is already seen and has no staff name or reason');

-- A week after nothing: change_pct is null --------------------------------------------
delete from public.gym_weekly_summaries;
delete from public.gym_alerts where kind = 'weekly_summary';
select is(private.weekly_summary_run(timestamptz '2026-11-07 09:00+02'), 1, 'Saturday 11-07 makes the summary of 10-31 ... 11-06');
select is((select payload ->> 'money_in' from public.gym_weekly_summaries), '20000', 'that week took 20000');
select is((select payload ->> 'change_pct' from public.gym_weekly_summaries), null, 'with no money in the week before, change_pct is null');
select is((select payload ->> 'prev_money_in' from public.gym_weekly_summaries), '0', 'and prev_money_in is 0');
select ok((select not (refs ? 'change_pct') from public.gym_alerts where kind = 'weekly_summary'), 'the alert refs leave out a null change');

-- Catch-up: Monday night yes, Tuesday no -----------------------------------------------
delete from public.gym_weekly_summaries;
delete from public.gym_alerts where kind = 'weekly_summary';
select is(private.weekly_summary_run(timestamptz '2026-11-17 00:00+02'), 0, 'Tuesday 00:00: the week is skipped');
select is(private.weekly_summary_run(timestamptz '2026-11-16 23:59+02'), 1, 'Monday 23:59: the week is still caught up');
select is((select week_start from public.gym_weekly_summaries), date '2026-11-07', 'with the week that just ended');

-- weekly_summary_latest -----------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.weekly_summary_latest('d0000000-0000-4000-8000-000000000001') $$, '42501', null, 'anon cannot read the latest summary');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is(public.weekly_summary_latest('d0000000-0000-4000-8000-000000000001') ->> 'money_in', '40000', 'the owner reads the latest summary');
select throws_ok($$ select public.weekly_summary_latest('d0000000-0000-4000-8000-000000000002') $$, '42501', 'forbidden', 'the owner cannot read another gym');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is(public.weekly_summary_latest('d0000000-0000-4000-8000-000000000001') ->> 'net', '33000', 'a captain with desk_reports reads the same summary');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.weekly_summary_latest('d0000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'a captain without desk_reports cannot');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.weekly_summary_latest('d0000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'a trainee cannot');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select is(public.weekly_summary_latest('d0000000-0000-4000-8000-000000000002'), null, 'a gym with no summary answers null');
reset role;
reset request.jwt.claims;
update public.gym_weekly_summaries set created_at = now() - interval '15 days';
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is(public.weekly_summary_latest('d0000000-0000-4000-8000-000000000001'), null, 'a summary older than 14 days is not shown');
reset role;
reset request.jwt.claims;

-- The opt-out and push_claim ------------------------------------------------------------
insert into public.push_subscriptions (id, membership_id, endpoint, p256dh, auth, lang)
select ('b0000000-0000-4000-8000-00000000000' || n)::uuid, ('e0000000-0000-4000-8000-00000000000' || n)::uuid,
       'https://fcm.googleapis.com/fcm/send/ws-' || n, p256dh, auth, 'en'
  from fx, generate_series(1, 2) as n;
select is((select array_agg(weekly order by id) from public.push_subscriptions), array[true, true], 'a new subscription has the weekly summary on');
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.push_set_weekly('https://fcm.googleapis.com/fcm/send/ws-2', false) $$, 'a captain turns the weekly summary off on her phone');
select lives_ok($$ select public.push_set_weekly('https://fcm.googleapis.com/fcm/send/ws-1', false) $$, 'and, aiming at the owner''s phone, changes nothing of the owner''s');
select throws_ok($$ select public.push_set_weekly('https://fcm.googleapis.com/fcm/send/ws-2', null) $$, '22023', 'invalid', 'a null switch is invalid');
select throws_ok($$ select public.push_set_weekly(null, true) $$, '22023', 'invalid', 'a null endpoint is invalid');
select lives_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/ws-2', repeat('C', 87), repeat('D', 22), 'ar') $$, 're-subscribing works');
reset role;
reset request.jwt.claims;
select is((select array_agg(weekly order by id) from public.push_subscriptions), array[true, false], 'only the captain''s phone is off, and re-subscribing kept it off');
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.push_set_weekly('https://fcm.googleapis.com/fcm/send/ws-1', false) $$, '42501', null, 'anon cannot change the switch');
reset role;
reset request.jwt.claims;

update public.gym_alerts set pushed_at = now();
delete from public.gym_weekly_summaries;
select is(private.weekly_summary_run(timestamptz '2026-11-14 09:00+02'), 1, 'a fresh summary is made for the push test');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
create temp table claim1 as select * from public.push_claim(50);
reset role;
reset request.jwt.claims;
select is((select count(*)::int from claim1 where kind = 'weekly_summary'), 1, 'the weekly summary goes to the subscription that has it on, not to the one that is off');
select is((select sub_id from claim1 where kind = 'weekly_summary'), 'b0000000-0000-4000-8000-000000000001'::uuid, 'which is the owner''s');
select is((select summary from claim1 where kind = 'weekly_summary'),
  jsonb_build_object('week_start', '2026-11-07', 'change_pct', 100, 'new', 1, 'inactive', 1), 'the claim carries the numbers of the summary');
select public.push_result(array[]::uuid[], array[]::uuid[]);
insert into public.gym_alerts (gym_id, kind, amount, refs)
values ('d0000000-0000-4000-8000-000000000001', 'void', 500, '{"customer_id": "k1", "count": 2}');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
create temp table claim2 as select * from public.push_claim(50);
reset role;
reset request.jwt.claims;
select is((select count(*)::int from claim2 where kind = 'void'), 2, 'any other kind still goes to both phones');
select is((select count(*)::int from claim2 where kind = 'void' and summary is not null), 0, 'and has no summary, so no refs');
update public.push_subscriptions set weekly = true;
select is(private.weekly_summary_run(timestamptz '2026-11-21 09:00+02'), 1, 'the next Saturday makes the next summary');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
create temp table claim3 as select * from public.push_claim(50);
reset role;
reset request.jwt.claims;
select is((select count(*)::int from claim3 where kind = 'weekly_summary'), 2, 'with both phones on, both get it');

-- Retention ------------------------------------------------------------------------------
delete from public.gym_weekly_summaries;
insert into public.gym_weekly_summaries (gym_id, week_start, payload) values
  ('d0000000-0000-4000-8000-000000000001', current_date - 366, '{"v": 1}'),
  ('d0000000-0000-4000-8000-000000000001', current_date - 300, '{"v": 1}');
select is(private.desk_purge(), 1::bigint, 'the purge counts the old summary');
select is((select array_agg(week_start) from public.gym_weekly_summaries), array[current_date - 300], 'a summary older than a year goes, a newer one stays');

select * from finish();
rollback;
