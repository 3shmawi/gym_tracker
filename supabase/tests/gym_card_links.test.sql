-- Tests for Azm Desk W6a (pgTAP): gym card links, the gym check-in code and
-- check-in requests (docs/designs/gym_desk.md §6.14, migration 0039).
-- Run: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: owner (01), captain (02), trainees T1 (04) T2 (05) T3 (06) T5 (09)
--   gym G2: owner (03), trainee T4 (07)
--   08: an anonymous session (no person)
insert into auth.users (id, email, is_anonymous) values
  ('a1000000-0000-4000-8000-000000000001', 'card-owner@example.test', false),
  ('a1000000-0000-4000-8000-000000000002', 'card-captain@example.test', false),
  ('a1000000-0000-4000-8000-000000000003', 'card-owner2@example.test', false),
  ('a1000000-0000-4000-8000-000000000004', 'card-t1@example.test', false),
  ('a1000000-0000-4000-8000-000000000005', 'card-t2@example.test', false),
  ('a1000000-0000-4000-8000-000000000006', 'card-t3@example.test', false),
  ('a1000000-0000-4000-8000-000000000007', 'card-t4@example.test', false),
  ('a1000000-0000-4000-8000-000000000008', null, true),
  ('a1000000-0000-4000-8000-000000000009', 'card-t5@example.test', false);

insert into public.gyms (id, name, is_demo) values
  ('d1000000-0000-4000-8000-000000000001', 'Card Gym One', false),
  ('d1000000-0000-4000-8000-000000000002', 'Card Gym Two', false);

insert into public.people (id, auth_user_id, display_name)
select ('c1000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a1000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       'Person ' || n
  from generate_series(1, 9) as n
 where n <> 8;

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
select ('e1000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       case when n in (3, 7) then 'd1000000-0000-4000-8000-000000000002'::uuid
            else 'd1000000-0000-4000-8000-000000000001'::uuid end,
       ('c1000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       'Member ' || n,
       case n when 1 then 'owner' when 2 then 'captain' when 3 then 'owner' else 'trainee' end,
       'active', now()
  from generate_series(1, 9) as n
 where n <> 8;

-- captain needs its staff shape
update public.memberships
   set staff_permissions = array['members_view']::text[], all_trainees = true
 where id = 'e1000000-0000-4000-8000-000000000002';

insert into public.gym_desks (id, gym_id, device_name, key_hash) values
  ('d2000000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000001', 'Desk PC', repeat('a', 64)),
  ('d2000000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000002', 'Desk PC 2', repeat('b', 64));
insert into public.gym_desks (id, gym_id, device_name, key_hash, status, retired_at) values
  ('d2000000-0000-4000-8000-000000000003', 'd1000000-0000-4000-8000-000000000001', 'Old PC', repeat('c', 64), 'retired', now());
insert into public.desk_gym_state (gym_id, server_seq) values
  ('d1000000-0000-4000-8000-000000000001', 100), ('d1000000-0000-4000-8000-000000000002', 100);
update public.gym_desks set last_seen_at = '2026-12-09 10:00:00+00' where id = 'd2000000-0000-4000-8000-000000000001';

insert into public.desk_packages (id, created_at, staff_id, tx_id, name, days, list_price, max_freeze_days, private, active, updated_at,
  gym_id, desk_id, server_seq) values
  ('pkg-1', 1, 'staff-1', 'tx-0', 'Monthly', 30, 50000, 30, 0, 1, 1, 'd1000000-0000-4000-8000-000000000001', 'd2000000-0000-4000-8000-000000000001', 1),
  ('pkg-g2', 1, 'staff-1', 'tx-0', 'Monthly', 30, 50000, 30, 0, 1, 1, 'd1000000-0000-4000-8000-000000000002', 'd2000000-0000-4000-8000-000000000002', 1);

create function pg_temp.today() returns date language sql as $$ select (now() at time zone 'Africa/Cairo')::date $$;

-- customers: a active, b expired, c frozen, d no sessions, e not started, f voided only, g unlinked/pull, far, far2, near
insert into public.desk_customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, updated_at, gym_id, desk_id, server_seq)
select 'cust-' || c.k, 1, 'staff-1', 'tx-0', 'Customer ' || upper(c.k), '0100000' || c.n, 'B' || c.n, 'desk', 1,
       'd1000000-0000-4000-8000-000000000001', 'd2000000-0000-4000-8000-000000000001', c.n
  from (values ('a', 1), ('b', 2), ('c', 3), ('d', 4), ('e', 5), ('f', 6), ('g', 7), ('far', 8), ('far2', 9), ('near', 10), ('x', 11), ('far3', 12), ('far4', 13)) as c(k, n);
insert into public.desk_customers (id, created_at, staff_id, tx_id, name, barcode, source, updated_at, gym_id, desk_id, server_seq) values
  ('cust-g2', 1, 'staff-1', 'tx-0', 'Other Gym Customer', 'G2B1', 'desk', 1,
   'd1000000-0000-4000-8000-000000000002', 'd2000000-0000-4000-8000-000000000002', 1);

create function pg_temp.sub(p_id text, p_cust text, p_start date, p_days int, p_sessions int default null)
returns void language sql as $$
  insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, pkg_sessions,
    start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
  values (p_id, 1000 + (select count(*) from public.desk_subscriptions), 'staff-1', 'tx-0', p_cust, 'pkg-1', 'Monthly', p_days, p_sessions,
    p_start, 50000, 0, 50000, 'desk', 'd1000000-0000-4000-8000-000000000001', 'd2000000-0000-4000-8000-000000000001', 1)
$$;
create function pg_temp.sub_event(p_id text, p_sub text, p_kind text, p_on date, p_days int default null)
returns void language sql as $$
  insert into public.desk_subscription_events (id, created_at, staff_id, tx_id, subscription_id, kind, on_date, days,
    gym_id, desk_id, server_seq)
  values (p_id, 2000 + (select count(*) from public.desk_subscription_events), 'staff-1', 'tx-0', p_sub, p_kind, p_on, p_days,
    'd1000000-0000-4000-8000-000000000001', 'd2000000-0000-4000-8000-000000000001', 1)
$$;
create function pg_temp.check_in(p_id text, p_cust text, p_sub text, p_ms bigint, p_result text, p_date date)
returns void language sql as $$
  insert into public.desk_check_ins (id, created_at, staff_id, tx_id, customer_id, subscription_id, "at", result, business_date,
    gym_id, desk_id, server_seq)
  values (p_id, p_ms, 'staff-1', 'tx-0', p_cust, p_sub, p_ms, p_result, p_date,
    'd1000000-0000-4000-8000-000000000001', 'd2000000-0000-4000-8000-000000000001', 1)
$$;
create function pg_temp.vd(p_id text, p_check_in text)
returns void language sql as $$
  insert into public.desk_check_in_voids (id, created_at, staff_id, tx_id, check_in_id, reason, gym_id, desk_id, server_seq)
  values (p_id, 1, 'staff-1', 'tx-0', p_check_in, 'by mistake', 'd1000000-0000-4000-8000-000000000001',
    'd2000000-0000-4000-8000-000000000001', 1)
$$;
create function pg_temp.ms(p_ts timestamptz) returns bigint language sql as $$ select (extract(epoch from p_ts) * 1000)::bigint $$;

select pg_temp.sub('sub-a', 'cust-a', pg_temp.today() - 5, 30);                    -- active, ends today + 24
select pg_temp.sub('sub-b', 'cust-b', pg_temp.today() - 60, 30);                   -- expired
select pg_temp.sub('sub-c', 'cust-c', pg_temp.today() - 5, 30);                    -- frozen (open freeze)
select pg_temp.sub_event('ev-c1', 'sub-c', 'frozen', pg_temp.today() - 1);
select pg_temp.sub('sub-d', 'cust-d', pg_temp.today() - 5, 30, 2);                 -- two sessions
select pg_temp.check_in('ci-d1', 'cust-d', 'sub-d', pg_temp.ms(now() - interval '3 days'), 'ok', pg_temp.today() - 3);
select pg_temp.check_in('ci-d2', 'cust-d', 'sub-d', pg_temp.ms(now() - interval '2 days'), 'override', pg_temp.today() - 2);
select pg_temp.check_in('ci-d3', 'cust-d', 'sub-d', pg_temp.ms(now() - interval '1 days'), 'expired', pg_temp.today() - 1);
select pg_temp.sub('sub-e', 'cust-e', pg_temp.today() + 3, 30);                    -- not started
select pg_temp.sub('sub-f', 'cust-f', pg_temp.today() - 5, 30);                    -- voided
select pg_temp.sub_event('ev-f1', 'sub-f', 'voided', pg_temp.today() - 4);
select pg_temp.sub('sub-x1', 'cust-x', pg_temp.today() - 90, 30);                  -- old
select pg_temp.sub('sub-x2', 'cust-x', pg_temp.today() - 2, 30, 10);               -- latest and active
select pg_temp.sub('sub-x3', 'cust-x', pg_temp.today() - 3, 5);                    -- active, ends first (today + 1)
select pg_temp.sub_event('ev-x1', 'sub-x3', 'extended', pg_temp.today(), 4);       -- now ends today + 5

-- Same helpers as gym_desk.test.sql ---------------------------------------------
create function pg_temp.op(p_seq int, p_table text, p_action text, p_row jsonb)
returns jsonb language sql as $$
  select jsonb_build_object(
    'seq', p_seq, 'prev_hash', lpad((p_seq - 1)::text, 64, '0'), 'hash', lpad(p_seq::text, 64, '0'),
    'hash_ok', true, 'table', p_table, 'action', p_action, 'row', p_row)
$$;
create function pg_temp.tx(p_id text, p_ops jsonb)
returns jsonb language sql as $$
  select jsonb_build_object(
    'tx_id', p_id, 'resend', false,
    'payload_hash', encode(sha256(convert_to(p_id || (
      select jsonb_agg(jsonb_build_object('table', o->>'table', 'action', o->>'action', 'row', o->'row'))::text
        from jsonb_array_elements(p_ops) as o), 'utf8')), 'hex'),
    'invalid_code', null, 'ops', p_ops)
$$;
create function pg_temp.batch(p_txs jsonb)
returns jsonb language sql as $$
  select jsonb_build_object('client_time', (extract(epoch from now()) * 1000)::bigint, 'local_restore', null, 'txs', p_txs)
$$;
-- one check_ins tx: the id, the extra columns
create function pg_temp.ci_tx(p_tx text, p_seq int, p_id text, p_cust text, p_extra jsonb)
returns jsonb language sql as $$
  select pg_temp.tx(p_tx, jsonb_build_array(pg_temp.op(p_seq, 'check_ins', 'insert',
    jsonb_build_object('id', p_id, 'created_at', pg_temp.ms(now()), 'staff_id', 'staff-1', 'tx_id', p_tx,
      'customer_id', p_cust, 'at', pg_temp.ms(now()), 'result', 'ok', 'business_date', pg_temp.today()) || p_extra)))
$$;

create function pg_temp.login(p_n int) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', 'a1000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
                      'role', 'authenticated', 'is_anonymous', p_n = 8)::text, true)
