-- The gym's own exercise pictures: gym_pictures, the upload ledger, the limits
-- and the RPCs (0064, pgTAP). Run: supabase test db   (docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym A: owner (01), captain with every permission (02), active trainee (03),
--          ended trainee (04), captain signed in anonymously (07),
--          captain without templates_exercises (08)
--   gym B: captain (05)
--   gym C: closed 31 days ago; gym D: closed 10 days ago
insert into auth.users (id, is_anonymous) values
  ('a0000000-0000-4000-8000-000000000001', false),
  ('a0000000-0000-4000-8000-000000000002', false),
  ('a0000000-0000-4000-8000-000000000003', true),
  ('a0000000-0000-4000-8000-000000000004', true),
  ('a0000000-0000-4000-8000-000000000005', false),
  ('a0000000-0000-4000-8000-000000000007', true),
  ('a0000000-0000-4000-8000-000000000008', false),
  ('a0000000-0000-4000-8000-000000000009', false);

insert into public.gyms (id, name, deleted_at) values
  ('d0000000-0000-4000-8000-00000000000a', 'Gym A', null),
  ('d0000000-0000-4000-8000-00000000000b', 'Gym B', null),
  ('d0000000-0000-4000-8000-00000000000c', 'Gym C', now() - interval '31 days'),
  ('d0000000-0000-4000-8000-00000000000d', 'Gym D', now() - interval '10 days');

insert into public.people (id, auth_user_id, display_name) values
  ('c0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'Owner A'),
  ('c0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002', 'Captain A'),
  ('c0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003', 'Trainee A'),
  ('c0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000004', 'Ended A'),
  ('c0000000-0000-4000-8000-000000000005', 'a0000000-0000-4000-8000-000000000005', 'Captain B'),
  ('c0000000-0000-4000-8000-000000000007', 'a0000000-0000-4000-8000-000000000007', 'Anon Captain A'),
  ('c0000000-0000-4000-8000-000000000008', 'a0000000-0000-4000-8000-000000000008', 'Captain A no perms'),
  ('c0000000-0000-4000-8000-000000000009', 'a0000000-0000-4000-8000-000000000009', 'Uploader gone');

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000001', 'Owner A', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000002', 'Captain A', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000003', 'Trainee A', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000004', 'Ended A', 'trainee', 'ended', now()),
  ('e0000000-0000-4000-8000-000000000005', 'd0000000-0000-4000-8000-00000000000b', 'c0000000-0000-4000-8000-000000000005', 'Captain B', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000007', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000007', 'Anon Captain A', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000008', 'd0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000008', 'Captain A no perms', 'captain', 'active', now());
update public.memberships set staff_permissions = '{}' where id = 'e0000000-0000-4000-8000-000000000008';

-- Shelf: gym A has p1 (older) and p2; gym B has p3; closed gyms C and D one each.
insert into public.gym_pictures (id, gym_id, width, height, bytes, uploaded_by, created_at) values
  ('f3000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-00000000000a', 800, 600, 1234, 'c0000000-0000-4000-8000-000000000002', now() - interval '2 hours'),
  ('f3000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-00000000000a', 640, 480, 4321, null, now() - interval '1 hour'),
  ('f3000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000b', 800, 600, 50000, null, now()),
  ('f3000000-0000-4000-8000-0000000000c1', 'd0000000-0000-4000-8000-00000000000c', 800, 600, 50000, null, now()),
  ('f3000000-0000-4000-8000-0000000000d1', 'd0000000-0000-4000-8000-00000000000d', 800, 600, 50000, null, now());

select plan(79);

-- Shape ---------------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.gym_pictures'::regclass),
  'RLS is enabled on gym_pictures');
select ok((select relrowsecurity from pg_class where oid = 'private.gym_picture_uploads'::regclass),
  'RLS is enabled on the upload ledger');
select is((select public_id from public.gym_pictures where id = 'f3000000-0000-4000-8000-000000000001'),
  'gym-pictures/f3000000-0000-4000-8000-000000000001', 'public_id is generated from the id');
select is((select count(*)::int from pg_proc where oid in (
    'public.can_upload_gym_picture(uuid)'::regprocedure,
    'public.add_gym_picture(uuid, uuid, uuid, int, int, int)'::regprocedure,
    'public.list_gym_pictures(uuid)'::regprocedure,
    'public.delete_gym_picture(uuid)'::regprocedure,
    'public.gym_picture_sweep()'::regprocedure,
    'public.set_gym_exercise_pictures(uuid, text, text[])'::regprocedure,
    'private.check_gym_picture_limits(uuid)'::regprocedure,
    'private.purge_gym_picture_uploads()'::regprocedure
  ) and proconfig = array['search_path=""']), 8, 'every new function pins its search_path');
select ok(not has_function_privilege('anon', 'public.can_upload_gym_picture(uuid)', 'execute'), 'anon cannot check an upload');
select ok(not has_function_privilege('anon', 'public.list_gym_pictures(uuid)', 'execute'), 'anon cannot list the shelf');
select ok(not has_function_privilege('anon', 'public.delete_gym_picture(uuid)', 'execute'), 'anon cannot delete a picture');
select ok(not has_function_privilege('anon', 'public.add_gym_picture(uuid, uuid, uuid, int, int, int)', 'execute'), 'anon cannot add a picture');
select ok(not has_function_privilege('authenticated', 'public.add_gym_picture(uuid, uuid, uuid, int, int, int)', 'execute'), 'authenticated cannot add a picture');
select ok(has_function_privilege('service_role', 'public.add_gym_picture(uuid, uuid, uuid, int, int, int)', 'execute'), 'the service role can add a picture');
select ok(not has_function_privilege('authenticated', 'public.gym_picture_sweep()', 'execute'), 'authenticated cannot run the sweep');
select ok(has_function_privilege('service_role', 'public.gym_picture_sweep()', 'execute'), 'the service role can run the sweep');
select ok(not has_function_privilege('authenticated', 'private.purge_gym_picture_uploads()', 'execute'), 'nobody calls the ledger purge');

-- anon ----------------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.gym_pictures $$, '42501', null, 'anon cannot read pictures');
select throws_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, '42501', null, 'anon cannot call can_upload');
reset role;
reset request.jwt.claims;

