-- Online coaching, part C1c (pgTAP, migration 0056; docs/designs/online_coaching.md).
-- Run: supabase test db   (pgTAP; docs/security.md)
--
-- Covers: no role change in a coaching space, my_coaching (own only).
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture: coach (01) owns space S; client A (02) is active with sharing on and a
-- phone; client B (03) is another client of S; coach 2 (04) owns space T; person 05
-- is a trainee of the normal gym G.
insert into auth.users (id, email, email_confirmed_at, is_anonymous)
select ('a8000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       case when n in (1, 4) then 'coach' || n || '@x.test' end,
       case when n in (1, 4) then now() end,
       n not in (1, 4)
  from generate_series(1, 5) n;
insert into public.people (id, auth_user_id, display_name)
select ('c8000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('a8000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Person ' || n
  from generate_series(1, 5) n;
insert into public.gyms (id, name, kind) values
  ('d8000000-0000-4000-8000-00000000000a', 'Space S', 'coach'),
  ('d8000000-0000-4000-8000-00000000000b', 'Space T', 'coach'),
  ('d8000000-0000-4000-8000-00000000000c', 'Gym G', 'gym');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e8000000-0000-4000-8000-000000000001', 'd8000000-0000-4000-8000-00000000000a', 'c8000000-0000-4000-8000-000000000001', 'Coach', 'owner', 'active', now()),
  ('e8000000-0000-4000-8000-000000000002', 'd8000000-0000-4000-8000-00000000000a', 'c8000000-0000-4000-8000-000000000002', 'Client A', 'trainee', 'active', now()),
  ('e8000000-0000-4000-8000-000000000003', 'd8000000-0000-4000-8000-00000000000a', 'c8000000-0000-4000-8000-000000000003', 'Client B', 'trainee', 'active', now()),
  ('e8000000-0000-4000-8000-000000000004', 'd8000000-0000-4000-8000-00000000000b', 'c8000000-0000-4000-8000-000000000004', 'Coach 2', 'owner', 'active', now()),
  ('e8000000-0000-4000-8000-000000000005', 'd8000000-0000-4000-8000-00000000000c', 'c8000000-0000-4000-8000-000000000005', 'Gym trainee', 'trainee', 'active', now());
update public.memberships
   set share_solo_since = '2026-12-01T10:00:00Z', contact_phone = '+201001234567'
 where id = 'e8000000-0000-4000-8000-000000000002';

create function pg_temp.login(n int, p_anon boolean default false) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', ('a8000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
    'role', 'authenticated', 'is_anonymous', p_anon)::text, true);
  set local role authenticated;
end;
$$;
grant execute on function pg_temp.login(int, boolean) to public;

select plan(18);

-- 1. No role change in a coaching space (the fixture is the superuser: the trigger still fires)
select throws_ok($$ update public.memberships set role = 'captain' where id = 'e8000000-0000-4000-8000-000000000003' $$,
  '22023', 'not_supported', 'a client of a coaching space cannot become a captain');
select throws_ok($$ update public.memberships set role = 'trainee' where id = 'e8000000-0000-4000-8000-000000000001' $$,
  '22023', 'not_supported', 'the coach cannot become a trainee');
select lives_ok($$ update public.memberships set display_name = 'Client A 2' where id = 'e8000000-0000-4000-8000-000000000002' $$,
  'other columns of a coaching membership still change');
select lives_ok($$ update public.memberships set role = 'captain' where id = 'e8000000-0000-4000-8000-000000000005' $$,
  'a role change in a normal gym is not touched');
select lives_ok($$ update public.memberships set status = 'active', joined_at = now() where id = 'e8000000-0000-4000-8000-000000000001' $$,
  'an update that keeps the role (accepting the coach invite) works');

-- 2. my_coaching
select pg_temp.login(2);
select is(public.my_coaching('e8000000-0000-4000-8000-000000000002')->>'ok', 'true', 'a client reads their own coaching');
select is(public.my_coaching('e8000000-0000-4000-8000-000000000002')->>'contact_phone', '+201001234567', 'with the phone the coach saved');
select is((public.my_coaching('e8000000-0000-4000-8000-000000000002')->>'shares_solo_since')::timestamptz,
  '2026-12-01T10:00:00Z'::timestamptz, 'and since when solo workouts are shared');
select is(public.my_coaching('e8000000-0000-4000-8000-000000000003')->>'error', 'not_found', 'not another client of the same coach');
select is(public.my_coaching('e8000000-0000-4000-8000-000000000001')->>'error', 'not_found', 'not the coach row');
select is(public.my_coaching(gen_random_uuid())->>'error', 'not_found', 'a random id is not found');
select is(public.my_coaching(null)->>'error', 'not_found', 'null is not found');
reset role;

select pg_temp.login(4);
select is(public.my_coaching('e8000000-0000-4000-8000-000000000002')->>'error', 'not_found', 'the coach of another space cannot read it');
reset role;

select pg_temp.login(1);
select is(public.my_coaching('e8000000-0000-4000-8000-000000000002')->>'error', 'not_found', 'the coach of the space cannot call it either (they use coach_clients)');
reset role;

select pg_temp.login(5);
select is(public.my_coaching('e8000000-0000-4000-8000-000000000005')->>'error', 'not_found', 'a normal gym membership is not found');
reset role;

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.my_coaching('e8000000-0000-4000-8000-000000000002') $$, '42501', null, 'anon cannot execute my_coaching');
reset role;

-- An ended client is not found.
update public.memberships set status = 'ended' where id = 'e8000000-0000-4000-8000-000000000003';
select pg_temp.login(3);
select is(public.my_coaching('e8000000-0000-4000-8000-000000000003')->>'error', 'not_found', 'an ended client is not found');
reset role;

select ok(not has_function_privilege('anon', 'public.my_coaching(uuid)', 'execute'), 'anon has no execute on my_coaching');

select * from finish();
rollback;
