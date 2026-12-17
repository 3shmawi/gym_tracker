-- Tests for Azm member requests D1a (pgTAP, migration 0048): the member's
-- RPCs, the owner's and the desk's decisions, the apply step, the pull branch,
-- the hourly checks and the purge (docs/designs/member_requests.md R1-R15).
-- Run: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: owner (01), captain (02), trainees T1 (03, active subscription),
--           T2 (04, expired), T3 (05, no card), T5 (09, frozen), T6 (10, no
--           subscription), T7 (11, active); 06 is an anonymous session
--   gym G2: owner (07), trainee T4 (08, linked)
insert into auth.users (id, email, is_anonymous)
select ('a5000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       case when n = 6 then null else 'req-' || n || '@example.test' end, n = 6
  from generate_series(1, 11) as n;

insert into public.gyms (id, name, is_demo) values
  ('d5000000-0000-4000-8000-000000000001', 'Request Gym One', false),
  ('d5000000-0000-4000-8000-000000000002', 'Request Gym Two', false);

insert into public.people (id, auth_user_id, display_name)
select ('c5000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a5000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Person ' || n
  from generate_series(1, 11) as n
 where n <> 6;

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
select ('e5000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       case when n in (7, 8) then 'd5000000-0000-4000-8000-000000000002'::uuid
            else 'd5000000-0000-4000-8000-000000000001'::uuid end,
       ('c5000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Member ' || n,
       case when n in (1, 7) then 'owner' when n = 2 then 'captain' else 'trainee' end,
       'active', now()
  from generate_series(1, 11) as n
 where n <> 6;
update public.memberships set staff_permissions = array['desk_reports']::text[], all_trainees = true
 where id = 'e5000000-0000-4000-8000-000000000002';

insert into public.gym_desks (id, gym_id, device_name, key_hash) values
  ('d6000000-0000-4000-8000-000000000001', 'd5000000-0000-4000-8000-000000000001', 'Desk PC', repeat('a', 64)),
  ('d6000000-0000-4000-8000-000000000002', 'd5000000-0000-4000-8000-000000000002', 'Desk PC 2', repeat('b', 64));
insert into public.gym_desks (id, gym_id, device_name, key_hash, status, retired_at) values
  ('d6000000-0000-4000-8000-000000000003', 'd5000000-0000-4000-8000-000000000001', 'Old PC', repeat('c', 64), 'retired', now());
insert into public.desk_gym_state (gym_id, server_seq) values
  ('d5000000-0000-4000-8000-000000000001', 100), ('d5000000-0000-4000-8000-000000000002', 100);

insert into public.desk_packages (id, created_at, staff_id, tx_id, name, days, list_price, max_freeze_days, private, active, updated_at,
  gym_id, desk_id, server_seq) values
  ('pkg-1', 1, 'staff-1', 'tx-0', 'Monthly', 30, 50000, 30, 0, 1, 1, 'd5000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-000000000001', 1),
  ('pkg-2', 1, 'staff-1', 'tx-0', 'Quarterly', 90, 120000, 30, 0, 1, 1, 'd5000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-000000000001', 2),
  ('pkg-priv', 1, 'staff-1', 'tx-0', 'Staff only', 30, 10000, 30, 1, 1, 1, 'd5000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-000000000001', 3),
  ('pkg-off', 1, 'staff-1', 'tx-0', 'Old plan', 30, 40000, 30, 0, 0, 1, 'd5000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-000000000001', 4),
  ('pkg-g2', 1, 'staff-1', 'tx-0', 'Monthly G2', 30, 30000, 30, 0, 1, 1, 'd5000000-0000-4000-8000-000000000002', 'd6000000-0000-4000-8000-000000000002', 1);

create function pg_temp.today() returns date language sql as $$ select (now() at time zone 'Africa/Cairo')::date $$;

insert into public.desk_customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, updated_at, gym_id, desk_id, server_seq)
select 'cust-' || c.k, 1, 'staff-1', 'tx-0', 'Customer ' || upper(c.k), '0100000000' || c.n, 'RB' || c.n, 'desk', 1,
       'd5000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-000000000001', c.n
  from (values ('a', 1), ('b', 2), ('c', 3), ('d', 4), ('e', 5)) as c(k, n);
insert into public.desk_customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, updated_at, gym_id, desk_id, server_seq) values
  ('cust-g2', 1, 'staff-1', 'tx-0', 'Other Gym Customer', '01099999999', 'RG2', 'desk', 1,
   'd5000000-0000-4000-8000-000000000002', 'd6000000-0000-4000-8000-000000000002', 1);

create function pg_temp.sub(p_id text, p_cust text, p_start date, p_days int)
returns void language sql as $$
  insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, pkg_sessions,
    start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
  values (p_id, 1000 + (select count(*) from public.desk_subscriptions), 'staff-1', 'tx-0', p_cust, 'pkg-1', 'Monthly', p_days, null,
    p_start, 50000, 0, 50000, 'desk', 'd5000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-000000000001', 1)
$$;
select pg_temp.sub('sub-a', 'cust-a', pg_temp.today() - 5, 30);    -- T1: active
select pg_temp.sub('sub-b', 'cust-b', pg_temp.today() - 60, 30);   -- T2: expired
select pg_temp.sub('sub-c', 'cust-c', pg_temp.today() - 5, 30);    -- T5: frozen
insert into public.desk_subscription_events (id, created_at, staff_id, tx_id, subscription_id, kind, on_date,
  gym_id, desk_id, server_seq) values
  ('ev-c1', 2000, 'staff-1', 'tx-0', 'sub-c', 'frozen', pg_temp.today() - 1,
   'd5000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-000000000001', 1);
select pg_temp.sub('sub-e', 'cust-e', pg_temp.today() - 2, 30);    -- T7: active

-- the cards: T1 a, T2 b, T5 c, T6 d (no subscription), T7 e, T4 (gym two) g2
insert into public.desk_customer_links (gym_id, customer_id, membership_id)
select 'd5000000-0000-4000-8000-000000000001', v.c, ('e5000000-0000-4000-8000-0000000000' || lpad(v.n::text, 2, '0'))::uuid
  from (values ('cust-a', 3), ('cust-b', 4), ('cust-c', 9), ('cust-d', 10), ('cust-e', 11)) as v(c, n);
insert into public.desk_customer_links (gym_id, customer_id, membership_id) values
  ('d5000000-0000-4000-8000-000000000002', 'cust-g2', 'e5000000-0000-4000-8000-000000000008');

create function pg_temp.login(p_n int) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', 'a5000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
                      'role', 'authenticated', 'is_anonymous', p_n = 6)::text, true)
$$;
create function pg_temp.ms(p_ts timestamptz) returns bigint language sql as $$ select (extract(epoch from p_ts) * 1000)::bigint $$;

-- the same tx helpers as gym_card_links.test.sql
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
-- a subscription sold from a request: tx id, seq, row id, customer, source id
create function pg_temp.sub_tx(p_tx text, p_seq int, p_id text, p_cust text, p_source_id text)
returns jsonb language sql as $$
  select pg_temp.tx(p_tx, jsonb_build_array(pg_temp.op(p_seq, 'subscriptions', 'insert', jsonb_build_object(
    'id', p_id, 'created_at', pg_temp.ms(now()), 'staff_id', 'staff-1', 'tx_id', p_tx, 'customer_id', p_cust,
    'package_id', 'pkg-1', 'pkg_name', 'Monthly', 'pkg_days', 30, 'pkg_sessions', null,
    'start_date', pg_temp.today(), 'list_price', 50000, 'discount', 0, 'agreed_price', 50000,
    'discount_approved_by', null, 'coach_name', null, 'source', 'app', 'source_id', p_source_id))))
$$;
-- a freeze event from a request: tx id, seq, event id, subscription, request id
create function pg_temp.freeze_tx(p_tx text, p_seq int, p_id text, p_sub text, p_request text)
returns jsonb language sql as $$
  select pg_temp.tx(p_tx, jsonb_build_array(pg_temp.op(p_seq, 'subscription_events', 'insert', jsonb_build_object(
    'id', p_id, 'created_at', pg_temp.ms(now()), 'staff_id', 'staff-1', 'tx_id', p_tx, 'subscription_id', p_sub,
    'kind', 'frozen', 'on_date', pg_temp.today(), 'days', null, 'reason', null, 'request_id', p_request))))
$$;

create temp table keep (k text primary key, v jsonb);
grant all on keep to authenticated, anon, service_role;
create function pg_temp.k(p_k text) returns text language sql as $$ select v->>'id' from keep where k = p_k $$;


select plan(343);

