-- Row Level Security, rules and limits for gym_exercise_sections, and the per-gym limits and cascade
-- of gym_exercises and gym_exercise_placement (pgTAP, migration 0032; their own rules are in gym_exercises_rls.test.sql and gym_exercise_placement_rls.test.sql).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym A: owner (01), captain with all permissions (02), active trainee (03),
--          ended trainee (04), captain without permissions (08)
--   gym B: owner (05), trainee (06)
-- Owners and captains have permanent sessions; trainees are anonymous users.
insert into auth.users (id, is_anonymous) values
  ('a0000000-0000-4000-8000-000000000001', false),
  ('a0000000-0000-4000-8000-000000000002', false),
  ('a0000000-0000-4000-8000-000000000003', true),
  ('a0000000-0000-4000-8000-000000000004', true),
  ('a0000000-0000-4000-8000-000000000005', false),
  ('a0000000-0000-4000-8000-000000000006', true),
  ('a0000000-0000-4000-8000-000000000008', false);

insert into public.gyms (id, name) values
  ('d0000000-0000-4000-8000-00000000000a', 'Gym A'),
  ('d0000000-0000-4000-8000-00000000000b', 'Gym B');

insert into public.people (id, auth_user_id, display_name) values
  ('c0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'Owner A'),
  ('c0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002', 'Captain A'),
  ('c0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003', 'Trainee A'),
  ('c0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000004', 'Ended A'),
  ('c0000000-0000-4000-8000-000000000005', 'a0000000-0000-4000-8000-000000000005', 'Owner B'),
  ('c0000000-0000-4000-8000-000000000006', 'a0000000-0000-4000-8000-000000000006', 'Trainee B'),
  ('c0000000-0000-4000-8000-000000000008', 'a0000000-0000-4000-8000-000000000008', 'Captain None');

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000001', 'Owner A', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000002', 'Captain A', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000003', 'Trainee A', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000004', 'Ended A', 'trainee', 'ended', now()),
  ('e0000000-0000-4000-8000-000000000005', 'd0000000-0000-4000-8000-00000000000b', 'c0000000-0000-4000-8000-000000000005', 'Owner B', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000006', 'd0000000-0000-4000-8000-00000000000b', 'c0000000-0000-4000-8000-000000000006', 'Trainee B', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000008', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000008', 'Captain None', 'captain', 'active', now());

-- A captain starts with every permission; this one has none.
update public.memberships set staff_permissions = '{}' where id = 'e0000000-0000-4000-8000-000000000008';

-- Sections: gym A has a section (A1) with a sub-section (C1), an empty one (A2)
-- and another with an empty sub-section (A3, C3); gym B has one (B1). C1 holds
-- the gym exercise gx_aaaaaa.
insert into public.gym_exercise_sections (id, gym_id, parent_id, name_ar, name_en, position) values
  ('51000000-0000-4000-8000-0000000000a1', 'd0000000-0000-4000-8000-00000000000a', null, 'إحماء', 'Warm-up', 1),
  ('51000000-0000-4000-8000-0000000000c1', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a1', '', 'Cardio', 1),
  ('51000000-0000-4000-8000-0000000000a2', 'd0000000-0000-4000-8000-00000000000a', null, '', 'Empty one', 2),
  ('51000000-0000-4000-8000-0000000000a3', 'd0000000-0000-4000-8000-00000000000a', null, 'قسم', 'Section X', 3),
  ('51000000-0000-4000-8000-0000000000c3', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a3', '', 'Sub X', 1),
  ('51000000-0000-4000-8000-0000000000b1', 'd0000000-0000-4000-8000-00000000000b', null, '', 'Gym B section', 1);
insert into public.gym_exercises (id, gym_id, section_id, name_ar, name_en, sets, reps, rest_seconds, step, unit, position) values
  ('gx_aaaaaa', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', '', 'Rowing', 3, 12, 90, 2.5, 'kg', 1),
  ('gx_bbbbbb', 'd0000000-0000-4000-8000-00000000000b', '51000000-0000-4000-8000-0000000000b1', '', 'Gym B move', 3, 12, 90, 2.5, 'kg', 1);
insert into public.gym_exercise_placement (gym_id, exercise_id, section_id, hidden) values
  ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', '51000000-0000-4000-8000-0000000000a1', false),
  ('d0000000-0000-4000-8000-00000000000a', 'plank', null, true),
  ('d0000000-0000-4000-8000-00000000000b', 'pec_deck', null, true);

select plan(106);

-- Shape ---------------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.gym_exercise_sections'::regclass), 'RLS is enabled on gym_exercise_sections');
select ok((select relrowsecurity from pg_class where oid = 'public.gym_exercises'::regclass), 'RLS is enabled on gym_exercises');
select ok((select relrowsecurity from pg_class where oid = 'public.gym_exercise_placement'::regclass), 'RLS is enabled on gym_exercise_placement');
select is((select proconfig from pg_proc where oid = 'private.gym_exercise_sections_guard()'::regprocedure), array['search_path=""'], 'the sections trigger function pins its search_path');
select is((select proconfig from pg_proc where oid = 'private.gym_exercises_guard()'::regprocedure), array['search_path=""'], 'the gym exercises trigger function pins its search_path');
select is((select proconfig from pg_proc where oid = 'private.gym_exercise_placement_guard()'::regprocedure), array['search_path=""'], 'the placement trigger function pins its search_path');
select ok(has_table_privilege('authenticated', 'public.gym_exercises', 'delete'), 'a gym exercise can be deleted (0033); the policy decides who');
select is((select proconfig from pg_proc where oid = 'private.gym_exercises_after_delete()'::regprocedure), array['search_path=""'], 'the gym exercise delete trigger function pins its search_path');
select is((select proconfig from pg_proc where oid = 'private.gym_exercise_sections_before_delete()'::regprocedure), array['search_path=""'], 'the section delete trigger function pins its search_path');
select is((select count(*)::int from information_schema.table_privileges
  where table_schema = 'public' and grantee = 'anon'
    and table_name in ('gym_exercise_sections', 'gym_exercises', 'gym_exercise_placement')), 0, 'anon has no grant on the three tables');

-- anon ----------------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.gym_exercise_sections $$, '42501', null, 'anon cannot read sections');
select throws_ok($$ select * from public.gym_exercises $$, '42501', null, 'anon cannot read gym exercises');
select throws_ok($$ select * from public.gym_exercise_placement $$, '42501', null, 'anon cannot read placement');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'x', 9) $$, '42501', null, 'anon cannot add a section');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_anonxx', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a1', 'x', 3, 12, 90, 2.5, 1) $$, '42501', null, 'anon cannot add a gym exercise');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'abs', true) $$, '42501', null, 'anon cannot add a placement');
reset role;
reset request.jwt.claims;

