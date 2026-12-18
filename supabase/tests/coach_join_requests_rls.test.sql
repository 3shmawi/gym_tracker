-- RLS and grants of public.coach_join_requests (pgTAP, migration 0054). The full behaviour is in online_coaching.test.sql.
-- Run: supabase test db   (docs/designs/online_coaching.md C1a)
begin;
create extension if not exists pgtap with schema extensions;

select plan(12);

select ok((select relrowsecurity from pg_class where oid = 'public.coach_join_requests'::regclass), 'RLS is enabled on coach_join_requests');
select is((select count(*)::int from pg_policy where polrelid = 'public.coach_join_requests'::regclass), 0, 'coach_join_requests has no policies');
select ok(not has_table_privilege('anon', 'public.coach_join_requests', 'select,insert,update,delete'), 'anon has no privileges on coach_join_requests');
select ok(not has_table_privilege('authenticated', 'public.coach_join_requests', 'select,insert,update,delete'), 'authenticated has no privileges on coach_join_requests');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.coach_join_requests $$, '42501', null, 'anon cannot read coach_join_requests');
select throws_ok($$ insert into public.coach_join_requests (gym_id, person_id, display_name) values (gen_random_uuid(), gen_random_uuid(), 'x') $$, '42501', null, 'anon cannot insert into coach_join_requests');
select throws_ok($$ update public.coach_join_requests set status = 'accepted' $$, '42501', null, 'anon cannot update coach_join_requests');
select throws_ok($$ delete from public.coach_join_requests $$, '42501', null, 'anon cannot delete from coach_join_requests');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.coach_join_requests $$, '42501', null, 'a signed-in user cannot read coach_join_requests');
select throws_ok($$ insert into public.coach_join_requests (gym_id, person_id, display_name) values (gen_random_uuid(), gen_random_uuid(), 'x') $$, '42501', null, 'a signed-in user cannot insert into coach_join_requests');
select throws_ok($$ update public.coach_join_requests set status = 'accepted' $$, '42501', null, 'a signed-in user cannot update coach_join_requests');
select throws_ok($$ delete from public.coach_join_requests $$, '42501', null, 'a signed-in user cannot delete from coach_join_requests');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