$$;

create temp table keep (k text primary key, v jsonb);
grant all on keep to authenticated, anon, service_role;

select plan(217);

-- Access ---------------------------------------------------------------------------
select is(
  (select count(*)::int from pg_class
    where oid in ('public.desk_link_codes'::regclass, 'public.desk_customer_links'::regclass,
                  'public.gym_checkin_codes'::regclass, 'public.checkin_requests'::regclass,
                  'public.gym_card_attempts'::regclass)
      and not relrowsecurity),
  0, 'RLS is on for every new table');
select is(
  (select count(*)::int
     from unnest(array['public.desk_link_codes', 'public.gym_checkin_codes', 'public.gym_card_attempts']) as t(name)
    where has_table_privilege('anon', t.name, 'select,insert,update,delete')
       or has_table_privilege('authenticated', t.name, 'select,insert,update,delete')),
  0, 'anon and authenticated have no privileges on the code and attempt tables');
select is(
  (select count(*)::int from pg_policy
    where polrelid in ('public.desk_link_codes'::regclass, 'public.gym_checkin_codes'::regclass,
                       'public.gym_card_attempts'::regclass)),
  0, 'the code and attempt tables have no policies');
select is(
  (select count(*)::int
     from unnest(array['public.desk_customer_links', 'public.checkin_requests']) as t(name)
    where has_table_privilege('anon', t.name, 'select,insert,update,delete')
       or has_table_privilege('authenticated', t.name, 'insert,update,delete')
       or not has_table_privilege('authenticated', t.name, 'select')),
  0, 'authenticated may only read the link and request tables; anon nothing');
select is(
  (select count(*)::int from pg_policy where polrelid in ('public.desk_customer_links'::regclass, 'public.checkin_requests'::regclass)),
  2, 'one read policy on each of the link and request tables');
