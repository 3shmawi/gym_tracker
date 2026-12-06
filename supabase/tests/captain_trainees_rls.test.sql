-- captain_trainees and set_staff_access: who reads and writes the lists (pgTAP, migration 0028).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym A: owner (01), captain 1 (02: list = trainee 1), captain 2 (08: all trainees),
--          captain 3 (09: list = trainee 2), trainees 03 and 04
--   gym B: owner (05), captain (10), trainee (06)
insert into auth.users (id, is_anonymous) values
  ('a0000000-0000-4000-8000-000000000001', false), ('a0000000-0000-4000-8000-000000000002', false), ('a0000000-0000-4000-8000-000000000008', false), ('a0000000-0000-4000-8000-000000000009', false), ('a0000000-0000-4000-8000-000000000005', false), ('a0000000-0000-4000-8000-000000000010', false),
  ('a0000000-0000-4000-8000-000000000003', true), ('a0000000-0000-4000-8000-000000000004', true), ('a0000000-0000-4000-8000-000000000006', true);
insert into public.gyms (id, name) values ('d0000000-0000-4000-8000-00000000000a', 'Gym A'), ('d0000000-0000-4000-8000-00000000000b', 'Gym B');
insert into public.people (id, auth_user_id, display_name)
select ('c0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('a0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Person ' || n
from unnest(array[1,2,3,4,5,6,8,9,10]) as n;
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000001', 'Owner A', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000002', 'Captain 1', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000008', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000008', 'Captain 2', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000009', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000009', 'Captain 3', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000003', 'Trainee 1', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000004', 'Trainee 2', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000005', 'd0000000-0000-4000-8000-00000000000b', 'c0000000-0000-4000-8000-000000000005', 'Owner B', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000010', 'd0000000-0000-4000-8000-00000000000b', 'c0000000-0000-4000-8000-000000000010', 'Captain B', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000006', 'd0000000-0000-4000-8000-00000000000b', 'c0000000-0000-4000-8000-000000000006', 'Trainee B', 'trainee', 'active', now());
update public.memberships set all_trainees = false where id in ('e0000000-0000-4000-8000-000000000002', 'e0000000-0000-4000-8000-000000000009');
insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values
  ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000002', 'e0000000-0000-4000-8000-000000000003'), ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000009', 'e0000000-0000-4000-8000-000000000004');

select plan(62);

-- Who reads and writes captain_trainees
select is((select relrowsecurity from pg_class where oid = 'public.captain_trainees'::regclass), true, 'RLS is enabled on captain_trainees');
select is((select (select count(*) from pg_policies where schemaname = 'public' and tablename = 'captain_trainees') = 3 and not has_table_privilege('authenticated', 'public.captain_trainees', 'update')), true, 'three policies (owner read, add, remove) and no update grant');
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.captain_trainees $$, '42501', null, 'anon cannot read captain_trainees');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000008', 'e0000000-0000-4000-8000-000000000003') $$, '42501', null, 'anon cannot write captain_trainees');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}';
select is((select count(*)::int from public.captain_trainees), 0, 'a trainee reads no list');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000008', 'e0000000-0000-4000-8000-000000000003') $$, '42501', null, 'a trainee cannot add a list row');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.captain_trainees), 1, 'a captain reads only their own list');
select is((select trainee_membership_id = 'e0000000-0000-4000-8000-000000000003' from public.captain_trainees), true, 'which is trainee 1');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000002', 'e0000000-0000-4000-8000-000000000004') $$, '42501', null, 'a captain cannot add to their own list');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000008', 'e0000000-0000-4000-8000-000000000004') $$, '42501', null, 'nor to another captain''s');
select results_eq($$ with c as (delete from public.captain_trainees returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a captain cannot remove a row');
select throws_ok($$ update public.captain_trainees set trainee_membership_id = 'e0000000-0000-4000-8000-000000000004' $$, '42501', null, 'a captain cannot move a row (no update grant)');
select throws_ok($$ truncate public.captain_trainees $$, '42501', null, 'nobody truncates through the API');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.captain_trainees), 0, 'a captain with all trainees has no list rows');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":true}';
select is((select count(*)::int from public.captain_trainees), 0, 'a captain on an anonymous session reads nothing');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.captain_trainees), 0, 'a captain of another gym reads nothing');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.captain_trainees), 0, 'the owner of another gym reads nothing');
select results_eq($$ with c as (delete from public.captain_trainees returning 1) select count(*)::int from c $$, $$ values (0) $$, 'and removes nothing');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000008', 'e0000000-0000-4000-8000-000000000003') $$, '42501', null, 'and adds nothing to gym A');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":true}';
select is((select count(*)::int from public.captain_trainees), 0, 'an owner on an anonymous session reads nothing');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.captain_trainees), 2, 'the owner reads the gym''s lists');
select lives_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000008', 'e0000000-0000-4000-8000-000000000003') $$, 'the owner adds a row');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000008', 'e0000000-0000-4000-8000-000000000006') $$, '23503', null, 'but a trainee of another gym is refused (composite key)');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000008', 'e0000000-0000-4000-8000-000000000002') $$, '23514', null, 'and a captain as the trainee');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000003', 'e0000000-0000-4000-8000-000000000004') $$, '23514', null, 'and a trainee as the captain');
select results_eq($$ with c as (delete from public.captain_trainees where captain_membership_id = 'e0000000-0000-4000-8000-000000000008' returning 1) select count(*)::int from c $$, $$ values (1) $$, 'the owner removes a row');
reset role;
reset request.jwt.claims;

