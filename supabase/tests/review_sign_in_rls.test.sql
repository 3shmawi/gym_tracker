-- Tests for the review sign-in tables and functions (pgTAP).
-- Run: supabase test db   (pgTAP; docs/security.md; docs/designs/review_sign_in.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   demo gym D: owner (01), captain (02), the review account as trainee (03)
--   normal gym N: owner (04)
-- auth users a0..0NN, people c0..0NN, memberships e0..0NN.
insert into auth.users (id, email, is_anonymous) values
  ('a0000000-0000-4000-8000-000000000001', 'owner@example.test', false),
  ('a0000000-0000-4000-8000-000000000002', 'captain@example.test', false),
  ('a0000000-0000-4000-8000-000000000003', 'review@example.test', false),
  ('a0000000-0000-4000-8000-000000000004', 'other-owner@example.test', false);

insert into public.gyms (id, name, is_demo) values
  ('d0000000-0000-4000-8000-0000000000dd', 'Azm Demo Gym', true),
  ('d0000000-0000-4000-8000-00000000000a', 'Normal Gym', false);

insert into public.people (id, auth_user_id, display_name) values
  ('c0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'Owner'),
  ('c0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002', 'Captain'),
  ('c0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003', 'Reviewer'),
  ('c0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000004', 'Other owner');

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-0000000000dd', 'c0000000-0000-4000-8000-000000000001', 'Owner', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-0000000000dd', 'c0000000-0000-4000-8000-000000000002', 'Captain', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-0000000000dd', 'c0000000-0000-4000-8000-000000000003', 'Reviewer', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000004', 'Other owner', 'owner', 'active', now());

select plan(85);

-- the table and its guard -----------------------------------------------------------------
select throws_ok(
  $$ insert into public.review_sign_in (user_id, gym_id, email) values ('a0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000a', 'review@example.test') $$,
  '23514', null, 'the review account must belong to a demo gym');
select throws_ok(
  $$ insert into public.review_sign_in (user_id, gym_id, email) values ('a0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-0000000000dd', 'Review@Example.test') $$,
  '23514', null, 'the stored email must be lower case and trimmed');

insert into public.review_sign_in (user_id, gym_id, email)
values ('a0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-0000000000dd', 'review@example.test');

select throws_ok(
  $$ insert into public.review_sign_in (user_id, gym_id, email) values ('a0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-0000000000dd', 'x@example.test') $$,
  '23505', null, 'there is only one review account row');

-- RLS ---------------------------------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.review_sign_in'::regclass), 'RLS is enabled on review_sign_in');
select ok((select relrowsecurity from pg_class where oid = 'public.review_sign_in_attempts'::regclass), 'RLS is enabled on review_sign_in_attempts');
select is((select count(*)::int from pg_policy where polrelid = 'public.review_sign_in'::regclass), 0, 'review_sign_in has no policies');
select is((select count(*)::int from pg_policy where polrelid = 'public.review_sign_in_attempts'::regclass), 0, 'review_sign_in_attempts has no policies');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.review_sign_in $$, '42501', null, 'anon cannot read review_sign_in');
select throws_ok($$ insert into public.review_sign_in (user_id, gym_id, email) values (gen_random_uuid(), gen_random_uuid(), 'x@y.z') $$, '42501', null, 'anon cannot insert into review_sign_in');
select throws_ok($$ update public.review_sign_in set code_hmac = null $$, '42501', null, 'anon cannot update review_sign_in');
select throws_ok($$ delete from public.review_sign_in $$, '42501', null, 'anon cannot delete from review_sign_in');
select throws_ok($$ select * from public.review_sign_in_attempts $$, '42501', null, 'anon cannot read attempts');
select throws_ok($$ insert into public.review_sign_in_attempts (ip_hash, ok) values ('x', true) $$, '42501', null, 'anon cannot write attempts');
select throws_ok($$ select public.review_sign_in_start('review@example.test') $$, '42501', null, 'anon cannot call start');
select throws_ok($$ select public.admin_rotate_review_code('d0000000-0000-4000-8000-0000000000dd') $$, '42501', null, 'anon cannot rotate');
select throws_ok($$ select public.admin_disable_review_code('d0000000-0000-4000-8000-0000000000dd') $$, '42501', null, 'anon cannot disable');
select throws_ok($$ select public.review_sign_in_status('d0000000-0000-4000-8000-0000000000dd') $$, '42501', null, 'anon cannot read the status');
reset role;
reset request.jwt.claims;

