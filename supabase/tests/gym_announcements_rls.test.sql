-- RLS and grants of public.gym_announcements (pgTAP). The full behaviour is in gym_announcements.test.sql.
-- Run: supabase test db   (docs/designs/gym_announcements.md §6.1)
begin;
create extension if not exists pgtap with schema extensions;

select plan(7);

select ok((select relrowsecurity from pg_class where oid = 'public.gym_announcements'::regclass), 'RLS is enabled on gym_announcements');
select is((select count(*)::int from pg_policy where polrelid = 'public.gym_announcements'::regclass), 0, 'gym_announcements has no policies');
select ok(not has_table_privilege('anon', 'public.gym_announcements', 'select,insert,update,delete'), 'anon has no privileges on gym_announcements');
select ok(not has_table_privilege('authenticated', 'public.gym_announcements', 'select,insert,update,delete'), 'authenticated has no privileges on gym_announcements');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.gym_announcements $$, '42501', null, 'anon cannot read gym_announcements');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.gym_announcements $$, '42501', null, 'a signed-in user cannot read gym_announcements');
select throws_ok($$ delete from public.gym_announcements $$, '42501', null, 'a signed-in user cannot delete from gym_announcements');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
