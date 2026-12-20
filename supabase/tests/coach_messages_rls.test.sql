-- RLS and grants of public.coach_messages (pgTAP, migration 0060). The behaviour is in coach_messages.test.sql.
-- Run: supabase test db   (docs/designs/online_coaching.md C3a)
begin;
create extension if not exists pgtap with schema extensions;

insert into auth.users (id, is_anonymous) values ('a9600000-0000-4000-8000-000000000001', false);
insert into public.people (id, auth_user_id, display_name)
values ('c9600000-0000-4000-8000-000000000001', 'a9600000-0000-4000-8000-000000000001', 'Person 1');

create function pg_temp.as_role(p_role text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a9600000-0000-4000-8000-000000000001', 'role', p_role, 'is_anonymous', false)::text, true);
  execute 'set local role ' || p_role;
end;
$$;
grant execute on function pg_temp.as_role(text) to public;

select plan(13);

select is((select relrowsecurity from pg_class where oid = 'public.coach_messages'::regclass), true, 'RLS is enabled on coach_messages');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'coach_messages'), 0, 'no policy: every read and write goes through the functions');
select is((select has_table_privilege('anon', 'public.coach_messages', 'select') or has_table_privilege('anon', 'public.coach_messages', 'insert') or has_table_privilege('anon', 'public.coach_messages', 'update') or has_table_privilege('anon', 'public.coach_messages', 'delete')), false, 'anon has no table privilege');
select is((select has_table_privilege('authenticated', 'public.coach_messages', 'select') or has_table_privilege('authenticated', 'public.coach_messages', 'insert') or has_table_privilege('authenticated', 'public.coach_messages', 'update') or has_table_privilege('authenticated', 'public.coach_messages', 'delete')), false, 'authenticated has no table privilege');

select pg_temp.as_role('anon');
select throws_ok($$ select count(*) from public.coach_messages $$, '42501', null, 'anon cannot select');
select throws_ok($$ insert into public.coach_messages (gym_id, membership_id, sender, client_id, body) values (gen_random_uuid(), gen_random_uuid(), 'coach', gen_random_uuid(), 'x') $$, '42501', null, 'anon cannot insert');
select throws_ok($$ update public.coach_messages set body = 'x' $$, '42501', null, 'anon cannot update');
select throws_ok($$ delete from public.coach_messages $$, '42501', null, 'anon cannot delete');
reset role;

select pg_temp.as_role('authenticated');
select throws_ok($$ select count(*) from public.coach_messages $$, '42501', null, 'authenticated cannot select');
select throws_ok($$ insert into public.coach_messages (gym_id, membership_id, sender, client_id, body) values (gen_random_uuid(), gen_random_uuid(), 'coach', gen_random_uuid(), 'x') $$, '42501', null, 'authenticated cannot insert');
select throws_ok($$ update public.coach_messages set body = 'x' $$, '42501', null, 'authenticated cannot update');
select throws_ok($$ delete from public.coach_messages $$, '42501', null, 'authenticated cannot delete');
reset role;

select is((select count(*)::int from information_schema.role_table_grants where table_schema = 'public' and table_name = 'coach_messages' and grantee in ('anon', 'authenticated', 'PUBLIC')), 0, 'no grant row for anon, authenticated or PUBLIC');

select * from finish();
rollback;
