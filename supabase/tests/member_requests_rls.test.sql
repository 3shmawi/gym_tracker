-- RLS and grants of public.member_requests (pgTAP). The full behaviour is in member_requests.test.sql.
-- Run: supabase test db   (docs/designs/member_requests.md R1)
begin;
create extension if not exists pgtap with schema extensions;

select plan(12);

select ok((select relrowsecurity from pg_class where oid = 'public.member_requests'::regclass), 'RLS is enabled on member_requests');
select is((select count(*)::int from pg_policy where polrelid = 'public.member_requests'::regclass), 0, 'member_requests has no policies');
select ok(not has_table_privilege('anon', 'public.member_requests', 'select,insert,update,delete'), 'anon has no privileges on member_requests');
select ok(not has_table_privilege('authenticated', 'public.member_requests', 'select,insert,update,delete'), 'authenticated has no privileges on member_requests');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.member_requests $$, '42501', null, 'anon cannot read member_requests');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.member_requests $$, '42501', null, 'a signed-in user cannot read member_requests');
select throws_ok($$ delete from public.member_requests $$, '42501', null, 'a signed-in user cannot delete from member_requests');
select throws_ok($$ insert into public.member_requests (gym_id, customer_id, membership_id, person_id, kind, subscription_id)
  values (gen_random_uuid(), 'c', gen_random_uuid(), gen_random_uuid(), 'freeze', 's') $$, '42501', null, 'a signed-in user cannot insert into member_requests');
select throws_ok($$ update public.member_requests set status = 'accepted' $$, '42501', null, 'a signed-in user cannot update member_requests');
reset role;
reset request.jwt.claims;

set local role service_role;
select lives_ok($$ select count(*) from public.member_requests $$, 'the service role keeps its own access (BYPASSRLS)');
reset role;

select is((select count(*)::int from pg_trigger where tgrelid = 'public.member_requests'::regclass and not tgisinternal), 3, 'two server_seq triggers (insert, and update of desk-visible columns) and the real-time signal (0052)');
select is((select count(*)::int from pg_indexes where tablename = 'member_requests' and schemaname = 'public'), 6, 'the primary key and five indexes');

select * from finish();
rollback;
