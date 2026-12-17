-- RLS and grants of public.push_tokens (pgTAP). The full behaviour is in push_tokens.test.sql.
-- Run: supabase test db   (docs/designs/gym_announcements.md §5 A10)
begin;
create extension if not exists pgtap with schema extensions;

select plan(9);

select ok((select relrowsecurity from pg_class where oid = 'public.push_tokens'::regclass), 'RLS is enabled on push_tokens');
select is((select count(*)::int from pg_policy where polrelid = 'public.push_tokens'::regclass), 0, 'push_tokens has no policies');
select ok(not has_table_privilege('anon', 'public.push_tokens', 'select,insert,update,delete'), 'anon has no privileges on push_tokens');
select ok(not has_table_privilege('authenticated', 'public.push_tokens', 'select,insert,update,delete'), 'authenticated has no privileges on push_tokens');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.push_tokens $$, '42501', null, 'anon cannot read push_tokens');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.push_tokens $$, '42501', null, 'a signed-in user cannot read push_tokens');
select throws_ok($$ delete from public.push_tokens $$, '42501', null, 'a signed-in user cannot delete from push_tokens');
select throws_ok($$ insert into public.push_tokens (person_id, platform, token, lang)
  values (gen_random_uuid(), 'android', 'abcdefghijklmnop', 'en') $$, '42501', null, 'a signed-in user cannot insert into push_tokens');
select throws_ok($$ update public.push_tokens set lang = 'ar' $$, '42501', null, 'a signed-in user cannot update push_tokens');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