-- active trainee of gym A ---------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}';
select is((select count(*)::int from public.gym_exercise_sections), 5, 'a trainee reads their gym''s five sections, and only those');
select is((select count(*)::int from public.gym_exercises), 1, 'a trainee reads their gym''s exercise, and only that');
select is((select count(*)::int from public.gym_exercise_placement), 2, 'a trainee reads their gym''s placements, and only those');
select is((select count(*)::int from public.gym_exercise_sections where gym_id = 'd0000000-0000-4000-8000-00000000000b'), 0, 'a trainee reads nothing of gym B');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'x', 9) $$, '42501', null, 'a trainee cannot add a section');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_nopexx', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a1', 'x', 3, 12, 90, 2.5, 1) $$, '42501', null, 'a trainee cannot add a gym exercise');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'abs', true) $$, '42501', null, 'a trainee cannot hide an exercise');
select results_eq($$ with c as (update public.gym_exercise_sections set name_en = 'Hacked' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a trainee cannot rename a section');
select results_eq($$ with c as (update public.gym_exercises set sets = 5 returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a trainee cannot change a gym exercise');
select results_eq($$ with c as (update public.gym_exercise_placement set hidden = true returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a trainee cannot change a placement');
select results_eq($$ with c as (delete from public.gym_exercise_sections returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a trainee cannot delete sections');
select results_eq($$ with c as (delete from public.gym_exercise_placement returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a trainee cannot delete placements');
select results_eq($$ with c as (delete from public.gym_exercises returning 1) select count(*)::int from c $$, $$ values (0) $$, 'a trainee cannot delete gym exercises');
reset role;
reset request.jwt.claims;

-- ended trainee of gym A ------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":true}';
select is((select count(*)::int from public.gym_exercise_sections), 0, 'an ended member reads no sections');
select is((select count(*)::int from public.gym_exercises), 0, 'an ended member reads no gym exercises');
select is((select count(*)::int from public.gym_exercise_placement), 0, 'an ended member reads no placements');
reset role;
reset request.jwt.claims;

-- owner of gym B ----------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select results_eq($$ select name_en from public.gym_exercise_sections $$, $$ values ('Gym B section'::text) $$, 'another gym''s owner reads only their own sections');
select results_eq($$ select id from public.gym_exercises $$, $$ values ('gx_bbbbbb'::text) $$, 'and only their own exercises');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'Intruder', 9) $$, '42501', null, 'another gym''s owner cannot add a section to gym A');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_intrude', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a1', 'x', 3, 12, 90, 2.5, 1) $$, '42501', null, 'nor a gym exercise');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'abs', true) $$, '42501', null, 'nor a placement');
select results_eq($$ with c as (update public.gym_exercise_sections set name_en = 'Hacked' where gym_id = 'd0000000-0000-4000-8000-00000000000a' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor rename gym A''s section');
select results_eq($$ with c as (delete from public.gym_exercise_sections where id = '51000000-0000-4000-8000-0000000000a2' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete it');
select results_eq($$ with c as (update public.gym_exercises set sets = 9 where gym_id = 'd0000000-0000-4000-8000-00000000000a' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change gym A''s exercise');
select results_eq($$ with c as (delete from public.gym_exercise_placement where gym_id = 'd0000000-0000-4000-8000-00000000000a' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor remove gym A''s placements');
select results_eq($$ with c as (delete from public.gym_exercises where gym_id = 'd0000000-0000-4000-8000-00000000000a' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete gym A''s exercise');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_crossxx', 'd0000000-0000-4000-8000-00000000000b', '51000000-0000-4000-8000-0000000000a1', 'x', 3, 12, 90, 2.5, 1) $$, '22023', 'section_other_gym', 'a gym exercise in another gym''s section is refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, parent_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000b', '51000000-0000-4000-8000-0000000000a1', 'x', 1) $$, '22023', 'section_other_gym', 'a parent section of another gym is refused');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, section_id) values ('d0000000-0000-4000-8000-00000000000b', 'abs', '51000000-0000-4000-8000-0000000000a1') $$, '22023', 'section_other_gym', 'a placement into another gym''s section is refused');
reset role;
reset request.jwt.claims;

-- captain of gym A without permissions -----------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.gym_exercise_sections), 5, 'a captain without permissions still reads the gym''s sections');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'x', 9) $$, '42501', null, 'a captain without templates_exercises cannot add a section');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_nocaptn', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a1', 'x', 3, 12, 90, 2.5, 1) $$, '42501', null, 'nor a gym exercise');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'abs', true) $$, '42501', null, 'nor hide an exercise');
select results_eq($$ with c as (update public.gym_exercise_sections set name_en = 'Hacked' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor rename a section');
select results_eq($$ with c as (delete from public.gym_exercise_sections returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete one');
select results_eq($$ with c as (update public.gym_exercises set sets = 9 returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor change a gym exercise');
select results_eq($$ with c as (delete from public.gym_exercises returning 1) select count(*)::int from c $$, $$ values (0) $$, 'nor delete a gym exercise');
reset role;
reset request.jwt.claims;

-- owner of gym A: sections ------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ insert into public.gym_exercise_sections (gym_id, name_ar, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'قسم المالك', 'Owner added', 8) $$, 'the owner adds a section');
select is((select updated_by from public.gym_exercise_sections where name_en = 'Owner added'), 'c0000000-0000-4000-8000-000000000001'::uuid, 'updated_by is stamped by the database');
select lives_ok($$ insert into public.gym_exercise_sections (gym_id, parent_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a2', 'Owner sub', 1) $$, 'the owner adds a sub-section');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, parent_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'Too deep', 1) $$, '22023', 'section_too_deep', 'a third level is refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, parent_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c3', 'Too deep', 1) $$, '22023', 'section_too_deep', 'a sub-section of a sub-section is refused too');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, parent_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000b1', 'Crossed', 1) $$, '22023', 'section_other_gym', 'a parent in another gym is refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, parent_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000ff', 'Ghost', 1) $$, '22023', 'section_other_gym', 'an unknown parent is refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000b', 'Into B', 1) $$, '42501', null, 'the owner of A cannot add a section to gym B');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_ar, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', '', '', 4) $$, '23514', null, 'a section with both names empty is refused');
select lives_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', repeat('a', 40), 4) $$, '40 characters are allowed');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', repeat('a', 41), 4) $$, '23514', null, '41 characters are refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_ar, position) values ('d0000000-0000-4000-8000-00000000000a', repeat(chr(1575), 41), 4) $$, '23514', null, '41 Arabic characters are refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', ' padded', 4) $$, '23514', null, 'an untrimmed name is refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'a' || chr(7) || 'b', 4) $$, '23514', null, 'a control character is refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'a' || chr(10) || 'b', 4) $$, '23514', null, 'a line break is refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'x', 0) $$, '23514', null, 'position 0 is refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'x', 1001) $$, '23514', null, 'position 1001 is refused');
select lives_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', '<b>''; drop table public.gyms; --', 5) $$, 'hostile text is accepted as plain text');
select is((select name_en from public.gym_exercise_sections where name_en like '<b>%'), '<b>''; drop table public.gyms; --', 'and stored unchanged');
select ok(to_regclass('public.gyms') is not null, 'and no table was dropped');
select lives_ok($$ update public.gym_exercise_sections set name_en = 'Renamed', position = 2 where id = '51000000-0000-4000-8000-0000000000a3' $$, 'the owner renames and reorders a section');
select is((select name_en from public.gym_exercise_sections where id = '51000000-0000-4000-8000-0000000000a3'), 'Renamed', 'and it is stored');
select throws_ok($$ update public.gym_exercise_sections set updated_by = 'c0000000-0000-4000-8000-000000000002' where id = '51000000-0000-4000-8000-0000000000a3' $$, '42501', null, 'updated_by cannot be forged');
select throws_ok($$ update public.gym_exercise_sections set gym_id = 'd0000000-0000-4000-8000-00000000000b' where id = '51000000-0000-4000-8000-0000000000a3' $$, '42501', null, 'gym_id of a section cannot change');
select throws_ok($$ update public.gym_exercise_sections set parent_id = '51000000-0000-4000-8000-0000000000a1' where id = '51000000-0000-4000-8000-0000000000a2' $$, '42501', null, 'a section cannot get a parent later (no grant)');
select throws_ok($$ update public.gym_exercise_sections set id = gen_random_uuid() where id = '51000000-0000-4000-8000-0000000000a3' $$, '42501', null, 'the id of a section cannot change');
select throws_ok($$ update public.gym_exercise_sections set name_en = repeat('a', 41) where id = '51000000-0000-4000-8000-0000000000a3' $$, '23514', null, 'a rename is checked like an insert');
select throws_ok($$ delete from public.gym_exercise_sections where id = '51000000-0000-4000-8000-0000000000a1' $$, '23503', null, 'a section with a sub-section cannot be deleted');
select throws_ok($$ delete from public.gym_exercise_sections where id = '51000000-0000-4000-8000-0000000000c1' $$, '23503', null, 'a section holding an exercise cannot be deleted');
select throws_ok($$ delete from public.gym_exercise_sections where id = '51000000-0000-4000-8000-0000000000a3' $$, '23503', null, 'a section cannot be deleted before its sub-section');
select lives_ok($$ delete from public.gym_exercise_sections where name_en like '<b>%' $$, 'an empty section is deleted');
select lives_ok($$ delete from public.gym_exercise_sections where id = '51000000-0000-4000-8000-0000000000c3' $$, 'an empty sub-section is deleted');
reset role;
reset request.jwt.claims;

-- captain of gym A with templates_exercises ---------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'Captain section', 6) $$, 'a captain with templates_exercises adds a section');
select is((select updated_by from public.gym_exercise_sections where name_en = 'Captain section'), 'c0000000-0000-4000-8000-000000000002'::uuid, 'and updated_by is the captain');
select lives_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) select 'gx_capt0001', 'd0000000-0000-4000-8000-00000000000a', id, 'Captain move', 3, 12, 90, 2.5, 1 from public.gym_exercise_sections where name_en = 'Captain section' $$, 'adds a gym exercise');
select lives_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'face_pull', true) $$, 'hides an exercise');
select lives_ok($$ update public.gym_exercises set archived_at = now() where id = 'gx_capt0001' $$, 'archives it');
select lives_ok($$ delete from public.gym_exercise_sections where name_en = 'Captain section' $$, 'a section holding only an archived exercise can be deleted (0033)');
select is((select count(*)::int from public.gym_exercises where id = 'gx_capt0001'), 0, 'and the archived exercise goes with it');
select lives_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'Short-lived', 7) $$, 'a captain adds an empty section');
select lives_ok($$ delete from public.gym_exercise_sections where name_en = 'Short-lived' $$, 'and deletes it');
reset role;
reset request.jwt.claims;

