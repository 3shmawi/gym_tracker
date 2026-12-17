-- Row Level Security tests for desk_door_code_attempts (pgTAP). The table is the
-- service role's mismatch counter for desk_checkin_code_check: no policies and no
-- grants, so anon and signed-in users can neither read nor write it. The behaviour
-- is tested in desk_door_code.test.sql.
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

select plan(8);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.desk_door_code_attempts'::regclass),
  'RLS is enabled on desk_door_code_attempts'
);
select is((select count(*)::int from pg_policy where polrelid = 'public.desk_door_code_attempts'::regclass), 0, 'it has no policies');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.desk_door_code_attempts $$, '42501', null, 'anon cannot read');
select throws_ok($$ insert into public.desk_door_code_attempts (gym_id) values (gen_random_uuid()) $$, '42501', null, 'anon cannot write');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.desk_door_code_attempts $$, '42501', null, 'a signed-in user cannot read');
select throws_ok($$ insert into public.desk_door_code_attempts (gym_id) values (gen_random_uuid()) $$, '42501', null, 'a signed-in user cannot insert');
select throws_ok($$ update public.desk_door_code_attempts set at = now() $$, '42501', null, 'a signed-in user cannot update');
select throws_ok($$ delete from public.desk_door_code_attempts $$, '42501', null, 'a signed-in user cannot delete');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