select is(
  (select count(*)::int
     from unnest(array[
       'public.link_gym_card(text)', 'public.unlink_gym_card(uuid,text)', 'public.my_gym_card(uuid)',
       'public.checkin_request(text)', 'public.checkin_code_rotate(uuid)', 'public.checkin_code_print(uuid)',
       'public.checkin_far_alert_set(uuid,boolean)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute')
       or not has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the RPCs run for authenticated, never for anon');
select is(
  (select count(*)::int
     from unnest(array['public.desk_link_code_create(uuid,text)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute')
       or has_function_privilege('authenticated', f.sig, 'execute')
       or not has_function_privilege('service_role', f.sig, 'execute')),
  0, 'desk_link_code_create runs for the service role only');
select is(
  (select count(*)::int
     from unnest(array['private.desk_app_checkin_check()', 'private.card_server_seq()',
                       'private.desk_card_summary(uuid,text,date)', 'private.card_person()']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the private helpers are not callable by anon or authenticated');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.link_gym_card('ABCDEF') $$, '42501', null, 'anon cannot link a card');
select throws_ok($$ select public.checkin_request('ABCDEFGHJKMNPQRS') $$, '42501', null, 'anon cannot check in');
select throws_ok($$ select * from public.desk_customer_links $$, '42501', null, 'anon cannot read links');
select throws_ok($$ select * from public.checkin_requests $$, '42501', null, 'anon cannot read requests');
select throws_ok($$ select * from public.desk_link_codes $$, '42501', null, 'anon cannot read link codes');
select throws_ok($$ select * from public.gym_checkin_codes $$, '42501', null, 'anon cannot read check-in codes');
select throws_ok($$ select public.checkin_code_rotate('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'anon cannot rotate');
reset role;

-- Link codes (desk_api route) ------------------------------------------------------------
set local role service_role;
select is(public.desk_link_code_create('d2000000-0000-4000-8000-000000000003', 'cust-a')->>'result', 'not_active',
  'a retired desk cannot make a link code');
select is(public.desk_link_code_create('d2000000-0000-4000-8000-0000000000ff', 'cust-a')->>'result', 'not_active',
  'an unknown desk cannot make a link code');
select is(public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', 'nobody')->>'result', 'unknown_customer',
  'a customer not in the mirror is unknown');
select is(public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', 'cust-g2')->>'result', 'unknown_customer',
  'a customer of another gym is unknown');
select is(public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', repeat('x', 65))->>'result', 'unknown_customer',
  'a too long customer id is unknown');
select is(public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', E'a''; drop table x; --')->>'result', 'unknown_customer',
  'an injection-like customer id is unknown');
-- first code of customer a, then a second one that ends the first
insert into keep select 'a1', public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', 'cust-a');
select is(v->>'result', 'ok', 'the desk makes a link code') from keep where k = 'a1';
select matches(v->>'code', '^[A-HJKMNP-Z2-9]{6}$', 'the code has 6 characters of the invite alphabet') from keep where k = 'a1';
select ok((v->>'expires_at')::timestamptz between now() + interval '23 hours 59 minutes' and now() + interval '24 hours 1 minute',
  'the code is valid for 24 hours') from keep where k = 'a1';
insert into keep select 'a2', public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', 'cust-a');
reset role;
select is(
  (select count(*)::int from public.desk_link_codes where code_hash = private.hash_invite_code((select v->>'code' from keep where k = 'a2'))
     and octet_length(code_hash) = 32),
  1, 'only the HMAC of the code is stored');
select is(
  (select count(*)::int from public.desk_link_codes l
    where encode(l.code_hash, 'escape') like '%' || (select v->>'code' from keep where k = 'a2') || '%'),
  0, 'the plain code is not in the table');
select is(
  (select count(*)::int from public.desk_link_codes where customer_id = 'cust-a' and used_at is null and expires_at > now()),
  1, 'a new code ends the older unused ones');

-- Link: errors first -----------------------------------------------------------------------
select pg_temp.login(8);
set local role authenticated;
select throws_ok($$ select public.link_gym_card('ABCDEF') $$, '42501', null, 'an anonymous session cannot link a card');
select throws_ok($$ select public.my_gym_card('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'an anonymous session has no card');
select throws_ok($$ select public.checkin_request('ABCDEFGHJKMNPQRS') $$, '42501', null, 'an anonymous session cannot check in');
reset role;

select pg_temp.login(4);
set local role authenticated;
select is(public.link_gym_card('abc')->>'error', 'invalid_code', 'a short code is invalid');
select is(public.link_gym_card('')->>'error', 'invalid_code', 'an empty code is invalid');
select is(public.link_gym_card(null)->>'error', 'invalid_code', 'a null code is invalid');
select is(public.link_gym_card('AAAAAA')->>'error', 'invalid_code', 'an unknown code is invalid');
select is(public.link_gym_card(repeat('A', 5000))->>'error', 'invalid_code', 'a very long code is invalid');
select is(public.link_gym_card(E'AB''; select 1; --')->>'error', 'invalid_code', 'an injection-like code is invalid');
select is(public.link_gym_card('ABC' || chr(8238) || 'DEF')->>'error', 'invalid_code', 'a code with bidi text is invalid');
select is(public.link_gym_card((select v->>'code' from keep where k = 'a1'))->>'error', 'expired',
  'a code replaced by a newer one is expired');
reset role;

-- not_member: another gym's trainee, a captain, the owner
select pg_temp.login(7);
set local role authenticated;
select is(public.link_gym_card((select v->>'code' from keep where k = 'a2'))->>'error', 'not_member',
  'a trainee of another gym cannot use the code');
reset role;
select pg_temp.login(2);
set local role authenticated;
select is(public.link_gym_card((select v->>'code' from keep where k = 'a2'))->>'error', 'not_member', 'a captain cannot use the code');
reset role;
select pg_temp.login(1);
set local role authenticated;
select is(public.link_gym_card((select v->>'code' from keep where k = 'a2'))->>'error', 'not_member', 'the owner cannot use the code');
reset role;
select is((select count(*)::int from public.desk_customer_links), 0, 'no link was made by the failures');
select is((select used_at is null from public.desk_link_codes where code_hash = private.hash_invite_code((select v->>'code' from keep where k = 'a2'))),
  true, 'the code is still unused after the failures');

-- Link: the happy path (lower case, spaces and a dash are fine) ------------------------
select pg_temp.login(4);
set local role authenticated;
insert into keep select 'link1', public.link_gym_card(' ' || lower(substr((select v->>'code' from keep where k = 'a2'), 1, 3)) || '-' ||
  lower(substr((select v->>'code' from keep where k = 'a2'), 4)) || ' ');
select is(v->>'ok', 'true', 'T1 links the card') from keep where k = 'link1';
select is(v->>'gym_name', 'Card Gym One', 'the answer names the gym') from keep where k = 'link1';
select is(v->>'gym_id', 'd1000000-0000-4000-8000-000000000001', 'the answer has the gym id') from keep where k = 'link1';
reset role;
select is((select count(*)::int from public.desk_customer_links where customer_id = 'cust-a' and unlinked_at is null
            and membership_id = 'e1000000-0000-4000-8000-000000000004'), 1, 'the link is written for the customer and membership');
select ok((select server_seq > 100 from public.desk_customer_links where customer_id = 'cust-a'), 'the link has a server_seq from the gym counter');
select ok((select used_at is not null from public.desk_link_codes where code_hash = private.hash_invite_code((select v->>'code' from keep where k = 'a2'))),
  'the code is used');

-- used, already_linked
select pg_temp.login(5);
set local role authenticated;
select is(public.link_gym_card((select v->>'code' from keep where k = 'a2'))->>'error', 'used', 'a used code is refused');
reset role;
set local role service_role;
insert into keep select 'a3', public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', 'cust-a');
insert into keep select 'b1', public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', 'cust-b');
reset role;
select pg_temp.login(5);
set local role authenticated;
select is(public.link_gym_card((select v->>'code' from keep where k = 'a3'))->>'error', 'card_taken',
  'a customer that is linked to someone else cannot be linked again');
reset role;
select pg_temp.login(4);
set local role authenticated;
select is(public.link_gym_card((select v->>'code' from keep where k = 'b1'))->>'error', 'you_have_card',
  'a membership that is linked cannot link another customer');
reset role;

-- the same card again for the same member (a second phone): ok, nothing new written (0053)
set local role service_role;
insert into keep select 'same', public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', 'cust-a');
reset role;
select pg_temp.login(4);
set local role authenticated;
select is(public.link_gym_card((select v->>'code' from keep where k = 'same'))->>'ok', 'true',
  'linking your own card again answers ok');
reset role;
select is((select count(*)::int from public.desk_customer_links where customer_id = 'cust-a'), 1,
  'linking your own card again writes no second link');
select ok((select used_at is not null from public.desk_link_codes where code_hash = private.hash_invite_code((select v->>'code' from keep where k = 'same'))),
  'the code for the same card is used up');

-- a code past its time
update public.desk_link_codes set expires_at = now() - interval '1 minute'
 where code_hash = private.hash_invite_code((select v->>'code' from keep where k = 'b1'));
select pg_temp.login(5);
set local role authenticated;
select is(public.link_gym_card((select v->>'code' from keep where k = 'b1'))->>'error', 'expired', 'a code past 24 hours is expired');
reset role;
set local role service_role;
insert into keep select 'b2', public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', 'cust-b');
reset role;

-- my_gym_card before T2 has a link
select pg_temp.login(5);
set local role authenticated;
select is(public.my_gym_card('d1000000-0000-4000-8000-000000000001'), '{"linked": false}'::jsonb, 'an unlinked trainee has no card');
select is(public.my_gym_card('d1000000-0000-4000-8000-000000000002'), '{"linked": false}'::jsonb, 'a gym the trainee is not in gives no card');
-- T2 links customer b (expired subscription)
select is(public.link_gym_card((select v->>'code' from keep where k = 'b2'))->>'ok', 'true', 'T2 links customer b');
reset role;

-- Throttle: 10 failures an hour, then even a good code is refused ---------------------------------
set local role service_role;
insert into keep select 'c1', public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', 'cust-c');
reset role;
select pg_temp.login(6);
set local role authenticated;
select is((select count(*)::int from generate_series(1, 10) as n where public.link_gym_card('AAAAA' || 'B')->>'error' = 'invalid_code'),
  10, 'ten wrong codes are answered as invalid');
select is(public.link_gym_card((select v->>'code' from keep where k = 'c1'))->>'error', 'too_many_attempts',
  'the 11th attempt in an hour is throttled, even with a good code');
reset role;
select is((select count(*)::int from public.desk_customer_links where customer_id = 'cust-c'), 0, 'a throttled attempt links nothing');
update public.gym_card_attempts set at = now() - interval '2 hours';
select pg_temp.login(6);
set local role authenticated;
select is(public.link_gym_card((select v->>'code' from keep where k = 'c1'))->>'ok', 'true', 'after the hour the attempt works again');
reset role;

-- Reads through RLS ------------------------------------------------------------------------------------
select pg_temp.login(4);
set local role authenticated;
select is((select count(*)::int from public.desk_customer_links), 1, 'T1 reads only own link');
select is((select customer_id from public.desk_customer_links), 'cust-a', 'T1 reads the link of own customer');
select throws_ok($$ insert into public.desk_customer_links (gym_id, customer_id, membership_id, server_seq)
  values ('d1000000-0000-4000-8000-000000000001', 'cust-d', 'e1000000-0000-4000-8000-000000000004', 1) $$,
  '42501', null, 'a trainee cannot write a link');
select throws_ok($$ update public.desk_customer_links set unlinked_at = now() $$, '42501', null, 'a trainee cannot update a link');
select throws_ok($$ delete from public.desk_customer_links $$, '42501', null, 'a trainee cannot delete a link');
select throws_ok($$ select * from public.desk_link_codes $$, '42501', null, 'a trainee cannot read link codes');
select throws_ok($$ select * from public.gym_checkin_codes $$, '42501', null, 'a trainee cannot read the gym code');
select throws_ok($$ select * from public.gym_card_attempts $$, '42501', null, 'a trainee cannot read attempts');
reset role;
select pg_temp.login(5);
set local role authenticated;
select is((select count(*)::int from public.desk_customer_links where customer_id = 'cust-b'), 1, 'T2 reads own link');
select is((select count(*)::int from public.desk_customer_links where customer_id = 'cust-a'), 0, 'T2 does not read the link of T1');
reset role;
select pg_temp.login(7);
set local role authenticated;
select is((select count(*)::int from public.desk_customer_links), 0, 'a trainee of another gym reads no link');
reset role;
select pg_temp.login(2);
set local role authenticated;
select is((select count(*)::int from public.desk_customer_links), 0, 'a captain reads no link');
reset role;
select pg_temp.login(3);
set local role authenticated;
select is((select count(*)::int from public.desk_customer_links), 0, 'the owner of another gym reads no link');
reset role;
select pg_temp.login(1);
set local role authenticated;
select is((select count(*)::int from public.desk_customer_links), 3, 'the owner reads every link of the gym');
reset role;

-- my_gym_card ------------------------------------------------------------------------------------------------------
select pg_temp.login(4);
set local role authenticated;
insert into keep select 'card1', public.my_gym_card('d1000000-0000-4000-8000-000000000001');
reset role;
select is((select v->>'linked' from keep where k = 'card1'), 'true', 'T1 has a card');
select is((select v->'customer' from keep where k = 'card1'), '{"name": "Customer A", "barcode": "B1"}'::jsonb,
  'the card holds the name and the barcode only');
select is((select array_agg(kk order by kk) from keep, jsonb_object_keys(v) as kk where keep.k = 'card1'),
  array['as_of', 'customer', 'linked', 'subscription'], 'the card has these fields and no other');
select is((select array_agg(kk order by kk) from keep, jsonb_object_keys(v->'subscription') as kk where keep.k = 'card1'),
  array['end_date', 'package', 'sessions_left', 'status'], 'the summary has these fields');
select is((select v->'subscription'->>'status' from keep where k = 'card1'), 'active', 'an active subscription');
select is((select v->'subscription'->>'end_date' from keep where k = 'card1'), (pg_temp.today() + 24)::text,
  'the end date is start + days - 1');
select is((select v->'subscription'->>'package' from keep where k = 'card1'), 'Monthly', 'the package name');
select is((select v->'subscription'->'sessions_left' from keep where k = 'card1'), 'null'::jsonb, 'no session limit gives null');
select is((select v->>'as_of' from keep where k = 'card1') is not null, true, 'as_of is the last desk contact');
select is((select (v->>'as_of')::timestamptz from keep where k = 'card1'), '2026-12-09 10:00:00+00'::timestamptz, 'as_of is the desk last_seen_at');
select is((select position('Customer B' in v::text) from keep where k = 'card1'), 0, 'no other customer is in the card');
select is((select position('0100000' in v::text) from keep where k = 'card1'), 0, 'no phone is in the card');
select pg_temp.login(5);
set local role authenticated;
select is(public.my_gym_card('d1000000-0000-4000-8000-000000000001')->'subscription'->>'status', 'expired', 'an expired subscription (T2)');
reset role;
select pg_temp.login(6);
set local role authenticated;
select is(public.my_gym_card('d1000000-0000-4000-8000-000000000001')->'subscription'->>'status', 'frozen', 'a frozen subscription (T3)');
select is(public.my_gym_card('d1000000-0000-4000-8000-000000000001')->'subscription'->'end_date', 'null'::jsonb, 'a frozen subscription has no end date');
reset role;
select pg_temp.login(7);
set local role authenticated;
select is(public.my_gym_card('d1000000-0000-4000-8000-000000000001'), '{"linked": false}'::jsonb, 'a trainee of another gym gets no card');
reset role;

-- The summary rules (derive.ts) ---------------------------------------------------------------------------------------
select is(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-d', pg_temp.today())->>'status', 'no_sessions',
  'all sessions used: no_sessions');
select is(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-d', pg_temp.today())->>'sessions_left', '0',
  'sessions left counts ok and override check-ins, not refused ones');
select pg_temp.vd('void-d2', 'ci-d2');
select is(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-d', pg_temp.today())->>'sessions_left', '1',
  'a voided check-in gives the session back');
select is(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-d', pg_temp.today())->>'status', 'active',
  'so the subscription is active again');
select is(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-e', pg_temp.today())->>'status', 'not_started', 'not started');
select ok(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-f', pg_temp.today()) is null, 'a voided subscription does not count');
select ok(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-g', pg_temp.today()) is null, 'no subscription gives null');
select is(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-x', pg_temp.today())->>'end_date', (pg_temp.today() + 5)::text,
  'the active subscription ending first is shown (extended days included)');
select ok(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-x', pg_temp.today())->>'sessions_left' is null,
  'it is the one without a session limit');
select is(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-b', pg_temp.today() - 40)->>'status', 'active',
  'the status follows the given date');
select pg_temp.sub_event('ev-c2', 'sub-c', 'unfrozen', pg_temp.today() + 1);
select is(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-c', pg_temp.today())->>'end_date',
  (pg_temp.today() - 5 + 29 + 2)::text, 'a closed freeze adds its days (unfreeze date minus freeze date)');
select is(private.desk_card_summary('d1000000-0000-4000-8000-000000000001', 'cust-c', pg_temp.today())->>'status', 'active', 'then it is active');

-- Gym code: rotate and print ---------------------------------------------------------------------------------------------
select pg_temp.login(2);
set local role authenticated;
select throws_ok($$ select public.checkin_code_rotate('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'a captain cannot rotate the code');
select throws_ok($$ select public.checkin_code_print('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'a captain cannot print the code');
select throws_ok($$ select public.checkin_far_alert_set('d1000000-0000-4000-8000-000000000001', false) $$, '42501', null, 'a captain cannot change the far alert');
reset role;
select pg_temp.login(4);
set local role authenticated;
select throws_ok($$ select public.checkin_code_rotate('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'a trainee cannot rotate the code');
reset role;
select pg_temp.login(3);
set local role authenticated;
select throws_ok($$ select public.checkin_code_rotate('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'the owner of another gym cannot rotate');
select is(public.checkin_code_print('d1000000-0000-4000-8000-000000000002')->>'exists', 'false', 'no code before the first rotation');
reset role;
select pg_temp.login(1);
set local role authenticated;
select is(public.checkin_code_print('d1000000-0000-4000-8000-000000000001')->>'exists', 'false', 'G1 has no code yet');
insert into keep select 'gc1', public.checkin_code_rotate('d1000000-0000-4000-8000-000000000001');
select matches((select v->>'code' from keep where k = 'gc1'), '^[A-HJKMNP-Z2-9]{16}$', 'the owner gets a 16 character code, once');
select is(public.checkin_code_print('d1000000-0000-4000-8000-000000000001') ? 'code', false, 'print never returns the code');
select is(public.checkin_code_print('d1000000-0000-4000-8000-000000000001')->>'exists', 'true', 'print says a code exists');
select ok((public.checkin_code_print('d1000000-0000-4000-8000-000000000001')->>'rotated_at')::timestamptz > now() - interval '1 minute', 'print has the rotation time');
select is(public.checkin_code_print('d1000000-0000-4000-8000-000000000001')->>'far_alert', 'true', 'the far alert is on by default');
reset role;
select is((select count(*)::int from public.gym_checkin_codes where gym_id = 'd1000000-0000-4000-8000-000000000001'
            and code_hash = private.hash_invite_code((select v->>'code' from keep where k = 'gc1'))), 1, 'only the HMAC of the gym code is stored');

-- Check-in request --------------------------------------------------------------------------------------------------------------
select pg_temp.login(9);
set local role authenticated;
select is(public.checkin_request('abc')->>'error', 'invalid_code', 'a short code is invalid');
select is(public.checkin_request('ABCDEFGHJKMNPQRS' || chr(8238))->>'error', 'invalid_code', 'a code with bidi text is invalid');
select is(public.checkin_request(repeat('A', 9000))->>'error', 'invalid_code', 'a very long code is invalid');
select is(public.checkin_request('AAAAAAAAAAAAAAAA')->>'error', 'invalid_code', 'a wrong code is invalid');
select is(public.checkin_request((select v->>'code' from keep where k = 'gc1'))->>'error', 'not_linked', 'a member without a linked card cannot check in');
reset role;
select pg_temp.login(7);
set local role authenticated;
select is(public.checkin_request((select v->>'code' from keep where k = 'gc1'))->>'error', 'not_member', 'a trainee of another gym cannot check in');
reset role;
select pg_temp.login(2);
set local role authenticated;
select is(public.checkin_request((select v->>'code' from keep where k = 'gc1'))->>'error', 'not_member', 'a captain cannot check in');
reset role;

-- T1 (active), T2 (expired)
select pg_temp.login(4);
set local role authenticated;
insert into keep select 'r1', public.checkin_request(lower((select v->>'code' from keep where k = 'gc1')));
select is(v->>'status', 'pending', 'T1 checks in: pending') from keep where k = 'r1';
select is(v->>'hint', 'active', 'with the hint of the subscription') from keep where k = 'r1';
select matches(v->>'request_id', '^[0-9a-f-]{36}$', 'and the request id') from keep where k = 'r1';
select is(public.checkin_request((select v->>'code' from keep where k = 'gc1'))->>'status', 'already_in', 'a second request the same day is already_in');
select is((select count(*)::int from public.checkin_requests), 1, 'T1 reads only own request');
select throws_ok($$ insert into public.checkin_requests (gym_id, customer_id, membership_id, business_date, hint, server_seq)
  values ('d1000000-0000-4000-8000-000000000001', 'cust-a', 'e1000000-0000-4000-8000-000000000004', current_date, 'active', 1) $$,
  '42501', null, 'a trainee cannot write a request');
reset role;
select is((select count(*)::int from public.checkin_requests where customer_id = 'cust-a'), 1, 'the second request wrote no row');
select is((select business_date from public.checkin_requests where customer_id = 'cust-a'), pg_temp.today(), 'the request has the gym business date');
select ok((select server_seq > 100 from public.checkin_requests where customer_id = 'cust-a'), 'the request has a server_seq from the gym counter');
select pg_temp.login(5);
set local role authenticated;
insert into keep select 'r2', public.checkin_request((select v->>'code' from keep where k = 'gc1'));
select is(v->>'hint', 'expired', 'T2 gets the hint expired') from keep where k = 'r2';
select is((select count(*)::int from public.checkin_requests), 1, 'T2 reads only own request');
reset role;
-- T3: a counted check-in from the desk today blocks, a voided one does not
select pg_temp.check_in('ci-c-today', 'cust-c', 'sub-c', pg_temp.ms(now()), 'ok', pg_temp.today());
select pg_temp.login(6);
set local role authenticated;
select is(public.checkin_request((select v->>'code' from keep where k = 'gc1'))->>'status', 'already_in', 'a check-in from the desk today gives already_in');
reset role;
select pg_temp.vd('void-c-today', 'ci-c-today');
select pg_temp.login(6);
set local role authenticated;
select is(public.checkin_request((select v->>'code' from keep where k = 'gc1'))->>'status', 'pending', 'a voided check-in does not block');
reset role;
select pg_temp.login(1);
set local role authenticated;
select is((select count(*)::int from public.checkin_requests), 3, 'the owner reads every request of the gym');
reset role;
select pg_temp.login(2);
set local role authenticated;
select is((select count(*)::int from public.checkin_requests), 0, 'a captain reads no request');
reset role;
select pg_temp.login(3);
set local role authenticated;
select is((select count(*)::int from public.checkin_requests), 0, 'the owner of another gym reads no request');
reset role;

-- Throttle: 10 attempts an hour
select pg_temp.login(9);
set local role authenticated;
select is((select count(*)::int from generate_series(1, 4) as n where public.checkin_request('AAAAAAAAAAAAAAAA')->>'error' = 'invalid_code'),
  4, 'four more wrong codes (nine attempts so far)');
select is(public.checkin_request('AAAAAAAAAAAAAAAA')->>'error', 'invalid_code', 'the tenth attempt is still answered');
select is(public.checkin_request('AAAAAAAAAAAAAAAA')->>'error', 'too_many_attempts', 'the eleventh attempt in an hour is throttled');
select is(public.checkin_request((select v->>'code' from keep where k = 'gc1'))->>'error', 'too_many_attempts', 'even with the good code');
reset role;

-- Rotation: the old code stops at once
select pg_temp.login(1);
set local role authenticated;
insert into keep select 'gc2', public.checkin_code_rotate('d1000000-0000-4000-8000-000000000001');
reset role;
select isnt((select v->>'code' from keep where k = 'gc2'), (select v->>'code' from keep where k = 'gc1'), 'a rotation makes a new code');
select is((select count(*)::int from public.gym_checkin_codes where gym_id = 'd1000000-0000-4000-8000-000000000001'), 1, 'one row per gym');
update public.checkin_requests set business_date = business_date - 1 where customer_id = 'cust-b';
select pg_temp.login(5);
set local role authenticated;
select is(public.checkin_request((select v->>'code' from keep where k = 'gc1'))->>'error', 'invalid_code', 'the old code is invalid after the rotation');
select is(public.checkin_request((select v->>'code' from keep where k = 'gc2'))->>'status', 'pending', 'the new code works (another day for T2)');
reset role;
select is((select count(*)::int from public.checkin_requests where customer_id = 'cust-b'), 2, 'T2 has two requests, on two days');

-- Far alert switch
select pg_temp.login(1);
set local role authenticated;
select is(public.checkin_far_alert_set('d1000000-0000-4000-8000-000000000001', false), false, 'the owner turns the far alert off');
select is(public.checkin_code_print('d1000000-0000-4000-8000-000000000001')->>'far_alert', 'false', 'and print says so');
select is(public.checkin_code_print('d1000000-0000-4000-8000-000000000001')->>'exists', 'true', 'the code is kept');
select is(public.checkin_far_alert_set('d1000000-0000-4000-8000-000000000001', true), true, 'and back on');
select throws_ok($$ select public.checkin_far_alert_set('d1000000-0000-4000-8000-000000000001', null) $$, '42501', null, 'a null switch is refused');
reset role;

-- Recording through desk_apply_batch ---------------------------------------------------------------------------------------------------
set local role service_role;
-- T1's request: customer a, source app
insert into keep select 'rec1', public.desk_apply_batch('d2000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.ci_tx('tx-rec-1', 1, 'ci-app-1', 'cust-a', jsonb_build_object('source', 'app', 'subscription_id', 'sub-a',
    'request_id', (select v->>'request_id' from keep where k = 'r1'))))));
select is(v->'results'->0->>'status', 'applied', 'a check-in with a request id is applied') from keep where k = 'rec1';
reset role;
select is((select status from public.checkin_requests where id = (select (v->>'request_id')::uuid from keep where k = 'r1')),
  'recorded', 'the request is recorded');
select ok((select recorded_at is not null from public.checkin_requests where id = (select (v->>'request_id')::uuid from keep where k = 'r1')),
  'with its time');
select is((select source from public.desk_check_ins where id = 'ci-app-1'), 'app', 'the mirror row is an app check-in');
select is((select request_id::text from public.desk_check_ins where id = 'ci-app-1'), (select v->>'request_id' from keep where k = 'r1'), 'with the request id');

set local role service_role;
-- the same request again, in another check-in: rejected
select is(public.desk_apply_batch('d2000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.ci_tx('tx-rec-2', 2, 'ci-app-2', 'cust-a', jsonb_build_object('source', 'app',
    'request_id', (select v->>'request_id' from keep where k = 'r1'))))))->'results'->0->>'code',
  'bad_shape', 'a recorded request cannot be recorded twice (one check-in per request)');
-- a request of another customer
select is(public.desk_apply_batch('d2000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.ci_tx('tx-rec-3', 3, 'ci-app-3', 'cust-a', jsonb_build_object('source', 'app',
    'request_id', (select v->>'request_id' from keep where k = 'r2'))))))->'results'->0->>'code',
  'rule_failed:checkin_request', 'a request of another customer is refused');
-- an unknown request
select is(public.desk_apply_batch('d2000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.ci_tx('tx-rec-4', 4, 'ci-app-4', 'cust-b', jsonb_build_object('source', 'app',
    'request_id', '99999999-9999-4999-8999-999999999999')))))->'results'->0->>'code',
  'rule_failed:checkin_request', 'an unknown request is refused');
reset role;
-- a request of another gym
insert into public.desk_customers (id, created_at, staff_id, tx_id, name, barcode, source, updated_at, gym_id, desk_id, server_seq) values
  ('cust-a', 1, 'staff-1', 'tx-0', 'Same Id Other Gym', 'G2B2', 'desk', 1,
   'd1000000-0000-4000-8000-000000000002', 'd2000000-0000-4000-8000-000000000002', 2);
insert into public.checkin_requests (id, gym_id, customer_id, membership_id, business_date, hint)
values ('77777777-7777-4777-8777-777777777777', 'd1000000-0000-4000-8000-000000000002', 'cust-a',
        'e1000000-0000-4000-8000-000000000007', pg_temp.today(), 'active');
set local role service_role;
select is(public.desk_apply_batch('d2000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.ci_tx('tx-rec-5', 5, 'ci-app-5', 'cust-a', jsonb_build_object('source', 'app',
    'request_id', '77777777-7777-4777-8777-777777777777')))))->'results'->0->>'code',
  'rule_failed:checkin_request', 'a request of another gym is refused');
-- the rejected txs left nothing
select is((select count(*)::int from public.desk_check_ins where id in ('ci-app-2', 'ci-app-3', 'ci-app-4', 'ci-app-5')), 0, 'refused check-ins leave no row');
-- source app without a request id is a bad shape
select is(public.desk_apply_batch('d2000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.ci_tx('tx-rec-6', 6, 'ci-app-6', 'cust-b', jsonb_build_object('source', 'app')))))->'results'->0->>'code',
  'bad_type', 'source app needs a request id');
select is(public.desk_apply_batch('d2000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.ci_tx('tx-rec-7', 7, 'ci-app-7', 'cust-b', jsonb_build_object('source', 'desk',
    'request_id', (select v->>'request_id' from keep where k = 'r2'))))))->'results'->0->>'code',
  'bad_type', 'a request id needs source app');
