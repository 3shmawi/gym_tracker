-- Captain permissions and trainee scope (pgTAP, migration 0028; design docs/designs/gym_staff_roles.md).
-- Run: supabase test db   (pgTAP; docs/security.md)
--
-- Matrix: each permission x {without it, with it, with it but the trainee is out of the
-- captain's scope} x every re-pointed row of the design's table, plus the role
-- transitions, the helpers and "nothing still uses i_manage".
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym A: owner (01), captains: full (02: all four, all trainees), none (08: no permission),
--          templates (09), view (10: view, trainees 03+14 only), plans (11: view+plans, trainee 03),
--          manage (12: view+manage, trainee 03), spare (15: none, trainee 03);
--          trainees 03 (T1), 04 (T2), 13 (T3: has an email), 14 (S), 16 (E), pending 07 (P)
--   gym B: owner (05), trainee (06)
-- auth users a0..0NN, people c0..0NN, memberships e0..0NN, gyms d0..0a / d0..0b.
insert into auth.users (id, is_anonymous, email) values
  ('a0000000-0000-4000-8000-000000000001', false, null), ('a0000000-0000-4000-8000-000000000002', false, null), ('a0000000-0000-4000-8000-000000000008', false, null), ('a0000000-0000-4000-8000-000000000009', false, null),
  ('a0000000-0000-4000-8000-000000000010', false, null), ('a0000000-0000-4000-8000-000000000011', false, null), ('a0000000-0000-4000-8000-000000000012', false, null), ('a0000000-0000-4000-8000-000000000015', false, null),
  ('a0000000-0000-4000-8000-000000000005', false, null), ('a0000000-0000-4000-8000-000000000013', false, 't3@example.com'),
  ('a0000000-0000-4000-8000-000000000003', true, null), ('a0000000-0000-4000-8000-000000000004', true, null), ('a0000000-0000-4000-8000-000000000006', true, null), ('a0000000-0000-4000-8000-000000000014', true, null), ('a0000000-0000-4000-8000-000000000016', true, null);

insert into public.gyms (id, name) values ('d0000000-0000-4000-8000-00000000000a', 'Gym A'), ('d0000000-0000-4000-8000-00000000000b', 'Gym B');

insert into public.people (id, auth_user_id, display_name)
select ('c0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('a0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Person ' || n
from unnest(array[1,2,3,4,5,6,8,9,10,11,12,13,14,15,16]) as n;

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000001', 'Owner A', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000002', 'Captain Full', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000008', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000008', 'Captain None', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000009', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000009', 'Captain Tpl', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000010', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000010', 'Captain View', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000011', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000011', 'Captain Plans', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000012', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000012', 'Captain Manage', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000015', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000015', 'Captain Spare', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000003', 'Trainee 1', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000004', 'Trainee 2', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000013', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000013', 'Trainee 3', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000014', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000014', 'Trainee S', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000016', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000016', 'Trainee E', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000005', 'd0000000-0000-4000-8000-00000000000b', 'c0000000-0000-4000-8000-000000000005', 'Owner B', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000006', 'd0000000-0000-4000-8000-00000000000b', 'c0000000-0000-4000-8000-000000000006', 'Trainee B', 'trainee', 'active', now());
insert into public.memberships (id, gym_id, display_name, role, status) values
  ('e0000000-0000-4000-8000-000000000007', 'd0000000-0000-4000-8000-00000000000a', 'Pending Trainee', 'trainee', 'pending');

-- Permissions and scopes (the owner does this through set_staff_access in the app).
update public.memberships set staff_permissions = '{}' where id in ('e0000000-0000-4000-8000-000000000008', 'e0000000-0000-4000-8000-000000000015');
update public.memberships set staff_permissions = array['templates_exercises'] where id = 'e0000000-0000-4000-8000-000000000009';
update public.memberships set staff_permissions = array['members_view'], all_trainees = false where id = 'e0000000-0000-4000-8000-000000000010';
update public.memberships set staff_permissions = array['members_view','members_plans'], all_trainees = false where id = 'e0000000-0000-4000-8000-000000000011';
update public.memberships set staff_permissions = array['members_view','members_manage'], all_trainees = false where id = 'e0000000-0000-4000-8000-000000000012';
update public.memberships set all_trainees = false where id in ('e0000000-0000-4000-8000-000000000015');
insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values
  ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000010', 'e0000000-0000-4000-8000-000000000003'), ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000010', 'e0000000-0000-4000-8000-000000000014'),
  ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000011', 'e0000000-0000-4000-8000-000000000003'), ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000012', 'e0000000-0000-4000-8000-000000000003'), ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000015', 'e0000000-0000-4000-8000-000000000003');

