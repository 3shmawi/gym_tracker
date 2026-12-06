-- Row Level Security and limits for gym_exercise_steps (pgTAP, migration 0029).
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

-- Gym A: two steps for flat_db_press. Gym B: one.
insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values
  ('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', 1, 'استلقِ على البنش', 'Lie on the bench'),
  ('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', 2, '', 'Press the dumbbells up'),
  ('d0000000-0000-4000-8000-00000000000b', 'flat_db_press', 1, 'خطوة ب', 'Gym B step');

select plan(70);

-- Shape ---------------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.gym_exercise_steps'::regclass),
  'RLS is enabled on gym_exercise_steps');
select is((select proconfig from pg_proc where oid = 'private.gym_exercise_steps_guard()'::regprocedure),
  array['search_path=""'], 'the trigger function pins its search_path');
select is((select proconfig from pg_proc where oid = 'public.set_gym_exercise_steps(uuid, text, jsonb)'::regprocedure),
  array['search_path=""'], 'the save function pins its search_path');
select is((select prosecdef from pg_proc where oid = 'public.set_gym_exercise_steps(uuid, text, jsonb)'::regprocedure),
  false, 'the save function runs as the caller (RLS applies)');
select ok(not has_function_privilege('anon', 'public.set_gym_exercise_steps(uuid, text, jsonb)', 'execute'),
  'anon cannot call the save function');
select ok(not has_table_privilege('authenticated', 'public.gym_exercise_steps', 'update'),
  'authenticated has no update grant (a save is delete + insert)');

-- anon ----------------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.gym_exercise_steps $$, '42501', null, 'anon cannot read gym steps');
select throws_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 1, 'x', 'y') $$, '42501', null, 'anon cannot add a step');
select throws_ok($$ delete from public.gym_exercise_steps $$, '42501', null, 'anon cannot delete steps');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'pec_deck', '[]'::jsonb) $$, '42501', null, 'anon cannot call the save function');
reset role;
reset request.jwt.claims;

-- active trainee of gym A ---------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}';
select results_eq($$ select position::int from public.gym_exercise_steps order by position $$,
  $$ values (1), (2) $$, 'an active trainee reads their gym''s steps, and only those');
select is((select count(*)::int from public.gym_exercise_steps where gym_id = 'd0000000-0000-4000-8000-00000000000b'), 0, 'a trainee reads nothing of gym B');
select throws_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 1, 'x', 'y') $$, '42501', null, 'a trainee cannot add a step');
select results_eq($$ with c as (delete from public.gym_exercise_steps returning 1) select count(*)::int from c $$,
  $$ values (0) $$, 'a trainee cannot remove steps');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', '[{"ar":"x","en":"y"}]'::jsonb) $$, '42501', null, 'a trainee cannot call the save function');
reset role;
reset request.jwt.claims;

-- ended trainee of gym A ------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":true}';
select is((select count(*)::int from public.gym_exercise_steps), 0, 'an ended member reads nothing');
reset role;
reset request.jwt.claims;

-- owner of gym B ----------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select results_eq($$ select text_en from public.gym_exercise_steps $$,
  $$ values ('Gym B step'::text) $$, 'another gym''s owner reads only their own gym');
select throws_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 1, 'x', 'y') $$, '42501', null, 'another gym''s owner cannot add to gym A');
select results_eq($$ with c as (delete from public.gym_exercise_steps where gym_id = 'd0000000-0000-4000-8000-00000000000a' returning 1) select count(*)::int from c $$,
  $$ values (0) $$, 'another gym''s owner cannot remove gym A''s steps');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', '[]'::jsonb) $$, '42501', null, 'another gym''s owner cannot save gym A''s list');