-- Access ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from unnest(array[
       'public.gym_pay_options_get(uuid)', 'public.gym_pay_options_set(uuid,text,text,text,boolean,boolean)',
       'public.my_gym_pay_options(uuid)', 'public.member_request_create(uuid,text,jsonb)',
       'public.member_request_cancel(uuid)', 'public.my_member_requests(uuid)',
       'public.member_requests_list(uuid,text,timestamptz)', 'public.member_requests_open_count(uuid)',
       'public.member_request_decide(uuid,text,text)', 'public.member_request_close(uuid,text)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('public', f.sig, 'execute')
       or not has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the member and owner RPCs run for authenticated, never for anon');
select is(
  (select count(*)::int
     from unnest(array[
       'public.desk_request_decide(uuid,text,uuid,text,text)', 'public.desk_request_failed(uuid,uuid,text)',
       'public.member_request_claim(integer)', 'public.member_request_result(uuid,text[])']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('public', f.sig, 'execute')
       or has_function_privilege('authenticated', f.sig, 'execute')
       or not has_function_privilege('service_role', f.sig, 'execute')),
  0, 'the desk and sender RPCs run for the service role only');
select is(
  (select count(*)::int
     from unnest(array[
       'private.request_clean(text,integer,integer)', 'private.card_link(uuid)', 'private.desk_card_current(uuid,text,date)',
       'private.request_decide(uuid,uuid,text,text,text)', 'private.member_request_check()']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the private helpers are not callable by anon or authenticated');
select is(
  (select count(*)::int from pg_proc p
    where p.oid in ('public.gym_pay_options_get(uuid)'::regprocedure, 'public.member_request_create(uuid,text,jsonb)'::regprocedure,
                    'public.member_request_cancel(uuid)'::regprocedure, 'public.member_request_decide(uuid,text,text)'::regprocedure,
                    'public.desk_request_decide(uuid,text,uuid,text,text)'::regprocedure,
                    'public.desk_request_failed(uuid,uuid,text)'::regprocedure, 'public.member_request_claim(integer)'::regprocedure,
                    'private.member_request_check()'::regprocedure)
      and p.prosecdef and p.proconfig = array['search_path=""']),
  8, 'the definers have an empty search_path');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}') $$, '42501', null, 'anon cannot create a request');
select throws_ok($$ select public.gym_pay_options_get('d5000000-0000-4000-8000-000000000001') $$, '42501', null, 'anon cannot read the pay options');
select throws_ok($$ select * from public.member_requests $$, '42501', null, 'anon cannot read requests');
select throws_ok($$ select * from public.gym_pay_options $$, '42501', null, 'anon cannot read pay options');
select throws_ok($$ select public.member_request_decide(gen_random_uuid(), 'accept') $$, '42501', null, 'anon cannot decide');
select throws_ok($$ select * from public.member_request_claim(5) $$, '42501', null, 'anon cannot claim');
reset role;

select pg_temp.login(6);
set local role authenticated;
select throws_ok($$ select public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}') $$, '42501', null, 'an anonymous session cannot create a request');
select throws_ok($$ select public.my_gym_pay_options('d5000000-0000-4000-8000-000000000001') $$, '42501', null, 'an anonymous session has no pay options');
select throws_ok($$ select public.my_member_requests('d5000000-0000-4000-8000-000000000001') $$, '42501', null, 'an anonymous session has no requests');
select throws_ok($$ select public.member_request_decide(gen_random_uuid(), 'accept') $$, '42501', null, 'an anonymous session cannot decide');
select throws_ok($$ select public.member_request_close(gen_random_uuid(), 'done') $$, '42501', null, 'an anonymous session cannot close');
reset role;

-- Pay options ----------------------------------------------------------------------
-- nobody but the owner of the gym
select pg_temp.login(2);
set local role authenticated;
select throws_ok($$ select public.gym_pay_options_get('d5000000-0000-4000-8000-000000000001') $$, '42501', null, 'a captain cannot read the pay options');
select throws_ok($$ select public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'x@y', null, null, true, true) $$, '42501', null, 'a captain cannot set the pay options');
select throws_ok($$ select public.member_requests_list('d5000000-0000-4000-8000-000000000001') $$, '42501', null, 'a captain cannot list requests');
select throws_ok($$ select public.member_requests_open_count('d5000000-0000-4000-8000-000000000001') $$, '42501', null, 'a captain cannot count requests');
select throws_ok($$ select * from public.member_requests $$, '42501', null, 'a captain cannot read the table');
reset role;
select pg_temp.login(3);
set local role authenticated;
select throws_ok($$ select public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'x@y', null, null, true, true) $$, '42501', null, 'a trainee cannot set the pay options');
select throws_ok($$ select public.member_requests_list('d5000000-0000-4000-8000-000000000001') $$, '42501', null, 'a trainee cannot list requests');
select throws_ok($$ select * from public.member_requests $$, '42501', null, 'a trainee cannot read the table');
select throws_ok($$ insert into public.member_requests (gym_id, customer_id, membership_id, person_id, kind, subscription_id)
  values ('d5000000-0000-4000-8000-000000000001', 'cust-a', 'e5000000-0000-4000-8000-000000000003', 'c5000000-0000-4000-8000-000000000003', 'freeze', 'sub-a') $$,
  '42501', null, 'a trainee cannot insert a request directly');
select throws_ok($$ update public.member_requests set status = 'accepted' $$, '42501', null, 'a trainee cannot update a request directly');
reset role;
select pg_temp.login(7);
set local role authenticated;
select throws_ok($$ select public.gym_pay_options_get('d5000000-0000-4000-8000-000000000001') $$, '42501', null, 'the owner of another gym cannot read the pay options');
select throws_ok($$ select public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'x@y', null, null, true, true) $$, '42501', null, 'the owner of another gym cannot set them');
select throws_ok($$ select public.member_requests_list('d5000000-0000-4000-8000-000000000001') $$, '42501', null, 'the owner of another gym cannot list requests');
reset role;

select pg_temp.login(1);
set local role authenticated;
select is(public.gym_pay_options_get('d5000000-0000-4000-8000-000000000001'),
  '{"note": null, "wallet": null, "instapay": null, "updated_at": null, "renew_enabled": false, "freeze_enabled": false}'::jsonb,
  'the owner sees the defaults before setting anything');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'ab', null, null, true, true)->>'error', 'bad_instapay', 'a 2-character handle is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'has space', null, null, true, true)->>'error', 'bad_instapay', 'a handle with a space is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'https://evil.example/x', null, null, true, true)->>'error', 'bad_instapay', 'a link to another host is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'http://ipn.eg/x', null, null, true, true)->>'error', 'bad_instapay', 'a plain http link is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'https://ipn.eg.evil.example/x', null, null, true, true)->>'error', 'bad_instapay', 'a look-alike host is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'https://ipn.eg@evil.example/x', null, null, true, true)->>'error', 'bad_instapay', 'a user-info trick is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', E'x''; drop table x; --', null, null, true, true)->>'error', 'bad_instapay', 'an injection-like handle is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'https://ipn.eg/' || repeat('a', 70), null, null, true, true)->>'error', 'bad_instapay', 'a link over 80 characters is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', repeat('a', 81), null, null, true, true)->>'error', 'bad_instapay', 'a handle over 80 characters is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', null, '0123', null, true, true)->>'error', 'bad_wallet', 'a short wallet number is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', null, '02012345678', null, true, true)->>'error', 'bad_wallet', 'a wallet number must start with 01');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', null, '010123456789', null, true, true)->>'error', 'bad_wallet', 'a 12-digit wallet number is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', null, '0101234567a', null, true, true)->>'error', 'bad_wallet', 'a wallet number with a letter is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', null, null, repeat('n', 201), true, true)->>'error', 'bad_note', 'a note over 200 characters is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', null, null, null, null, true)->>'error', 'bad_switch', 'a null switch is refused');
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', null, null, null, true, null)->>'error', 'bad_switch', 'the other null switch is refused too');
reset role;
select is((select count(*)::int from public.gym_pay_options), 0, 'the refusals saved nothing');
select pg_temp.login(1);
set local role authenticated;
-- the first save: a link, a wallet, a note with bidi and zero-width characters
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', ' https://ipn.eg/S/azm/instapay?x=1 ', '01012345678',
  'Send it' || chr(8238) || chr(8203) || ' then tick', false, false)->>'ok', 'true', 'the owner saves the pay options');
select is((public.gym_pay_options_get('d5000000-0000-4000-8000-000000000001'))->>'note', 'Send it then tick', 'the note is stored clean');
select is((public.gym_pay_options_get('d5000000-0000-4000-8000-000000000001'))->>'instapay', 'https://ipn.eg/S/azm/instapay?x=1', 'the link is stored trimmed');
reset role;
select is((select count(*)::int from public.gym_pay_options), 1, 'one row for the gym');
select ok((select updated_at is not null from public.gym_pay_options), 'with its time');

-- before the switches are on -------------------------------------------------------------
select pg_temp.login(3);
set local role authenticated;
select is((public.my_gym_pay_options('d5000000-0000-4000-8000-000000000001'))->>'renew_enabled', 'false', 'renewal is off until the owner turns it on');
select is((public.my_gym_pay_options('d5000000-0000-4000-8000-000000000001'))->'packages', '[]'::jsonb, 'and no packages are shown');
select is((public.my_gym_pay_options('d5000000-0000-4000-8000-000000000001'))->'instapay', 'null'::jsonb, 'nor the pay details');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew',
  '{"package_id":"pkg-1","method":"instapay","payer":"Ali"}')->>'error', 'not_enabled', 'renewal is not enabled');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'not_enabled', 'freezing is not enabled');
reset role;
select pg_temp.login(8);
set local role authenticated;
select is((public.my_gym_pay_options('d5000000-0000-4000-8000-000000000002'))->>'renew_enabled', 'false', 'a gym without options has both off');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000002', 'freeze', '{}')->>'error', 'not_enabled', 'a gym without options is not enabled');
reset role;

-- renewal needs a way to pay: the switch alone is not enough
select pg_temp.login(1);
set local role authenticated;
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', null, null, null, true, true)->>'ok', 'true', 'both switches on, no way to pay');
reset role;
select pg_temp.login(3);
set local role authenticated;
select is((public.my_gym_pay_options('d5000000-0000-4000-8000-000000000001'))->>'renew_enabled', 'false', 'renewal is not offered without a way to pay');
select is((public.my_gym_pay_options('d5000000-0000-4000-8000-000000000001'))->>'freeze_enabled', 'true', 'freezing is offered');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew',
  '{"package_id":"pkg-1","method":"instapay","payer":"Ali"}')->>'error', 'not_enabled', 'a renewal without a way to pay is not enabled');
reset role;
select pg_temp.login(1);
set local role authenticated;
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'azm.gym@instapay', null, 'Send it, then tick "I paid"', true, true)->>'ok', 'true', 'only a handle');
reset role;
select pg_temp.login(3);
set local role authenticated;
insert into keep select 'opts1', public.my_gym_pay_options('d5000000-0000-4000-8000-000000000001');
reset role;
select is((select v->>'renew_enabled' from keep where k = 'opts1'), 'true', 'renewal is offered with a handle');
select is((select v->>'instapay' from keep where k = 'opts1'), 'azm.gym@instapay', 'with the handle');
select is((select v->'wallet' from keep where k = 'opts1'), 'null'::jsonb, 'and no wallet');
select is((select jsonb_array_length(v->'packages') from keep where k = 'opts1'), 2, 'only the active, public packages');
select is((select array_agg(p->>'name' order by p->>'name') from keep, jsonb_array_elements(v->'packages') as p where k = 'opts1'),
  array['Monthly', 'Quarterly'], 'the private and the inactive ones are hidden');
