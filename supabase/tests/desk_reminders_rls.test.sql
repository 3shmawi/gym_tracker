-- RLS and grants of public.desk_reminders (pgTAP). The behaviour of a
-- `reminders` tx is in gym_desk.test.sql.
-- Run: supabase test db   (docs/designs/renewals_followup.md 6.3)
begin;
create extension if not exists pgtap with schema extensions;

select plan(10);

select ok((select relrowsecurity from pg_class where oid = 'public.desk_reminders'::regclass), 'RLS is enabled on desk_reminders');
select is((select count(*)::int from pg_policy where polrelid = 'public.desk_reminders'::regclass), 0, 'desk_reminders has no policies');
select ok(not has_table_privilege('anon', 'public.desk_reminders', 'select,insert,update,delete'), 'anon has no privileges on desk_reminders');
select ok(not has_table_privilege('authenticated', 'public.desk_reminders', 'select,insert,update,delete'), 'authenticated has no privileges on desk_reminders');
select ok(exists (select 1 from private.desk_tables() where name = 'reminders' and not mutable and ord = 4), 'reminders is in the mirror list: append-only, ord 4');
select is(
  (select count(*)::int from pg_indexes where schemaname = 'public' and tablename = 'desk_reminders'
     and indexname in ('desk_reminders_seq_idx', 'desk_reminders_customer_idx')),
  2, 'the sequence and the (gym_id, customer_id, list) indexes exist');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.desk_reminders $$, '42501', null, 'anon cannot read desk_reminders');
select throws_ok($$ insert into public.desk_reminders (id) values ('x') $$, '42501', null, 'anon cannot write desk_reminders');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.desk_reminders $$, '42501', null, 'a signed-in user cannot read desk_reminders');
select throws_ok($$ delete from public.desk_reminders $$, '42501', null, 'a signed-in user cannot delete from desk_reminders');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