-- an old desk that sends no source: desk
select is(public.desk_apply_batch('d2000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.ci_tx('tx-rec-8', 8, 'ci-desk-8', 'cust-b', '{}'::jsonb))))->'results'->0->>'status',
  'applied', 'a check-in without source is applied');
reset role;
select is((select source from public.desk_check_ins where id = 'ci-desk-8'), 'desk', 'as a desk check-in');
-- an expired request is still recorded (the desk was offline when it expired)
update public.checkin_requests set status = 'expired' where id = (select (v->>'request_id')::uuid from keep where k = 'r2');
set local role service_role;
select is(public.desk_apply_batch('d2000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.ci_tx('tx-rec-9', 9, 'ci-app-9', 'cust-b', jsonb_build_object('source', 'app',
    'request_id', (select v->>'request_id' from keep where k = 'r2'))))))->'results'->0->>'status',
  'applied', 'a request that expired while the desk was away is still recorded');
reset role;
select is((select status from public.checkin_requests where id = (select (v->>'request_id')::uuid from keep where k = 'r2')), 'recorded', 'and marked recorded');

-- Pull -----------------------------------------------------------------------------------------------------------------------------------------------
set local role service_role;
insert into keep select 'pull0', public.desk_pull('d2000000-0000-4000-8000-000000000001', 0, false, 1000);
reset role;
select is((select count(*)::int from keep, jsonb_array_elements(v->'rows') as r where k = 'pull0' and r->>'table' = 'desk_customer_links'), 3,
  'a fresh pull has the three links');
