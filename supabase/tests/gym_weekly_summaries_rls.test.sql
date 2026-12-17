-- RLS and grants of public.gym_weekly_summaries (pgTAP). The full behaviour is in weekly_summary.test.sql.
-- Run: supabase test db   (docs/designs/retention_insights.md §6.2)
begin;
create extension if not exists pgtap with schema extensions;

select plan(7);

select ok((select relrowsecurity from pg_class where oid = 'public.gym_weekly_summaries'::regclass), 'RLS is enabled on gym_weekly_summaries');
select is((select count(*)::int from pg_policy where polrelid = 'public.gym_weekly_summaries'::regclass), 0, 'gym_weekly_summaries has no policies');
select ok(not has_table_privilege('anon', 'public.gym_weekly_summaries', 'select,insert,update,delete'), 'anon has no privileges on gym_weekly_summaries');
select ok(not has_table_privilege('authenticated', 'public.gym_weekly_summaries', 'select,insert,update,delete'), 'authenticated has no privileges on gym_weekly_summaries');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.gym_weekly_summaries $$, '42501', null, 'anon cannot read gym_weekly_summaries');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.gym_weekly_summaries $$, '42501', null, 'a signed-in user cannot read gym_weekly_summaries');
select throws_ok($$ delete from public.gym_weekly_summaries $$, '42501', null, 'a signed-in user cannot delete from gym_weekly_summaries');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
