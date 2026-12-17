-- RLS and grants of public.gym_pay_options (pgTAP). The full behaviour is in gym_pay_options.test.sql.
-- Run: supabase test db   (docs/designs/member_requests.md R2)
begin;
create extension if not exists pgtap with schema extensions;

select plan(9);

select ok((select relrowsecurity from pg_class where oid = 'public.gym_pay_options'::regclass), 'RLS is enabled on gym_pay_options');
select is((select count(*)::int from pg_policy where polrelid = 'public.gym_pay_options'::regclass), 0, 'gym_pay_options has no policies');
select ok(not has_table_privilege('anon', 'public.gym_pay_options', 'select,insert,update,delete'), 'anon has no privileges on gym_pay_options');
select ok(not has_table_privilege('authenticated', 'public.gym_pay_options', 'select,insert,update,delete'), 'authenticated has no privileges on gym_pay_options');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.gym_pay_options $$, '42501', null, 'anon cannot read gym_pay_options');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.gym_pay_options $$, '42501', null, 'a signed-in user cannot read gym_pay_options');
select throws_ok($$ delete from public.gym_pay_options $$, '42501', null, 'a signed-in user cannot delete from gym_pay_options');
select throws_ok($$ insert into public.gym_pay_options (gym_id, wallet) values (gen_random_uuid(), '01012345678') $$, '42501', null, 'a signed-in user cannot insert into gym_pay_options');
select throws_ok($$ update public.gym_pay_options set renew_enabled = true $$, '42501', null, 'a signed-in user cannot update gym_pay_options');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
