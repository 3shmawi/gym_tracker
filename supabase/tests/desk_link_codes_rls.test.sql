-- Row Level Security tests for desk_link_codes (pgTAP). The behaviour is tested in
-- gym_card_links.test.sql. Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

select plan(8);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.desk_link_codes'::regclass),
  'RLS is enabled on desk_link_codes'
);
select is((select count(*)::int from pg_policy where polrelid = 'public.desk_link_codes'::regclass), 0, 'it has no policies at all');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.desk_link_codes $$, '42501', null, 'anon cannot read');
select throws_ok($$ insert into public.desk_link_codes (gym_id, customer_id, code_hash) values (gen_random_uuid(), gen_random_uuid(), '\x00') $$, '42501', null, 'anon cannot write');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.desk_link_codes $$, '42501', null, 'a signed-in user cannot read');
select throws_ok($$ insert into public.desk_link_codes (gym_id, customer_id, code_hash) values (gen_random_uuid(), gen_random_uuid(), '\x00') $$, '42501', null, 'a signed-in user cannot write');
select throws_ok($$ delete from public.desk_link_codes $$, '42501', null, 'a signed-in user cannot delete');
reset role;
reset request.jwt.claims;

select is((select count(*)::int from information_schema.role_table_grants where table_schema = 'public' and table_name = 'desk_link_codes' and grantee in ('anon', 'authenticated')), 0, 'no grant to anon or authenticated');

select * from finish();
rollback;