select is((select count(*)::int from public.gym_exercise_steps where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 0, 'and still reads nothing of gym A');
reset role;
reset request.jwt.claims;

-- captain of gym A without permissions ---------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.gym_exercise_steps), 2, 'a captain without permissions still reads the gym''s steps');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'flat_db_press', '[{"ar":"x","en":"y"}]'::jsonb) $$, '42501', null, 'a captain without templates_exercises cannot save steps');
select throws_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 1, 'x', 'y') $$, '42501', null, 'nor insert one');
select results_eq($$ with c as (delete from public.gym_exercise_steps returning 1) select count(*)::int from c $$,
  $$ values (0) $$, 'nor delete steps');
reset role;
reset request.jwt.claims;

-- owner of gym A ------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'pec_deck', '[{"ar":"أولى","en":"First"},{"ar":"","en":"Second"},{"ar":"ثالثة","en":""}]'::jsonb) $$, 'the owner saves a list');
select results_eq($$ select position::int, text_ar, text_en from public.gym_exercise_steps
    where gym_id = 'd0000000-0000-4000-8000-00000000000a' and exercise_id = 'pec_deck' order by position $$,
  $$ values (1, 'أولى', 'First'), (2, '', 'Second'), (3, 'ثالثة', '') $$, 'the list is stored in order from 1, either language may be empty');
select is((select updated_by from public.gym_exercise_steps where exercise_id = 'pec_deck' and position = 1),
  'c0000000-0000-4000-8000-000000000001'::uuid, 'updated_by is stamped by the database');
select lives_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'pec_deck', '[{"en":"Only one"}]'::jsonb) $$, 'saving again replaces the list (a missing language is empty)');
select results_eq($$ select position::int, text_ar, text_en from public.gym_exercise_steps
    where gym_id = 'd0000000-0000-4000-8000-00000000000a' and exercise_id = 'pec_deck' order by position $$,
  $$ values (1, '', 'Only one') $$, 'the old rows are gone');
select is((select count(*)::int from public.gym_exercise_steps where gym_id = 'd0000000-0000-4000-8000-00000000000a' and exercise_id = 'flat_db_press'), 2,
  'other exercises are untouched');
select lives_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'pec_deck', '[]'::jsonb) $$, 'an empty list is accepted');
select is((select count(*)::int from public.gym_exercise_steps where gym_id = 'd0000000-0000-4000-8000-00000000000a' and exercise_id = 'pec_deck'), 0,
  'an empty list removes the gym''s steps');
select lives_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'pec_deck', '[{"en":"1"},{"en":"2"},{"en":"3"},{"en":"4"},{"en":"5"},{"en":"6"},{"en":"7"},{"en":"8"}]'::jsonb) $$, 'eight steps are allowed');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'pec_deck', '[{"en":"1"},{"en":"2"},{"en":"3"},{"en":"4"},{"en":"5"},{"en":"6"},{"en":"7"},{"en":"8"},{"en":"9"}]'::jsonb) $$,
  '23514', 'too_many_steps', 'nine steps are refused');
select is((select count(*)::int from public.gym_exercise_steps where gym_id = 'd0000000-0000-4000-8000-00000000000a' and exercise_id = 'pec_deck'), 8,
  'a refused save leaves the old list');