select is((select count(*)::int from keep, jsonb_array_elements(v->'rows') as r where k = 'pull0' and r->>'table' = 'checkin_requests'), 2,
  'a fresh pull has only the pending requests (T3 and the second one of T2)');
select is((select array_agg(kk order by kk) from keep, jsonb_array_elements(v->'rows') as r, jsonb_object_keys(r->'row') as kk
            where keep.k = 'pull0' and r->>'table' = 'desk_customer_links' and r->'row'->>'customer_id' = 'cust-a'),
  array['customer_id', 'id', 'linked_at', 'server_seq', 'unlinked_at'], 'a link row has these fields (no gym, no membership)');
select is((select array_agg(kk order by kk) from keep, jsonb_array_elements(v->'rows') as r, jsonb_object_keys(r->'row') as kk
            where keep.k = 'pull0' and r->>'table' = 'checkin_requests' and r->'row'->>'customer_id' = 'cust-c'),
  array['at', 'business_date', 'customer_id', 'hint', 'id', 'recorded_at', 'server_seq', 'status'], 'a request row has these fields');
select is((select jsonb_typeof(r->'row'->'linked_at') from keep, jsonb_array_elements(v->'rows') as r
            where keep.k = 'pull0' and r->>'table' = 'desk_customer_links' limit 1), 'number', 'times are UTC ms');