select is((select array_agg(kk order by kk) from keep, jsonb_array_elements(v->'packages') as p, jsonb_object_keys(p) as kk where k = 'opts1' and p->>'id' = 'pkg-1'),
  array['days', 'id', 'name', 'price', 'sessions'], 'a package has these fields');
select is((select (v->'packages'->0->>'price')::int from keep where k = 'opts1'), 50000, 'priced by the desk list, cheapest first');
select is((select array_agg(kk order by kk) from keep, jsonb_object_keys(v) as kk where k = 'opts1'),
  array['freeze_enabled', 'instapay', 'note', 'ok', 'packages', 'renew_enabled', 'wallet'], 'the answer has these fields');

-- an unlinked trainee, another gym's trainee, the owner and the captain have no card
select pg_temp.login(5);
set local role authenticated;
select is(public.my_gym_pay_options('d5000000-0000-4000-8000-000000000001'), '{"ok": false, "error": "no_card"}'::jsonb, 'an unlinked trainee has no pay options');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'no_card', 'an unlinked trainee cannot request');
select is(public.my_member_requests('d5000000-0000-4000-8000-000000000001'), '[]'::jsonb, 'and has no requests');
reset role;
select pg_temp.login(8);
set local role authenticated;
select is(public.my_gym_pay_options('d5000000-0000-4000-8000-000000000001')->>'error', 'no_card', 'a trainee of another gym has no pay options here');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'no_card', 'and cannot request here');
reset role;
select pg_temp.login(1);
set local role authenticated;
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'no_card', 'the owner cannot request');
reset role;
select pg_temp.login(2);
set local role authenticated;
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'no_card', 'a captain cannot request');
reset role;

-- Creating a request: kinds and payload errors ------------------------------------------------
select pg_temp.login(3);
set local role authenticated;
select throws_ok($$ select public.member_request_create('d5000000-0000-4000-8000-000000000001', 'gift', '{}') $$, '22023', null, 'an unknown kind is refused');
select throws_ok($$ select public.member_request_create('d5000000-0000-4000-8000-000000000001', null, '{}') $$, '22023', null, 'a null kind is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', null)->>'error', 'bad_method', 'a null payload is a bad method');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '[]')->>'error', 'bad_method', 'an array payload is a bad method');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","payer":"Ali"}')->>'error', 'bad_method', 'a missing method is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"cash","payer":"Ali"}')->>'error', 'bad_method', 'cash is not a transfer method');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":5,"payer":"Ali"}')->>'error', 'bad_method', 'a numeric method is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"wallet","payer":"Ali"}')->>'error', 'bad_method', 'a wallet payment needs a wallet number set by the owner');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"instapay"}')->>'error', 'bad_payer', 'a missing payer is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"instapay","payer":""}')->>'error', 'bad_payer', 'an empty payer is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"instapay","payer":"   "}')->>'error', 'bad_payer', 'a blank payer is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew',
  jsonb_build_object('package_id', 'pkg-1', 'method', 'instapay', 'payer', repeat('p', 61)))->>'error', 'bad_payer', 'a 61-character payer is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew',
  jsonb_build_object('package_id', 'pkg-1', 'method', 'instapay', 'payer', chr(8238) || chr(8203) || chr(8206)))->>'error', 'bad_payer', 'a payer of only invisible characters is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"instapay","payer":12}')->>'error', 'bad_payer', 'a numeric payer is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"instapay","payer":{"a":1}}')->>'error', 'bad_payer', 'an object payer is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"instapay","payer":"Ali","reference":"ab cd"}')->>'error', 'bad_reference', 'a reference with a space is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', jsonb_build_object('package_id', 'pkg-1', 'method', 'instapay', 'payer', 'Ali', 'reference', repeat('1', 41)))->>'error', 'bad_reference', 'a 41-character reference is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', jsonb_build_object('package_id', 'pkg-1', 'method', 'instapay', 'payer', 'Ali', 'reference', E'x''; drop table x; --'))->>'error', 'bad_reference', 'an injection-like reference is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', jsonb_build_object('package_id', 'pkg-1', 'method', 'instapay', 'payer', 'Ali', 'reference', 'REF' || chr(8238) || '1'))->>'error', 'bad_reference', 'a reference with a bidi character is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"instapay","payer":"Ali","reference":"مرجع"}')->>'error', 'bad_reference', 'an Arabic reference is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"instapay","payer":"Ali","reference":7}')->>'error', 'bad_reference', 'a numeric reference is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"method":"instapay","payer":"Ali"}')->>'error', 'package_unavailable', 'a missing package is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"nope","method":"instapay","payer":"Ali"}')->>'error', 'package_unavailable', 'an unknown package is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-priv","method":"instapay","payer":"Ali"}')->>'error', 'package_unavailable', 'a private package is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-off","method":"instapay","payer":"Ali"}')->>'error', 'package_unavailable', 'an inactive package is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-g2","method":"instapay","payer":"Ali"}')->>'error', 'package_unavailable', 'a package of another gym is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":5,"method":"instapay","payer":"Ali"}')->>'error', 'package_unavailable', 'a numeric package id is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', jsonb_build_object('package_id', E'pkg-1''; --', 'method', 'instapay', 'payer', 'Ali'))->>'error', 'package_unavailable', 'an injection-like package id is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', jsonb_build_object('reason', repeat('r', 201)))->>'error', 'bad_reason', 'a 201-character reason is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{"reason":5}')->>'error', 'bad_reason', 'a numeric reason is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{"reason":["x"]}')->>'error', 'bad_reason', 'an array reason is refused');
reset role;
select is((select count(*)::int from public.member_requests), 0, 'no refused request left a row');
select is((select count(*)::int from public.gym_alerts where kind = 'member_request'), 0, 'and no alert');

-- freeze: who is active -------------------------------------------------------------------------
select pg_temp.login(4);
set local role authenticated;
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'not_active', 'an expired subscription cannot be frozen');
reset role;
select pg_temp.login(9);
set local role authenticated;
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'not_active', 'a frozen subscription cannot be frozen again');
reset role;
select pg_temp.login(10);
set local role authenticated;
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'not_active', 'a customer without a subscription cannot freeze');
reset role;

-- The happy paths ---------------------------------------------------------------------------------
-- T1: a renewal by InstaPay (R1), and a freeze (R2)
select pg_temp.login(3);
set local role authenticated;
insert into keep select 'r1', public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew',
  jsonb_build_object('package_id', 'pkg-1', 'method', 'instapay', 'payer', '  Ali ' || chr(8203) || 'Hassan  ',
                     'reference', ' tx-1234 ', 'price', 1, 'package_name', 'Free', 'status', 'accepted'));
reset role;
select is((select v->>'ok' from keep where k = 'r1'), 'true', 'T1 requests a renewal');
update keep set v = jsonb_build_object('id', v->>'id') where k = 'r1';
-- a transaction has one now(): give the first request an earlier time so the order is clear
update public.member_requests set created_at = now() - interval '2 minutes' where id = pg_temp.k('r1')::uuid;
select is((select package_id || '|' || package_name || '|' || price || '|' || method || '|' || payer || '|' || reference || '|' || status
             from public.member_requests where id = pg_temp.k('r1')::uuid),
  'pkg-1|Monthly|50000|transfer|Ali Hassan|tx-1234|pending',
  'the server fills the package name, price and method, cleans the payer, and ignores the extra keys');
select is((select customer_id || '|' || kind || '|' || membership_id from public.member_requests where id = pg_temp.k('r1')::uuid),
  'cust-a|renew|e5000000-0000-4000-8000-000000000003', 'for the linked customer and membership');
select ok((select server_seq > 100 from public.member_requests where id = pg_temp.k('r1')::uuid), 'it has a server_seq from the gym counter');
select ok((select closed_at is null and decided_by is null and not notify_pending from public.member_requests where id = pg_temp.k('r1')::uuid), 'open, undecided and nothing to push');
select is((select count(*)::int from public.gym_alerts where kind = 'member_request'), 1, 'one alert for the request');
select is((select amount from public.gym_alerts where kind = 'member_request'), 50000::bigint, 'with the price as the amount');
select is((select array_agg(kk order by kk) from public.gym_alerts, jsonb_object_keys(refs) as kk where kind = 'member_request'),
  array['kind', 'request_id'], 'the refs are the id and the kind only');
select is((select refs->>'request_id' from public.gym_alerts where kind = 'member_request'), pg_temp.k('r1'), 'the alert names the request');
select ok((select staff_name is null and reason is null from public.gym_alerts where kind = 'member_request'), 'no name and no reason');
select is((select count(*)::int from public.gym_alerts where kind = 'member_request' and (refs::text ilike '%Ali%' or refs::text ilike '%1234%')), 0, 'no payer and no reference in the alert');

select pg_temp.login(3);
set local role authenticated;
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-2","method":"instapay","payer":"Ali"}')->>'error', 'limit_open', 'a second open renewal is refused');
insert into keep select 'r2', public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', jsonb_build_object('reason', 'Travelling ' || chr(8238) || 'abroad'));
reset role;
update keep set v = jsonb_build_object('id', v->>'id') where k = 'r2';
select is((select subscription_id || '|' || reason || '|' || status from public.member_requests where id = pg_temp.k('r2')::uuid),
  'sub-a|Travelling abroad|pending', 'T1 asks to freeze: the server finds the subscription, the reason is clean');
select is((select amount from public.gym_alerts where refs->>'kind' = 'freeze'), null, 'a freeze alert has no amount');
select pg_temp.login(3);
set local role authenticated;
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'limit_open', 'a second open freeze is refused');
-- the member's own list: no close note, no payer, no reference
insert into keep select 'mine1', jsonb_build_object('rows', public.my_member_requests('d5000000-0000-4000-8000-000000000001'));
reset role;
select is((select jsonb_array_length(v->'rows') from keep where k = 'mine1'), 2, 'T1 sees the two requests');
select is((select array_agg(kk order by kk) from keep, jsonb_array_elements(v->'rows') as r, jsonb_object_keys(r) as kk where k = 'mine1' and r->>'kind' = 'renew'),
  array['checking_note', 'closed_at', 'created_at', 'decided_at', 'decline_reason', 'done_at', 'fail_code', 'id', 'kind', 'package_name', 'price', 'status', 'updated_at'],
  'a request of the list has these fields (no payer, no reference, no close note)');