-- active trainee of gym A ---------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}';
select results_eq($$ select id from public.gym_pictures order by created_at $$,
  $$ values ('f3000000-0000-4000-8000-000000000001'::uuid), ('f3000000-0000-4000-8000-000000000002'::uuid) $$,
  'an active trainee reads their gym''s pictures, and only those');
select throws_ok($$ select bytes from public.gym_pictures $$, '42501', null, 'bytes is hidden from members');
select throws_ok($$ select uploaded_by from public.gym_pictures $$, '42501', null, 'uploaded_by is hidden from members');
select throws_ok($$ insert into public.gym_pictures (id, gym_id, width, height, bytes) values (gen_random_uuid(), 'd0000000-0000-4000-8000-00000000000a', 1, 1, 1) $$,
  '42501', null, 'a trainee cannot insert a picture');
select throws_ok($$ update public.gym_pictures set width = 1 $$, '42501', null, 'a trainee cannot update a picture');
select throws_ok($$ delete from public.gym_pictures $$, '42501', null, 'a trainee cannot delete a picture directly');
select throws_ok($$ select * from private.gym_picture_uploads $$, '42501', null, 'the ledger is not readable');
select throws_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, '42501', 'forbidden', 'a trainee cannot upload');
select throws_ok($$ select * from public.list_gym_pictures('d0000000-0000-4000-8000-00000000000a') $$, '42501', 'forbidden', 'a trainee cannot list the shelf with sizes');
select throws_ok($$ select public.delete_gym_picture('f3000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'a trainee cannot delete a picture');
reset role;
reset request.jwt.claims;

-- ended member --------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":true}';
select is((select count(*)::int from public.gym_pictures), 0, 'an ended member reads nothing');
select throws_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, '42501', 'forbidden', 'an ended member cannot upload');
reset role;
reset request.jwt.claims;

-- captain of gym B ----------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
select results_eq($$ select id from public.gym_pictures $$,
  $$ values ('f3000000-0000-4000-8000-000000000003'::uuid) $$, 'another gym''s captain reads only their own gym');
select throws_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, '42501', 'forbidden', 'another gym''s captain cannot upload to gym A');
select throws_ok($$ select * from public.list_gym_pictures('d0000000-0000-4000-8000-00000000000a') $$, '42501', 'forbidden', 'another gym''s captain cannot list gym A''s shelf');
select throws_ok($$ select public.delete_gym_picture('f3000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'another gym''s captain cannot delete gym A''s picture');
select lives_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000b') $$, 'the captain of gym B may upload to gym B');
reset role;
reset request.jwt.claims;

-- captain of gym A with an anonymous session ----------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000007","role":"authenticated","is_anonymous":true}';
select throws_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, '42501', 'forbidden', 'a captain without a permanent session cannot upload');
reset role;
reset request.jwt.claims;

-- captain of gym A without templates_exercises --------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000008","role":"authenticated","is_anonymous":false}';
select is((select count(*)::int from public.gym_pictures), 2, 'a captain without the permission still reads the pictures');
select throws_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, '42501', 'forbidden', 'a captain without templates_exercises cannot upload');
select throws_ok($$ select * from public.list_gym_pictures('d0000000-0000-4000-8000-00000000000a') $$, '42501', 'forbidden', 'nor list the shelf');
select throws_ok($$ select public.delete_gym_picture('f3000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'nor delete a picture');
reset role;
reset request.jwt.claims;

-- captain of gym A (templates_exercises) --------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, 'the captain may upload');
select throws_ok($$ select public.can_upload_gym_picture(null) $$, '42501', 'forbidden', 'a null gym is refused');
select lives_ok($$ select public.set_gym_exercise_pictures('d0000000-0000-4000-8000-00000000000a', 'ex_one',
    array['gym-pictures/f3000000-0000-4000-8000-000000000001', 'exercises/ek-0001-tension']) $$, 'the captain uses a shelf picture on an exercise');
select lives_ok($$ select public.set_gym_exercise_pictures('d0000000-0000-4000-8000-00000000000a', 'ex_two',
    array['gym-pictures/f3000000-0000-4000-8000-000000000001']) $$, 'and on a second exercise');
select results_eq($$ select id, bytes, width, height, used_by from public.list_gym_pictures('d0000000-0000-4000-8000-00000000000a') $$,
  $$ values ('f3000000-0000-4000-8000-000000000002'::uuid, 4321, 640, 480, 0),
            ('f3000000-0000-4000-8000-000000000001'::uuid, 1234, 800, 600, 2) $$,
  'the shelf lists newest first with sizes and "used by N exercises"');
select throws_ok($$ insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position)
    values ('d0000000-0000-4000-8000-00000000000a', 'ex_three', 'gym-pictures/f3000000-0000-4000-8000-000000000003', 1) $$,
  '23503', null, 'another gym''s shelf picture is refused by the foreign key');