insert into public.plans (membership_id, body, version, updated_by) values
  ('e0000000-0000-4000-8000-000000000003', '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"flat_db_press","name":{"ar":"a","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false},{"id":"ex-abc12","name":{"ar":"تمرين","en":"Mine"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb, 1, 'e0000000-0000-4000-8000-000000000002'),
  ('e0000000-0000-4000-8000-000000000004', '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"ex-abc12","name":{"ar":"تمرين","en":"Mine"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false},{"id":"ex-zz9","name":{"ar":"ب","en":"Other"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb, 1, 'e0000000-0000-4000-8000-000000000002'),
  ('e0000000-0000-4000-8000-000000000006', '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"flat_db_press","name":{"ar":"a","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb, 1, 'e0000000-0000-4000-8000-000000000005');
insert into public.workout_sessions (id, client_id, person_id, gym_id, membership_id, day_id, finished_at, sets) values
  ('f1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000003', 'day-1', '2026-10-01T10:00:00Z', '[{"exercise": "flat_db_press", "weight": 60, "reps": 10}]'::jsonb),
  ('f1000000-0000-4000-8000-000000000002', 'f1000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000004', 'day-1', '2026-10-01T10:00:00Z', '[{"exercise": "flat_db_press", "weight": 60, "reps": 10}]'::jsonb),
  ('f1000000-0000-4000-8000-000000000003', 'f1000000-0000-4000-8000-000000000003', 'c0000000-0000-4000-8000-000000000006', 'd0000000-0000-4000-8000-00000000000b', 'e0000000-0000-4000-8000-000000000006', 'day-1', '2026-10-01T10:00:00Z', '[{"exercise": "flat_db_press", "weight": 60, "reps": 10}]'::jsonb);

create temp table fx as select
  '{"days":[{"id":"day-1","name":{"ar":"صدر","en":"Chest"},"exercises":[{"id":"flat_db_press","name":{"ar":"دفع","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb as body,
  '{"ar":"دفع وسحب","en":"Push / Pull"}'::jsonb as name;
grant select on fx to authenticated, anon;
insert into public.plan_templates (id, gym_id, name, body) values
  ('f0000000-0000-4000-8000-00000000000a', 'd0000000-0000-4000-8000-00000000000a', (select name from fx), (select body from fx)),
  ('f0000000-0000-4000-8000-00000000000b', 'd0000000-0000-4000-8000-00000000000b', (select name from fx), (select body from fx));

insert into public.invites (id, gym_id, membership_id, kind, code_hmac, expires_at) values
  ('f3000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000007', 'join', private.hash_invite_code('AAAAAA'), now() + interval '3 days'),
  ('f3000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000003', 'recover', private.hash_invite_code('BBBBBB'), now() + interval '3 days'),
  ('f3000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000004', 'recover', private.hash_invite_code('CCCCCC'), now() + interval '3 days');

-- A demo gym with an owner (person 1) and a captain (person 2), and its demo invite.
insert into public.gyms (id, name, is_demo) values ('d0000000-0000-4000-8000-0000000000dd', 'Demo', true);
insert into public.memberships (gym_id, person_id, display_name, role, status, joined_at) values
  ('d0000000-0000-4000-8000-0000000000dd', 'c0000000-0000-4000-8000-000000000001', 'Demo Owner', 'owner', 'active', now()),
  ('d0000000-0000-4000-8000-0000000000dd', 'c0000000-0000-4000-8000-000000000002', 'Demo Captain', 'captain', 'active', now());
insert into public.invites (gym_id, kind, code_hmac) values
  ('d0000000-0000-4000-8000-0000000000dd', 'demo', private.hash_invite_code('DDDDDD'));

select plan(264);
-- Shape: defaults, check, the trigger
select is((select staff_permissions = array['templates_exercises','members_view','members_plans','members_manage']::text[] and all_trainees from public.memberships where id = 'e0000000-0000-4000-8000-000000000002'), true, 'a captain row starts with all four permissions and all trainees');
select is((select staff_permissions is null and all_trainees is null from public.memberships where id = 'e0000000-0000-4000-8000-000000000001'), true, 'an owner has no staff columns');
select is((select staff_permissions is null and all_trainees is null from public.memberships where id = 'e0000000-0000-4000-8000-000000000003'), true, 'a trainee has no staff columns');
select throws_ok($$ update public.memberships set staff_permissions = array['members_plans'] where id = 'e0000000-0000-4000-8000-000000000009' $$, '23514', null, 'members_plans without members_view is refused');
select throws_ok($$ update public.memberships set staff_permissions = array['members_manage','templates_exercises'] where id = 'e0000000-0000-4000-8000-000000000009' $$, '23514', null, 'members_manage without members_view is refused');
select throws_ok($$ update public.memberships set staff_permissions = array['bogus'] where id = 'e0000000-0000-4000-8000-000000000009' $$, '23514', null, 'an unknown permission is refused');
select throws_ok($$ update public.memberships set staff_permissions = array['members_view','members_view','members_view','members_view','members_view','members_view','members_view'] where id = 'e0000000-0000-4000-8000-000000000009' $$, '23514', null, 'more than six entries are refused (0036 added desk_reports, 0055 members_body)');
select lives_ok($$ update public.memberships set staff_permissions = array['members_view'], all_trainees = false where id = 'e0000000-0000-4000-8000-000000000003' $$, 'the trigger accepts a write of staff columns on a trainee');
select is((select staff_permissions is null and all_trainees is null from public.memberships where id = 'e0000000-0000-4000-8000-000000000003'), true, 'and clears them: only captains have staff columns');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000003', 'e0000000-0000-4000-8000-000000000004') $$, '23514', null, 'captain_trainees refuses a trainee as the captain');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000009', 'e0000000-0000-4000-8000-000000000002') $$, '23514', null, 'captain_trainees refuses a captain as the trainee');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000a', 'e0000000-0000-4000-8000-000000000009', 'e0000000-0000-4000-8000-000000000006') $$, '23503', null, 'captain_trainees refuses a trainee of another gym (composite key)');
select throws_ok($$ insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values ('d0000000-0000-4000-8000-00000000000b', 'e0000000-0000-4000-8000-000000000009', 'e0000000-0000-4000-8000-000000000004') $$, '23503', null, 'captain_trainees refuses a mismatching gym id');
-- Grants and structure
select is((select relrowsecurity from pg_class where oid = 'public.captain_trainees'::regclass), true, 'RLS is enabled on captain_trainees');
select is((select not has_table_privilege('anon', 'public.captain_trainees', 'select') and not has_table_privilege('authenticated', 'public.captain_trainees', 'truncate') and not has_table_privilege('authenticated', 'public.captain_trainees', 'update') and not has_table_privilege('authenticated', 'public.captain_trainees', 'references') and not has_table_privilege('authenticated', 'public.captain_trainees', 'trigger')), true, 'captain_trainees: anon has nothing; authenticated cannot truncate, update, reference or trigger');
select is((select not has_table_privilege('authenticated', 'public.memberships', 'select')), true, 'memberships has no table-level select for authenticated');
select is((select count(*) filter (where has_column_privilege('authenticated', 'public.memberships', column_name, 'select')) = count(*) from information_schema.columns where table_schema = 'public' and table_name = 'memberships' and column_name not in ('invited_email', 'invite_sent_at', 'invite_expires_at', 'contact_phone', 'checkin_weekday', 'checkin_reminded_week')), true, 'every memberships column is granted by name (except the three invite columns of migration 0030, contact_phone of 0054 and the two check-in columns of 0058)');
select is((select count(*) filter (where has_column_privilege('authenticated', 'public.memberships', column_name, 'select') or has_column_privilege('anon', 'public.memberships', column_name, 'select')) from information_schema.columns where table_schema = 'public' and table_name = 'memberships' and column_name in ('invited_email', 'invite_sent_at', 'invite_expires_at'))::int, 0, 'the invite columns are readable by neither authenticated nor anon (migration 0030)');
select is((select not has_column_privilege('authenticated', 'public.memberships', 'staff_permissions', 'update') and not has_column_privilege('authenticated', 'public.memberships', 'all_trainees', 'update') and not has_column_privilege('authenticated', 'public.memberships', 'staff_permissions', 'insert') and not has_column_privilege('authenticated', 'public.memberships', 'all_trainees', 'insert')), true, 'the staff columns are not in the insert or update grants');
select is((select not has_function_privilege('anon', 'private.can(uuid,text)', 'execute') and not has_function_privilege('anon', 'private.can_for(text,uuid)', 'execute') and not has_function_privilege('anon', 'private.visible_trainees(uuid,text)', 'execute') and not has_function_privilege('anon', 'private.is_staff(uuid)', 'execute')), true, 'anon cannot call the permission helpers');
select is((select not has_function_privilege('anon', 'public.set_staff_access(uuid,text[],boolean,uuid[])', 'execute') and not has_function_privilege('anon', 'public.add_trainee(uuid,text,boolean,boolean,boolean)', 'execute') and not has_function_privilege('anon', 'public.gym_custom_exercises(uuid)', 'execute')), true, 'anon cannot call the new RPCs');
select is((select count(*)::int from pg_policies where coalesce(qual, '') || coalesce(with_check, '') like '%i_manage%'), 0, 'no policy still mentions i_manage');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.prosrc like '%i_manage%'), 0, 'no function still mentions i_manage');
select is((select to_regprocedure('private.i_manage(uuid)') is null and to_regprocedure('private.i_manage_role(uuid,text)') is null and to_regprocedure('private.i_manage_membership(uuid)') is null), true, 'the old helpers are gone');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.proname in ('can', 'can_for', 'visible_trainees', 'is_staff', 'set_staff_access', 'add_trainee', 'gym_custom_exercises') and not (p.prosecdef and p.proconfig = array['search_path=""'])), 0, 'the new functions are security definer with search_path pinned');
-- Helpers: can, can_for, visible_trainees
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select private.can('d0000000-0000-4000-8000-00000000000a', 'members_view') and private.can('d0000000-0000-4000-8000-00000000000a', 'templates_exercises')), true, 'the owner can everything in their gym');
select is((select private.can('d0000000-0000-4000-8000-00000000000b', 'members_view')), false, 'and nothing in another gym');
select throws_ok($$ select private.can('d0000000-0000-4000-8000-00000000000a', 'bogus') $$, '22023', null, 'an unknown permission raises');
select throws_ok($$ select private.can_for('bogus', 'e0000000-0000-4000-8000-000000000003') $$, '22023', null, 'can_for raises on an unknown permission too');
select is((select private.can_for('members_manage', 'e0000000-0000-4000-8000-000000000002') and private.can_for('members_manage', 'e0000000-0000-4000-8000-000000000003')), true, 'the owner can_for any row of the gym, captains included');
select is((select private.can_for('members_manage', 'e0000000-0000-4000-8000-000000000006')), false, 'the owner of A cannot_for a gym B row (gym comes from the row)');
select is((select private.can_for('members_manage', null)), false, 'can_for null is false');
select is((select (select count(*) from private.visible_trainees('d0000000-0000-4000-8000-00000000000a', 'members_view')) >= 14), true, 'the owner''s visible set holds every membership of the gym');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select private.can_for('members_manage', 'e0000000-0000-4000-8000-000000000007') and private.can_for('members_plans', 'e0000000-0000-4000-8000-000000000004')), true, 'a full captain can_for any trainee, pending included');
select is((select private.can_for('members_view', 'e0000000-0000-4000-8000-000000000001') or private.can_for('members_view', 'e0000000-0000-4000-8000-000000000009') or private.can_for('members_view', 'e0000000-0000-4000-8000-000000000002')), false, 'a captain can_for no owner or captain row, not even their own');
select is((select private.can_for('members_view', 'e0000000-0000-4000-8000-000000000006')), false, 'a captain cannot_for a trainee of another gym');
select is((select (select array_agg(x::text order by x::text) from private.visible_trainees('d0000000-0000-4000-8000-00000000000a', 'members_view') x) @> array['e0000000-0000-4000-8000-000000000003', 'e0000000-0000-4000-8000-000000000004', 'e0000000-0000-4000-8000-000000000007'] and not ('e0000000-0000-4000-8000-000000000002' in (select private.visible_trainees('d0000000-0000-4000-8000-00000000000a', 'members_view')))), true, 'a full captain''s visible set is every trainee and no staff row');
select is((select count(*)::int from private.visible_trainees('d0000000-0000-4000-8000-00000000000b', 'members_view')), 0, 'and empty in another gym');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select is((select array_agg(x::text order by x::text) = array['e0000000-0000-4000-8000-000000000003', 'e0000000-0000-4000-8000-000000000014'] from private.visible_trainees('d0000000-0000-4000-8000-00000000000a', 'members_view') x), true, 'a scoped captain''s visible set is exactly their list');
select is((select count(*)::int from private.visible_trainees('d0000000-0000-4000-8000-00000000000a', 'members_plans')), 0, 'no visible trainees for a permission they do not have');
select is((select private.can_for('members_view', 'e0000000-0000-4000-8000-000000000003') and not private.can_for('members_view', 'e0000000-0000-4000-8000-000000000004') and not private.can_for('members_manage', 'e0000000-0000-4000-8000-000000000003')), true, 'can_for follows permission and scope');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":true}';
select is((select private.can('d0000000-0000-4000-8000-00000000000a', 'members_view') or private.can_for('members_view', 'e0000000-0000-4000-8000-000000000003') or exists (select 1 from private.visible_trainees('d0000000-0000-4000-8000-00000000000a', 'members_view'))), false, 'a captain on an anonymous session can nothing');
reset role;
reset request.jwt.claims;

