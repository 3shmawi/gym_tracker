-- Row Level Security tests for desk_customer_links (pgTAP). The behaviour (who sees which
-- row) is tested in gym_card_links.test.sql.
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

select plan(8);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.desk_customer_links'::regclass),
  'RLS is enabled on desk_customer_links'
);
select is((select count(*)::int from pg_policy where polrelid = 'public.desk_customer_links'::regclass), 1, 'it has exactly one policy (read)');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.desk_customer_links $$, '42501', null, 'anon cannot read');
select throws_ok($$ insert into public.desk_customer_links (gym_id, customer_id, membership_id) values (gen_random_uuid(), gen_random_uuid(), gen_random_uuid()) $$, '42501', null, 'anon cannot write');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select * from public.desk_customer_links $$, 'a signed-in user may read (the policy filters the rows)');
select throws_ok($$ insert into public.desk_customer_links (gym_id, customer_id, membership_id) values (gen_random_uuid(), gen_random_uuid(), gen_random_uuid()) $$, '42501', null, 'a signed-in user cannot insert');
select throws_ok($$ update public.desk_customer_links set id = id $$, '42501', null, 'a signed-in user cannot update');
select throws_ok($$ delete from public.desk_customer_links $$, '42501', null, 'a signed-in user cannot delete');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