-- The per-gym caps (as the owner, so the policies let the inserts in) -----------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position)
    select 'd0000000-0000-4000-8000-00000000000a', 'Limit ' || i, 7
    from generate_series(1, 50 - (select count(*)::int from public.gym_exercise_sections where gym_id = 'd0000000-0000-4000-8000-00000000000a')) as i $$,
  'a gym may hold 50 sections');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', 'one more', 7) $$, '23514', 'too_many_sections', 'the 51st section of a gym is refused');
select throws_ok($$ insert into public.gym_exercise_sections (gym_id, parent_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a1', 'one more sub', 7) $$, '23514', 'too_many_sections', 'a sub-section counts too');
select lives_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position)
    select 'gx_' || lpad(i::text, 6, '0'), 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'Bulk', 3, 12, 90, 2.5, 1
    from generate_series(1, 500 - (select count(*)::int from public.gym_exercises where gym_id = 'd0000000-0000-4000-8000-00000000000a')) as i $$,
  'a gym may hold 500 gym exercises (archived ones count)');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_onemore1', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 2.5, 1) $$, '23514', 'too_many_gym_exercises', 'the 501st gym exercise is refused');
select lives_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden)
    select 'd0000000-0000-4000-8000-00000000000a', 'lib_' || i, true
    from generate_series(1, 1000 - (select count(*)::int from public.gym_exercise_placement where gym_id = 'd0000000-0000-4000-8000-00000000000a')) as i $$,
  'a gym may hold 1000 placements');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'lib_one_more', true) $$, '23514', 'too_many_placements', 'the 1001st placement is refused');
