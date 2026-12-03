-- pgTAP for notes, part 3 (migration 0026, docs/designs/notes.md §3).
-- Run: supabase test db   (docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   a2: permanent user with a person, solo                (person c2)
--   a3: anonymous gym trainee with a person               (person c3, gym A)
--   a4: permanent captain of gym A with a person          (person c4)
--   a5: anonymous user without a person
insert into auth.users (id, is_anonymous) values
  ('a0000000-0000-4000-8000-000000000002', false),
  ('a0000000-0000-4000-8000-000000000003', true),
  ('a0000000-0000-4000-8000-000000000004', false),
  ('a0000000-0000-4000-8000-000000000005', true);
insert into public.gyms (id, name) values ('d0000000-0000-4000-8000-00000000000a', 'Gym A');
insert into public.people (id, auth_user_id, display_name) values
  ('c0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002', 'Solo 2'),
  ('c0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003', 'Trainee 3'),
  ('c0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000004', 'Captain 4');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000003', 'Trainee 3', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000004', 'Captain 4', 'captain', 'active', now());

select plan(34);

-- ---- The table -----------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.personal_notes'::regclass), 'RLS is enabled on personal_notes');

-- ---- anon: nothing -------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.personal_notes $$, '42501', null, 'anon cannot read notes');
select throws_ok($$ select public.save_personal_notes('[]') $$, '42501', null, 'anon cannot save notes');
reset role;
reset request.jwt.claims;

-- ---- A user without a person ------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":true}';
select throws_ok($$ select public.save_personal_notes('[]') $$, '42501', 'forbidden', 'a user without a person cannot save notes');
reset role;
reset request.jwt.claims;

-- ---- Saving --------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}';
select is(
  public.save_personal_notes('[
    {"client_id":"11111111-1111-4111-8111-111111111111","body":"Seat on 4","exercise_id":"flat_db_press","day_id":"day-1","created_at":"2026-12-01T18:00:00Z","updated_at":"2026-12-01T18:00:00Z"},
    {"client_id":"22222222-2222-4222-8222-222222222222","body":"Gym was full\nlegs first","created_at":"2026-12-01T19:00:00Z","updated_at":"2026-12-01T19:00:00Z"}
  ]'::jsonb) -> 'stored',
  '["11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222"]'::jsonb,
  'a trainee saves their notes (a gym member backs up too)');
select is((select count(*)::int from public.personal_notes), 2, 'and reads them back');
select is((select body from public.personal_notes where client_id = '11111111-1111-4111-8111-111111111111'), 'Seat on 4', 'the text is kept as written');
select is((select exercise_id from public.personal_notes where client_id = '11111111-1111-4111-8111-111111111111'), 'flat_db_press', 'with its exercise');

-- the phone's version replaces the stored one; a delete deletes
select is(
  public.save_personal_notes('[
    {"client_id":"11111111-1111-4111-8111-111111111111","body":"Seat on 5","created_at":"2026-12-01T18:00:00Z","updated_at":"2026-12-02T18:00:00Z"},
    {"client_id":"22222222-2222-4222-8222-222222222222","deleted":true},
    {"client_id":"99999999-9999-4999-8999-999999999999","deleted":true}
  ]'::jsonb) -> 'deleted',
  '["22222222-2222-4222-8222-222222222222", "99999999-9999-4999-8999-999999999999"]'::jsonb,
  'deletes are confirmed, also for a note the server never had');
select is((select body from public.personal_notes where client_id = '11111111-1111-4111-8111-111111111111'), 'Seat on 5', 'an edit replaces the stored text');
select is((select exercise_id from public.personal_notes where client_id = '11111111-1111-4111-8111-111111111111'), null, '... and the link (unlinked)');
select is((select count(*)::int from public.personal_notes where client_id = '22222222-2222-4222-8222-222222222222'), 0, 'a deleted note is gone (no tombstone kept)');