select throws_ok($$ insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position)
    values ('d0000000-0000-4000-8000-00000000000a', 'ex_three', 'https://res.cloudinary.com/x/gym-pictures/f3000000-0000-4000-8000-000000000001', 1) $$,
  '23514', null, 'a URL is refused by the check');
select throws_ok($$ insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position)
    values ('d0000000-0000-4000-8000-00000000000a', 'ex_three', 'gym-pictures/F3000000-0000-4000-8000-000000000001', 1) $$,
  '23514', null, 'an upper-case shelf id is refused');
select throws_ok($$ select public.delete_gym_picture('f3000000-0000-4000-8000-0000000000ff') $$, 'P0002', 'not_found', 'deleting a missing picture says not_found');
select is((select public.delete_gym_picture('f3000000-0000-4000-8000-000000000001')),
  'gym-pictures/f3000000-0000-4000-8000-000000000001', 'delete returns the public id');
reset role;
reset request.jwt.claims;

select is((select count(*)::int from public.gym_pictures where id = 'f3000000-0000-4000-8000-000000000001'), 0, 'the picture is gone');
select results_eq($$ select exercise_id, public_id from public.gym_exercise_images
    where gym_id = 'd0000000-0000-4000-8000-00000000000a' and exercise_id in ('ex_one', 'ex_two') order by 1 $$,
  $$ values ('ex_one', 'exercises/ek-0001-tension') $$, 'deleting cascades into the exercises that used it');