-- memberships select: the owner every row, a captain staff rows and the trainees they may view
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.memberships where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 14, 'the owner reads all 14 memberships of the gym');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.memberships where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 14, 'a full captain reads all 14 too (pending included)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":true}';
select is((select count(*)::int from public.memberships where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 1, 'a full captain on an anonymous session reads only their own row');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.memberships where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 8, 'a captain without any permission reads the 8 staff rows');
select is((select count(*)::int from public.memberships where role = 'trainee'), 0, 'and no trainee row');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.memberships where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 8, 'a captain with templates only reads the 8 staff rows');
select is((select count(*)::int from public.memberships where role = 'trainee'), 0, 'and no trainee row');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select id, display_name, role, status from public.memberships where role in ('owner', 'captain') $$, 'a captain reads id, name, role and status of the staff');
select is((select array_agg(display_name order by display_name) @> array['Owner A', 'Captain Full'] from public.memberships where role in ('owner', 'captain')), true, 'including the owner and other captains ("Last saved by")');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.memberships where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 10, 'a captain with view of two trainees reads 8 staff rows and those 2');
select is((select array_agg(id::text order by id::text) = array['e0000000-0000-4000-8000-000000000003', 'e0000000-0000-4000-8000-000000000014'] from public.memberships where role = 'trainee'), true, 'exactly the two on their list');
select is((select staff_permissions = array['members_view'] and all_trainees = false from public.memberships where id = 'e0000000-0000-4000-8000-000000000010'), true, 'a captain reads their own permissions');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select is((select array_agg(id::text) = array['e0000000-0000-4000-8000-000000000003'] from public.memberships where role = 'trainee'), true, 'a scoped captain with plans reads only trainee 1 (implied view)');
select is((select count(*) = 0 from public.memberships where id in ('e0000000-0000-4000-8000-000000000004', 'e0000000-0000-4000-8000-000000000007', 'e0000000-0000-4000-8000-000000000013')), true, 'and not trainees out of the scope (plans)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select is((select array_agg(id::text) = array['e0000000-0000-4000-8000-000000000003'] from public.memberships where role = 'trainee'), true, 'a scoped captain with manage reads only trainee 1 (implied view)');
select is((select count(*) = 0 from public.memberships where id in ('e0000000-0000-4000-8000-000000000004', 'e0000000-0000-4000-8000-000000000007', 'e0000000-0000-4000-8000-000000000013')), true, 'and not trainees out of the scope (manage)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}';
select is((select count(*)::int from public.memberships), 1, 'a trainee reads only their own row');
reset role;
reset request.jwt.claims;

-- memberships insert and add_trainee (members_manage)
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ insert into public.memberships (gym_id, display_name, created_by) values ('d0000000-0000-4000-8000-00000000000a', 'Owner Added', 'c0000000-0000-4000-8000-000000000001') $$, 'the owner still adds a pending trainee directly');
select throws_ok($$ insert into public.memberships (gym_id, display_name, role, created_by) values ('d0000000-0000-4000-8000-00000000000a', 'Boss', 'owner', 'c0000000-0000-4000-8000-000000000001') $$, '42501', null, 'nobody adds an owner through the API');
select lives_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', 'Owner RPC') $$, 'the owner adds a trainee with add_trainee');
select is((select count(*)::int from public.captain_trainees where captain_membership_id = 'e0000000-0000-4000-8000-000000000002'), 0, 'the owner sees no scope rows for the full captain');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select throws_ok($$ insert into public.memberships (gym_id, display_name, created_by) values ('d0000000-0000-4000-8000-00000000000a', 'Direct', 'c0000000-0000-4000-8000-000000000002') $$, '42501', null, 'a captain cannot insert memberships directly');
select lives_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', 'Full New') $$, 'a full captain adds a trainee with add_trainee');
select lives_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', 'x''); drop table public.memberships; --') $$, 'an injection-like name is just a name');
select is((select count(*)::int from public.memberships where display_name like 'x''); drop table%'), 1, 'stored as typed');
select throws_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000b', 'Elsewhere') $$, '42501', null, 'a captain cannot add to another gym');
select throws_ok($$ select public.add_trainee(null, 'Nobody') $$, '42501', null, 'a null gym is refused');
select throws_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', repeat('x', 41)) $$, '23514', null, 'a name over 40 characters is refused');
select throws_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', '') $$, '23514', null, 'an empty name is refused');
select throws_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', null) $$, '23502', null, 'a null name is refused');
select throws_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', 'Bad flags', false, true) $$, '23514', null, 'edit-plan without edit-targets is refused');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.captain_trainees where captain_membership_id = 'e0000000-0000-4000-8000-000000000002'), 0, 'an all-trainees captain gets no scope row for what they add');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', 'Nope') $$, '42501', null, 'a captain without any permission cannot add a trainee');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', 'Nope') $$, '42501', null, 'a captain with templates only cannot add a trainee');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', 'Nope') $$, '42501', null, 'a captain with view only cannot add a trainee');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', 'Nope') $$, '42501', null, 'a captain with plans cannot add a trainee');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":true}';
select throws_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', 'Anon') $$, '42501', null, 'a captain on an anonymous session cannot add a trainee');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.add_trainee('d0000000-0000-4000-8000-00000000000a', 'Scoped New', true) $$, 'a scoped captain with manage adds a trainee');
select is((select count(*)::int from public.memberships where display_name = 'Scoped New'), 1, 'and reads it back (it joined their list)');
select is((select count(*)::int from public.captain_trainees where captain_membership_id = 'e0000000-0000-4000-8000-000000000012'), 2, 'the list now holds trainee 1 and the new one');
select lives_ok($$ select public.create_invite((select id from public.memberships where display_name = 'Scoped New'), 'join') $$, 'and can make a join code for it');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.memberships where display_name = 'Scoped New'), 0, 'another scoped captain does not see it');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.memberships where display_name = 'Scoped New'), 1, 'an all-trainees captain does');
reset role;
reset request.jwt.claims;