-- the owner has no direct table access and no access to the secret-key functions
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.review_sign_in $$, '42501', null, 'the owner cannot read review_sign_in directly');
select throws_ok($$ insert into public.review_sign_in (user_id, gym_id, email) values (gen_random_uuid(), gen_random_uuid(), 'x@y.z') $$, '42501', null, 'the owner cannot insert into review_sign_in');
select throws_ok($$ update public.review_sign_in set code_hmac = repeat('a', 64) $$, '42501', null, 'the owner cannot set a code by hand');
select throws_ok($$ delete from public.review_sign_in $$, '42501', null, 'the owner cannot delete the row');
select throws_ok($$ select * from public.review_sign_in_attempts $$, '42501', null, 'the owner cannot read attempts');
select throws_ok($$ insert into public.review_sign_in_attempts (ip_hash, ok) values ('x', true) $$, '42501', null, 'the owner cannot reset the throttle');
select throws_ok($$ delete from public.review_sign_in_attempts $$, '42501', null, 'the owner cannot delete attempts');
select throws_ok($$ select public.review_sign_in_start('review@example.test') $$, '42501', null, 'authenticated cannot call start');
select throws_ok($$ select public.review_sign_in_check('review@example.test', 'X', 'ip') $$, '42501', null, 'authenticated cannot call check');
reset role;
reset request.jwt.claims;

-- is_demo cannot be set by a user (0005 grants only name, logo_path, history_after_end) ------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}';
select throws_ok($$ update public.gyms set is_demo = true where id = 'd0000000-0000-4000-8000-00000000000a' $$, '42501', null, 'an owner cannot make their gym a demo gym');
reset role;
reset request.jwt.claims;

-- who may rotate, disable, read the status -----------------------------------------------------
-- captain of the demo gym
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.admin_rotate_review_code('d0000000-0000-4000-8000-0000000000dd') $$, '42501', null, 'a captain cannot rotate');
select throws_ok($$ select public.admin_disable_review_code('d0000000-0000-4000-8000-0000000000dd') $$, '42501', null, 'a captain cannot disable');
select is(public.review_sign_in_status('d0000000-0000-4000-8000-0000000000dd'), null, 'a captain sees no status');
reset role;
reset request.jwt.claims;

-- owner of a normal gym
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.admin_rotate_review_code('d0000000-0000-4000-8000-0000000000dd') $$, '42501', null, 'the owner of another gym cannot rotate the demo gym code');
select throws_ok($$ select public.admin_rotate_review_code('d0000000-0000-4000-8000-00000000000a') $$, '42501', null, 'the owner of a normal gym cannot rotate through their own gym');
select throws_ok($$ select public.admin_disable_review_code('d0000000-0000-4000-8000-00000000000a') $$, '42501', null, 'the owner of a normal gym cannot disable through their own gym');
select is(public.review_sign_in_status('d0000000-0000-4000-8000-00000000000a'), null, 'the owner of a normal gym sees no status');
select throws_ok($$ select public.admin_rotate_review_code(null) $$, '42501', null, 'a null gym is refused');
reset role;
reset request.jwt.claims;

-- the review account itself
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.admin_rotate_review_code('d0000000-0000-4000-8000-0000000000dd') $$, '42501', null, 'the review account cannot rotate its own code');
select throws_ok($$ select public.admin_disable_review_code('d0000000-0000-4000-8000-0000000000dd') $$, '42501', null, 'the review account cannot disable');
select is(public.review_sign_in_status('d0000000-0000-4000-8000-0000000000dd'), null, 'the review account sees no status');
reset role;
reset request.jwt.claims;

-- an owner who is also the review account is refused even when they own the gym
update public.review_sign_in set user_id = 'a0000000-0000-4000-8000-000000000001';
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.admin_rotate_review_code('d0000000-0000-4000-8000-0000000000dd') $$, '42501', null, 'the review user can never be the one who rotates');
reset role;
reset request.jwt.claims;
update public.review_sign_in set user_id = 'a0000000-0000-4000-8000-000000000003';

-- before any code: the path is off ------------------------------------------------------------------
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.review_sign_in_start('review@example.test'), false, 'start: no code set means review:false');
select is(public.review_sign_in_check('review@example.test', 'ANYTHING', '203.0.113.5') ->> 'result', 'off', 'check: no code set means off');
reset role;
reset request.jwt.claims;

-- some data and a session for the review account, to be wiped on rotate
insert into auth.sessions (id, user_id) values ('99000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000003');
insert into auth.refresh_tokens (token, user_id, session_id) values ('review-test-token', 'a0000000-0000-4000-8000-000000000003', '99000000-0000-4000-8000-000000000001');
insert into auth.sessions (id, user_id) values ('99000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001');
insert into public.workout_sessions (client_id, person_id, gym_id, membership_id, day_id, finished_at, sets) values
  ('solo-1', 'c0000000-0000-4000-8000-000000000003', null, null, 'd1', '2026-10-01T10:00:00Z', '[{"exercise": "e1", "weight": 60, "reps": 10}]'::jsonb),
  ('gym-1', 'c0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-0000000000dd', 'e0000000-0000-4000-8000-000000000003', 'd1', '2026-10-01T10:00:00Z', '[{"exercise": "e1", "weight": 60, "reps": 10}]'::jsonb),
  ('solo-owner', 'c0000000-0000-4000-8000-000000000001', null, null, 'd1', '2026-10-01T10:00:00Z', '[{"exercise": "e1", "weight": 60, "reps": 10}]'::jsonb);