reset role;
reset request.jwt.claims;

-- Another gym has its own count.
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select lives_ok($$ insert into public.gym_exercise_sections (gym_id, name_en, position) values ('d0000000-0000-4000-8000-00000000000b', 'B is not full', 2) $$, 'another gym has its own count');
reset role;
reset request.jwt.claims;

-- Deleting a gym removes everything of it (restrict foreign keys between the
-- tables must not block the cascade) --------------------------------------------
select lives_ok($$ delete from public.gyms where id = 'd0000000-0000-4000-8000-00000000000b' $$, 'a gym with sections, exercises and placements can be deleted');
select is((select count(*)::int from public.gym_exercise_sections where gym_id = 'd0000000-0000-4000-8000-00000000000b')
        + (select count(*)::int from public.gym_exercises where gym_id = 'd0000000-0000-4000-8000-00000000000b')
        + (select count(*)::int from public.gym_exercise_placement where gym_id = 'd0000000-0000-4000-8000-00000000000b'), 0, 'and all of its rows go with it');
select lives_ok($$ delete from public.gyms where id = 'd0000000-0000-4000-8000-00000000000a' $$, 'a full gym (nested sections, 500 exercises, 1000 placements) can be deleted');
select is((select count(*)::int from public.gym_exercise_sections) + (select count(*)::int from public.gym_exercises) + (select count(*)::int from public.gym_exercise_placement), 0, 'and nothing is left');

select * from finish();
rollback;