-- memberships update (members_manage; no role change; no staff, owner or captain rows)
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select results_eq($$ with c as (update public.memberships set display_name = 'T1 renamed' where id = 'e0000000-0000-4000-8000-000000000003' returning 1) select count(*)::int from c $$, $$ values (1) $$, 'a scoped captain with manage renames a trainee on their list');
select results_eq($$ with c as (update public.memberships set display_name = 'T2 renamed' where id = 'e0000000-0000-4000-8000-000000000004' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'but not one outside their list');
select results_eq($$ with c as (update public.memberships set display_name = 'P renamed' where id = 'e0000000-0000-4000-8000-000000000007' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor a pending one outside their list');
select throws_ok($$ update public.memberships set role = 'captain' where id = 'e0000000-0000-4000-8000-000000000003' $$, '42501', null, 'a captain cannot promote a trainee');
select throws_ok($$ update public.memberships set role = 'owner' where id = 'e0000000-0000-4000-8000-000000000003' $$, '42501', null, 'nor make an owner');
select results_eq($$ with c as (update public.memberships set display_name = 'Me' where id = 'e0000000-0000-4000-8000-000000000012' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a captain cannot change their own row');
select results_eq($$ with c as (update public.memberships set display_name = 'O' where id = 'e0000000-0000-4000-8000-000000000001' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor the owner''s row');
select results_eq($$ with c as (update public.memberships set display_name = 'C' where id = 'e0000000-0000-4000-8000-000000000002' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor another captain''s row');
select throws_ok($$ update public.memberships set staff_permissions = array['members_view','members_manage','members_plans','templates_exercises'] where id = 'e0000000-0000-4000-8000-000000000012' $$, '42501', null, 'a captain cannot give themselves permissions (column not granted)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select results_eq($$ with c as (update public.memberships set display_name = 'Nope' where id = 'e0000000-0000-4000-8000-000000000003' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a captain without any permission changes no trainee');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select results_eq($$ with c as (update public.memberships set display_name = 'Nope' where id = 'e0000000-0000-4000-8000-000000000003' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a captain with templates only changes no trainee');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select results_eq($$ with c as (update public.memberships set display_name = 'Nope' where id = 'e0000000-0000-4000-8000-000000000003' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a captain with view only changes no trainee');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select results_eq($$ with c as (update public.memberships set display_name = 'Nope' where id = 'e0000000-0000-4000-8000-000000000003' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a captain with plans changes no trainee');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select results_eq($$ with c as (update public.memberships set display_name = 'T2 by full' where id = 'e0000000-0000-4000-8000-000000000004' returning 1) select count(*)::int from c $$, $$ values (1) $$, 'a full captain renames any trainee');
select results_eq($$ with c as (update public.memberships set status = 'ended' where id = 'e0000000-0000-4000-8000-000000000016' returning 1) select count(*)::int from c $$, $$ values (1) $$, 'and ends a membership');
select results_eq($$ with c as (update public.memberships set role = 'trainee' where id = 'e0000000-0000-4000-8000-000000000008' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a captain cannot demote another captain');
select results_eq($$ with c as (update public.memberships set display_name = 'x' where id = 'e0000000-0000-4000-8000-000000000008' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor rename one');
select results_eq($$ with c as (update public.memberships set role = 'trainee' where id = 'e0000000-0000-4000-8000-000000000002' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change their own role');
select results_eq($$ with c as (update public.memberships set role = 'trainee' where id = 'e0000000-0000-4000-8000-000000000001' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor demote the owner');
select throws_ok($$ update public.memberships set role = 'owner' where id = 'e0000000-0000-4000-8000-000000000003' $$, '42501', null, 'nor make an owner');
select throws_ok($$ update public.memberships set staff_permissions = array['members_view'] where id = 'e0000000-0000-4000-8000-000000000003' $$, '42501', null, 'no staff column is writable');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select results_eq($$ with c as (update public.memberships set display_name = 'Captain None renamed' where id = 'e0000000-0000-4000-8000-000000000008' returning 1) select count(*)::int from c $$, $$ values (1) $$, 'the owner renames a captain');
select throws_ok($$ update public.memberships set all_trainees = true where id = 'e0000000-0000-4000-8000-000000000008' $$, '42501', null, 'even the owner writes staff columns only through set_staff_access');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":true}';
select results_eq($$ with c as (update public.memberships set display_name = 'Anon' where id = 'e0000000-0000-4000-8000-000000000003' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a captain on an anonymous session changes nothing');
reset role;
reset request.jwt.claims;

-- invites: read (members_view), create_invite and revoke_invite (members_manage), recovery rule
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.invites where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 4, 'the owner reads the gym''s 4 invites');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.invites where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 4, 'a full captain reads them all');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.invites where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 1, 'a scoped captain with view reads only the invites of their trainees');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.invites where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 1, 'a scoped captain with plans (implied view) too');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.invites where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 2, 'a scoped captain with manage also reads the code of the trainee they added');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.invites where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 0, 'a captain without view reads none');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.invites where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 0, 'a captain with templates only reads none');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.invites where kind = 'demo'), 1, 'the owner of the demo gym sees the demo invite');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.invites where kind = 'demo'), 0, 'a captain of the demo gym does not (owner only)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000007', 'join') $$, '42501', null, 'a captain without any permission cannot make a join code');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000007', 'join') $$, '42501', null, 'a captain with view only cannot make a join code');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000007', 'join') $$, '42501', null, 'a captain with plans cannot make a join code');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000007', 'join') $$, '42501', null, 'a captain with templates only cannot make a join code');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000007', 'join') $$, '42501', null, 'a captain with manage cannot make a code for a trainee off their list');
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000004', 'recover') $$, '42501', null, 'nor a recovery code for one');
select lives_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000003', 'recover') $$, 'but makes a recovery code for an anonymous trainee on their list');
select throws_ok($$ select public.revoke_invite('f3000000-0000-4000-8000-000000000003') $$, '42501', null, 'cannot revoke the invite of a trainee off their list');
select lives_ok($$ select public.revoke_invite('f3000000-0000-4000-8000-000000000002') $$, 'revokes the invite of one on their list');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.revoke_invite('f3000000-0000-4000-8000-000000000002') $$, '42501', null, 'a view-only captain cannot revoke an invite');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000007', 'join') $$, 'a full captain makes a join code for a pending trainee');
select lives_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000004', 'recover') $$, 'and a recovery code for an anonymous trainee');
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000013', 'recover') $$, '22023', 'has_email', 'but not for a trainee who signs in with an email');
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000010', 'join') $$, '42501', null, 'never for a captain row');
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000010', 'recover') $$, '42501', null, 'not a recovery code for a captain row either');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000003', 'recover') $$, 'the owner makes a recovery code for an anonymous trainee');
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000013', 'recover') $$, '22023', 'has_email', 'the owner is refused for a trainee with an email');
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000010', 'recover') $$, '22023', 'invalid_membership', 'the owner is refused for a captain row');
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000001', 'recover') $$, '22023', 'invalid_membership', 'and for the owner row');
select throws_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000007', 'recover') $$, '22023', 'invalid_membership', 'and for a pending trainee without a person');
select lives_ok($$ select public.create_invite('e0000000-0000-4000-8000-000000000007', 'join') $$, 'the owner makes a join code');
reset role;
reset request.jwt.claims;

-- plans: read (members_view) and save_plan (members_plans)
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plans), 2, 'the owner reads both plans of the gym');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plans), 2, 'a full captain reads both');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plans), 1, 'a scoped captain reads the plan of the trainees on their list');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plans), 1, 'a scoped captain with plans too');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plans), 1, 'and with manage');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plans), 0, 'a captain with templates only reads no plan');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plans), 0, 'a captain without permissions reads no plan');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000003', 1, '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"flat_db_press","name":{"ar":"a","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false},{"id":"ex-abc12","name":{"ar":"تمرين","en":"Mine"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb) $$, 'a scoped captain with plans saves a plan on their list');
select throws_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000004', 1, '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"ex-abc12","name":{"ar":"تمرين","en":"Mine"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false},{"id":"ex-zz9","name":{"ar":"ب","en":"Other"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb) $$, '42501', null, 'but not off their list');
select throws_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000010', 1, '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"flat_db_press","name":{"ar":"a","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb) $$, '42501', null, 'nor a captain''s plan');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000003', 1, '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"flat_db_press","name":{"ar":"a","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false},{"id":"ex-abc12","name":{"ar":"تمرين","en":"Mine"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb) $$, '42501', null, 'a captain with view only cannot save a plan');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000003', 1, '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"flat_db_press","name":{"ar":"a","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false},{"id":"ex-abc12","name":{"ar":"تمرين","en":"Mine"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb) $$, '42501', null, 'a captain with manage cannot save a plan');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000003', 1, '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"flat_db_press","name":{"ar":"a","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false},{"id":"ex-abc12","name":{"ar":"تمرين","en":"Mine"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb) $$, '42501', null, 'a captain with templates only cannot save a plan');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000003', 1, '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"flat_db_press","name":{"ar":"a","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false},{"id":"ex-abc12","name":{"ar":"تمرين","en":"Mine"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb) $$, '42501', null, 'a captain without any permission cannot save a plan');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000004', 1, '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"ex-abc12","name":{"ar":"تمرين","en":"Mine"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false},{"id":"ex-zz9","name":{"ar":"ب","en":"Other"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb) $$, 'a full captain saves any trainee''s plan');
select throws_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000006', 1, '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"flat_db_press","name":{"ar":"a","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb) $$, '42501', null, 'but not in another gym');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000003', 1, '{"days":[{"id":"day-1","name":{"ar":"x","en":"X"},"exercises":[{"id":"flat_db_press","name":{"ar":"a","en":"Press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false},{"id":"ex-abc12","name":{"ar":"تمرين","en":"Mine"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false}]}]}'::jsonb) $$, 'the owner saves any plan');
reset role;
reset request.jwt.claims;

