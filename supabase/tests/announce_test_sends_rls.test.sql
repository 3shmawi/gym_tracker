-- announce_test_sends (migration 0051): the log of the owner's test sends.
-- RLS on, no policies, no privileges for anon and authenticated; only the
-- definer function public.announce_test_tokens writes it.
begin;
create extension if not exists pgtap with schema extensions;

select plan(8);

select ok((select relrowsecurity from pg_class where oid = 'public.announce_test_sends'::regclass), 'RLS is enabled on announce_test_sends');
select is((select count(*)::int from pg_policy where polrelid = 'public.announce_test_sends'::regclass), 0, 'announce_test_sends has no policies');
select ok(not has_table_privilege('anon', 'public.announce_test_sends', 'select,insert,update,delete'), 'anon has no privileges on announce_test_sends');
select ok(not has_table_privilege('authenticated', 'public.announce_test_sends', 'select,insert,update,delete'), 'authenticated has no privileges on announce_test_sends');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.announce_test_sends $$, '42501', null, 'anon cannot read announce_test_sends');
select throws_ok($$ insert into public.announce_test_sends (person_id, gym_id) values (gen_random_uuid(), gen_random_uuid()) $$, '42501', null, 'anon cannot write announce_test_sends');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.announce_test_sends $$, '42501', null, 'a signed-in user cannot read announce_test_sends');
select throws_ok($$ delete from public.announce_test_sends $$, '42501', null, 'a signed-in user cannot delete from announce_test_sends');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