select results_eq($$ select details->>'exercise_id', (details->>'count')::int from public.gym_activity
    where gym_id = 'd0000000-0000-4000-8000-00000000000a' and kind = 'exercise_pictures_saved' order by 1, 2 $$,
  $$ values ('ex_one', 1), ('ex_one', 2), ('ex_two', 0), ('ex_two', 1) $$,
  'the two saves and the delete each left a row: the delete wrote one per changed exercise (the cascade itself is quiet)');
select is((select count(distinct actor_membership_id)::int from public.gym_activity
    where gym_id = 'd0000000-0000-4000-8000-00000000000a' and kind = 'exercise_pictures_saved'
      and (details->>'count')::int in (0, 1)),
  1, 'the deleting captain is the actor');

-- owner of gym A ------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, 'the owner may upload');
select is((select count(*)::int from public.list_gym_pictures('d0000000-0000-4000-8000-00000000000a')), 1, 'the owner lists the shelf');
reset role;
reset request.jwt.claims;

-- add_gym_picture (service role) ----------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.add_gym_picture(gen_random_uuid(), 'd0000000-0000-4000-8000-00000000000a', null, 10, 10, 10) $$,
  '42501', null, 'a captain cannot call add_gym_picture');
reset role;
reset request.jwt.claims;

set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select lives_ok($$ select public.add_gym_picture('f3000000-0000-4000-8000-0000000000a1', 'd0000000-0000-4000-8000-00000000000a',
    'c0000000-0000-4000-8000-000000000009', 1600, 1200, 2097152) $$, 'the service role adds a picture');
select throws_ok($$ select public.add_gym_picture('f3000000-0000-4000-8000-0000000000a2', 'd0000000-0000-4000-8000-00000000000a', null, 1601, 10, 10) $$,
  '23514', null, 'a picture over 1600 px is refused');
select throws_ok($$ select public.add_gym_picture('f3000000-0000-4000-8000-0000000000a2', 'd0000000-0000-4000-8000-00000000000a', null, 10, 10, 2097153) $$,
  '23514', null, 'a picture over 2 MB is refused');
select throws_ok($$ select public.add_gym_picture('f3000000-0000-4000-8000-0000000000a1', 'd0000000-0000-4000-8000-00000000000a', null, 10, 10, 10) $$,
  '23505', null, 'the same id twice is refused');
reset role;
reset request.jwt.claims;

select is((select count(*)::int from private.gym_picture_uploads where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 1, 'one ledger row per stored upload');
select is((select uploaded_by from public.gym_pictures where id = 'f3000000-0000-4000-8000-0000000000a1'),
  'c0000000-0000-4000-8000-000000000009'::uuid, 'uploaded_by is set from the caller');

-- uploaded_by is set to null when the person row goes ------------------------------------
select lives_ok($$ delete from public.people where id = 'c0000000-0000-4000-8000-000000000009' $$, 'the uploader''s person row is deleted');
select is((select uploaded_by from public.gym_pictures where id = 'f3000000-0000-4000-8000-0000000000a1'), null,
  'the picture stays, uploaded_by is null');

-- the shelf limit (100) -------------------------------------------------------------
-- Gym A holds p2 and a1 (2 rows); fill it to 99 without touching the ledger.
insert into public.gym_pictures (id, gym_id, width, height, bytes)
select ('f4000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'd0000000-0000-4000-8000-00000000000a', 100, 100, 1000
  from generate_series(1, 97) as n;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, 'with 99 pictures one more is allowed');
reset role;
reset request.jwt.claims;
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select lives_ok($$ select public.add_gym_picture('f3000000-0000-4000-8000-0000000000a3', 'd0000000-0000-4000-8000-00000000000a', null, 10, 10, 10) $$,
  'the 100th picture is added');
select throws_ok($$ select public.add_gym_picture('f3000000-0000-4000-8000-0000000000a4', 'd0000000-0000-4000-8000-00000000000a', null, 10, 10, 10) $$,
  '23514', 'shelf_full', 'add_gym_picture re-checks: the 101st is refused');
reset role;
reset request.jwt.claims;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, '23514', 'shelf_full', 'a full shelf refuses an upload');
reset role;
reset request.jwt.claims;