insert into public.personal_plans (person_id, body) values
  ('c0000000-0000-4000-8000-000000000003', '{"days":[]}'),
  ('c0000000-0000-4000-8000-000000000001', '{"days":[]}');
insert into public.personal_state (person_id) values
  ('c0000000-0000-4000-8000-000000000003'),
  ('c0000000-0000-4000-8000-000000000001');
insert into public.personal_notes (person_id, client_id, body, created_at, updated_at) values
  ('c0000000-0000-4000-8000-000000000003', 'f1000000-0000-4000-8000-000000000001', 'note', now(), now()),
  ('c0000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000002', 'note', now(), now());

-- the demo gym's owner rotates --------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
create temp table rotated as select public.admin_rotate_review_code('d0000000-0000-4000-8000-0000000000dd') as code;
grant all on rotated to authenticated, service_role;
select matches((select code from rotated), '^[A-HJKMNP-Z2-9]{12}$', 'the owner gets a 12-character code from the invite alphabet');
select is((public.review_sign_in_status('d0000000-0000-4000-8000-0000000000dd') ->> 'enabled')::boolean, true, 'status says enabled');
select is(public.review_sign_in_status('d0000000-0000-4000-8000-0000000000dd') ->> 'email', 'review@example.test', 'status shows the review email');
select isnt(public.review_sign_in_status('d0000000-0000-4000-8000-0000000000dd') ->> 'rotated_at', null, 'status shows when it was rotated');
select is((select (public.review_sign_in_status('d0000000-0000-4000-8000-0000000000dd'))::text !~ 'code'), true, 'status never carries the code or its hash');
reset role;
reset request.jwt.claims;

select is(
  (select code_hmac from public.review_sign_in),
  encode(private.hash_invite_code((select code from rotated)), 'hex'),
  'the stored HMAC is the pepper-keyed hash of the returned code');
select isnt((select code_hmac from public.review_sign_in), (select code from rotated), 'the plain code is not stored');
select is((select rotated_by from public.review_sign_in), 'a0000000-0000-4000-8000-000000000001'::uuid, 'the rotation is audited');

select is((select count(*)::int from auth.sessions where user_id = 'a0000000-0000-4000-8000-000000000003'), 0, 'rotate signs the review account out (sessions)');
select is((select count(*)::int from auth.refresh_tokens where user_id = 'a0000000-0000-4000-8000-000000000003'), 0, 'rotate signs the review account out (refresh tokens)');
select is((select count(*)::int from auth.sessions where user_id = 'a0000000-0000-4000-8000-000000000001'), 1, 'other users keep their sessions');
select is((select count(*)::int from public.workout_sessions where person_id = 'c0000000-0000-4000-8000-000000000003' and gym_id is null), 0, 'rotate wipes the solo workouts');
select is((select count(*)::int from public.workout_sessions where person_id = 'c0000000-0000-4000-8000-000000000003' and gym_id is not null), 1, 'the demo gym data is left to the nightly wipe');
select is((select count(*)::int from public.personal_plans where person_id = 'c0000000-0000-4000-8000-000000000003'), 0, 'rotate wipes the personal plan');
select is((select count(*)::int from public.personal_state where person_id = 'c0000000-0000-4000-8000-000000000003'), 0, 'rotate wipes the personal state');
select is((select count(*)::int from public.personal_notes where person_id = 'c0000000-0000-4000-8000-000000000003'), 0, 'rotate wipes the personal notes');
select is((select count(*)::int from public.workout_sessions where person_id = 'c0000000-0000-4000-8000-000000000001'), 1, 'other people keep their workouts');
select is((select count(*)::int from public.personal_plans where person_id = 'c0000000-0000-4000-8000-000000000001')
        + (select count(*)::int from public.personal_state where person_id = 'c0000000-0000-4000-8000-000000000001')
        + (select count(*)::int from public.personal_notes where person_id = 'c0000000-0000-4000-8000-000000000001'), 3, 'other people keep their plan, state and notes');