-- sessions and the progress views (members_view)
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.workout_sessions where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 2, 'the owner reads both gym sessions');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.workout_sessions where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 2, 'a full captain too');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.workout_sessions where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 1, 'a scoped captain reads the sessions of the trainees on their list');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.workout_sessions where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 1, 'with plans too');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.workout_sessions where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 1, 'with manage too');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.workout_sessions where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 0, 'templates only: none');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.workout_sessions where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 0, 'no permission: none');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.member_progress_summary where membership_id = 'e0000000-0000-4000-8000-000000000004'), 1, 'progress summary of trainee 2 for the owner');
select is((select count(*)::int from public.member_session_stats where membership_id = 'e0000000-0000-4000-8000-000000000004'), 1, 'session stats of trainee 2 for the owner');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.member_progress_summary where membership_id = 'e0000000-0000-4000-8000-000000000004'), 1, 'progress summary of trainee 2 for a full captain');
select is((select count(*)::int from public.member_session_stats where membership_id = 'e0000000-0000-4000-8000-000000000004'), 1, 'session stats of trainee 2 for a full captain');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.member_progress_summary where membership_id = 'e0000000-0000-4000-8000-000000000004'), 0, 'progress summary of trainee 2 for a scoped captain');
select is((select count(*)::int from public.member_session_stats where membership_id = 'e0000000-0000-4000-8000-000000000004'), 0, 'session stats of trainee 2 for a scoped captain');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.member_progress_summary where membership_id = 'e0000000-0000-4000-8000-000000000004'), 0, 'progress summary of trainee 2 for a captain with templates only');
select is((select count(*)::int from public.member_session_stats where membership_id = 'e0000000-0000-4000-8000-000000000004'), 0, 'session stats of trainee 2 for a captain with templates only');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.member_session_stats where membership_id = 'e0000000-0000-4000-8000-000000000003'), 1, 'a scoped captain reads the stats of a trainee on their list');
reset role;
reset request.jwt.claims;