select is((select v->'rows'->0->>'kind' from keep where k = 'mine1'), 'freeze', 'newest first');
select pg_temp.login(4);
set local role authenticated;
select is(public.my_member_requests('d5000000-0000-4000-8000-000000000001'), '[]'::jsonb, 'T2 does not see the requests of T1');
reset role;

-- T2 and T6: renewals (wallet), a repeated reference
select pg_temp.login(1);
set local role authenticated;
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000001', 'azm.gym@instapay', '01012345678', null, true, true)->>'ok', 'true', 'the owner adds a wallet number');
reset role;
select pg_temp.login(4);
set local role authenticated;
insert into keep select 'r3', public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew',
  '{"package_id":"pkg-2","method":"wallet","payer":"01111111111","reference":"TX-1234"}');
reset role;
update keep set v = jsonb_build_object('id', v->>'id') where k = 'r3';
select is((select method || '|' || price from public.member_requests where id = pg_temp.k('r3')::uuid), 'wallet|120000', 'T2 pays by wallet for the quarterly package');
select pg_temp.login(10);
set local role authenticated;
insert into keep select 'r4', public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew',
  '{"package_id":"pkg-1","method":"instapay","payer":"Mona","reference":"tx-1234"}');
reset role;
update keep set v = jsonb_build_object('id', v->>'id') where k = 'r4';
select pg_temp.login(9);
set local role authenticated;
insert into keep select 'r5', public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew',
  '{"package_id":"pkg-1","method":"instapay","payer":"Sara"}');
reset role;
update keep set v = jsonb_build_object('id', v->>'id') where k = 'r5';
select is((select reference is null from public.member_requests where id = pg_temp.k('r5')::uuid), true, 'a request without a reference stores none');
select pg_temp.login(11);
set local role authenticated;
insert into keep select 'r6', public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew',
  '{"package_id":"pkg-1","method":"instapay","payer":"Omar","reference":""}');
reset role;
update keep set v = jsonb_build_object('id', v->>'id') where k = 'r6';
select is((select reference is null from public.member_requests where id = pg_temp.k('r6')::uuid), true, 'an empty reference stores none');

-- G2: a request in the other gym with the same reference
select pg_temp.login(7);
set local role authenticated;
select is(public.gym_pay_options_set('d5000000-0000-4000-8000-000000000002', null, '01099999999', null, true, true)->>'ok', 'true', 'the owner of gym two sets the options');
reset role;
select pg_temp.login(8);
set local role authenticated;
insert into keep select 'rg2', public.member_request_create('d5000000-0000-4000-8000-000000000002', 'renew',
  '{"package_id":"pkg-g2","method":"wallet","payer":"Hana","reference":"TX-1234"}');
reset role;
update keep set v = jsonb_build_object('id', v->>'id') where k = 'rg2';
select is((select price from public.member_requests where id = pg_temp.k('rg2')::uuid), 30000::bigint, 'gym two prices from its own package');

-- Daily limit: 5 requests in 24 hours, cancelled ones count --------------------------------------
select pg_temp.login(11);
set local role authenticated;
select is((select count(*)::int from generate_series(1, 4) as n
            where public.member_request_cancel((public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'id')::uuid)->>'ok' = 'true'),
  4, 'T7 creates and cancels four freezes (with the renewal, that is five requests)');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'limit_daily', 'the sixth request in a day is refused');
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'renew', '{"package_id":"pkg-1","method":"instapay","payer":"Omar"}')->>'error', 'limit_open', 'the open renewal blocks another renewal (checked first)');
reset role;
update public.member_requests set created_at = now() - interval '25 hours' where membership_id = 'e5000000-0000-4000-8000-000000000011' and status = 'cancelled';
select pg_temp.login(11);
set local role authenticated;
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'ok', 'true', 'after 24 hours the cancelled ones no longer count');
reset role;
select is((select count(*)::int from public.gym_alerts where kind = 'member_request'), 12, 'every created request raised one alert');

-- Decisions: the owner --------------------------------------------------------------------------
select pg_temp.login(1);
set local role authenticated;
select throws_ok(format($$ select public.member_request_decide(%L, 'maybe', 'x') $$, pg_temp.k('r1')), '22023', null, 'an unknown decision is refused');
select throws_ok(format($$ select public.member_request_decide(%L, null, 'x') $$, pg_temp.k('r1')), '22023', null, 'a null decision is refused');
select is(public.member_request_decide(gen_random_uuid(), 'accept')->>'error', 'not_found', 'an unknown request is not found');
select is(public.member_request_decide(null, 'accept')->>'error', 'not_found', 'a null request is not found');
select is(public.member_request_decide(pg_temp.k('rg2')::uuid, 'accept')->>'error', 'not_found', 'the owner cannot decide a request of another gym');
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'checking')->>'error', 'bad_text', 'checking needs a note');
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'checking', '')->>'error', 'bad_text', 'an empty note is refused');
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'checking', repeat('n', 201))->>'error', 'bad_text', 'a 201-character note is refused');
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'checking', chr(8238) || chr(8203))->>'error', 'bad_text', 'a note of only invisible characters is refused');
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'decline', '  ')->>'error', 'bad_text', 'a decline needs a reason');
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'decline')->>'error', 'bad_text', 'a null reason is refused');
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'checking', E'Waiting for the bank\'; drop table member_requests; -- <b>x</b>' || chr(8238))->>'ok', 'true', 'checking with a hostile note is stored as plain text');
reset role;
select is((select checking_note from public.member_requests where id = pg_temp.k('r1')::uuid), E'Waiting for the bank\'; drop table member_requests; -- <b>x</b>', 'the note is literal text, cleaned');
select is((select status || '|' || (decided_by is null) || '|' || notify_pending || '|' || (closed_at is null) from public.member_requests where id = pg_temp.k('r1')::uuid),
  'checking|true|false|true', 'checking is not a decision: nobody decided, no push, still open');
select pg_temp.login(1);
set local role authenticated;
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'checking', 'Still looking')->>'ok', 'true', 'checking can repeat with a new note');
reset role;
select is((select checking_note from public.member_requests where id = pg_temp.k('r1')::uuid), 'Still looking', 'the note changed');
-- the others cannot decide
select pg_temp.login(2);
set local role authenticated;
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'accept')->>'error', 'not_found', 'a captain cannot decide');
select is(public.member_request_close(pg_temp.k('r1')::uuid, 'x')->>'error', 'not_found', 'a captain cannot close');
reset role;
select pg_temp.login(3);
set local role authenticated;
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'accept')->>'error', 'not_found', 'the member cannot accept the own request');
reset role;
select pg_temp.login(7);
set local role authenticated;
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'accept')->>'error', 'not_found', 'the owner of another gym cannot decide');
reset role;
select is((select status from public.member_requests where id = pg_temp.k('r1')::uuid), 'checking', 'none of them changed the request');
-- accept
select pg_temp.login(1);
set local role authenticated;
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'accept', 'ignored')->>'ok', 'true', 'the owner accepts the renewal');
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'accept')->>'error', 'already_decided', 'accepting again is already decided');
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'decline', 'late')->>'error', 'already_decided', 'declining after accepting is already decided');
select is(public.member_request_decide(pg_temp.k('r1')::uuid, 'checking', 'late')->>'error', 'not_open', 'checking an accepted request is not open');
reset role;
select is((select status || '|' || decided_by || '|' || (decided_at is not null) || '|' || notify_pending || '|' || (closed_at is null)
             from public.member_requests where id = pg_temp.k('r1')::uuid), 'accepted|owner|true|true|true', 'accepted by the owner, to be pushed, still open');
-- the member cannot cancel a decided request
select pg_temp.login(3);
set local role authenticated;
select is(public.member_request_cancel(pg_temp.k('r1')::uuid)->>'error', 'not_open', 'an accepted request cannot be cancelled');
select is(public.member_request_cancel(pg_temp.k('r3')::uuid)->>'error', 'not_found', 'a request of another member cannot be cancelled');
select is(public.member_request_cancel(gen_random_uuid())->>'error', 'not_found', 'an unknown request cannot be cancelled');
select is(public.member_request_cancel(null)->>'error', 'not_found', 'a null request cannot be cancelled');
reset role;

-- Decisions: the desk (service role) ---------------------------------------------------------------
set local role service_role;
select throws_ok(format($$ select public.desk_request_decide('d6000000-0000-4000-8000-000000000003', %L, %L, 'accept', null) $$,
  '11111111-1111-4111-8111-111111111111', pg_temp.k('r3')), '28000', null, 'a retired desk cannot decide');
select throws_ok(format($$ select public.desk_request_decide('d6000000-0000-4000-8000-0000000000ff', %L, %L, 'accept', null) $$,
  '11111111-1111-4111-8111-111111111111', pg_temp.k('r3')), '28000', null, 'an unknown desk cannot decide');
select throws_ok(format($$ select public.desk_request_failed('d6000000-0000-4000-8000-000000000003', %L, 'not_active') $$, pg_temp.k('r1')), '28000', null, 'a retired desk cannot report a failure');
select is(public.desk_request_decide('d6000000-0000-4000-8000-000000000001', 'not-a-uuid', pg_temp.k('r3')::uuid, 'accept', null)->>'error', 'bad_text', 'a staff id that is not a UUID is refused');
select is(public.desk_request_decide('d6000000-0000-4000-8000-000000000001', null, pg_temp.k('r3')::uuid, 'accept', null)->>'error', 'bad_text', 'a null staff id is refused');
select is(public.desk_request_decide('d6000000-0000-4000-8000-000000000002', '11111111-1111-4111-8111-111111111111', pg_temp.k('r3')::uuid, 'accept', null)->>'error', 'not_found', 'the desk of another gym cannot decide');
select throws_ok(format($$ select public.desk_request_decide('d6000000-0000-4000-8000-000000000001', %L, %L, 'maybe', null) $$,
  '11111111-1111-4111-8111-111111111111', pg_temp.k('r3')), '22023', null, 'an unknown decision is refused');