-- set_staff_access
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view','members_plans']::text[], false, array['e0000000-0000-4000-8000-000000000003','e0000000-0000-4000-8000-000000000004']::uuid[]) $$, 'the owner sets permissions and a list');
select is((select staff_permissions = array['members_view','members_plans'] and not all_trainees from public.memberships where id = 'e0000000-0000-4000-8000-000000000008'), true, 'the captain row holds them');
select is((select array_agg(trainee_membership_id::text order by trainee_membership_id::text) = array['e0000000-0000-4000-8000-000000000003','e0000000-0000-4000-8000-000000000004'] from public.captain_trainees where captain_membership_id = 'e0000000-0000-4000-8000-000000000008'), true, 'and the list');
select lives_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_manage','members_view','members_view']::text[], false, array['e0000000-0000-4000-8000-000000000004','e0000000-0000-4000-8000-000000000004']::uuid[]) $$, 'duplicates in either array are tolerated');
select is((select staff_permissions = array['members_view','members_manage'] from public.memberships where id = 'e0000000-0000-4000-8000-000000000008'), true, 'permissions are stored once, in a fixed order');
select is((select array_agg(trainee_membership_id::text) = array['e0000000-0000-4000-8000-000000000004'] from public.captain_trainees where captain_membership_id = 'e0000000-0000-4000-8000-000000000008'), true, 'the list is replaced, not merged');
select lives_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['templates_exercises']::text[], true, array['e0000000-0000-4000-8000-000000000003']::uuid[]) $$, 'all trainees');
select is((select all_trainees and staff_permissions = array['templates_exercises'] from public.memberships where id = 'e0000000-0000-4000-8000-000000000008'), true, 'is stored');
select is((select count(*)::int from public.captain_trainees where captain_membership_id = 'e0000000-0000-4000-8000-000000000008'), 0, 'and clears the list');
select lives_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', '{}'::text[], true, null) $$, 'no permission at all is a valid answer');
select is((select staff_permissions = '{}' from public.memberships where id = 'e0000000-0000-4000-8000-000000000008'), true, 'stored as an empty array');
select lives_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['templates_exercises','members_view','members_plans','members_manage']::text[], false, '{}'::uuid[]) $$, 'an empty list is valid');
select is((select count(*)::int from public.captain_trainees where captain_membership_id = 'e0000000-0000-4000-8000-000000000008'), 0, 'a captain with an empty list sees nobody');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_plans']::text[], true, null) $$, '22023', 'invalid_permissions', 'members_plans needs members_view');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_manage','templates_exercises']::text[], true, null) $$, '22023', 'invalid_permissions', 'members_manage needs members_view');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['bogus']::text[], true, null) $$, '22023', 'invalid_permissions', 'an unknown permission is refused');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', null, true, null) $$, '22023', 'invalid_permissions', 'null permissions are refused');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view', null]::text[], true, null) $$, '22023', 'invalid_permissions', 'a null entry is refused');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view']::text[], null, null) $$, '22023', 'invalid_permissions', 'a null scope flag is refused');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view']::text[], false, null) $$, '22023', 'invalid_trainees', 'a list is required when not all trainees');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view']::text[], false, array['e0000000-0000-4000-8000-000000000006']::uuid[]) $$, '22023', 'invalid_trainees', 'a trainee of another gym is refused');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view']::text[], false, array['e0000000-0000-4000-8000-000000000002']::uuid[]) $$, '22023', 'invalid_trainees', 'a captain in the list is refused');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view']::text[], false, array['e0000000-0000-4000-8000-000000000003', null]::uuid[]) $$, '22023', 'invalid_trainees', 'a null id is refused');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000003', array['members_view']::text[], true, null) $$, '22023', 'invalid_membership', 'only a captain row takes permissions');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000001', array['members_view']::text[], true, null) $$, '22023', 'invalid_membership', 'not the owner row either');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000010', array['members_view']::text[], true, null) $$, '42501', null, 'not a captain of another gym');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-0000000000ff', array['members_view']::text[], true, null) $$, '42501', null, 'an unknown id looks like a forbidden one');
select is((select staff_permissions = array['templates_exercises','members_view','members_plans','members_manage'] from public.memberships where id = 'e0000000-0000-4000-8000-000000000008'), true, 'refused calls changed nothing');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view']::text[], true, null) $$, '42501', null, 'a captain cannot set another captain''s access');
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000002', array['members_view']::text[], true, null) $$, '42501', null, 'nor their own');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}';
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view']::text[], true, null) $$, '42501', null, 'a trainee cannot');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":true}';
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view']::text[], true, null) $$, '42501', null, 'an owner on an anonymous session cannot');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view']::text[], true, null) $$, '42501', null, 'the owner of another gym cannot');
reset role;
reset request.jwt.claims;

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000008', array['members_view']::text[], true, null) $$, '42501', null, 'anon cannot');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.set_staff_access('e0000000-0000-4000-8000-000000000002', array['members_view']::text[], false, array['e0000000-0000-4000-8000-000000000004']::uuid[]) $$, 'the owner moves captain 1 to trainee 2');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select array_agg(id::text) = array['e0000000-0000-4000-8000-000000000004'] from public.memberships where role = 'trainee'), true, 'captain 1 now sees trainee 2 and not trainee 1');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