-- hostile and broken items: refused one by one, the others stored
select is(
  jsonb_array_length(public.save_personal_notes('[
    {"client_id":"33333333-3333-4333-8333-333333333331","body":"","created_at":"2026-12-01T18:00:00Z","updated_at":"2026-12-01T18:00:00Z"},
    {"client_id":"33333333-3333-4333-8333-333333333332","body":"   \n  ","created_at":"2026-12-01T18:00:00Z","updated_at":"2026-12-01T18:00:00Z"},
    {"client_id":"33333333-3333-4333-8333-333333333333","body":"ok","created_at":"not a date","updated_at":"2026-12-01T18:00:00Z"},
    {"client_id":"33333333-3333-4333-8333-333333333334","body":"x","exercise_id":"../etc","created_at":"2026-12-01T18:00:00Z","updated_at":"2026-12-01T18:00:00Z"},
    {"client_id":"33333333-3333-4333-8333-333333333335","body":"x","day_id":7,"created_at":"2026-12-01T18:00:00Z","updated_at":"2026-12-01T18:00:00Z"},
    {"client_id":"33333333-3333-4333-8333-333333333336","body":"future","created_at":"2030-01-01T00:00:00Z","updated_at":"2030-01-01T00:00:00Z"},
    {"client_id":"33333333-3333-4333-8333-333333333337","body":"old","created_at":"2019-01-01T00:00:00Z","updated_at":"2019-01-01T00:00:00Z"},
    {"client_id":"33333333-3333-4333-8333-333333333338","body":"edited before written","created_at":"2026-12-01T18:00:00Z","updated_at":"2026-11-01T18:00:00Z"},
    {"client_id":"not-a-uuid","body":"x","created_at":"2026-12-01T18:00:00Z","updated_at":"2026-12-01T18:00:00Z"},
    {"body":"no id","created_at":"2026-12-01T18:00:00Z","updated_at":"2026-12-01T18:00:00Z"},
    7
  ]'::jsonb) -> 'refused'),
  11, 'every broken item is refused (empty, blank, bad date, bad ids, future, too old, edited before written, no id, not an object)');
select is(
  public.save_personal_notes(jsonb_build_array(jsonb_build_object(
    'client_id', '44444444-4444-4444-8444-444444444441', 'body', repeat('x', 1001),
    'created_at', '2026-12-01T18:00:00Z', 'updated_at', '2026-12-01T18:00:00Z'))) -> 'refused' -> 0 ->> 'reason',
  'invalid_note', '1001 characters are refused');
select is(
  public.save_personal_notes(jsonb_build_array(jsonb_build_object(
    'client_id', '44444444-4444-4444-8444-444444444442', 'body', repeat('💪', 1000),
    'created_at', '2026-12-01T18:00:00Z', 'updated_at', '2026-12-01T18:00:00Z'))) -> 'stored' ->> 0,
  '44444444-4444-4444-8444-444444444442', '1000 emoji are 1000 characters, like on the phone');
select is(
  public.save_personal_notes(jsonb_build_array(jsonb_build_object(
    'client_id', '44444444-4444-4444-8444-444444444443', 'body', array_to_string(array_fill('x'::text, array[21]), E'\n'),
    'created_at', '2026-12-01T18:00:00Z', 'updated_at', '2026-12-01T18:00:00Z'))) -> 'refused' -> 0 ->> 'reason',
  'invalid_note', '21 lines are refused');
select is(
  public.save_personal_notes(jsonb_build_array(jsonb_build_object(
    'client_id', '44444444-4444-4444-8444-444444444444', 'body', 'tab' || chr(9) || 'here',
    'created_at', '2026-12-01T18:00:00Z', 'updated_at', '2026-12-01T18:00:00Z'))) -> 'refused' -> 0 ->> 'reason',
  'invalid_note', 'control characters are refused');
select lives_ok($$ select public.save_personal_notes('[{"client_id":"55555555-5555-4555-8555-555555555555","body":"''; drop table personal_notes; --","created_at":"2026-12-01T18:00:00Z","updated_at":"2026-12-01T18:00:00Z"}]') $$, 'an injection-like note is plain text: saved as it is, never run');
select is((select body from public.personal_notes where client_id = '55555555-5555-4555-8555-555555555555'), '''; drop table personal_notes; --', '... and read back unchanged');

-- whole-call errors
select throws_ok($$ select public.save_personal_notes('{}') $$, '22023', 'invalid_notes', 'not an array is refused');
select throws_ok($$ select public.save_personal_notes((select jsonb_agg('{}'::jsonb) from generate_series(1, 101))) $$, '22023', 'invalid_notes', 'more than 100 items are refused');
select throws_ok($$ select public.save_personal_notes('[{"client_id":"66666666-6666-4666-8666-666666666666","deleted":true},{"client_id":"66666666-6666-4666-8666-666666666666","deleted":true}]') $$, '22023', 'invalid_notes', 'the same note twice in one call is refused');

-- no direct writes
select throws_ok($$ insert into public.personal_notes (person_id, client_id, body, created_at, updated_at) values ('c0000000-0000-4000-8000-000000000003', '77777777-7777-4777-8777-777777777777', 'x', now(), now()) $$, '42501', null, 'no direct insert');
select throws_ok($$ update public.personal_notes set body = 'changed' $$, '42501', null, 'no direct update');
select throws_ok($$ delete from public.personal_notes $$, '42501', null, 'no direct delete');
reset role;
reset request.jwt.claims;

-- ---- Nobody else reads them, not even the trainee's captain -----------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.personal_notes), 0, 'the captain of the trainee''s gym cannot read their notes');
select is(
  public.save_personal_notes('[{"client_id":"11111111-1111-4111-8111-111111111111","deleted":true}]'::jsonb) -> 'deleted' ->> 0,
  '11111111-1111-4111-8111-111111111111', 'the same id from another person touches only their own notes');
reset role;
reset request.jwt.claims;
select is((select body from public.personal_notes where client_id = '11111111-1111-4111-8111-111111111111' and person_id = 'c0000000-0000-4000-8000-000000000003'), 'Seat on 5', 'the trainee''s note is still there');

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.personal_notes), 0, 'another member cannot read them');
reset role;
reset request.jwt.claims;

-- ---- The cap: 10,000 notes per person ------------------------------------------------------
insert into public.personal_notes (person_id, client_id, body, created_at, updated_at)
  select 'c0000000-0000-4000-8000-000000000002', gen_random_uuid(), 'x', now(), now() from generate_series(1, 10000);
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select is(
  public.save_personal_notes('[{"client_id":"88888888-8888-4888-8888-888888888888","body":"one more","created_at":"2026-12-01T18:00:00Z","updated_at":"2026-12-01T18:00:00Z"}]'::jsonb) -> 'refused' -> 0 ->> 'reason',
  'too_many_notes', 'the 10,001st note is refused');

-- ---- Erasing the backup erases the notes, only the caller's ------------------------------------
select is((public.delete_my_backup() ->> 'notes_deleted')::int, 10000, 'delete_my_backup says how many notes went');
reset role;
reset request.jwt.claims;
select is((select count(*)::int from public.personal_notes where person_id = 'c0000000-0000-4000-8000-000000000002'), 0, 'the caller''s notes are gone');
select ok((select count(*) from public.personal_notes where person_id = 'c0000000-0000-4000-8000-000000000003') > 0, 'another person''s notes stay');

-- ---- Deleting the account removes the notes (cascade from people) --------------------------------
delete from auth.users where id = 'a0000000-0000-4000-8000-000000000003';
select is((select count(*)::int from public.personal_notes where person_id = 'c0000000-0000-4000-8000-000000000003'), 0, 'a deleted account leaves no notes');

select * from finish();
rollback;