select ok((select (v->>'through')::bigint from keep where k = 'pull0') >= (select max(server_seq) from public.checkin_requests where customer_id = 'cust-c'),
  'through covers the server-owned rows');
set local role service_role;
select is(
  (select count(*)::int from jsonb_array_elements(public.desk_pull('d2000000-0000-4000-8000-000000000001', 0, true, 1000)->'rows') as r
    where r->>'table' = 'check_ins' and r->'row' ? 'source' and r->'row' ? 'request_id'),
  (select count(*)::int from jsonb_array_elements(public.desk_pull('d2000000-0000-4000-8000-000000000001', 0, true, 1000)->'rows') as r
    where r->>'table' = 'check_ins'),
  'mirror check-ins carry source and request_id');
select ok((select count(*)::int from jsonb_array_elements(public.desk_pull('d2000000-0000-4000-8000-000000000001', 0, true, 1000)->'rows') as r
    where r->>'table' = 'check_ins') > 0, 'and there are some');
reset role;
-- the rows come in server_seq order
select is((select array_agg((r->'row'->>'server_seq')::bigint) = array_agg((r->'row'->>'server_seq')::bigint order by (r->'row'->>'server_seq')::bigint)
            from keep, jsonb_array_elements(v->'rows') as r where k = 'pull0'), true, 'in server_seq order');

