-- RLS and grants of public.desk_sale_lines (pgTAP). The full behaviour is in gym_desk.test.sql.
-- Run: supabase test db   (docs/designs/gym_desk.md §6.4)
begin;
create extension if not exists pgtap with schema extensions;

select plan(7);

select ok((select relrowsecurity from pg_class where oid = 'public.desk_sale_lines'::regclass), 'RLS is enabled on desk_sale_lines');
select is((select count(*)::int from pg_policy where polrelid = 'public.desk_sale_lines'::regclass), 0, 'desk_sale_lines has no policies');
select ok(not has_table_privilege('anon', 'public.desk_sale_lines', 'select,insert,update,delete'), 'anon has no privileges on desk_sale_lines');
select ok(not has_table_privilege('authenticated', 'public.desk_sale_lines', 'select,insert,update,delete'), 'authenticated has no privileges on desk_sale_lines');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.desk_sale_lines $$, '42501', null, 'anon cannot read desk_sale_lines');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.desk_sale_lines $$, '42501', null, 'a signed-in user cannot read desk_sale_lines');
select throws_ok($$ delete from public.desk_sale_lines $$, '42501', null, 'a signed-in user cannot delete from desk_sale_lines');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
