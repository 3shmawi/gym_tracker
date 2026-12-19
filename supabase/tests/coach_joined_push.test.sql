-- Online coaching C1d: the "Coach <name> accepted you" push queue (pgTAP, migration 0057;
-- docs/designs/online_coaching.md 6.1). Run: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select plan(26);

-- Fixture ---------------------------------------------------------------
--   coach space S (kind 'coach'): owner = person 01; clients 02..05 ask to join
--   person 06 has a token too and is never a client of S
insert into auth.users (id, email, email_confirmed_at, is_anonymous)
select ('a7000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       case when n = 1 then 'coachpush@x.test' end, case when n = 1 then now() end, n <> 1
  from generate_series(1, 6) as n;
insert into public.people (id, auth_user_id, display_name)
select ('c7000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('a7000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Secret Name ' || n
  from generate_series(1, 6) as n;
insert into public.gyms (id, name, kind) values ('d7000000-0000-4000-8000-000000000001', 'Coach Sara', 'coach');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e7000000-0000-4000-8000-000000000001', 'd7000000-0000-4000-8000-000000000001',
   'c7000000-0000-4000-8000-000000000001', 'Coach Sara', 'owner', 'active', now());
insert into public.coach_join_requests (id, gym_id, person_id, display_name)
select ('b7000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'd7000000-0000-4000-8000-000000000001',
       ('c7000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Client ' || n
  from generate_series(2, 5) as n;
insert into public.push_tokens (person_id, platform, token, lang) values
  ('c7000000-0000-4000-8000-000000000002', 'android', 'tok-client2-android-en', 'en'),
  ('c7000000-0000-4000-8000-000000000002', 'ios', 'tok-client2-ios-ar', 'ar'),
  ('c7000000-0000-4000-8000-000000000003', 'android', 'tok-client3-android-ar', 'ar'),
  ('c7000000-0000-4000-8000-000000000004', 'android', 'tok-client4-android-en', 'en'),
  ('c7000000-0000-4000-8000-000000000006', 'android', 'tok-stranger6-android-en', 'en');

create function pg_temp.login(n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub',
    'a7000000-0000-4000-8000-' || lpad(n::text, 12, '0'), 'role', 'authenticated')::text, true);
  set local role authenticated;
end $$;
create function pg_temp.rid(n int) returns uuid language sql immutable as
  $$ select ('b7000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

-- Grants ----------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.coach_join_claim(5) $$, '42501', null, 'anon cannot claim');
select throws_ok($$ select public.coach_join_result(gen_random_uuid(), '{}') $$, '42501', null, 'anon cannot report a result');
reset role;
select pg_temp.login(2);
select throws_ok($$ select * from public.coach_join_claim(5) $$, '42501', null, 'a signed-in client cannot claim');
select throws_ok($$ select public.coach_join_result(gen_random_uuid(), '{}') $$, '42501', null, 'a signed-in client cannot report a result');
select throws_ok($$ select notify_pending from public.coach_join_requests $$, '42501', null, 'the queue columns are not readable by clients');
select throws_ok($$ update public.coach_join_requests set notify_pending = true $$, '42501', null, 'nor writable');
reset role;

-- Decide queues only an accept -----------------------------------------------
select pg_temp.login(1);
select is(public.coach_join_request_decide(pg_temp.rid(2), true)->>'ok', 'true', 'the coach accepts client 2');
select is(public.coach_join_request_decide(pg_temp.rid(3), true)->>'ok', 'true', 'the coach accepts client 3');
select is(public.coach_join_request_decide(pg_temp.rid(4), false)->>'ok', 'true', 'the coach declines client 4');
reset role;
select is((select count(*)::int from public.coach_join_requests where notify_pending), 2, 'two accepts are queued');
select is((select notify_pending from public.coach_join_requests where id = pg_temp.rid(4)), false, 'a decline queues nothing');
select is((select notify_pending from public.coach_join_requests where id = pg_temp.rid(5)), false, 'a pending request queues nothing');

-- Claim -----------------------------------------------------------------
set local role service_role;
create temp table keep as select * from public.coach_join_claim(10);
grant all on keep to public;
select is((select count(*)::int from keep), 2, 'the claim returns the two accepted requests');
select is((select coach_name from keep where id = pg_temp.rid(2)), 'Coach Sara', 'with the coach space name');
select is((select jsonb_array_length(tokens) from keep where id = pg_temp.rid(2)), 2, 'every token of that client');
select is((select tokens->0->>'lang' from keep where id = pg_temp.rid(3)), 'ar', 'each token has its language');
select is((select count(*)::int from keep, jsonb_array_elements(tokens) t where t->>'token' like '%stranger6%' or t->>'token' like '%client4%'),
  0, 'no token of another person appears');
select is((select array_agg(k order by k) from (select distinct jsonb_object_keys(to_jsonb(c)) k from keep c) s),
  array['coach_name', 'gym_id', 'id', 'tokens'], 'the row has no phone, email or person name');
select is((select count(*)::int from public.coach_join_claim(10)), 0, 'a claimed request is not claimed again');
reset role;

update public.coach_join_requests set notify_claimed_at = now() - interval '15 minutes' where id = pg_temp.rid(3);
set local role service_role;
select is((select count(*)::int from public.coach_join_claim(10)), 1, 'a claim the sender never finished comes back after 10 minutes');
select is(public.coach_join_result(pg_temp.rid(2), array['tok-client2-ios-ar', 'tok-unknown-x']) is null, true, 'the sender reports one request and a dead token');
reset role;
select is((select notify_pending from public.coach_join_requests where id = pg_temp.rid(2)), false, 'the request left the queue');
select is((select array_agg(token order by token) from public.push_tokens),
  array['tok-client2-android-en', 'tok-client3-android-ar', 'tok-client4-android-en', 'tok-stranger6-android-en'], 'only the dead token is gone');

-- Left before the claim, and old rows ---------------------------------------------------
update public.memberships set status = 'ended', ended_at = now()
 where gym_id = 'd7000000-0000-4000-8000-000000000001' and person_id = 'c7000000-0000-4000-8000-000000000003';
update public.coach_join_requests set notify_pending = true, notify_claimed_at = null where id = pg_temp.rid(3);
set local role service_role;
select is((select jsonb_array_length(tokens) from public.coach_join_claim(10) where id = pg_temp.rid(3)), 0, 'a client who left gets no token');
reset role;
update public.coach_join_requests set notify_pending = true, notify_claimed_at = null, decided_at = now() - interval '2 days' where id = pg_temp.rid(3);
set local role service_role;
select is((select count(*)::int from public.coach_join_claim(10)), 0, 'a request decided more than a day ago is dropped');
reset role;
select is((select notify_pending from public.coach_join_requests where id = pg_temp.rid(3)), false, 'and leaves the queue');

select * from finish();
rollback;
