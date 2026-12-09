-- RLS and grants of public.gym_licenses (pgTAP). The full behaviour is in gym_desk.test.sql.
-- Run: supabase test db   (docs/designs/gym_desk.md §6.4)
begin;
create extension if not exists pgtap with schema extensions;

select plan(7);

select ok((select relrowsecurity from pg_class where oid = 'public.gym_licenses'::regclass), 'RLS is enabled on gym_licenses');
select is((select count(*)::int from pg_policy where polrelid = 'public.gym_licenses'::regclass), 0, 'gym_licenses has no policies');
select ok(not has_table_privilege('anon', 'public.gym_licenses', 'select,insert,update,delete'), 'anon has no privileges on gym_licenses');
select ok(not has_table_privilege('authenticated', 'public.gym_licenses', 'select,insert,update,delete'), 'authenticated has no privileges on gym_licenses');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.gym_licenses $$, '42501', null, 'anon cannot read gym_licenses');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.gym_licenses $$, '42501', null, 'a signed-in user cannot read gym_licenses');
select throws_ok($$ delete from public.gym_licenses $$, '42501', null, 'a signed-in user cannot delete from gym_licenses');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