-- the daily limit (50), counted from the ledger --------------------------------------
delete from public.gym_pictures where id::text like 'f4000000-%';
select is((select count(*)::int from public.gym_pictures where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 3, 'the shelf is emptied again');
-- 2 uploads so far today (a1, a3); old ledger rows (> 24 h) do not count.
insert into private.gym_picture_uploads (gym_id, at)
select 'd0000000-0000-4000-8000-00000000000a', now() - interval '25 hours' from generate_series(1, 30);
insert into private.gym_picture_uploads (gym_id) select 'd0000000-0000-4000-8000-00000000000a' from generate_series(1, 47);
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, '49 uploads today: one more is allowed (older rows do not count)');
reset role;
reset request.jwt.claims;
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select lives_ok($$ select public.add_gym_picture('f3000000-0000-4000-8000-0000000000a5', 'd0000000-0000-4000-8000-00000000000a', null, 10, 10, 10) $$,
  'the 50th upload of the day is added');
select throws_ok($$ select public.add_gym_picture('f3000000-0000-4000-8000-0000000000a6', 'd0000000-0000-4000-8000-00000000000a', null, 10, 10, 10) $$,
  '23514', 'too_many_uploads', 'add_gym_picture re-checks: the 51st is refused');
reset role;
reset request.jwt.claims;
delete from public.gym_pictures where gym_id = 'd0000000-0000-4000-8000-00000000000a';
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.can_upload_gym_picture('d0000000-0000-4000-8000-00000000000a') $$, '23514', 'too_many_uploads',
  'deleting pictures does not give uploads back');
reset role;
reset request.jwt.claims;
select is((select count(*)::int from private.gym_picture_uploads where gym_id = 'd0000000-0000-4000-8000-00000000000b'), 0, 'gym B''s ledger is separate');
insert into private.gym_picture_uploads (gym_id, at)
select 'd0000000-0000-4000-8000-00000000000a', now() - interval '3 days' from generate_series(1, 5);
select is(private.purge_gym_picture_uploads(), 5, 'the purge drops only the rows older than 2 days');
select is((select count(*)::int from private.gym_picture_uploads where gym_id = 'd0000000-0000-4000-8000-00000000000a'), 80, 'and keeps the rest');

-- the sweep -------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.gym_picture_sweep() $$, '42501', null, 'a captain cannot run the sweep');
reset role;
reset request.jwt.claims;
insert into public.gym_pictures (id, gym_id, width, height, bytes)
values ('f3000000-0000-4000-8000-0000000000a7', 'd0000000-0000-4000-8000-00000000000a', 10, 10, 10);
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select results_eq($$ select * from public.gym_picture_sweep() order by 1 $$,
  $$ values ('gym-pictures/f3000000-0000-4000-8000-000000000003'::text),
            ('gym-pictures/f3000000-0000-4000-8000-0000000000a7'),
            ('gym-pictures/f3000000-0000-4000-8000-0000000000d1') $$,
  'the sweep returns the live ids and no id of a gym closed over 30 days ago');
reset role;
reset request.jwt.claims;
select is((select count(*)::int from public.gym_pictures where gym_id = 'd0000000-0000-4000-8000-00000000000c'), 0, 'the gym closed 31 days ago lost its pictures');
select is((select count(*)::int from public.gym_pictures where gym_id = 'd0000000-0000-4000-8000-00000000000d'), 1, 'the gym closed 10 days ago keeps them');
select is((select count(*)::int from public.gym_pictures where gym_id in ('d0000000-0000-4000-8000-00000000000a', 'd0000000-0000-4000-8000-00000000000b')), 2, 'open gyms are untouched');

select * from finish();
rollback;
