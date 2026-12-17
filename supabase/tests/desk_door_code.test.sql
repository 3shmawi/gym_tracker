-- Tests for the door check-in QR on the desk (pgTAP): desk_checkin_code_check,
-- desk_checkin_code_rotate and the mismatch counter (docs/designs/desk_door_code.md,
-- migration 0050). Run: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: desk 01 (active), desk 03 (retired);  gym G2: desk 02 (active)
insert into public.gyms (id, name, is_demo) values
  ('d3000000-0000-4000-8000-000000000001', 'Door Gym One', false),
  ('d3000000-0000-4000-8000-000000000002', 'Door Gym Two', false);

insert into public.gym_desks (id, gym_id, device_name, key_hash) values
  ('d4000000-0000-4000-8000-000000000001', 'd3000000-0000-4000-8000-000000000001', 'Desk PC', repeat('a', 64)),
  ('d4000000-0000-4000-8000-000000000002', 'd3000000-0000-4000-8000-000000000002', 'Desk PC 2', repeat('b', 64));
insert into public.gym_desks (id, gym_id, device_name, key_hash, status, retired_at) values
  ('d4000000-0000-4000-8000-000000000003', 'd3000000-0000-4000-8000-000000000001', 'Old PC', repeat('c', 64), 'retired', now());

create temp table keep (k text primary key, v jsonb);
create temp table hashes (k text primary key, v text);
grant all on keep, hashes to service_role, anon, authenticated;

select plan(40);

-- Access ---------------------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.desk_door_code_attempts'::regclass),
  'RLS is enabled on desk_door_code_attempts');
select is((select count(*)::int from pg_policy where polrelid = 'public.desk_door_code_attempts'::regclass), 0,
  'desk_door_code_attempts has no policies');
select ok(not has_table_privilege('anon', 'public.desk_door_code_attempts', 'select,insert,update,delete')
      and not has_table_privilege('authenticated', 'public.desk_door_code_attempts', 'select,insert,update,delete'),
  'anon and authenticated have no privileges on desk_door_code_attempts');
select is(
  (select count(*)::int
     from unnest(array['public.desk_checkin_code_check(uuid,text)', 'public.desk_checkin_code_rotate(uuid)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute')
       or has_function_privilege('authenticated', f.sig, 'execute')
       or not has_function_privilege('service_role', f.sig, 'execute')),
  0, 'both RPCs run for the service role only');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', 'ABCDEFGHJKMNPQRS') $$,
  '42501', null, 'anon cannot check a code');
select throws_ok($$ select public.desk_checkin_code_rotate('d4000000-0000-4000-8000-000000000001') $$,
  '42501', null, 'anon cannot rotate');
select throws_ok($$ select * from public.desk_door_code_attempts $$, '42501', null, 'anon cannot read the counter');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a3000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', 'ABCDEFGHJKMNPQRS') $$,
  '42501', null, 'a signed-in user cannot check a code');
select throws_ok($$ select public.desk_checkin_code_rotate('d4000000-0000-4000-8000-000000000001') $$,
  '42501', null, 'a signed-in user cannot rotate through the desk RPC');
select throws_ok($$ select * from public.desk_door_code_attempts $$, '42501', null, 'a signed-in user cannot read the counter');
reset role;
reset request.jwt.claims;

-- Desk states ------------------------------------------------------------------------
set local role service_role;
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000003', 'ABCDEFGHJKMNPQRS')->>'result', 'not_active',
  'a retired desk cannot check');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-0000000000ff', 'ABCDEFGHJKMNPQRS')->>'result', 'not_active',
  'an unknown desk cannot check');
select is(public.desk_checkin_code_rotate('d4000000-0000-4000-8000-000000000003')->>'result', 'not_active',
  'a retired desk cannot rotate');
select is(public.desk_checkin_code_rotate('d4000000-0000-4000-8000-0000000000ff')->>'result', 'not_active',
  'an unknown desk cannot rotate');
select is(public.desk_checkin_code_rotate(null)->>'result', 'not_active', 'no desk cannot rotate');

-- none: the gym has no code yet -------------------------------------------------------
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', 'ABCDEFGHJKMNPQRS')->>'result', 'none',
  'a gym without a code answers none');

-- Rotate, check ----------------------------------------------------------------------
insert into keep select 'a1', public.desk_checkin_code_rotate('d4000000-0000-4000-8000-000000000001');
select is((select v->>'result' from keep where k = 'a1'), 'ok', 'rotate answers ok');
select ok((select v->>'code' ~ '^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{16}$' from keep where k = 'a1'),
  'the new code has 16 characters of the code alphabet');
