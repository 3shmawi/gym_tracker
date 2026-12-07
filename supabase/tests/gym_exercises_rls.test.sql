-- Row Level Security, rules and limits for gym_exercises (pgTAP, migration 0032).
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
-- the gym exercise gx_aaaaaa. A4 holds only an archived exercise; gx_media01
-- (in C1) has pictures, a video and steps (0033: they go when it is deleted).
insert into public.gym_exercise_sections (id, gym_id, parent_id, name_ar, name_en, position) values
  ('51000000-0000-4000-8000-0000000000a1', 'd0000000-0000-4000-8000-00000000000a', null, 'إحماء', 'Warm-up', 1),
  ('51000000-0000-4000-8000-0000000000c1', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a1', '', 'Cardio', 1),
  ('51000000-0000-4000-8000-0000000000a2', 'd0000000-0000-4000-8000-00000000000a', null, '', 'Empty one', 2),
  ('51000000-0000-4000-8000-0000000000a3', 'd0000000-0000-4000-8000-00000000000a', null, 'قسم', 'Section X', 3),
  ('51000000-0000-4000-8000-0000000000c3', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a3', '', 'Sub X', 1),
  ('51000000-0000-4000-8000-0000000000a4', 'd0000000-0000-4000-8000-00000000000a', null, '', 'Archive only', 4),
  ('51000000-0000-4000-8000-0000000000b1', 'd0000000-0000-4000-8000-00000000000b', null, '', 'Gym B section', 1);
insert into public.gym_exercises (id, gym_id, section_id, name_ar, name_en, sets, reps, rest_seconds, step, unit, position) values
  ('gx_aaaaaa', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', '', 'Rowing', 3, 12, 90, 2.5, 'kg', 1),
  ('gx_media01', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', '', 'With media', 3, 12, 90, 2.5, 'kg', 2),
  ('gx_oldonly', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a4', '', 'Old one', 3, 12, 90, 2.5, 'kg', 1),
  ('gx_bbbbbb', 'd0000000-0000-4000-8000-00000000000b', '51000000-0000-4000-8000-0000000000b1', '', 'Gym B move', 3, 12, 90, 2.5, 'kg', 1);
insert into public.gym_exercise_placement (gym_id, exercise_id, section_id, hidden) values
  ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', '51000000-0000-4000-8000-0000000000a1', false),
  ('d0000000-0000-4000-8000-00000000000a', 'plank', null, true),
  ('d0000000-0000-4000-8000-00000000000b', 'pec_deck', null, true);
update public.gym_exercises set archived_at = now() where id = 'gx_oldonly';
insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position) values
  ('d0000000-0000-4000-8000-00000000000a', 'gx_media01', 'exercises/ek-0001-tension', 1),
  ('d0000000-0000-4000-8000-00000000000a', 'gx_media01', 'exercises/ek-0001-relaxation', 2),
  ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 'exercises/ek-0002-tension', 1);
insert into public.gym_exercise_videos (gym_id, exercise_id, video_id) values
  ('d0000000-0000-4000-8000-00000000000a', 'gx_media01', 'mCEIUZySRPY');
insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values
  ('d0000000-0000-4000-8000-00000000000a', 'gx_media01', 1, 'اسحب', 'Pull');

select plan(51);
-- owner of gym A: gym exercises ---------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_ar, name_en, sets, reps, rest_seconds, step, unit, position) values ('gx_m3k9w2a1', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'تمرين', 'Sled push', 4, 20, 60, 1.25, 'plate', 2) $$, 'the owner adds a gym exercise');
select is((select updated_by from public.gym_exercises where id = 'gx_m3k9w2a1'), 'c0000000-0000-4000-8000-000000000001'::uuid, 'updated_by is stamped by the database');
select lives_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, unit, position) values ('gx_hold0001', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000a1', 'Dead hang', 1, 1, 0, 0.5, 'seconds', 1) $$, 'a gym exercise may sit in a top-level section, in seconds, with no rest');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_m3k9w2a1', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'Again', 3, 12, 90, 2.5, 1) $$, '23505', null, 'a reused id is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_aaaaaa', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'Again', 3, 12, 90, 2.5, 1) $$, '23505', null, 'an existing id is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_bbbbbb', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'Steal', 3, 12, 90, 2.5, 1) $$, '23505', null, 'another gym''s id cannot be reused either');
select throws_ok($$ update public.gym_exercises set id = 'gx_changed1' where id = 'gx_m3k9w2a1' $$, '42501', null, 'the id of a gym exercise cannot change');
select throws_ok($$ update public.gym_exercises set gym_id = 'd0000000-0000-4000-8000-00000000000b' where id = 'gx_m3k9w2a1' $$, '42501', null, 'the gym of a gym exercise cannot change');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_ab', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 2.5, 1) $$, '23514', null, 'an id shorter than gx_ + 6 is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_' || repeat('a', 21), 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 2.5, 1) $$, '23514', null, 'an id longer than gx_ + 20 is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('GX_ABCDEF', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 2.5, 1) $$, '23514', null, 'an upper-case id is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('ex-abcdefg', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 2.5, 1) $$, '23514', null, 'a plan-written id is not a gym exercise id');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_ab-cdef', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 2.5, 1) $$, '23514', null, 'an id with a dash is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_ar, name_en, sets, reps, rest_seconds, step, position) values ('gx_noname1', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', '', '', 3, 12, 90, 2.5, 1) $$, '23514', null, 'both names empty is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_longnm1', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', repeat('a', 41), 3, 12, 90, 2.5, 1) $$, '23514', null, 'a 41 character name is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_ctrlnm1', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'a' || chr(0 + 9) || 'b', 3, 12, 90, 2.5, 1) $$, '23514', null, 'a tab in a name is refused');
select lives_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_hostile1', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', '<img src=x onerror=alert(1)>', 3, 12, 90, 2.5, 3) $$, 'markup in a name is plain text');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_sets000', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 0, 12, 90, 2.5, 1) $$, '23514', null, '0 sets is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_sets011', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 11, 12, 90, 2.5, 1) $$, '23514', null, '11 sets are refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_reps000', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 0, 90, 2.5, 1) $$, '23514', null, '0 reps is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_reps101', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 101, 90, 2.5, 1) $$, '23514', null, '101 reps are refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_rest007', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 7, 2.5, 1) $$, '23514', null, 'a rest that is not a multiple of 15 is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_rest615', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 615, 2.5, 1) $$, '23514', null, 'a rest over 600 is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_restneg', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, -15, 2.5, 1) $$, '23514', null, 'a negative rest is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_step000', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 0, 1) $$, '23514', null, 'a weight step of 0 is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_step051', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 50.5, 1) $$, '23514', null, 'a weight step over 50 is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, unit, position) values ('gx_unitlb1', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 2.5, 'lb', 1) $$, '23514', null, 'the unit lb is refused (plans have no lb)');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_pos0000', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 2.5, 0) $$, '23514', null, 'position 0 is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_pos10001', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 2.5, 10001) $$, '23514', null, 'position 10001 is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position) values ('gx_nosect01', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000ff', 'x', 3, 12, 90, 2.5, 1) $$, '22023', 'section_other_gym', 'an unknown section is refused');
select throws_ok($$ insert into public.gym_exercises (id, gym_id, section_id, name_en, sets, reps, rest_seconds, step, position, archived_at) values ('gx_arch0001', 'd0000000-0000-4000-8000-00000000000a', '51000000-0000-4000-8000-0000000000c1', 'x', 3, 12, 90, 2.5, 1, now()) $$, '42501', null, 'a new exercise cannot be born archived (no insert grant)');
select lives_ok($$ update public.gym_exercises set name_en = 'Sled', sets = 5, reps = 8, rest_seconds = 120, step = 5, unit = 'reps', position = 4, section_id = '51000000-0000-4000-8000-0000000000a1' where id = 'gx_m3k9w2a1' $$, 'the owner edits and moves a gym exercise');
select is((select section_id from public.gym_exercises where id = 'gx_m3k9w2a1'), '51000000-0000-4000-8000-0000000000a1'::uuid, 'and it is stored');
select throws_ok($$ update public.gym_exercises set section_id = '51000000-0000-4000-8000-0000000000b1' where id = 'gx_m3k9w2a1' $$, '22023', 'section_other_gym', 'a gym exercise cannot be moved to another gym''s section');
select throws_ok($$ update public.gym_exercises set updated_by = 'c0000000-0000-4000-8000-000000000002' where id = 'gx_m3k9w2a1' $$, '42501', null, 'updated_by of a gym exercise cannot be forged');
select throws_ok($$ update public.gym_exercises set sets = 11 where id = 'gx_m3k9w2a1' $$, '23514', null, 'an edit is checked like an insert');
select lives_ok($$ update public.gym_exercises set archived_at = '2001-01-01T00:00:00Z' where id = 'gx_m3k9w2a1' $$, 'the owner archives a gym exercise');
select ok((select archived_at > now() - interval '1 minute' from public.gym_exercises where id = 'gx_m3k9w2a1'), 'and the archive time is the database''s, not the client''s');
select lives_ok($$ update public.gym_exercises set archived_at = null where id = 'gx_m3k9w2a1' $$, 'un-archiving is accepted without error');
select ok((select archived_at is not null from public.gym_exercises where id = 'gx_m3k9w2a1'), 'but an archived exercise stays archived');
select throws_ok($$ delete from public.gym_exercise_sections where id = '51000000-0000-4000-8000-0000000000a1' $$, '23503', null, 'a section holding an archived exercise (and placements) still cannot be deleted');
-- delete (0033)
select results_eq($$ with c as (delete from public.gym_exercises where id = 'gx_media01' returning 1) select count(*)::int from c $$, $$ values (1) $$, 'the owner deletes a gym exercise');
select is((select count(*)::int from public.gym_exercise_images where exercise_id = 'gx_media01'), 0, 'its pictures go with it');
select is((select count(*)::int from public.gym_exercise_videos where exercise_id = 'gx_media01'), 0, 'its video goes with it');
select is((select count(*)::int from public.gym_exercise_steps where exercise_id = 'gx_media01'), 0, 'its steps go with it');
select is((select count(*)::int from public.gym_exercise_images where exercise_id = 'pec_deck'), 1, 'other exercises keep their pictures');
select results_eq($$ with c as (delete from public.gym_exercises where id = 'gx_m3k9w2a1' returning 1) select count(*)::int from c $$, $$ values (1) $$, 'the owner deletes an archived gym exercise');
select results_eq($$ with c as (delete from public.gym_exercises where id = 'gx_bbbbbb' returning 1) select count(*)::int from c $$, $$ values (0) $$, 'the owner of A cannot delete gym B''s exercise');
select lives_ok($$ delete from public.gym_exercise_sections where id = '51000000-0000-4000-8000-0000000000a4' $$, 'a section holding only archived exercises can be deleted');
select is((select count(*)::int from public.gym_exercises where id = 'gx_oldonly'), 0, 'and its archived exercises go with it');
select throws_ok($$ delete from public.gym_exercise_sections where id = '51000000-0000-4000-8000-0000000000c1' $$, '23503', null, 'a section holding a live exercise still cannot be deleted');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