-- gym_custom_exercises (templates_exercises)
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a')), 2, 'a captain with templates only lists the 2 custom exercises written in plans');
select is((select array_agg(id order by id) = array['ex-abc12', 'ex-zz9'] from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a')), true, 'library ids are left out, one row per id');
select is((select name_en = 'Mine' and name_ar = 'تمرين' from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a') where id = 'ex-abc12'), true, 'with the names');
select throws_ok($$ select * from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000b') $$, '42501', null, 'not for another gym');
select is((select count(*)::int from public.plans), 0, 'while still unable to read a plan');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a')), 2, 'a full captain lists them too');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a')), 2, 'the owner lists them too');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a') $$, '42501', null, 'a captain without permissions is refused');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a') $$, '42501', null, 'a captain with view is refused');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a') $$, '42501', null, 'a captain with plans is refused');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a') $$, '42501', null, 'a captain with manage is refused');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":true}';
select throws_ok($$ select * from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a') $$, '42501', null, 'an anonymous session is refused');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}';
select throws_ok($$ select * from public.gym_custom_exercises('d0000000-0000-4000-8000-00000000000a') $$, '42501', null, 'a trainee is refused');
reset role;
reset request.jwt.claims;

-- plan_templates: read (templates_exercises or members_plans), write (templates_exercises)
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plan_templates), 1, 'the owner reads the gym''s template (not gym B''s)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plan_templates), 1, 'a full captain reads it');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plan_templates), 1, 'a captain with templates reads it');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plan_templates), 1, 'a captain with plans may list templates');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plan_templates), 0, 'a captain with view only reads none');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plan_templates), 0, 'a captain with manage only reads none');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.plan_templates), 0, 'a captain without permissions reads none');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select throws_ok($$ insert into public.plan_templates (gym_id, name, body) select 'd0000000-0000-4000-8000-00000000000a', '{"ar":"x","en":"Mine"}'::jsonb, body from fx $$, '42501', null, 'a captain with plans cannot add a template');
select results_eq($$ with c as (update public.plan_templates set name = '{"ar":"y","en":"y"}'::jsonb returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change one (with plans)');
select results_eq($$ with c as (delete from public.plan_templates returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete one (with plans)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select throws_ok($$ insert into public.plan_templates (gym_id, name, body) select 'd0000000-0000-4000-8000-00000000000a', '{"ar":"x","en":"Mine"}'::jsonb, body from fx $$, '42501', null, 'a captain with view cannot add a template');
select results_eq($$ with c as (update public.plan_templates set name = '{"ar":"y","en":"y"}'::jsonb returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change one (with view)');
select results_eq($$ with c as (delete from public.plan_templates returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete one (with view)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select throws_ok($$ insert into public.plan_templates (gym_id, name, body) select 'd0000000-0000-4000-8000-00000000000a', '{"ar":"x","en":"Mine"}'::jsonb, body from fx $$, '42501', null, 'a captain with manage cannot add a template');
select results_eq($$ with c as (update public.plan_templates set name = '{"ar":"y","en":"y"}'::jsonb returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change one (with manage)');
select results_eq($$ with c as (delete from public.plan_templates returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete one (with manage)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select throws_ok($$ insert into public.plan_templates (gym_id, name, body) select 'd0000000-0000-4000-8000-00000000000a', '{"ar":"x","en":"Mine"}'::jsonb, body from fx $$, '42501', null, 'a captain without permissions cannot add a template');
select results_eq($$ with c as (update public.plan_templates set name = '{"ar":"y","en":"y"}'::jsonb returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change one (without permissions)');
select results_eq($$ with c as (delete from public.plan_templates returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete one (without permissions)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select lives_ok($$ insert into public.plan_templates (gym_id, name, body) select 'd0000000-0000-4000-8000-00000000000a', '{"ar":"x","en":"Mine"}'::jsonb, body from fx $$, 'a captain with templates adds a template');
select results_eq($$ with c as (update public.plan_templates set name = '{"ar":"z","en":"Mine2"}'::jsonb where gym_id = 'd0000000-0000-4000-8000-00000000000a' and name ->> 'en' = 'Mine' returning 1) select count(*)::int from c $$, $$ values (1) $$, 'changes a template of the gym');
select throws_ok($$ insert into public.plan_templates (gym_id, name, body) select 'd0000000-0000-4000-8000-00000000000b', name, body from fx $$, '42501', null, 'but not in another gym');
select results_eq($$ with c as (delete from public.plan_templates where name ->> 'en' = 'Mine2' returning 1) select count(*)::int from c $$, $$ values (1) $$, 'deletes the one they made');
select results_eq($$ with c as (delete from public.plan_templates where gym_id = 'd0000000-0000-4000-8000-00000000000b' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'and none of another gym''s');
reset role;
reset request.jwt.claims;

-- apply_plan_template (members_plans on the target, template of the same gym)
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.apply_plan_template('e0000000-0000-4000-8000-000000000003', 'f0000000-0000-4000-8000-00000000000a', (select version from public.plans where membership_id = 'e0000000-0000-4000-8000-000000000003')) $$, 'a scoped captain with plans applies a template on their list');
select throws_ok($$ select public.apply_plan_template('e0000000-0000-4000-8000-000000000004', 'f0000000-0000-4000-8000-00000000000a', 1) $$, '42501', null, 'but not off their list');
select throws_ok($$ select public.apply_plan_template('e0000000-0000-4000-8000-000000000003', 'f0000000-0000-4000-8000-00000000000b', (select version from public.plans where membership_id = 'e0000000-0000-4000-8000-000000000003')) $$, '42501', null, 'nor a template of another gym');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.apply_plan_template('e0000000-0000-4000-8000-000000000003', 'f0000000-0000-4000-8000-00000000000a', 0) $$, '42501', 'forbidden', 'a captain with view only cannot apply a template');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.apply_plan_template('e0000000-0000-4000-8000-000000000003', 'f0000000-0000-4000-8000-00000000000a', 0) $$, '42501', 'forbidden', 'a captain with manage cannot apply a template');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.apply_plan_template('e0000000-0000-4000-8000-000000000003', 'f0000000-0000-4000-8000-00000000000a', 0) $$, '42501', 'forbidden', 'a captain with templates only cannot apply a template');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.apply_plan_template('e0000000-0000-4000-8000-000000000003', 'f0000000-0000-4000-8000-00000000000a', 0) $$, '42501', 'forbidden', 'a captain without permissions cannot apply a template');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.apply_plan_template('e0000000-0000-4000-8000-000000000004', 'f0000000-0000-4000-8000-00000000000a', (select version from public.plans where membership_id = 'e0000000-0000-4000-8000-000000000004')) $$, 'a full captain applies a template to any trainee');
select throws_ok($$ select public.apply_plan_template('e0000000-0000-4000-8000-000000000010', 'f0000000-0000-4000-8000-00000000000a', 0) $$, '42501', null, 'but not to a captain row');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.apply_plan_template('e0000000-0000-4000-8000-000000000003', 'f0000000-0000-4000-8000-00000000000a', (select version from public.plans where membership_id = 'e0000000-0000-4000-8000-000000000003')) $$, 'the owner applies a template');
reset role;
reset request.jwt.claims;

-- gym_exercise_images and gym_exercise_videos (templates_exercises)
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.set_gym_exercise_images('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', array['exercises/ek-0001-tension']) $$, 'a captain with templates sets the pictures of an exercise');
select throws_ok($$ select public.set_gym_exercise_images('d0000000-0000-4000-8000-00000000000b', 'flat_db_press', array['exercises/ek-0001-tension']) $$, '42501', null, 'but not in another gym');
select lives_ok($$ insert into public.gym_exercise_videos (gym_id, exercise_id, video_id) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 'amgXq2ThD0c') $$, 'adds a video');
select results_eq($$ with c as (update public.gym_exercise_videos set video_id = 'mCEIUZySRPY' where exercise_id = 'pec_deck' returning 1) select count(*)::int from c $$, $$ values (1) $$, 'changes it');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.set_gym_exercise_images('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', array['exercises/ek-0001-tension']) $$, '42501', null, 'a captain without permissions cannot set pictures');
select throws_ok($$ insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 'exercises/ek-0002-tension', 1) $$, '42501', null, 'nor insert one (without permissions)');
select throws_ok($$ insert into public.gym_exercise_videos (gym_id, exercise_id, video_id) values ('d0000000-0000-4000-8000-00000000000a', 'row', 'amgXq2ThD0c') $$, '42501', null, 'nor add a video (without permissions)');
select results_eq($$ with c as (update public.gym_exercise_videos set video_id = 'amgXq2ThD0c' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change a video (without permissions)');
select results_eq($$ with c as (delete from public.gym_exercise_videos returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete one (without permissions)');
select results_eq($$ with c as (delete from public.gym_exercise_images returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete a picture (without permissions)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000010","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.set_gym_exercise_images('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', array['exercises/ek-0001-tension']) $$, '42501', null, 'a captain with view cannot set pictures');
select throws_ok($$ insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 'exercises/ek-0002-tension', 1) $$, '42501', null, 'nor insert one (with view)');
select throws_ok($$ insert into public.gym_exercise_videos (gym_id, exercise_id, video_id) values ('d0000000-0000-4000-8000-00000000000a', 'row', 'amgXq2ThD0c') $$, '42501', null, 'nor add a video (with view)');
select results_eq($$ with c as (update public.gym_exercise_videos set video_id = 'amgXq2ThD0c' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change a video (with view)');
select results_eq($$ with c as (delete from public.gym_exercise_videos returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete one (with view)');
select results_eq($$ with c as (delete from public.gym_exercise_images returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete a picture (with view)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000011","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.set_gym_exercise_images('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', array['exercises/ek-0001-tension']) $$, '42501', null, 'a captain with plans cannot set pictures');
select throws_ok($$ insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 'exercises/ek-0002-tension', 1) $$, '42501', null, 'nor insert one (with plans)');
select throws_ok($$ insert into public.gym_exercise_videos (gym_id, exercise_id, video_id) values ('d0000000-0000-4000-8000-00000000000a', 'row', 'amgXq2ThD0c') $$, '42501', null, 'nor add a video (with plans)');
select results_eq($$ with c as (update public.gym_exercise_videos set video_id = 'amgXq2ThD0c' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change a video (with plans)');
select results_eq($$ with c as (delete from public.gym_exercise_videos returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete one (with plans)');
select results_eq($$ with c as (delete from public.gym_exercise_images returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete a picture (with plans)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000012","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.set_gym_exercise_images('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', array['exercises/ek-0001-tension']) $$, '42501', null, 'a captain with manage cannot set pictures');
select throws_ok($$ insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 'exercises/ek-0002-tension', 1) $$, '42501', null, 'nor insert one (with manage)');
select throws_ok($$ insert into public.gym_exercise_videos (gym_id, exercise_id, video_id) values ('d0000000-0000-4000-8000-00000000000a', 'row', 'amgXq2ThD0c') $$, '42501', null, 'nor add a video (with manage)');
select results_eq($$ with c as (update public.gym_exercise_videos set video_id = 'amgXq2ThD0c' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change a video (with manage)');
select results_eq($$ with c as (delete from public.gym_exercise_videos returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete one (with manage)');
select results_eq($$ with c as (delete from public.gym_exercise_images returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete a picture (with manage)');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000009","role":"authenticated","is_anonymous":false}';
select results_eq($$ with c as (delete from public.gym_exercise_videos returning 1) select count(*)::int from c $$, $$ values (1) $$, 'a captain with templates deletes a video');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.set_gym_exercise_images('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', array['exercises/ek-0001-tension']) $$, 'a full captain sets pictures');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.set_gym_exercise_images('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', array['exercises/ek-0001-tension']) $$, 'the owner sets pictures');
reset role;
reset request.jwt.claims;

-- Role transitions (the trigger), as the table owner
select lives_ok($$ update public.memberships set role = 'captain' where id = 'e0000000-0000-4000-8000-000000000014' $$, 'a trainee becomes a captain');
select is((select staff_permissions = array['templates_exercises','members_view','members_plans','members_manage']::text[] and all_trainees from public.memberships where id = 'e0000000-0000-4000-8000-000000000014'), true, 'with all four permissions and all trainees');
select is((select count(*)::int from public.captain_trainees where trainee_membership_id = 'e0000000-0000-4000-8000-000000000014'), 0, 'and leaves the lists they were on as a trainee');
select lives_ok($$ update public.memberships set role = 'trainee' where id = 'e0000000-0000-4000-8000-000000000015' $$, 'a captain becomes a trainee');
select is((select staff_permissions is null and all_trainees is null from public.memberships where id = 'e0000000-0000-4000-8000-000000000015'), true, 'both staff columns are cleared');
select is((select count(*)::int from public.captain_trainees where captain_membership_id = 'e0000000-0000-4000-8000-000000000015'), 0, 'and the captain''s scope rows are deleted');
select lives_ok($$ update public.memberships set role = 'captain' where id = 'e0000000-0000-4000-8000-000000000015' $$, 'and back to captain');
select is((select staff_permissions = array['templates_exercises','members_view','members_plans','members_manage']::text[] and all_trainees from public.memberships where id = 'e0000000-0000-4000-8000-000000000015'), true, 'it starts again with everything (no memory of the old scope)');
select lives_ok($$ update public.memberships set role = 'owner' where id = 'e0000000-0000-4000-8000-000000000015' $$, 'a captain becomes an owner');
select is((select staff_permissions is null and all_trainees is null from public.memberships where id = 'e0000000-0000-4000-8000-000000000015'), true, 'owners have no staff columns');
select lives_ok($$ delete from public.memberships where id = 'e0000000-0000-4000-8000-000000000011' $$, 'deleting a captain');
select is((select count(*)::int from public.captain_trainees where captain_membership_id = 'e0000000-0000-4000-8000-000000000011'), 0, 'removes the scope rows (cascade)');
select lives_ok($$ delete from public.memberships where id = 'e0000000-0000-4000-8000-000000000003' $$, 'deleting a trainee');
select is((select count(*)::int from public.captain_trainees where trainee_membership_id = 'e0000000-0000-4000-8000-000000000003'), 0, 'removes them from every list (cascade)');
select * from finish();
rollback;
