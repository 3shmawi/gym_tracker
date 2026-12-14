-- Row Level Security tests for checkin_requests (pgTAP). The behaviour (who sees which
-- row) is tested in gym_card_links.test.sql.
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

select plan(8);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.checkin_requests'::regclass),
  'RLS is enabled on checkin_requests'
);
select is((select count(*)::int from pg_policy where polrelid = 'public.checkin_requests'::regclass), 1, 'it has exactly one policy (read)');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.checkin_requests $$, '42501', null, 'anon cannot read');
select throws_ok($$ insert into public.checkin_requests (gym_id, customer_id, membership_id, at, business_date, hint) values (gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), now(), '2026-12-14', 'none') $$, '42501', null, 'anon cannot write');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select * from public.checkin_requests $$, 'a signed-in user may read (the policy filters the rows)');
select throws_ok($$ insert into public.checkin_requests (gym_id, customer_id, membership_id, at, business_date, hint) values (gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), now(), '2026-12-14', 'none') $$, '42501', null, 'a signed-in user cannot insert');
select throws_ok($$ update public.checkin_requests set id = id $$, '42501', null, 'a signed-in user cannot update');
select throws_ok($$ delete from public.checkin_requests $$, '42501', null, 'a signed-in user cannot delete');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