select is(public.desk_request_decide('d6000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', pg_temp.k('r3')::uuid, 'decline', null)->>'error', 'bad_text', 'a decline without a reason is refused');
select is(public.desk_request_decide('d6000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', pg_temp.k('r3')::uuid, 'decline', 'No transfer of that amount' || chr(8238))->>'ok', 'true', 'desk staff decline with a reason');
select is(public.desk_request_decide('d6000000-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', pg_temp.k('r1')::uuid, 'accept', null)->>'error', 'already_decided', 'the desk is told the owner decided first');
reset role;
select is((select status || '|' || decided_by || '|' || decline_reason || '|' || (closed_at is not null) || '|' || notify_pending
             from public.member_requests where id = pg_temp.k('r3')::uuid),
  'declined|desk:11111111-1111-4111-8111-111111111111|No transfer of that amount|true|true', 'declined by the desk, closed, to be pushed');
select pg_temp.login(1);
set local role authenticated;
select is(public.member_request_decide(pg_temp.k('r3')::uuid, 'accept')->>'error', 'already_decided', 'the owner is told the desk declined first');
select is(public.member_request_decide(pg_temp.k('r3')::uuid, 'checking', 'x')->>'error', 'not_open', 'a declined request is not open');
select is(public.member_request_close(pg_temp.k('r3')::uuid, 'x')->>'error', 'not_open', 'a declined request cannot be closed by hand');
reset role;
select pg_temp.login(4);
set local role authenticated;
select is(public.member_request_cancel(pg_temp.k('r3')::uuid)->>'error', 'not_open', 'a declined request cannot be cancelled');
select is((public.my_member_requests('d5000000-0000-4000-8000-000000000001'))->0->>'decline_reason', 'No transfer of that amount', 'the member sees the decline reason');
reset role;
-- the desk: accept the freeze, put T6 on checking, accept T5's and T7's renewals
set local role service_role;
select is(public.desk_request_decide('d6000000-0000-4000-8000-000000000001', '22222222-2222-4222-8222-222222222222', pg_temp.k('r2')::uuid, 'accept', null)->>'ok', 'true', 'the desk accepts the freeze');
select is(public.desk_request_decide('d6000000-0000-4000-8000-000000000001', '22222222-2222-4222-8222-222222222222', pg_temp.k('r4')::uuid, 'checking', 'Waiting for the wallet app')->>'ok', 'true', 'the desk puts T6 on checking');
select is(public.desk_request_decide('d6000000-0000-4000-8000-000000000001', '22222222-2222-4222-8222-222222222222', pg_temp.k('r5')::uuid, 'accept', null)->>'ok', 'true', 'the desk accepts T5''s renewal');
select is(public.desk_request_decide('d6000000-0000-4000-8000-000000000001', '22222222-2222-4222-8222-222222222222', pg_temp.k('r6')::uuid, 'accept', null)->>'ok', 'true', 'the desk accepts T7''s renewal');
reset role;
select is((select decided_by from public.member_requests where id = pg_temp.k('r2')::uuid), 'desk:22222222-2222-4222-8222-222222222222', 'decided_by names the desk staff');
select is((select decided_by is null from public.member_requests where id = pg_temp.k('r4')::uuid), true, 'checking records no decider');

