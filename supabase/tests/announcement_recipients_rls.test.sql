-- RLS and grants of public.announcement_recipients (pgTAP). The full behaviour is in gym_announcements.test.sql.
-- Run: supabase test db   (docs/designs/gym_announcements.md §6.1)
begin;
create extension if not exists pgtap with schema extensions;

select plan(7);

select ok((select relrowsecurity from pg_class where oid = 'public.announcement_recipients'::regclass), 'RLS is enabled on announcement_recipients');
select is((select count(*)::int from pg_policy where polrelid = 'public.announcement_recipients'::regclass), 0, 'announcement_recipients has no policies');
select ok(not has_table_privilege('anon', 'public.announcement_recipients', 'select,insert,update,delete'), 'anon has no privileges on announcement_recipients');
select ok(not has_table_privilege('authenticated', 'public.announcement_recipients', 'select,insert,update,delete'), 'authenticated has no privileges on announcement_recipients');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.announcement_recipients $$, '42501', null, 'anon cannot read announcement_recipients');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.announcement_recipients $$, '42501', null, 'a signed-in user cannot read announcement_recipients');
select throws_ok($$ delete from public.announcement_recipients $$, '42501', null, 'a signed-in user cannot delete from announcement_recipients');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