-- unlink bumps the seq, and the next pull shows it
select pg_temp.login(4);
set local role authenticated;
select is(public.unlink_gym_card('d1000000-0000-4000-8000-000000000001', 'cust-b'), true, 'T1 unlinks their own card (the customer argument is ignored)');
select is(public.unlink_gym_card('d1000000-0000-4000-8000-000000000001', 'cust-b'), false, 'nothing is left to unlink');
reset role;
select is((select count(*)::int from public.desk_customer_links where unlinked_at is null), 2, 'the other links stay');
select is((select unlinked_at is not null from public.desk_customer_links where customer_id = 'cust-a'), true, 'T1 link is ended');
select is((select count(*)::int from public.desk_customer_links where customer_id = 'cust-b' and unlinked_at is null), 1, 'T2 link was not touched by T1');
set local role service_role;
select is(
  (select count(*)::int from jsonb_array_elements(public.desk_pull('d2000000-0000-4000-8000-000000000001',
     (select max(server_seq) - 1 from public.desk_customer_links), false, 1000)->'rows') as r
    where r->>'table' = 'desk_customer_links' and r->'row'->>'unlinked_at' is not null),
  1, 'the desk pulls the unlink');
select is(
  (select count(*)::int from jsonb_array_elements(public.desk_pull('d2000000-0000-4000-8000-000000000002', 0, false, 1000)->'rows') as r
    where r->>'table' = 'desk_customer_links'),
  0, 'another gym desk pulls none of the links');
select is(
  (select count(*)::int from jsonb_array_elements(public.desk_pull('d2000000-0000-4000-8000-000000000001',
     (select server_seq from public.checkin_requests where id = (select (v->>'request_id')::uuid from keep where k = 'r1')) - 1, false, 1000)->'rows') as r
    where r->>'table' = 'checkin_requests' and r->'row'->>'status' = 'recorded'
      and r->'row'->>'id' = (select v->>'request_id' from keep where k = 'r1')),
  1, 'after a cursor a recorded request is pulled too');
reset role;

-- Unlink by the owner, the captain, another owner ------------------------------------------------------------------------------------------------------
select pg_temp.login(2);
set local role authenticated;
select is(public.unlink_gym_card('d1000000-0000-4000-8000-000000000001', 'cust-b'), false, 'a captain cannot unlink');
reset role;
select pg_temp.login(3);
set local role authenticated;
select is(public.unlink_gym_card('d1000000-0000-4000-8000-000000000001', 'cust-b'), false, 'the owner of another gym cannot unlink');
reset role;
select is((select count(*)::int from public.desk_customer_links where customer_id = 'cust-b' and unlinked_at is null), 1, 'the link is still there');
select pg_temp.login(1);
set local role authenticated;
select throws_ok($$ select public.unlink_gym_card('d1000000-0000-4000-8000-000000000001') $$, '22023', null, 'the owner names a customer');
select is(public.unlink_gym_card('d1000000-0000-4000-8000-000000000001', 'cust-b'), true, 'the owner unlinks a customer');
reset role;
select is((select count(*)::int from public.desk_customer_links where unlinked_at is null), 1, 'one active link is left');
select pg_temp.login(5);
set local role authenticated;
select is(public.my_gym_card('d1000000-0000-4000-8000-000000000001'), '{"linked": false}'::jsonb, 'an unlinked trainee has no card');
reset role;
-- a customer and a membership can be linked again after an unlink
set local role service_role;
insert into keep select 'a4', public.desk_link_code_create('d2000000-0000-4000-8000-000000000001', 'cust-a');
reset role;
select pg_temp.login(4);
set local role authenticated;
select is(public.link_gym_card((select v->>'code' from keep where k = 'a4'))->>'ok', 'true', 'T1 can link again after an unlink');
reset role;
select is((select count(*)::int from public.desk_customer_links where customer_id = 'cust-a'), 2, 'the old link row is kept, ended');

-- Link code throttle: 20 an hour per gym ---------------------------------------------------------------------------------------------------------------
insert into public.desk_link_codes (gym_id, customer_id, code_hash)
select 'd1000000-0000-4000-8000-000000000002', 'cust-g2', extensions.digest('seed' || n::text, 'sha256')
  from generate_series(1, 20) as n;
