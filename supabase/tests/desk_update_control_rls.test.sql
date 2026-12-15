-- RLS and grants of public.desk_update_control (pgTAP): the kill switch can
-- only be changed by the service role (the desk-control workflow).
-- Run: supabase test db   (docs/designs/desk_releases.md 6.6)
begin;
create extension if not exists pgtap with schema extensions;

select plan(11);

select ok((select relrowsecurity from pg_class where oid = 'public.desk_update_control'::regclass), 'RLS is enabled on desk_update_control');
select is((select count(*)::int from pg_policy where polrelid = 'public.desk_update_control'::regclass), 0, 'desk_update_control has no policies');
select ok(not has_table_privilege('anon', 'public.desk_update_control', 'select,insert,update,delete'), 'anon has no privileges on desk_update_control');
select ok(not has_table_privilege('authenticated', 'public.desk_update_control', 'select,insert,update,delete'), 'authenticated has no privileges on desk_update_control');
select is((select count(*)::int from public.desk_update_control), 1, 'the migration inserts the one control row');
select is((select paused from public.desk_update_control), false, 'updates are not paused by default');
select throws_ok($$ insert into public.desk_update_control (id) values (false) $$, '23514', null, 'only the one row (id = true) can exist');
select throws_ok($$ update public.desk_update_control set reason = repeat('x', 201) $$, '23514', null, 'a reason over 200 characters is refused');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.desk_update_control $$, '42501', null, 'anon cannot read desk_update_control');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.desk_update_control $$, '42501', null, 'a signed-in user cannot read desk_update_control');
select throws_ok($$ update public.desk_update_control set paused = true $$, '42501', null, 'a signed-in user cannot pause updates');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
