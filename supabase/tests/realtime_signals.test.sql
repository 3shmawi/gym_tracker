-- Real-time signals (pgTAP, migration 0052, docs/designs/realtime.md "Server (0052)"):
-- who may listen to which topic, that the sender is internal, that every trigger
-- exists and that a write to each table still succeeds.
-- Run: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym A: owner (01), captain (02), trainee (03), ended trainee (04), anonymous owner session (06)
--   gym B: owner (05)
insert into auth.users (id, email, is_anonymous)
select ('a8000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       case when n = 6 then null else 'rt-' || n || '@example.test' end, n = 6
  from generate_series(1, 6) as n;

insert into public.gyms (id, name, is_demo) values
  ('d8000000-0000-4000-8000-00000000000a', 'Realtime Gym A', false),
  ('d8000000-0000-4000-8000-00000000000b', 'Realtime Gym B', false);

insert into public.people (id, auth_user_id, display_name)
select ('c8000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a8000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Person ' || n
  from generate_series(1, 6) as n;

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at, ended_at)
select ('e8000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       case when n = 5 then 'd8000000-0000-4000-8000-00000000000b'::uuid
            else 'd8000000-0000-4000-8000-00000000000a'::uuid end,
       ('c8000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Member ' || n,
       case when n in (1, 5, 6) then 'owner' when n = 2 then 'captain' else 'trainee' end,
       case when n = 4 then 'ended' else 'active' end, now(),
       case when n = 4 then now() else null end
  from generate_series(1, 6) as n;

insert into public.gym_desks (id, gym_id, device_name, key_hash) values
  ('d9000000-0000-4000-8000-00000000000a', 'd8000000-0000-4000-8000-00000000000a', 'Desk PC', repeat('a', 64));
insert into public.desk_gym_state (gym_id, server_seq) values ('d8000000-0000-4000-8000-00000000000a', 100);
insert into public.desk_customers (id, created_at, staff_id, tx_id, name, barcode, source, updated_at, gym_id, desk_id, server_seq) values
  ('cust-1', 1, 'staff-1', 'tx-0', 'Customer One', 'RT1', 'desk', 1,
   'd8000000-0000-4000-8000-00000000000a', 'd9000000-0000-4000-8000-00000000000a', 1);

create function pg_temp.login(p_n int, p_anon boolean default false) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a8000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
    'role', 'authenticated', 'is_anonymous', p_anon)::text, true);
  set local role authenticated;
end;
$$;
grant execute on function pg_temp.login(int, boolean) to public;

select plan(59);

-- 1. realtime_can_listen -------------------------------------------------
select pg_temp.login(1);
select ok(public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000a'), 'the owner listens to their gym');
select ok(not public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000b'), 'the owner cannot listen to another gym');
select ok(public.realtime_can_listen('members:d8000000-0000-4000-8000-00000000000a'), 'the owner listens to the members topic of their gym');
select ok(public.realtime_can_listen('person:c8000000-0000-4000-8000-000000000001'), 'a person listens to their own topic');
select ok(not public.realtime_can_listen('person:c8000000-0000-4000-8000-000000000002'), 'a person cannot listen to another person');
reset role;

select pg_temp.login(2);
select ok(public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000a'), 'the captain listens to their gym');
select ok(not public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000b'), 'the captain cannot listen to another gym');
reset role;

select pg_temp.login(3);
select ok(not public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000a'), 'a trainee cannot listen to the gym topic');
select ok(public.realtime_can_listen('members:d8000000-0000-4000-8000-00000000000a'), 'a trainee listens to the members topic of their gym');
select ok(not public.realtime_can_listen('members:d8000000-0000-4000-8000-00000000000b'), 'a trainee cannot listen to another gym''s members topic');
select ok(public.realtime_can_listen('person:c8000000-0000-4000-8000-000000000003'), 'a trainee listens to their own person topic');
select ok(not public.realtime_can_listen('person:c8000000-0000-4000-8000-000000000001'), 'a trainee cannot listen to the owner''s person topic');
reset role;

select pg_temp.login(4);
select ok(not public.realtime_can_listen('members:d8000000-0000-4000-8000-00000000000a'), 'an ended member cannot listen to the members topic');
select ok(not public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000a'), 'an ended member cannot listen to the gym topic');
reset role;

select pg_temp.login(5);
select ok(not public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000a'), 'the owner of gym B cannot listen to gym A');
select ok(public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000b'), 'the owner of gym B listens to gym B');
reset role;

select pg_temp.login(6, true);
select ok(not public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000a'), 'an anonymous session cannot listen to the gym topic');
reset role;

-- Malformed, hostile and oversized topics: false, never an error.
select pg_temp.login(1);
select ok(not public.realtime_can_listen(null), 'null topic is false');
select ok(not public.realtime_can_listen(''), 'empty topic is false');
select ok(not public.realtime_can_listen('gym:'), 'a prefix without an id is false');
select ok(not public.realtime_can_listen('gym:not-a-uuid'), 'a bad uuid is false');
select ok(not public.realtime_can_listen('admin:d8000000-0000-4000-8000-00000000000a'), 'an unknown prefix is false');
select ok(not public.realtime_can_listen('GYM:d8000000-0000-4000-8000-00000000000a'), 'an upper-case prefix is false');
select ok(not public.realtime_can_listen('gym:D8000000-0000-4000-8000-00000000000A'), 'an upper-case id is false');
select ok(not public.realtime_can_listen(' gym:d8000000-0000-4000-8000-00000000000a'), 'a leading space is false');
select ok(not public.realtime_can_listen(E'gym:d8000000-0000-4000-8000-00000000000a\n'), 'a trailing newline is false');
select ok(not public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000a:extra'), 'extra segments are false');
select lives_ok($$ select public.realtime_can_listen('gym:''; drop table x;--') $$, 'sql-like text does not raise');
select ok(not public.realtime_can_listen('gym:''; drop table x;--'), 'sql-like text is false');
select ok(not public.realtime_can_listen(repeat('a', 10240)), 'a 10 KB topic is false');
select ok(not public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000a' || repeat('0', 60)), 'an over-long topic is false');
reset role;

-- 2. Grants --------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.realtime_can_listen('gym:d8000000-0000-4000-8000-00000000000a') $$, '42501', null, 'anon cannot execute realtime_can_listen');
select throws_ok($$ select public.realtime_signal('gym:d8000000-0000-4000-8000-00000000000a', 'desk') $$, '42501', null, 'anon cannot execute realtime_signal');
reset role;
reset request.jwt.claims;

select pg_temp.login(1);
select throws_ok($$ select public.realtime_signal('gym:d8000000-0000-4000-8000-00000000000a', 'desk') $$, '42501', null, 'a signed-in user cannot execute realtime_signal');
reset role;

-- The sender never raises, even for nonsense, and never sends nulls.
select lives_ok($$ select public.realtime_signal(null, null) $$, 'a null signal is ignored');
select lives_ok($$ select public.realtime_signal('gym:d8000000-0000-4000-8000-00000000000a', 'desk') $$, 'a signal never raises (even without a partition)');

-- 3. The policy ----------------------------------------------------------
select is((select count(*)::int from pg_policies
            where schemaname = 'realtime' and tablename = 'messages'
              and policyname = 'azm members listen to their own signals'
              and cmd = 'SELECT' and roles = '{authenticated}'), 1,
          'the listen policy exists on realtime.messages, for select to authenticated');
select is((select count(*)::int from pg_policies
            where schemaname = 'realtime' and tablename = 'messages' and policyname like 'azm %'
              and cmd <> 'SELECT'), 0, 'we add no insert, update or delete policy: clients never send');

-- 4. Triggers exist and writes still succeed ------------------------------
select has_trigger('public', 'desk_txs', 'rt_desk_txs_ins', 'desk_txs insert trigger');
select has_trigger('public', 'desk_txs', 'rt_desk_txs_upd', 'desk_txs update trigger');
select has_trigger('public', 'desk_subscriptions', 'rt_desk_subscriptions_ins', 'desk_subscriptions insert trigger');
select has_trigger('public', 'desk_subscriptions', 'rt_desk_subscriptions_upd', 'desk_subscriptions update trigger');
select has_trigger('public', 'gym_alerts', 'rt_gym_alerts', 'gym_alerts trigger');

select has_trigger('public', 'member_requests', 'rt_member_requests', 'member_requests trigger');
select has_trigger('public', 'memberships', 'rt_memberships', 'memberships trigger');
select has_trigger('public', 'plans', 'rt_plans', 'plans trigger');
select has_trigger('public', 'gym_announcements', 'rt_gym_announcements', 'gym_announcements trigger');
select has_trigger('public', 'desk_customer_links', 'rt_desk_customer_links', 'desk_customer_links trigger');
select has_trigger('public', 'workout_sessions', 'rt_workout_sessions', 'workout_sessions trigger');

insert into public.desk_packages (id, created_at, staff_id, tx_id, name, days, list_price, max_freeze_days, private, active, updated_at,
  gym_id, desk_id, server_seq) values
  ('pkg-1', 1, 'staff-1', 'tx-0', 'Monthly', 30, 50000, 30, 0, 1, 1, 'd8000000-0000-4000-8000-00000000000a', 'd9000000-0000-4000-8000-00000000000a', 1);

select lives_ok($$ insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days,
    start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
  values ('sub-rt', 1000, 'staff-1', 'tx-0', 'cust-1', 'pkg-1', 'Monthly', 30, current_date, 50000, 0, 50000, 'desk',
    'd8000000-0000-4000-8000-00000000000a', 'd9000000-0000-4000-8000-00000000000a', 1) $$,
  'a desk_subscriptions write succeeds with its trigger');
select lives_ok($$ insert into public.desk_customer_links (gym_id, customer_id, membership_id)
  values ('d8000000-0000-4000-8000-00000000000a', 'cust-1', 'e8000000-0000-4000-8000-000000000003') $$,
  'a desk_customer_links write succeeds with its trigger');
select lives_ok($$ insert into public.member_requests (gym_id, customer_id, membership_id, person_id, kind, status,
    package_id, package_name, price, method, payer)
  values ('d8000000-0000-4000-8000-00000000000a', 'cust-1', 'e8000000-0000-4000-8000-000000000003',
    'c8000000-0000-4000-8000-000000000003', 'renew', 'pending', 'pkg-1', 'Monthly', 50000, 'transfer', 'Payer') $$,
  'a member_requests write succeeds with its trigger');
select lives_ok($$ update public.memberships set display_name = 'Member 3b' where id = 'e8000000-0000-4000-8000-000000000003' $$,
  'a memberships write succeeds with its trigger');
select lives_ok($$ insert into public.plans (membership_id, body) values ('e8000000-0000-4000-8000-000000000003', '{"days":[]}') $$,
  'a plans write succeeds with its trigger');
select lives_ok($$ insert into public.gym_announcements (gym_id, title, body, audience, recipients)
  values ('d8000000-0000-4000-8000-00000000000a', 'T', 'B', 'all', 1) $$,
  'a gym_announcements write succeeds with its trigger');
select lives_ok($$ insert into public.workout_sessions (client_id, person_id, gym_id, membership_id, day_id, finished_at, sets)
  values ('rt-1', 'c8000000-0000-4000-8000-000000000003', 'd8000000-0000-4000-8000-00000000000a',
    'e8000000-0000-4000-8000-000000000003', 'd1', now(), '[]') $$,
  'a workout_sessions write succeeds with its trigger');
select lives_ok($$ delete from public.gym_announcements $$, 'a gym_announcements delete succeeds with its trigger');

select lives_ok($$ insert into public.desk_txs (tx_id, gym_id, desk_id, first_seq, last_seq, last_hash, payload_hash, status)
  values ('tx-rt', 'd8000000-0000-4000-8000-00000000000a', 'd9000000-0000-4000-8000-00000000000a', 1, 1, repeat('0', 64), repeat('0', 64), 'applied') $$,
  'a desk_txs write succeeds with its trigger');
select lives_ok($$ insert into public.gym_alerts (gym_id, kind) values ('d8000000-0000-4000-8000-00000000000a', 'void') $$,
  'a gym_alerts write succeeds with its trigger');

select * from finish();
rollback;
