-- Row Level Security tests for review_sign_in_attempts (pgTAP). The wider
-- review sign-in tests are in review_sign_in_rls.test.sql.
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

select plan(8);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.review_sign_in_attempts'::regclass),
  'RLS is enabled on review_sign_in_attempts'
);
select is((select count(*)::int from pg_policy where polrelid = 'public.review_sign_in_attempts'::regclass), 0, 'it has no policies at all');

insert into public.review_sign_in_attempts (ip_hash, ok) values ('hash-1', false);

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.review_sign_in_attempts $$, '42501', null, 'anon cannot read attempts');
select throws_ok($$ insert into public.review_sign_in_attempts (ip_hash, ok) values ('x', true) $$, '42501', null, 'anon cannot write attempts');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.review_sign_in_attempts $$, '42501', null, 'a signed-in user cannot read attempts');
select throws_ok($$ update public.review_sign_in_attempts set ok = true $$, '42501', null, 'a signed-in user cannot edit attempts');
select throws_ok($$ delete from public.review_sign_in_attempts $$, '42501', null, 'a signed-in user cannot delete attempts');
reset role;
reset request.jwt.claims;

select is((select count(*)::int from information_schema.columns where table_name = 'review_sign_in_attempts' and table_schema = 'public' and column_name ~* 'code|token|secret|email|ip$'), 0, 'no column could hold a code, a token, an email or a plain address');

select * from finish();
rollback;