-- start / check as the Edge Function (secret key) -------------------------------------------------------
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.review_sign_in_start('  Review@Example.TEST '), true, 'start: the review email with a code set is review:true (trimmed, any case)');
select is(public.review_sign_in_start('someone@else.test'), false, 'start: any other email is review:false');
select is(public.review_sign_in_start(null), false, 'start: null is review:false');
select is(public.review_sign_in_check('review@example.test', (select code from rotated), '203.0.113.5') ->> 'result', 'ok', 'check: the right code matches');
select is(public.review_sign_in_check('review@example.test', (select code from rotated), '203.0.113.5') ->> 'user_id', 'a0000000-0000-4000-8000-000000000003', 'check: ok carries the review user id');
select is(public.review_sign_in_check(' REVIEW@example.test', lower(substr((select code from rotated), 1, 4)) || '-' || substr((select code from rotated), 5, 4) || ' ' || substr((select code from rotated), 9), '203.0.113.5') ->> 'result', 'ok', 'check: case, spaces and dashes in the code do not matter');
select is(public.review_sign_in_check('review@example.test', 'WRONGWRONG12', '203.0.113.5') ->> 'result', 'wrong', 'check: a wrong code is wrong');
select is(public.review_sign_in_check('review@example.test', 'WRONGWRONG12', '203.0.113.5') -> 'user_id', null, 'check: wrong carries no user id');
reset role;
reset request.jwt.claims;

-- throttle: only failures count -------------------------------------------------------------------------
-- (2 wrong so far from 203.0.113.5; the 3 successes did not count)
select is((select count(*)::int from public.review_sign_in_attempts where not ok), 2, 'only wrong codes are failures');
select is((select count(*)::int from public.review_sign_in_attempts where ok), 3, 'right codes are recorded as ok');

set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select public.review_sign_in_check('review@example.test', 'WRONGWRONG12', '203.0.113.5');
select public.review_sign_in_check('review@example.test', 'WRONGWRONG12', '203.0.113.5');
select public.review_sign_in_check('review@example.test', 'WRONGWRONG12', '203.0.113.5');
select is(public.review_sign_in_check('review@example.test', 'WRONGWRONG12', '203.0.113.5') ->> 'result', 'throttled', 'the 6th wrong code from one address in an hour is throttled');
select is(public.review_sign_in_check('review@example.test', (select code from rotated), '203.0.113.5') ->> 'result', 'throttled', 'even the right code waits while throttled');
select is(public.review_sign_in_check('review@example.test', (select code from rotated), '198.51.100.9') ->> 'result', 'ok', 'another address is not throttled');
reset role;
reset request.jwt.claims;
select is((select count(*)::int from public.review_sign_in_attempts where not ok), 5, 'a throttled call records nothing');

-- an old failure does not count
update public.review_sign_in_attempts set at = now() - interval '2 hours' where not ok;
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.review_sign_in_check('review@example.test', (select code from rotated), '203.0.113.5') ->> 'result', 'ok', 'failures older than an hour do not count');

-- the global limit: 100 failures in an hour from many addresses
reset role;
reset request.jwt.claims;
insert into public.review_sign_in_attempts (ip_hash, ok)
  select 'spread-' || g, false from generate_series(1, 100) g;
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.review_sign_in_check('review@example.test', (select code from rotated), '192.0.2.200') ->> 'result', 'throttled', '100 wrong codes in an hour block everyone');
reset role;
reset request.jwt.claims;
delete from public.review_sign_in_attempts;

-- somebody else's email with a set code is a failure and never a match ---------------------------------------
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.review_sign_in_check('someone@else.test', (select code from rotated), '203.0.113.7') ->> 'result', 'off', 'check: another email with the right code is off');
reset role;
reset request.jwt.claims;
select is((select count(*)::int from public.review_sign_in_attempts where not ok and ip_hash <> 'x'), 1, 'an email mismatch counts as a failed attempt');

-- the purge also clears review attempts older than 30 days ---------------------------------------------------------
insert into public.review_sign_in_attempts (ip_hash, ok, at) values ('old', false, now() - interval '31 days');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.purge_invite_attempts(), 1::bigint, 'the purge removes review attempts older than 30 days');
reset role;
reset request.jwt.claims;
select is((select count(*)::int from public.review_sign_in_attempts), 1, 'recent review attempts are kept');

-- disable ------------------------------------------------------------------------------------------------------------
insert into auth.sessions (id, user_id) values ('99000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003');
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.admin_disable_review_code('d0000000-0000-4000-8000-0000000000dd') $$, 'the owner can turn the code off');
select is((public.review_sign_in_status('d0000000-0000-4000-8000-0000000000dd') ->> 'enabled')::boolean, false, 'status says disabled');
reset role;
reset request.jwt.claims;
select is((select code_hmac from public.review_sign_in), null, 'disable clears the stored HMAC');
select is((select count(*)::int from auth.sessions where user_id = 'a0000000-0000-4000-8000-000000000003'), 0, 'disable also signs the review account out');

set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.review_sign_in_start('review@example.test'), false, 'start: disabled means review:false');
select is(public.review_sign_in_check('review@example.test', (select code from rotated), '203.0.113.5') ->> 'result', 'off', 'check: disabled means off');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