select ok((select (v->>'rotated_at')::timestamptz is not null from keep where k = 'a1'), 'rotate answers the time');
reset role;
insert into hashes select 'a1', encode(code_hash, 'hex') from public.gym_checkin_codes where gym_id = 'd3000000-0000-4000-8000-000000000001';
select ok((select v ~ '^[0-9a-f]{64}$' from hashes where k = 'a1'), 'only a hash of the code is stored for gym 1');
select is((select count(*)::int from public.gym_alerts where gym_id = 'd3000000-0000-4000-8000-000000000001' and kind = 'door_code_changed'),
  1, 'the rotate raised one door_code_changed alert');
select is((select count(*)::int from public.gym_alerts where gym_id = 'd3000000-0000-4000-8000-000000000002' and kind = 'door_code_changed'),
  0, 'and none for the other gym');

set local role service_role;
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', (select v->>'code' from keep where k = 'a1'))->>'result', 'ok',
  'the code from the rotate checks ok');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', '  ' || lower((select v->>'code' from keep where k = 'a1')) || ' ')->>'result', 'ok',
  'a trimmed lower-case code checks ok');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', 'ABCDEFGHJKMNPQRS')->>'result', 'mismatch',
  'another well-shaped code is a mismatch');

-- Bad shapes are a mismatch and are not counted ------------------------------------------
select is(
  (select count(*)::int from unnest(array[
      '', 'ABC', repeat('A', 17), repeat('A', 15), 'ABCDEFGHJKMNPQR0', 'ABCDEFGHJKMNPQRO', 'ABCDEFGHJKMNPQRI',
      'ABCDEFGHJKMNPQR1', 'ABCDEFGHJKMNPQRL', E'ABCDEFGHJKMNPQR\n', 'azm-checkin:ABCDEFGHJKMNPQRS',
      E'x''; drop table public.gym_alerts; --', repeat('A', 5000)]) as c
    where public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', c)->>'result' = 'mismatch'),
  13, 'wrong-shaped codes are all a mismatch');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', null)->>'result', 'mismatch',
  'a null code is a mismatch');
reset role;
select is((select count(*)::int from public.desk_door_code_attempts where gym_id = 'd3000000-0000-4000-8000-000000000001'), 1,
  'only the well-shaped wrong code was counted');

-- A second rotate: the old code stops working -------------------------------------------
set local role service_role;
insert into keep select 'a2', public.desk_checkin_code_rotate('d4000000-0000-4000-8000-000000000001');
reset role;
insert into hashes select 'a2', encode(code_hash, 'hex') from public.gym_checkin_codes where gym_id = 'd3000000-0000-4000-8000-000000000001';
select isnt((select v from hashes where k = 'a2'), (select v from hashes where k = 'a1'), 'the second rotate changed the stored hash');
set local role service_role;
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', (select v->>'code' from keep where k = 'a1'))->>'result', 'mismatch',
  'the old code is now a mismatch');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', (select v->>'code' from keep where k = 'a2'))->>'result', 'ok',
  'the new code checks ok');

-- Gym isolation ----------------------------------------------------------------------------
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000002', (select v->>'code' from keep where k = 'a2'))->>'result', 'none',
  'gym 2 has no code: gym 1''s code is not found there');
insert into keep select 'b1', public.desk_checkin_code_rotate('d4000000-0000-4000-8000-000000000002');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000002', (select v->>'code' from keep where k = 'a2'))->>'result', 'mismatch',
  'a desk of gym 2 cannot check gym 1''s code');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', (select v->>'code' from keep where k = 'b1'))->>'result', 'mismatch',
  'a desk of gym 1 cannot check gym 2''s code');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', (select v->>'code' from keep where k = 'a2'))->>'result', 'ok',
  'rotating gym 2 left gym 1''s code alone');
reset role;

-- Throttle: 10 mismatches in 10 minutes ----------------------------------------------------
delete from public.desk_door_code_attempts;
set local role service_role;
select count(*) from (
  select public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', 'CCCCCCCCCCCCCCCC') from generate_series(1, 9)
) s;
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', (select v->>'code' from keep where k = 'a2'))->>'result', 'ok',
  'nine mismatches do not stop the checks');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', 'CCCCCCCCCCCCCCCC')->>'result', 'mismatch',
  'the tenth is still a mismatch');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', (select v->>'code' from keep where k = 'a2'))->>'result', 'throttled',
  'after ten mismatches even the right code is throttled');
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000002', (select v->>'code' from keep where k = 'b1'))->>'result', 'ok',
  'the other gym is not throttled');
reset role;
update public.desk_door_code_attempts set at = now() - interval '11 minutes';
set local role service_role;
select is(public.desk_checkin_code_check('d4000000-0000-4000-8000-000000000001', (select v->>'code' from keep where k = 'a2'))->>'result', 'ok',
  'the window passes and the checks work again');
reset role;

select * from finish();
rollback;
