-- Row Level Security, rules and limits for gym_exercise_placement (pgTAP, migration 0030).
-- Fixture shared with the sections file. The other two tables of the migration are in gym_exercise_sections_rls.test.sql.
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

select plan(20);
-- owner of gym A: placement -------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, section_id) values ('d0000000-0000-4000-8000-00000000000a', 'abs', '51000000-0000-4000-8000-0000000000c1') $$, 'a library exercise is moved into a section');
select is((select updated_by from public.gym_exercise_placement where exercise_id = 'abs' and gym_id = 'd0000000-0000-4000-8000-00000000000a'), 'c0000000-0000-4000-8000-000000000001'::uuid, 'updated_by is stamped by the database');
select lives_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, section_id) values ('d0000000-0000-4000-8000-00000000000a', 'ex-m3k9w2a1b-2', '51000000-0000-4000-8000-0000000000a2') $$, 'a plan-written exercise is moved into a section');
select lives_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'leg_curl', true) $$, 'a library exercise is hidden');
select lives_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, section_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'leg_press', '51000000-0000-4000-8000-0000000000a1', true) $$, 'a row may be both placed and hidden');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, section_id) values ('d0000000-0000-4000-8000-00000000000a', 'gx_aaaaaa', '51000000-0000-4000-8000-0000000000a1') $$, '23514', null, 'a gym exercise cannot have a placement (it has its own section)');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'gx_hold0001', true) $$, '23514', null, 'nor be hidden through one');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, section_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'face_pull', null, false) $$, '23514', null, 'a row that is neither placed nor hidden is refused');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'abs', true) $$, '23505', null, 'one row per exercise and gym');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', 'DROP TABLE', true) $$, '23514', null, 'a crafted exercise id is refused');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', '../plans', true) $$, '23514', null, 'a path-like exercise id is refused');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, hidden) values ('d0000000-0000-4000-8000-00000000000a', repeat('a', 65), true) $$, '23514', null, 'an exercise id over 64 characters is refused');
select throws_ok($$ insert into public.gym_exercise_placement (gym_id, exercise_id, section_id) values ('d0000000-0000-4000-8000-00000000000a', 'face_pull', '51000000-0000-4000-8000-0000000000ff') $$, '22023', 'section_other_gym', 'an unknown section is refused');
select lives_ok($$ update public.gym_exercise_placement set section_id = '51000000-0000-4000-8000-0000000000a2', hidden = false where exercise_id = 'abs' and gym_id = 'd0000000-0000-4000-8000-00000000000a' $$, 'a placement is moved to another section');
select throws_ok($$ update public.gym_exercise_placement set section_id = '51000000-0000-4000-8000-0000000000b1' where exercise_id = 'abs' and gym_id = 'd0000000-0000-4000-8000-00000000000a' $$, '22023', 'section_other_gym', 'but not into another gym''s section');
select throws_ok($$ update public.gym_exercise_placement set exercise_id = 'plank' where exercise_id = 'abs' and gym_id = 'd0000000-0000-4000-8000-00000000000a' $$, '42501', null, 'the exercise of a placement cannot change');
select throws_ok($$ update public.gym_exercise_placement set gym_id = 'd0000000-0000-4000-8000-00000000000b' where exercise_id = 'abs' and gym_id = 'd0000000-0000-4000-8000-00000000000a' $$, '42501', null, 'the gym of a placement cannot change');
select throws_ok($$ update public.gym_exercise_placement set section_id = null, hidden = false where exercise_id = 'abs' and gym_id = 'd0000000-0000-4000-8000-00000000000a' $$, '23514', null, 'a placement cannot become neither placed nor hidden');
select lives_ok($$ delete from public.gym_exercise_placement where exercise_id = 'abs' and gym_id = 'd0000000-0000-4000-8000-00000000000a' $$, 'back to its own section deletes the placement');
select throws_ok($$ delete from public.gym_exercise_sections where id = '51000000-0000-4000-8000-0000000000a2' $$, '23503', null, 'a section with a placement cannot be deleted');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