select throws_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 9, '', 'x') $$, '23514', null, 'position 9 is refused');
select throws_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 0, '', 'x') $$, '23514', null, 'position 0 is refused');
select throws_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 1, '', 'x') $$, '23505', null, 'a duplicate position is refused');
select lives_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', jsonb_build_array(jsonb_build_object('en', repeat('a', 300)))) $$, '300 characters are allowed');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', jsonb_build_array(jsonb_build_object('en', repeat('a', 301)))) $$,
  '23514', null, '301 characters are refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', jsonb_build_array(jsonb_build_object('ar', repeat(chr(1575), 301)))) $$,
  '23514', null, '301 Arabic characters are refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', '[{"ar":"","en":""}]'::jsonb) $$, '23514', null, 'a step with both languages empty is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', '[{"en":"  padded "}]'::jsonb) $$, '23514', null, 'an untrimmed text is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', jsonb_build_array(jsonb_build_object('en', 'a' || chr(7) || 'b'))) $$,
  '23514', null, 'a control character is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', jsonb_build_array(jsonb_build_object('en', 'a' || chr(10) || 'b'))) $$,
  '23514', null, 'a line break is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', '{"en":"x"}'::jsonb) $$, '22023', 'invalid_list', 'an object instead of a list is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', '"text"'::jsonb) $$, '22023', 'invalid_list', 'a string instead of a list is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', '["text"]'::jsonb) $$, '22023', 'invalid_list', 'a list of strings is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', '[{"en":5}]'::jsonb) $$, '22023', 'invalid_list', 'a non-string text is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', '[{"ar":null,"en":"x"}]'::jsonb) $$, '22023', 'invalid_list', 'a null text is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', null) $$, '22023', 'invalid_list', 'a null list is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'DROP TABLE', '[{"en":"x"}]'::jsonb) $$, '23514', null, 'a crafted exercise id is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', '../plans', '[{"en":"x"}]'::jsonb) $$, '23514', null, 'a path-like exercise id is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'Flat_DB_Press', '[{"en":"x"}]'::jsonb) $$, '23514', null, 'an upper-case exercise id is refused');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', repeat('a', 65), '[{"en":"x"}]'::jsonb) $$, '23514', null, 'an exercise id over 64 characters is refused');
select lives_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'ex-m3k9w2a1b-2', '[{"en":"plan exercise"}]'::jsonb) $$, 'a plan exercise id is accepted');
select lives_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'lat_pull', jsonb_build_array(jsonb_build_object('en', '''; drop table public.gyms; --'))) $$,
  'injection-like text is accepted as plain text');
select is((select text_en from public.gym_exercise_steps where gym_id = 'd0000000-0000-4000-8000-00000000000a' and exercise_id = 'lat_pull'),
  '''; drop table public.gyms; --', 'and stored unchanged');
select ok(to_regclass('public.gyms') is not null, 'and no table was dropped');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000b', 'flat_db_press', '[{"en":"x"}]'::jsonb) $$, '42501', null, 'the owner of A cannot save into gym B');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-0000000000ff', 'pec_deck', '[]'::jsonb) $$, '42501', null, 'nor into an unknown gym');
reset role;
reset request.jwt.claims;

-- captain of gym A with templates_exercises ---------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000a', 'pec_deck', '[{"ar":"كابتن","en":"Captain"}]'::jsonb) $$, 'a captain with templates_exercises saves steps');
select is((select updated_by from public.gym_exercise_steps where exercise_id = 'pec_deck' and position = 1),
  'c0000000-0000-4000-8000-000000000002'::uuid, 'and updated_by is the captain');
select throws_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 1, '', 'y') $$, '23505', null, 'the table refuses a duplicate step');
select throws_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_en, updated_by) values ('d0000000-0000-4000-8000-00000000000a', 'pec_deck', 3, 'x', 'c0000000-0000-4000-8000-000000000001') $$,
  '42501', null, 'updated_by cannot be forged');
select throws_ok($$ update public.gym_exercise_steps set text_en = 'x' where exercise_id = 'pec_deck' $$,
  '42501', null, 'a step cannot be updated in place');
select throws_ok($$ select public.set_gym_exercise_steps('d0000000-0000-4000-8000-00000000000b', 'pec_deck', '[]'::jsonb) $$, '42501', null, 'the captain cannot save into gym B');
reset role;
reset request.jwt.claims;

-- The per-gym cap (as the owner, so the policy lets the inserts in).
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_en)
    select 'd0000000-0000-4000-8000-00000000000a', 'cap_' || e, 1, 'x'
    from generate_series(1, 4000 - (select count(*)::int from public.gym_exercise_steps where gym_id = 'd0000000-0000-4000-8000-00000000000a')) as e $$,
  'a gym may hold 4000 steps');
select throws_ok($$ insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en) values ('d0000000-0000-4000-8000-00000000000a', 'one_more', 1, '', 'x') $$, '23514', 'too_many_steps_in_gym', 'the 4001st step of a gym is refused');
reset role;
reset request.jwt.claims;

select * from finish();
rollback;
