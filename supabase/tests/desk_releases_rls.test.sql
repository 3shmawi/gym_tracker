-- RLS, grants and checks of public.desk_releases (pgTAP): only the service
-- role may touch it, and a row can only point to this repo's release asset of
-- its own version. Feed behaviour: supabase/functions/desk_api (Deno tests).
-- Run: supabase test db   (docs/designs/desk_releases.md 6.6)
begin;
create extension if not exists pgtap with schema extensions;

select plan(19);

select ok((select relrowsecurity from pg_class where oid = 'public.desk_releases'::regclass), 'RLS is enabled on desk_releases');
select is((select count(*)::int from pg_policy where polrelid = 'public.desk_releases'::regclass), 0, 'desk_releases has no policies');
select ok(not has_table_privilege('anon', 'public.desk_releases', 'select,insert,update,delete'), 'anon has no privileges on desk_releases');
select ok(not has_table_privilege('authenticated', 'public.desk_releases', 'select,insert,update,delete'), 'authenticated has no privileges on desk_releases');

-- The checks (as the superuser, which is not stopped by RLS).
insert into public.desk_releases (version, url, signature, sha256, min_binary)
values ('9.0.0', 'https://github.com/3shmawi/gym_tracker/releases/download/desk-v9.0.0/azm-desk_9.0.0_x64-setup.exe',
        repeat('s', 120), repeat('a', 64), '0.1.0');
select is((select blocked from public.desk_releases where version = '9.0.0'), false, 'a good row is stored, not blocked');
select is((select rollback_to from public.desk_releases where version = '9.0.0'), null, 'a new row has no rollback_to');

select throws_ok(
  $$ insert into public.desk_releases (version, url, signature, sha256, min_binary)
     values ('9.0.1', 'https://github.com/3shmawi/gym_tracker/releases/download/desk-v9.0.0/azm-desk_9.0.0_x64-setup.exe',
             repeat('s', 120), repeat('a', 64), '0.1.0') $$,
  '23514', null, 'a url of another version is refused');
select throws_ok(
  $$ insert into public.desk_releases (version, url, signature, sha256, min_binary)
     values ('9.0.2', 'https://github.com/evil/gym_tracker/releases/download/desk-v9.0.2/azm-desk_9.0.2_x64-setup.exe',
             repeat('s', 120), repeat('a', 64), '0.1.0') $$,
  '23514', null, 'a url of another repository is refused');
select throws_ok(
  $$ insert into public.desk_releases (version, url, signature, sha256, min_binary)
     values ('9.0.3', 'http://github.com/3shmawi/gym_tracker/releases/download/desk-v9.0.3/azm-desk_9.0.3_x64-setup.exe',
             repeat('s', 120), repeat('a', 64), '0.1.0') $$,
  '23514', null, 'a plain http url is refused');
select throws_ok(
  $$ insert into public.desk_releases (version, url, signature, sha256, min_binary)
     values ('9.0.4', 'https://github.com/3shmawi/gym_tracker/releases/download/desk-v9.0.4/azm-desk_9.0.4_x64-setup.exe',
             'short', repeat('a', 64), '0.1.0') $$,
  '23514', null, 'a signature that is too short is refused');
select throws_ok(
  $$ insert into public.desk_releases (version, url, signature, sha256, min_binary)
     values ('9.0.5', 'https://github.com/3shmawi/gym_tracker/releases/download/desk-v9.0.5/azm-desk_9.0.5_x64-setup.exe',
             repeat('s', 120), 'XYZ', '0.1.0') $$,
  '23514', null, 'a sha256 that is not 64 hex digits is refused');
select throws_ok(
  $$ insert into public.desk_releases (version, url, signature, sha256, min_binary)
     values ('9.0', 'https://github.com/3shmawi/gym_tracker/releases/download/desk-v9.0/azm-desk_9.0_x64-setup.exe',
             repeat('s', 120), repeat('a', 64), '0.1.0') $$,
  '23514', null, 'a version that is not X.Y.Z is refused');
select throws_ok(
  $$ update public.desk_releases set rollback_to = '9.0.0' where version = '9.0.0' $$,
  '23514', null, 'rollback_to needs the release to be blocked');
select throws_ok(
  $$ update public.desk_releases set blocked = true, rollback_to = '1.2.3' where version = '9.0.0' $$,
  '23503', null, 'rollback_to must name an existing release');
select lives_ok(
  $$ update public.desk_releases set blocked = true, blocked_reason = 'bad build', rollback_to = '9.0.0' where version = '9.0.0' $$,
  'a blocked release may name a rollback_to');
select throws_ok(
  $$ update public.desk_releases set blocked_reason = repeat('x', 201) where version = '9.0.0' $$,
  '23514', null, 'a blocked_reason over 200 characters is refused');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.desk_releases $$, '42501', null, 'anon cannot read desk_releases');
select throws_ok($$ insert into public.desk_releases (version) values ('9.9.9') $$, '42501', null, 'anon cannot write desk_releases');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ update public.desk_releases set blocked = false $$, '42501', null, 'a signed-in user cannot update desk_releases');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