set local role service_role;
select is(public.desk_link_code_create('d2000000-0000-4000-8000-000000000002', 'cust-g2')->>'result', 'throttled', 'the 21st code in an hour is throttled');
reset role;

-- Expiry and alerts ----------------------------------------------------------------------------------------------------------------------------------------
-- T3 request (pending) and two more made old
insert into public.checkin_requests (gym_id, customer_id, membership_id, at, business_date, hint) values
  ('d1000000-0000-4000-8000-000000000001', 'cust-d', 'e1000000-0000-4000-8000-000000000004', now() - interval '3 days', pg_temp.today() - 3, 'active'),
  ('d1000000-0000-4000-8000-000000000001', 'cust-e', 'e1000000-0000-4000-8000-000000000004', now() - interval '25 hours', pg_temp.today() - 1, 'not_started'),
  ('d1000000-0000-4000-8000-000000000001', 'cust-f', 'e1000000-0000-4000-8000-000000000004', now() - interval '4 days', pg_temp.today() - 4, 'none');
-- cust-d has a counted check-in on that day (ci-d1 is 3 days ago); cust-f has none
select pg_temp.check_in('ci-d-old', 'cust-d', 'sub-d', pg_temp.ms(now() - interval '3 days'), 'ok', pg_temp.today() - 3);
select is(private.desk_app_checkin_check() >= 0, true, 'the job runs');
select is((select count(*)::int from public.checkin_requests where status = 'expired' and customer_id in ('cust-d', 'cust-f')), 2,
  'requests pending for more than 2 days are expired');
select is((select status from public.checkin_requests where customer_id = 'cust-e'), 'pending', 'a younger request stays pending');
select is((select count(*)::int from public.gym_alerts where gym_id = 'd1000000-0000-4000-8000-000000000001' and kind = 'app_checkin_pending'), 1,
  'one pending alert');
select is((select amount from public.gym_alerts where gym_id = 'd1000000-0000-4000-8000-000000000001' and kind = 'app_checkin_pending'), 1::bigint,
  'it counts the request with no desk check-in that day');
select is((select refs from public.gym_alerts where kind = 'app_checkin_pending'), '{}'::jsonb, 'with no names or ids');
insert into public.checkin_requests (gym_id, customer_id, membership_id, at, business_date, hint) values
  ('d1000000-0000-4000-8000-000000000001', 'cust-x', 'e1000000-0000-4000-8000-000000000004', now() - interval '5 days', pg_temp.today() - 5, 'active');
select private.desk_app_checkin_check();
select is((select count(*)::int from public.gym_alerts where kind = 'app_checkin_pending'), 1, 'one alert per gym per day');
select is((select amount from public.gym_alerts where kind = 'app_checkin_pending'), 2::bigint, 'later expiries of the day add to its count');
select is((select count(*)::int from public.gym_alerts where kind = 'app_checkin_pending' and gym_id = 'd1000000-0000-4000-8000-000000000002'), 0,
  'no alert for another gym');

-- app_checkin_far: cust-far has 4 recorded app requests in a week, alone at the desk
create function pg_temp.far(p_cust text, p_n int, p_hours int, p_near boolean default false)
returns void language plpgsql as $$
declare
  i int;
  v_id uuid;
  v_at timestamptz;
begin
  for i in 1..p_n loop
    v_id := gen_random_uuid();
    v_at := now() - (i || ' days')::interval - (p_hours || ' hours')::interval;
    insert into public.checkin_requests (id, gym_id, customer_id, membership_id, at, business_date, hint, status, recorded_at)
    values (v_id, 'd1000000-0000-4000-8000-000000000001', p_cust, 'e1000000-0000-4000-8000-000000000005', v_at,
            (v_at at time zone 'Africa/Cairo')::date, 'active', 'recorded', v_at + interval '1 minute');
    insert into public.desk_check_ins (id, created_at, staff_id, tx_id, customer_id, "at", result, business_date, gym_id, desk_id, server_seq,
      source, request_id)
    values ('ci-' || p_cust || '-' || i, pg_temp.ms(v_at), 'staff-1', 'tx-0', p_cust, pg_temp.ms(v_at), 'ok',
            (v_at at time zone 'Africa/Cairo')::date, 'd1000000-0000-4000-8000-000000000001',
            'd2000000-0000-4000-8000-000000000001', 1, 'app', v_id);
    if p_near and i = 1 then
      -- someone else scanned at the desk four minutes later
      insert into public.desk_check_ins (id, created_at, staff_id, tx_id, customer_id, "at", result, business_date, gym_id, desk_id, server_seq)
      values ('ci-near-' || p_cust, pg_temp.ms(v_at), 'staff-1', 'tx-0', 'cust-near', pg_temp.ms(v_at) + 240000, 'ok',
              (v_at at time zone 'Africa/Cairo')::date, 'd1000000-0000-4000-8000-000000000001',
              'd2000000-0000-4000-8000-000000000001', 1);
    end if;
  end loop;
end;
$$;
select pg_temp.far('cust-far', 4, 3);
select pg_temp.far('cust-far2', 4, 7, true);
select private.desk_app_checkin_check();
select is((select count(*)::int from public.gym_alerts where kind = 'app_checkin_far'), 1, 'one far alert: for the customer alone at the desk');
select is((select refs->>'customer_id' from public.gym_alerts where kind = 'app_checkin_far'), 'cust-far', 'it is the right customer');
select is((select amount from public.gym_alerts where kind = 'app_checkin_far'), 4::bigint, 'with the count');
select is((select refs ? 'membership_id' from public.gym_alerts where kind = 'app_checkin_far'), true, 'and the membership (the owner sees it, a captain does not)');
select private.desk_app_checkin_check();
select is((select count(*)::int from public.gym_alerts where kind = 'app_checkin_far'), 1, 'not raised twice in a week');
select pg_temp.far('cust-far3', 3, 11);
update public.gym_checkin_codes set far_alert = true where gym_id = 'd1000000-0000-4000-8000-000000000001';
select private.desk_app_checkin_check();
select is((select count(*)::int from public.gym_alerts where kind = 'app_checkin_far'), 1, 'three requests are not enough');
select pg_temp.far('cust-far4', 5, 15);
update public.gym_checkin_codes set far_alert = false where gym_id = 'd1000000-0000-4000-8000-000000000001';
select private.desk_app_checkin_check();
select is((select count(*)::int from public.gym_alerts where kind = 'app_checkin_far'), 1, 'the owner switched the alert off');
update public.gym_checkin_codes set far_alert = true where gym_id = 'd1000000-0000-4000-8000-000000000001';
select private.desk_app_checkin_check();
select is((select count(*)::int from public.gym_alerts where kind = 'app_checkin_far'), 2, 'on again: the next customer is raised');
-- a captain with desk_reports sees the alert without the customer
select is((select count(*)::int from public.gym_alerts where kind = 'app_checkin_far' and refs->>'customer_id' = 'cust-far2'), 0,
  'a request with a scan near it is not far');

-- Deleting the account removes the links and requests with the membership
delete from public.memberships where id = 'e1000000-0000-4000-8000-000000000009';
select is((select count(*)::int from public.desk_customer_links where membership_id = 'e1000000-0000-4000-8000-000000000009'), 0, 'links follow their membership');

select * from finish();
rollback;