-- Applying: done from a matching tx, a no-op from a mismatched one, DK002 on a second apply -----------
set local role service_role;
-- (a) a request that is not accepted (declined r3), a customer mismatch (r5 is T5's, the sale is cust-a's),
--     a kind mismatch (a freeze event naming the renewal r1), an unknown uuid, a text that is no uuid
select is(public.desk_apply_batch('d6000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.sub_tx('tx-m-1', 1, 'sub-m1', 'cust-a', pg_temp.k('r3')))))->'results'->0->>'status', 'applied', 'a sale from a declined request is applied');
select is(public.desk_apply_batch('d6000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.sub_tx('tx-m-2', 2, 'sub-m2', 'cust-a', pg_temp.k('r5')))))->'results'->0->>'status', 'applied', 'a sale of another customer than the request is applied');
select is(public.desk_apply_batch('d6000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.freeze_tx('tx-m-3', 3, 'ev-m3', 'sub-b', pg_temp.k('r1')))))->'results'->0->>'status', 'applied', 'a freeze naming a renewal is applied');
select is(public.desk_apply_batch('d6000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.sub_tx('tx-m-4', 4, 'sub-m4', 'cust-a', '99999999-9999-4999-8999-999999999999'))))->'results'->0->>'status', 'applied', 'a sale naming an unknown request is applied');
select is(public.desk_apply_batch('d6000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.sub_tx('tx-m-5', 5, 'sub-m5', 'cust-a', 'not a uuid'))))->'results'->0->>'status', 'applied', 'a sale whose source id is no UUID is applied');
reset role;
select is((select count(*)::int from public.member_requests
            where (id = pg_temp.k('r1')::uuid and status = 'accepted') or (id = pg_temp.k('r3')::uuid and status = 'declined')
               or (id = pg_temp.k('r5')::uuid and status = 'accepted')), 3, 'no mismatched tx changed a request');
select is((select count(*)::int from public.desk_subscriptions where id in ('sub-m1', 'sub-m2', 'sub-m4', 'sub-m5')), 4, 'and none of them blocked its rows');
set local role service_role;
-- (b) the matching sale
insert into keep select 'ap1', public.desk_apply_batch('d6000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.sub_tx('tx-ok-1', 6, 'sub-app-1', 'cust-a', pg_temp.k('r1')))));
select is(v->'results'->0->>'status', 'applied', 'the sale from the accepted renewal is applied') from keep where k = 'ap1';
reset role;
select is((select status || '|' || (done_at is not null) || '|' || (closed_at is not null) || '|' || notify_pending from public.member_requests where id = pg_temp.k('r1')::uuid),
  'done|true|true|true', 'the renewal is done, closed and to be pushed');
select is((select source || '|' || source_id from public.desk_subscriptions where id = 'sub-app-1'), 'app|' || pg_temp.k('r1'), 'the mirror row is an app subscription naming the request');
set local role service_role;
-- (c) the same request again, in another sale
select is(public.desk_apply_batch('d6000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.sub_tx('tx-ok-2', 7, 'sub-app-2', 'cust-a', pg_temp.k('r1')))))->'results'->0->>'code', 'rule_failed:request_applied', 'a second sale for the same request is refused (DK002)');
-- (d) the freeze
select is(public.desk_apply_batch('d6000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.freeze_tx('tx-ok-3', 8, 'ev-app-1', 'sub-a', pg_temp.k('r2')))))->'results'->0->>'status', 'applied', 'the freeze from the accepted request is applied');
select is(public.desk_apply_batch('d6000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.freeze_tx('tx-ok-4', 9, 'ev-app-2', 'sub-a', pg_temp.k('r2')))))->'results'->0->>'code', 'rule_failed:request_applied', 'a second freeze for the same request is refused (DK002)');
reset role;
select is((select status from public.member_requests where id = pg_temp.k('r2')::uuid), 'done', 'the freeze request is done');
select is((select count(*)::int from public.desk_subscriptions where id = 'sub-app-2') + (select count(*)::int from public.desk_subscription_events where id = 'ev-app-2'),
  0, 'the refused txs left no row');
select is((select request_id from public.desk_subscription_events where id = 'ev-app-1'), pg_temp.k('r2'), 'the mirror event keeps the request id');
select is((select count(*)::int from pg_indexes where indexname in ('desk_subscriptions_app_source_idx', 'desk_subscription_events_request_idx')), 2, 'the two unique indexes exist');
-- a plain desk sale and freeze are untouched by the index
set local role service_role;
select is(public.desk_apply_batch('d6000000-0000-4000-8000-000000000001', pg_temp.batch(jsonb_build_array(
  pg_temp.tx('tx-plain-1', jsonb_build_array(pg_temp.op(10, 'subscription_events', 'insert', jsonb_build_object(
    'id', 'ev-plain-1', 'created_at', pg_temp.ms(now()), 'staff_id', 'staff-1', 'tx_id', 'tx-plain-1', 'subscription_id', 'sub-b',
    'kind', 'extended', 'on_date', pg_temp.today(), 'days', 3, 'reason', null)))))))->'results'->0->>'status', 'applied', 'an event without a request id is applied as before');
reset role;
select is((select request_id is null from public.desk_subscription_events where id = 'ev-plain-1'), true, 'with no request id');

-- The desk could not apply a request: failed ------------------------------------------------------
set local role service_role;
select is(public.desk_request_failed('d6000000-0000-4000-8000-000000000001', pg_temp.k('r5')::uuid, 'nonsense')->>'error', 'bad_text', 'an unknown fail code is refused');
select is(public.desk_request_failed('d6000000-0000-4000-8000-000000000001', pg_temp.k('r5')::uuid, null)->>'error', 'bad_text', 'a null fail code is refused');
select is(public.desk_request_failed('d6000000-0000-4000-8000-000000000001', gen_random_uuid(), 'not_active')->>'error', 'not_found', 'an unknown request is not found');
select is(public.desk_request_failed('d6000000-0000-4000-8000-000000000002', pg_temp.k('r5')::uuid, 'not_active')->>'error', 'not_found', 'the desk of another gym cannot fail it');
select is(public.desk_request_failed('d6000000-0000-4000-8000-000000000001', pg_temp.k('r4')::uuid, 'not_active')->>'error', 'not_open', 'a request that is only being checked cannot fail');
select is(public.desk_request_failed('d6000000-0000-4000-8000-000000000001', pg_temp.k('r1')::uuid, 'not_active')->>'error', 'not_open', 'a done request cannot fail');
select is(public.desk_request_failed('d6000000-0000-4000-8000-000000000001', pg_temp.k('r5')::uuid, 'price_changed')->>'ok', 'true', 'the desk reports a price change');
select is(public.desk_request_failed('d6000000-0000-4000-8000-000000000001', pg_temp.k('r5')::uuid, 'price_changed')->>'ok', 'true', 'the same report again is fine (the desk retries)');
select is(public.desk_request_failed('d6000000-0000-4000-8000-000000000001', pg_temp.k('r5')::uuid, 'not_active')->>'error', 'not_open', 'another code for a failed request is refused');
reset role;
select is((select status || '|' || fail_code || '|' || notify_pending || '|' || (closed_at is null) from public.member_requests where id = pg_temp.k('r5')::uuid),
  'failed|price_changed|true|true', 'failed: the member is to be told, the request stays open for the owner');
select pg_temp.login(9);
set local role authenticated;
select is((public.my_member_requests('d5000000-0000-4000-8000-000000000001'))->0->>'fail_code', 'price_changed', 'the member sees the fail code');
select is(public.member_request_cancel(pg_temp.k('r5')::uuid)->>'error', 'not_open', 'a failed request cannot be cancelled');
reset role;

-- The member push queue ---------------------------------------------------------------------------------------
insert into public.push_tokens (person_id, platform, token, lang) values
  ('c5000000-0000-4000-8000-000000000003', 'android', 'tok-t1-android-en', 'en'),
  ('c5000000-0000-4000-8000-000000000003', 'ios', 'tok-t1-ios-ar', 'ar'),
  ('c5000000-0000-4000-8000-000000000009', 'android', 'tok-t5-android-ar', 'ar'),
  ('c5000000-0000-4000-8000-000000000011', 'android', 'tok-t7-android-en', 'en'),
  ('c5000000-0000-4000-8000-000000000010', 'android', 'tok-t6-android-en', 'en');
set local role service_role;
insert into keep select 'claim1', coalesce(jsonb_agg(to_jsonb(c) order by c.id), '[]') from public.member_request_claim(10) c;
select is((select jsonb_array_length(v) from keep where k = 'claim1'), 5, 'the claim has the five requests that were decided, applied or failed');
select is((select array_agg(c->>'status' order by c->>'status') from keep, jsonb_array_elements(v) as c where k = 'claim1'),
  array['accepted', 'declined', 'done', 'done', 'failed'], 'accepted, declined, two done and a failed one');
select is((select array_agg(kk order by kk collate "C") from keep, jsonb_array_elements(v) as c, jsonb_object_keys(c) as kk where k = 'claim1' and c->>'status' = 'failed'),
  array['gym_id', 'gym_name', 'id', 'kind', 'status', 'tokens'], 'a claimed row has these fields (no payer, no name, no reference)');
select is((select jsonb_array_length(c->'tokens') from keep, jsonb_array_elements(v) as c where k = 'claim1' and c->>'id' = pg_temp.k('r1')), 2, 'every token of the person: T1 has two');
select is((select jsonb_array_length(c->'tokens') from keep, jsonb_array_elements(v) as c where k = 'claim1' and c->>'id' = pg_temp.k('r3')), 0, 'a person without a token has none');
select is((select (c->'tokens'->0->>'lang') from keep, jsonb_array_elements(v) as c where k = 'claim1' and c->>'id' = pg_temp.k('r5')), 'ar', 'each token has its language');
select is((select c->>'gym_name' from keep, jsonb_array_elements(v) as c where k = 'claim1' and c->>'id' = pg_temp.k('r1')), 'Request Gym One', 'with the gym name');
select is((select count(*)::int from public.member_request_claim(10)), 0, 'a claimed request is not claimed again');
reset role;
update public.member_requests set notify_claimed_at = now() - interval '15 minutes' where id = pg_temp.k('r5')::uuid;
set local role service_role;
select is((select count(*)::int from public.member_request_claim(10)), 1, 'a claim the sender never finished comes back after 10 minutes');
select is((select count(*)::int from public.member_request_claim(10)), 0, 'and is held again');
select is(public.member_request_result(pg_temp.k('r1')::uuid, array['tok-t1-ios-ar', 'tok-unknown-x']) is null, true, 'the sender reports one request done and its dead token');
select is(public.member_request_result(pg_temp.k('r5')::uuid, null) is null, true, 'a null dead list is fine');
reset role;
select is((select notify_pending from public.member_requests where id = pg_temp.k('r1')::uuid), false, 'the request left the queue');
select is((select count(*)::int from public.push_tokens where token = 'tok-t1-ios-ar'), 0, 'the dead token is gone');
select is((select count(*)::int from public.push_tokens), 4, 'and no other token');
-- stale and changed requests are dropped from the queue
update public.member_requests set notify_pending = true, notify_claimed_at = null, updated_at = now() - interval '2 days' where id = pg_temp.k('r3')::uuid;
update public.member_requests set notify_pending = true, notify_claimed_at = null where id = pg_temp.k('r4')::uuid;
set local role service_role;
select is((select count(*)::int from public.member_request_claim(10) where id in (pg_temp.k('r3')::uuid, pg_temp.k('r4')::uuid)), 0, 'a request older than a day or without a text-worthy state is not sent');
reset role;
select is((select count(*)::int from public.member_requests where notify_pending and id in (pg_temp.k('r3')::uuid, pg_temp.k('r4')::uuid)), 0, 'and leaves the queue');
-- a member who left the gym is not told
update public.memberships set status = 'ended', ended_at = now() where id = 'e5000000-0000-4000-8000-000000000011';
update public.member_requests set notify_pending = true, notify_claimed_at = null where id = pg_temp.k('r6')::uuid;
set local role service_role;
select is((select jsonb_array_length(tokens) from public.member_request_claim(10) where id = pg_temp.k('r6')::uuid), 0, 'a member who is no longer a trainee gets no token');
reset role;
update public.memberships set status = 'active', ended_at = null where id = 'e5000000-0000-4000-8000-000000000011';
update public.member_requests set notify_pending = false where id = pg_temp.k('r6')::uuid;
-- claim limit
update public.member_requests set notify_pending = true, notify_claimed_at = null, updated_at = now() where id in (pg_temp.k('r1')::uuid, pg_temp.k('r2')::uuid);
set local role service_role;
select is((select count(*)::int from public.member_request_claim(1)), 1, 'the limit caps the claim');
select is((select count(*)::int from public.member_request_claim(null)), 1, 'a null limit is the default');
reset role;
update public.member_requests set notify_pending = false;

-- Expiry and the stuck alerts (hourly job) -----------------------------------------------------------------------
select is((select count(*)::int from public.gym_alerts where refs ? 'stuck'), 0, 'no stuck alert yet');
update public.member_requests set created_at = now() - interval '13 days' where kind = 'freeze' and status = 'pending';
update public.member_requests set decided_at = now() - interval '23 hours' where id = pg_temp.k('r6')::uuid;
select is(private.member_request_check(), 0::bigint, 'a pending request of 13 days and an accepted one of 23 hours are left alone');
update public.member_requests set created_at = now() - interval '15 days' where kind = 'freeze' and status = 'pending';
select is(private.member_request_check(), 1::bigint, 'a pending request of 15 days expires');
select is((select count(*)::int from public.member_requests where status = 'expired' and closed_at is not null and not notify_pending), 1, 'it is expired and closed');
update public.member_requests set created_at = now() - interval '8 days' where id = pg_temp.k('r4')::uuid;
update public.member_requests set decided_at = now() - interval '25 hours' where id = pg_temp.k('r6')::uuid;
select is(private.member_request_check(), 2::bigint, 'a request checked for 8 days and one accepted 25 hours ago each raise an alert');
select is((select count(*)::int from public.gym_alerts where refs @> '{"stuck": true}'), 2, 'two stuck alerts');
select is((select array_agg(refs->>'kind' order by refs->>'kind') from public.gym_alerts where refs ? 'stuck'), array['renew', 'renew'], 'both name the kind');
select is((select amount from public.gym_alerts where refs->>'request_id' = pg_temp.k('r6') and refs ? 'stuck'), 50000::bigint, 'with the price');
select is((select count(*)::int from public.gym_alerts where refs ? 'stuck' and (refs::text ilike '%Omar%' or refs::text ilike '%Mona%' or staff_name is not null or reason is not null)), 0, 'no name, no payer in them');
select is(private.member_request_check(), 0::bigint, 'the same requests do not alert again');
select is((select status from public.member_requests where id = pg_temp.k('r4')::uuid), 'checking', 'a request being checked never expires');
select is((select status from public.member_requests where id = pg_temp.k('r6')::uuid), 'accepted', 'nor an accepted one');
select lives_ok($$ select private.desk_silent_check() $$, 'the hourly desk job runs the request check');
insert into keep select 'rfz', jsonb_build_object('id', id) from public.member_requests where status = 'expired';
select pg_temp.login(1);
set local role authenticated;
select is(public.member_request_decide(pg_temp.k('rfz')::uuid, 'accept')->>'error', 'not_open', 'an expired request cannot be decided');
reset role;

-- Web Push: member_request alerts reach the owner only ---------------------------------------------------------
insert into public.push_subscriptions (id, membership_id, endpoint, p256dh, auth, lang) values
  ('b5000000-0000-4000-8000-000000000001', 'e5000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/own-1', repeat('A', 87), repeat('B', 22), 'en'),
  ('b5000000-0000-4000-8000-000000000002', 'e5000000-0000-4000-8000-000000000002', 'https://fcm.googleapis.com/fcm/send/cap-1', repeat('A', 87), repeat('B', 22), 'en');
select private.desk_alert('d5000000-0000-4000-8000-000000000001', 'desk_conflict');
set local role service_role;
insert into keep select 'pc1', coalesce(jsonb_agg(to_jsonb(c)), '[]') from public.push_claim(1000) c;
reset role;
select ok((select count(*) > 0 from keep, jsonb_array_elements(v) as c where k = 'pc1' and c->>'kind' = 'member_request' and c->>'sub_id' = 'b5000000-0000-4000-8000-000000000001'),
  'the owner gets member request alerts');
select is((select count(*)::int from keep, jsonb_array_elements(v) as c where k = 'pc1' and c->>'kind' = 'member_request' and c->>'sub_id' = 'b5000000-0000-4000-8000-000000000002'),
  0, 'a captain with desk_reports does not');
select is((select count(*)::int from keep, jsonb_array_elements(v) as c where k = 'pc1' and c->>'kind' = 'desk_conflict'), 2, 'but both get the other alerts');
select is((select count(*)::int from keep, jsonb_array_elements(v) as c where k = 'pc1' and c->>'kind' = 'member_request' and ((c->'summary'->>'stuck') not in ('false', 'true') or (select count(*) from jsonb_object_keys(c->'summary')) <> 2)), 0, 'the alert summary has only kind and stuck, no payer');

-- Closing by hand --------------------------------------------------------------------------------------------------------
select pg_temp.login(1);
set local role authenticated;
select is(public.member_request_close(pg_temp.k('r5')::uuid, '')->>'error', 'bad_text', 'a close note is needed');
select is(public.member_request_close(pg_temp.k('r5')::uuid, repeat('c', 201))->>'error', 'bad_text', 'a 201-character close note is refused');
select is(public.member_request_close(pg_temp.k('r4')::uuid, 'Handled')->>'error', 'not_open', 'a request that is only being checked cannot be closed by hand');
select is(public.member_request_close(pg_temp.k('r1')::uuid, 'Handled')->>'error', 'not_open', 'a done request cannot be closed by hand');
select is(public.member_request_close(gen_random_uuid(), 'Handled')->>'error', 'not_found', 'an unknown request is not found');
select is(public.member_request_close(pg_temp.k('rg2')::uuid, 'Handled')->>'error', 'not_found', 'a request of another gym is not found');
select is(public.member_request_close(pg_temp.k('r5')::uuid, E'Refunded in cash\'; --' || chr(8238))->>'ok', 'true', 'the owner closes the failed request with a note');
select is(public.member_request_close(pg_temp.k('r6')::uuid, 'Applied by hand at the counter')->>'ok', 'true', 'and the accepted one that was never applied');
select is(public.member_request_close(pg_temp.k('r5')::uuid, 'again')->>'error', 'not_open', 'a closed request cannot be closed again');
select is(public.member_request_decide(pg_temp.k('r5')::uuid, 'accept')->>'error', 'not_open', 'nor decided');
reset role;
select is((select status || '|' || close_note || '|' || (closed_at is not null) || '|' || notify_pending from public.member_requests where id = pg_temp.k('r5')::uuid),
  E'closed|Refunded in cash\'; --|true|false', 'closed with a literal note and no push');
select pg_temp.login(9);
set local role authenticated;
select is((public.my_member_requests('d5000000-0000-4000-8000-000000000001'))->0->>'status', 'closed', 'the member sees it closed');
select is((public.my_member_requests('d5000000-0000-4000-8000-000000000001'))->0 ? 'close_note', false, 'but never the close note');
reset role;
-- the member withdraws a request that is being checked
select pg_temp.login(10);
set local role authenticated;
select is(public.member_request_cancel(pg_temp.k('r4')::uuid)->>'ok', 'true', 'T6 cancels the request that is being checked');
select is(public.member_request_cancel(pg_temp.k('r4')::uuid)->>'error', 'not_open', 'twice is not open');
reset role;
select is((select status || '|' || (closed_at is not null) || '|' || notify_pending from public.member_requests where id = pg_temp.k('r4')::uuid), 'cancelled|true|false', 'cancelled and closed, nothing to push');

-- The owner's list ------------------------------------------------------------------------------------------------------
select pg_temp.login(1);
set local role authenticated;
select is(public.member_requests_open_count('d5000000-0000-4000-8000-000000000001'), 0, 'nothing is open any more');
reset role;
select pg_temp.login(11);
set local role authenticated;
insert into keep select 'r7', public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{"reason":"Exam week"}');
reset role;
update keep set v = jsonb_build_object('id', v->>'id') where k = 'r7';
update public.member_requests set created_at = now() + interval '1 minute' where id = pg_temp.k('r7')::uuid;
select pg_temp.login(1);
set local role authenticated;
select is(public.member_requests_open_count('d5000000-0000-4000-8000-000000000001'), 1, 'one request is open');
select throws_ok($$ select public.member_requests_open_count('d5000000-0000-4000-8000-000000000002') $$, '42501', null, 'the owner cannot count another gym');
select throws_ok($$ select public.member_requests_list('d5000000-0000-4000-8000-000000000001', 'pending') $$, '22023', null, 'an unknown filter is refused');
select throws_ok($$ select public.member_requests_list('d5000000-0000-4000-8000-000000000001', null) $$, '22023', null, 'a null filter is refused');
insert into keep select 'open1', public.member_requests_list('d5000000-0000-4000-8000-000000000001');
insert into keep select 'closed1', public.member_requests_list('d5000000-0000-4000-8000-000000000001', 'closed');
insert into keep select 'all1', public.member_requests_list('d5000000-0000-4000-8000-000000000001', 'all');
reset role;
select is((select jsonb_array_length(v->'items') from keep where k = 'open1'), 1, 'the open list has the one open request');
select is((select v->'items'->0->>'id' from keep where k = 'open1'), pg_temp.k('r7'), 'it is the new freeze');
select is((select jsonb_array_length(v->'items') from keep where k = 'closed1'), 11, 'the closed list has the rest');
select is((select jsonb_array_length(v->'items') from keep where k = 'all1'), 12, 'all has both');
select is((select v->>'more' from keep where k = 'all1'), 'false', 'with no more pages');
select is((select array_agg(kk order by kk collate "C") from keep, jsonb_array_elements(v->'items') as i, jsonb_object_keys(i) as kk where k = 'open1'),
  (select array_agg(c order by c collate "C") from unnest(array['checking_note', 'close_note', 'closed_at', 'created_at', 'customer_id', 'decided_at', 'decided_by',
     'decline_reason', 'done_at', 'fail_code', 'id', 'kind', 'method', 'name', 'package_name', 'payer', 'phone', 'price', 'reason', 'reference',
     'reference_seen_on', 'status', 'subscription_id', 'updated_at']) as c), 'an item has these fields');
select is((select i->>'name' || '|' || (i->>'phone') from keep, jsonb_array_elements(v->'items') as i where k = 'open1'), 'Customer E|01000000005', 'with the name and phone the desk knows');
select is((select i->>'payer' from keep, jsonb_array_elements(v->'items') as i where k = 'closed1' and i->>'id' = pg_temp.k('r1')), 'Ali Hassan', 'and the payer of a renewal');
select is((select i->>'reason' from keep, jsonb_array_elements(v->'items') as i where k = 'open1'), 'Exam week', 'and the reason of a freeze');
select is((select i->'phone' from keep, jsonb_array_elements(v->'items') as i where k = 'closed1' and i->>'id' = pg_temp.k('r5')), '"01000000003"'::jsonb, 'T5''s phone');
select is((select array_agg(i->>'id' order by ord) from keep, jsonb_array_elements(v->'items') with ordinality as t(i, ord) where k = 'all1' and ord = 1), array[pg_temp.k('r7')], 'the list starts with the newest');
-- reference_seen_on: same reference in the same gym in the last 12 months (not the same request, not another gym)
select is((select i->>'reference_seen_on' from keep, jsonb_array_elements(v->'items') as i where k = 'closed1' and i->>'id' = pg_temp.k('r3')),
  (now() at time zone private.desk_zone('d5000000-0000-4000-8000-000000000001'))::date::text, 'a reference used by another request is flagged with its date');
select is((select i->'reference_seen_on' from keep, jsonb_array_elements(v->'items') as i where k = 'closed1' and i->>'id' = pg_temp.k('r5')), 'null'::jsonb, 'a request without a reference is not flagged');
update public.member_requests set reference = 'UNIQ-9', created_at = now() - interval '5 days' where id = pg_temp.k('r5')::uuid;
update public.member_requests set reference = 'uniq-9' where id = pg_temp.k('r6')::uuid;
update public.member_requests set reference = 'XG-1' where id = pg_temp.k('r4')::uuid;
update public.member_requests set reference = 'XG-1' where id = pg_temp.k('rg2')::uuid;
select pg_temp.login(1);
set local role authenticated;
insert into keep select 'closed2', public.member_requests_list('d5000000-0000-4000-8000-000000000001', 'closed');
reset role;
select is((select i->>'reference_seen_on' from keep, jsonb_array_elements(v->'items') as i where k = 'closed2' and i->>'id' = pg_temp.k('r6')),
  ((now() - interval '5 days') at time zone private.desk_zone('d5000000-0000-4000-8000-000000000001'))::date::text, 'the date is the other request''s, in the gym''s zone, whatever the letter case');
select is((select i->>'reference_seen_on' from keep, jsonb_array_elements(v->'items') as i where k = 'closed2' and i->>'id' = pg_temp.k('r5')),
  (now() at time zone private.desk_zone('d5000000-0000-4000-8000-000000000001'))::date::text, 'and the other way round');
select is((select i->'reference_seen_on' from keep, jsonb_array_elements(v->'items') as i where k = 'closed2' and i->>'id' = pg_temp.k('r4')), 'null'::jsonb, 'a reference used only in another gym is not flagged');
update public.member_requests set created_at = now() - interval '13 months' where id = pg_temp.k('r5')::uuid;
select pg_temp.login(1);
set local role authenticated;
insert into keep select 'closed3', public.member_requests_list('d5000000-0000-4000-8000-000000000001', 'closed');
reset role;
select is((select i->'reference_seen_on' from keep, jsonb_array_elements(v->'items') as i where k = 'closed3' and i->>'id' = pg_temp.k('r6')), 'null'::jsonb, 'a reference used more than 12 months ago is not flagged');
-- pages of 20
insert into public.member_requests (gym_id, customer_id, membership_id, person_id, kind, status, created_at, closed_at,
  package_id, package_name, price, method, payer)
select 'd5000000-0000-4000-8000-000000000001', 'cust-a', 'e5000000-0000-4000-8000-000000000003', 'c5000000-0000-4000-8000-000000000003',
       'renew', 'cancelled', now() - (n || ' days')::interval - interval '1 hour', now(), 'pkg-1', 'Monthly', 50000, 'transfer', 'Page ' || n
  from generate_series(1, 22) as n;
select pg_temp.login(1);
set local role authenticated;
insert into keep select 'page1', public.member_requests_list('d5000000-0000-4000-8000-000000000001', 'closed');
reset role;
select is((select jsonb_array_length(v->'items') from keep where k = 'page1'), 20, 'a page has 20 items');
select is((select v->>'more' from keep where k = 'page1'), 'true', 'and says there are more');
select pg_temp.login(1);
set local role authenticated;
insert into keep select 'page2', public.member_requests_list('d5000000-0000-4000-8000-000000000001', 'closed',
  (select (v->'items'->19->>'created_at')::timestamptz from keep where k = 'page1'));
reset role;
select is((select jsonb_array_length(v->'items') from keep where k = 'page2'), 13, 'the next page has the rest (33 closed in all)');
select is((select v->>'more' from keep where k = 'page2'), 'false', 'with no more pages');
select is((select count(distinct i->>'id')::int from keep, jsonb_array_elements(v->'items') as i where k in ('page1', 'page2')), 33, 'no request twice and none lost');
delete from public.member_requests where payer like 'Page %';

-- Pull: the member_requests branch --------------------------------------------------------------------------------------
set local role service_role;
insert into keep select 'pull0', public.desk_pull('d6000000-0000-4000-8000-000000000001', 0, false, 1000);
insert into keep select 'pull2', public.desk_pull('d6000000-0000-4000-8000-000000000002', 0, false, 1000);
reset role;
select is((select count(*)::int from keep, jsonb_array_elements(v->'rows') as r where k = 'pull0' and r->>'table' = 'member_requests'), 1,
  'a fresh pull has only the request that is not closed (the closed ones stay on the server)');
select is((select r->'row'->>'id' from keep, jsonb_array_elements(v->'rows') as r where k = 'pull0' and r->>'table' = 'member_requests'), pg_temp.k('r7'), 'it is the open freeze');
select is((select array_agg(kk order by kk collate "C") from keep, jsonb_array_elements(v->'rows') as r, jsonb_object_keys(r->'row') as kk
            where k = 'pull0' and r->>'table' = 'member_requests'),
  array['checking_note', 'close_note', 'closed_at', 'created_at', 'customer_id', 'decided_at', 'decided_by', 'decline_reason', 'done_at', 'fail_code',
        'id', 'kind', 'method', 'package_id', 'package_name', 'payer', 'price', 'reason', 'reference', 'server_seq', 'status', 'subscription_id', 'updated_at'],
  'a request row has these fields (no gym, membership, person or push bookkeeping)');
select is((select jsonb_typeof(r->'row'->'created_at') || '|' || jsonb_typeof(r->'row'->'closed_at') from keep, jsonb_array_elements(v->'rows') as r where k = 'pull0' and r->>'table' = 'member_requests'),
  'number|null', 'times are UTC ms (null while open)');
select is((select count(*)::int from keep, jsonb_array_elements(v->'rows') as r where k = 'pull2' and r->>'table' = 'member_requests'), 1, 'gym two pulls its own request only');
select is((select r->'row'->>'id' from keep, jsonb_array_elements(v->'rows') as r where k = 'pull2' and r->>'table' = 'member_requests'), pg_temp.k('rg2'), 'and it is rg2');
select ok((select (v->>'through')::bigint from keep where k = 'pull0') >= (select server_seq from public.member_requests where id = pg_temp.k('r7')::uuid),
  'through covers the rows it returned (the closed ones come with later pulls)');
select is((select array_agg((r->'row'->>'server_seq')::bigint) = array_agg((r->'row'->>'server_seq')::bigint order by (r->'row'->>'server_seq')::bigint)
            from keep, jsonb_array_elements(v->'rows') as r where k = 'pull0'), true, 'rows come in server_seq order');
-- later pulls: every request that changed, closed ones too
insert into keep select 'cur', jsonb_build_object('id', (select max(server_seq) from public.member_requests));
select pg_temp.login(1);
set local role authenticated;
select is(public.member_request_decide(pg_temp.k('r7')::uuid, 'checking', 'Calling the member')->>'ok', 'true', 'the owner puts the freeze on checking');
reset role;
select pg_temp.login(11);
set local role authenticated;
select is(public.member_request_cancel(pg_temp.k('r7')::uuid)->>'ok', 'true', 'and T7 cancels it');
reset role;
set local role service_role;
insert into keep select 'pull3', public.desk_pull('d6000000-0000-4000-8000-000000000001', (select (v->>'id')::bigint from keep where k = 'cur'), false, 1000);
reset role;
select is((select count(*)::int from keep, jsonb_array_elements(v->'rows') as r where k = 'pull3' and r->>'table' = 'member_requests'), 1, 'a later pull has the one request that changed (once)');
select is((select (r->'row'->>'status') || '|' || (r->'row'->>'checking_note') || '|' || jsonb_typeof(r->'row'->'closed_at')
             from keep, jsonb_array_elements(v->'rows') as r where k = 'pull3' and r->>'table' = 'member_requests'),
  'cancelled|Calling the member|number', 'it carries its final state, closed');
-- the push bookkeeping does not take a number
select pg_temp.login(11);
reset role;
select is((select server_seq from public.member_requests where id = pg_temp.k('r7')::uuid), (select max(server_seq) from public.member_requests), 'the cancel took the latest number');
update public.member_requests set notify_pending = true, notify_claimed_at = now(), stuck_alerted_at = now() where id = pg_temp.k('r7')::uuid;
select is((select server_seq from public.member_requests where id = pg_temp.k('r7')::uuid), (select max(server_seq) from public.member_requests), 'push and alert bookkeeping take no server_seq');
update public.member_requests set notify_pending = false where id = pg_temp.k('r7')::uuid;

-- Retention (R13) -------------------------------------------------------------------------------------------------------------
select throws_ok(format($$ update public.member_requests set payer = null where id = %L $$, pg_temp.k('rg2')), '23514', null, 'a request cannot lose its payer while open');
select lives_ok(format($$ update public.member_requests set closed_at = now() - interval '91 days' where id = %L $$, pg_temp.k('r1')), 'a request closed 91 days ago');
update public.member_requests set closed_at = now() - interval '89 days' where id = pg_temp.k('r3')::uuid;
update public.member_requests set closed_at = now() - interval '200 days' where id = pg_temp.k('r4')::uuid;
insert into keep select 'seq1', jsonb_build_object('id', (select server_seq from public.member_requests where id = pg_temp.k('r1')::uuid));
insert into public.member_requests (id, gym_id, customer_id, membership_id, person_id, kind, status, created_at, closed_at,
  package_id, package_name, price, method, payer)
values ('f5000000-0000-4000-8000-000000000001', 'd5000000-0000-4000-8000-000000000001', 'cust-a', 'e5000000-0000-4000-8000-000000000003',
  'c5000000-0000-4000-8000-000000000003', 'renew', 'done', now() - interval '401 days', now() - interval '400 days', 'pkg-1', 'Monthly', 50000, 'transfer', 'Old Payer');
select ok(private.desk_purge() >= 3, 'the purge reports its work');
select is((select payer is null and reference is null from public.member_requests where id = pg_temp.k('r1')::uuid), true, 'payer and reference are gone 90 days after the request closed');
select is((select status from public.member_requests where id = pg_temp.k('r1')::uuid), 'done', 'the request itself stays');
select ok((select server_seq > (select (v->>'id')::bigint from keep where k = 'seq1') from public.member_requests where id = pg_temp.k('r1')::uuid), 'the purge took a server_seq, so the desk''s copy is nulled at the next pull');
select is((select payer from public.member_requests where id = pg_temp.k('r3')::uuid), '01111111111', 'a request closed 89 days ago keeps its payer');
select is((select reference is null from public.member_requests where id = pg_temp.k('r4')::uuid), true, 'one closed 200 days ago has none');
select is((select count(*)::int from public.member_requests where id = 'f5000000-0000-4000-8000-000000000001'), 0, 'a request closed over a year ago is deleted');
select is((select count(*)::int from public.member_requests where payer is not null and closed_at is null), 1, 'open requests keep theirs');
insert into keep select 'seq2', jsonb_build_object('id', (select max(server_seq) from public.member_requests));
select ok(private.desk_purge() >= 0, 'a second purge');
select is((select max(server_seq) from public.member_requests), (select (v->>'id')::bigint from keep where k = 'seq2'), 'and changes nothing more');
set local role service_role;
select is((select r->'row'->'payer' from jsonb_array_elements(public.desk_pull('d6000000-0000-4000-8000-000000000001', (select (v->>'id')::bigint - 1 from keep where k = 'seq1'), false, 1000)->'rows') as r
            where r->>'table' = 'member_requests' and r->'row'->>'id' = pg_temp.k('r1')), 'null'::jsonb, 'the next pull carries the nulled payer');
reset role;

-- RLS: nobody reads the tables, not even the owner ---------------------------------------------------------------------------------
select pg_temp.login(1);
set local role authenticated;
select throws_ok($$ select * from public.member_requests $$, '42501', null, 'the owner cannot read the table, only the RPCs');
select throws_ok($$ select * from public.gym_pay_options $$, '42501', null, 'nor the pay options table');
select throws_ok($$ insert into public.gym_pay_options (gym_id) values ('d5000000-0000-4000-8000-000000000001') $$, '42501', null, 'nor write to it');
reset role;

-- A member who left the gym, and the alert kinds -------------------------------------------------------------------------------------
update public.memberships set status = 'ended', ended_at = now() where id = 'e5000000-0000-4000-8000-000000000010';
select pg_temp.login(10);
set local role authenticated;
select is(public.member_request_create('d5000000-0000-4000-8000-000000000001', 'freeze', '{}')->>'error', 'no_card', 'a member whose membership ended cannot request');
select is(public.my_gym_pay_options('d5000000-0000-4000-8000-000000000001')->>'error', 'no_card', 'and has no pay options');
reset role;
select ok((select pg_get_constraintdef(oid) like '%member_request%' and pg_get_constraintdef(oid) like '%weekly_summary%' and pg_get_constraintdef(oid) like '%app_checkin_far%'
             from pg_constraint where conname = 'gym_alerts_kind_check' and conrelid = 'public.gym_alerts'::regclass), 'the alert kinds keep the old ones and add member_request');
select is((select count(*)::int from private.desk_tables() where name = 'subscription_events' or name = 'subscriptions'), 2, 'the mirror tables are unchanged');
select is((select count(*)::int from pg_attribute where attrelid = 'public.desk_subscription_events'::regclass and attname = 'request_id' and not attisdropped), 1, 'subscription events carry the request id');

select * from finish();
rollback;
