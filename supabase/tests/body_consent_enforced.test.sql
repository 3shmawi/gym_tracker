-- Consent for body measurements and photos, enforced (migration 0082,
-- docs/designs/body_consent.md §4.3).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   01: member of gym G and client of the coach; has data from before the
--       question and never answered. 02: member of G, agreed to measurements
--       only. 03: captain (members_body), 04: owner of G, 05: the coach,
--       06: member of G, no data, no answer.
insert into auth.users (id, is_anonymous)
select ('a9000000-0000-4000-8000-00000000000' || n)::uuid, false from generate_series(1, 6) n;
insert into public.people (id, auth_user_id, display_name)
select ('c9000000-0000-4000-8000-00000000000' || n)::uuid, ('a9000000-0000-4000-8000-00000000000' || n)::uuid, 'Person ' || n
  from generate_series(1, 6) n;
-- A demo space only because its check-in is open every day (0065).
insert into public.gyms (id, name, kind, is_demo) values
  ('d9000000-0000-4000-8000-00000000000a', 'Gym G', 'gym', false),
  ('d9000000-0000-4000-8000-00000000000b', 'Coach', 'coach', true);
insert into public.coach_spaces (gym_id, coach_person_id) values
  ('d9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000005');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
select ('e9000000-0000-4000-8000-0000000000' || m)::uuid, ('d9000000-0000-4000-8000-00000000000' || g)::uuid,
       ('c9000000-0000-4000-8000-00000000000' || p)::uuid, 'Member ' || m, r, 'active', now()
  from (values ('01', 'a', 1, 'trainee'), ('02', 'a', 2, 'trainee'), ('03', 'a', 3, 'captain'), ('04', 'a', 4, 'owner'),
               ('05', 'b', 5, 'owner'), ('06', 'a', 6, 'trainee'), ('11', 'b', 1, 'trainee')) v(m, g, p, r);
update public.memberships set staff_permissions = array['members_view', 'members_body']::text[], all_trainees = true
 where id = 'e9000000-0000-4000-8000-000000000003';
insert into public.body_entries (id, person_id, measured_at, source, kind, author_person_id, weight_kg, created_at, updated_at)
select ('f9000000-0000-4000-8000-00000000000' || n)::uuid, ('c9000000-0000-4000-8000-00000000000' || n)::uuid,
       now() - interval '1 day', 'self', 'manual', ('c9000000-0000-4000-8000-00000000000' || n)::uuid, 80, now(), now()
  from generate_series(1, 2) n;
insert into public.body_photos (id, person_id, entry_id, pose, created_at)
select ('b9000000-0000-4000-8000-00000000000' || n)::uuid, ('c9000000-0000-4000-8000-00000000000' || n)::uuid,
       ('f9000000-0000-4000-8000-00000000000' || n)::uuid, 'front', now()
  from generate_series(1, 2) n;
insert into storage.objects (bucket_id, name)
select 'body-photos', 'c9000000-0000-4000-8000-00000000000' || n || '/b9000000-0000-4000-8000-00000000000' || n || '.jpg'
  from generate_series(1, 2) n;
insert into public.body_shares (person_id, grantee_kind, membership_id, photos) values
  ('c9000000-0000-4000-8000-000000000001', 'gym', 'e9000000-0000-4000-8000-000000000001', true),
  ('c9000000-0000-4000-8000-000000000001', 'gym', 'e9000000-0000-4000-8000-000000000011', true),
  ('c9000000-0000-4000-8000-000000000002', 'gym', 'e9000000-0000-4000-8000-000000000002', true);
-- Three older check-ins of 01: with a measurement, photos only, answers only.
insert into public.coach_checkins (id, gym_id, membership_id, person_id, week_start, submitted_at, updated_at, mood, entry_id, body, photo_ids)
select ('99000000-0000-4000-8000-00000000000' || n)::uuid, 'd9000000-0000-4000-8000-00000000000b',
       'e9000000-0000-4000-8000-000000000011', 'c9000000-0000-4000-8000-000000000001', date '2026-11-07' + 7 * n, now(), now(), 3,
       case when n = 1 then 'f9000000-0000-4000-8000-000000000001'::uuid end,
       case when n = 1 then '{"v": 1, "weight_kg": 80}'::jsonb end,
       case when n = 2 then array['b9000000-0000-4000-8000-000000000001']::uuid[] else '{}'::uuid[] end
  from generate_series(1, 3) n;

create function pg_temp.login(p_n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'a9000000-0000-4000-8000-00000000000' || p_n,
    'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('storage.operation', 'storage.object.get_authenticated', true);
  set local role authenticated;
end;
$$;
create function pg_temp.back() returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claims', '', true);
end;
$$;
-- The caller agrees to the text in force.
create function pg_temp.agree(p_kinds text[]) returns jsonb language sql as $$
  select public.give_body_consent(p_kinds, public.my_body_consent() ->> 'version', 'ar', true)
$$;
-- What the caller sees of a person: entries/photo rows/files (asked like a
-- download: staff can never list, so a plain read would always say 0).
create function pg_temp.sees(p_n int) returns text language sql as $$
  select concat_ws('/',
    (select count(*) from public.body_entries where person_id = ('c9000000-0000-4000-8000-00000000000' || p_n)::uuid),
    (select count(*) from public.body_photos where person_id = ('c9000000-0000-4000-8000-00000000000' || p_n)::uuid),
    (select count(*) from storage.objects where bucket_id = 'body-photos' and name like 'c9000000-0000-4000-8000-00000000000' || p_n || '/%'))
$$;
create function pg_temp.entry(p_id text, p_weight numeric default 81) returns jsonb language sql as $$
  select jsonb_build_object('id', p_id, 'measured_at', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'kind', 'manual', 'weight_kg', p_weight,
    'created_at', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'updated_at', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))
$$;
create function pg_temp.photo(p_id text, p_entry text) returns jsonb language sql as $$
  select jsonb_build_object('id', p_id, 'entry_id', p_entry, 'pose', 'side',
    'created_at', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))
$$;

select plan(62);

select ok(not has_function_privilege(r, 'private.body_allowed(uuid, boolean)', 'execute'), r || ' cannot call body_allowed')
  from unnest(array['anon', 'authenticated', 'service_role']) r;
select ok(not has_function_privilege('anon', 'private.coach_can_read_checkin(uuid, uuid, boolean)', 'execute'), 'anon cannot call coach_can_read_checkin');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'coach_checkins'), 1, 'one policy on coach_checkins');

-- 01 never answered: staff see nothing -----------------------------------------
select pg_temp.login(3);
select is(pg_temp.sees(1), '0/0/0', 'the captain sees no row and no file');
select is(public.get_body_entries_for('e9000000-0000-4000-8000-000000000001'), '{"shared": false, "photos": false, "entries": []}'::jsonb, 'the dashboard answers "not shared"');
select throws_ok(format('select public.save_body_entry_for(%L, %L)', 'e9000000-0000-4000-8000-000000000001',
    pg_temp.entry('f9000000-0000-4000-8000-000000000031') - 'created_at' - 'updated_at'), '42501', 'not_shared', 'and a measurement cannot be added for them');
select pg_temp.back();
select pg_temp.login(4);
select is(pg_temp.sees(1), '0/0/0', 'nor does the gym owner');
select is(public.get_body_entries_for('e9000000-0000-4000-8000-000000000001') ->> 'shared', 'false', 'not through the RPC either');
select pg_temp.back();
select pg_temp.login(5);
select is(pg_temp.sees(1), '0/0/0', 'nor the coach, with a photo in a check-in');
select results_eq($$ select id::text from public.coach_checkins order by week_start $$,
  $$ values ('99000000-0000-4000-8000-000000000002'), ('99000000-0000-4000-8000-000000000003') $$,
  'the check-in with a copy of the numbers is hidden, the others are not');
select pg_temp.back();

-- the member keeps everything ---------------------------------------------------
select pg_temp.login(1);
select is(pg_temp.sees(1), '1/1/1', 'the member sees their own rows and file');
select is((select count(*)::int from public.coach_checkins), 3, 'and all their check-ins');

-- new or changed items are refused, one by one
select is(public.save_body_entries(jsonb_build_array(pg_temp.entry('f9000000-0000-4000-8000-000000000011'))) -> 'refused',
  '[{"id": "f9000000-0000-4000-8000-000000000011", "reason": "consent_required"}]'::jsonb, 'a new measurement is refused');
select is(public.save_body_entries(jsonb_build_array(pg_temp.entry('f9000000-0000-4000-8000-000000000001', 99))) #>> '{refused,0,reason}',
  'consent_required', 'and a changed one');
select is(public.save_body_photos(jsonb_build_array(pg_temp.photo('b9000000-0000-4000-8000-000000000011', 'f9000000-0000-4000-8000-000000000001'))) #>> '{refused,0,reason}',
  'consent_required', 'and a photo');
select is((select weight_kg from public.body_entries), 80::numeric, 'nothing changed');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000001/b9000000-0000-4000-8000-000000000011.jpg') $$,
  '42501', null, 'no file goes up without its row');

-- sharing
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000001', true, true) $$, '22023', 'consent_required', 'sharing with photos is refused');
select is(public.set_body_share('e9000000-0000-4000-8000-000000000001', true, false), '{"on": true, "photos": false}'::jsonb, 'taking photos out of a share passes');
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000001', true, true) $$, '22023', 'consent_required', 'putting them back does not');
select is(public.set_body_share('e9000000-0000-4000-8000-000000000001', false, false) ->> 'on', 'false', 'turning off passes');
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000001', true, false) $$, '22023', 'consent_required', 'turning on again is refused');
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000002', true, false) $$, '42501', 'forbidden', 'someone else''s membership is still forbidden');

-- check-ins
select is(public.submit_checkin('e9000000-0000-4000-8000-000000000011', '{"mood": 4, "entry_id": "f9000000-0000-4000-8000-000000000001"}'),
  '{"ok": false, "error": "consent_required"}'::jsonb, 'a check-in with a measurement is refused');
select is(public.submit_checkin('e9000000-0000-4000-8000-000000000011', '{"mood": 4, "photo_ids": ["b9000000-0000-4000-8000-000000000001"]}') ->> 'error',
  'consent_required', 'and one with a photo');
select is((select count(*)::int from public.coach_checkins), 3, 'neither was saved');
select is(public.submit_checkin('e9000000-0000-4000-8000-000000000011', '{"mood": 4, "photo_ids": [], "entry_id": null}') ->> 'ok', 'true', 'the answers alone go');
select pg_temp.back();
select pg_temp.login(5);
select is((select count(*)::int from public.coach_checkins), 3, 'and the coach reads them');
select pg_temp.back();

-- 06 has nothing and never answered: same rules, nothing created
select pg_temp.login(6);
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000006', true, false) $$, '22023', 'consent_required', 'a first share needs a yes');
select is(public.save_body_entries(jsonb_build_array(pg_temp.entry('f9000000-0000-4000-8000-000000000061'))) #>> '{refused,0,reason}', 'consent_required', 'so does a first measurement');
select is(pg_temp.sees(6), '0/0/0', 'nothing was created');
select pg_temp.back();

-- 02: measurements yes, photos no -----------------------------------------------
select pg_temp.login(2);
select is(pg_temp.agree('{body}') #>> '{body,agreed}', 'true', '02 agrees to measurements');
select is(public.save_body_entries(jsonb_build_array(pg_temp.entry('f9000000-0000-4000-8000-000000000021'))) -> 'stored',
  '["f9000000-0000-4000-8000-000000000021"]'::jsonb, 'a measurement is stored');
select is(public.save_body_photos(jsonb_build_array(pg_temp.photo('b9000000-0000-4000-8000-000000000021', 'f9000000-0000-4000-8000-000000000021'))) #>> '{refused,0,reason}',
  'consent_required', 'a photo is not');
select is(public.set_body_share('e9000000-0000-4000-8000-000000000002', true, false) ->> 'on', 'true', 'sharing the measurements passes');
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000002', true, true) $$, '22023', 'consent_required', 'adding photos does not');
select pg_temp.back();
update public.body_shares set photos = true where membership_id = 'e9000000-0000-4000-8000-000000000002';
select pg_temp.login(3);
select is(pg_temp.sees(2), '2/0/0', 'the captain sees the measurements, not the photo, even with an old photo share');
select is((select jsonb_build_object('s', j -> 'shared', 'p', j -> 'photos', 'n', jsonb_array_length(j -> 'entries'))
             from public.get_body_entries_for('e9000000-0000-4000-8000-000000000002') j), '{"s": true, "p": false, "n": 2}'::jsonb, 'the RPC says the same');
select is(pg_temp.sees(1), '0/0/0', 'one member''s yes opens nothing of another');
select is(public.save_body_entry_for('e9000000-0000-4000-8000-000000000002',
    pg_temp.entry('f9000000-0000-4000-8000-000000000032') - 'created_at' - 'updated_at') ->> 'status', 'stored', 'the gym can add a measurement for 02');
select pg_temp.back();

-- 01 says yes: everything comes back ------------------------------------------------
select pg_temp.login(1);
select is(pg_temp.agree('{body}') #>> '{body,agreed}', 'true', '01 agrees to measurements');
select pg_temp.back();
select pg_temp.login(5);
select is(pg_temp.sees(1), '1/0/0', 'the coach sees the measurement again, no photo');
select is((select count(*)::int from public.coach_checkins), 4, 'and every check-in');
select pg_temp.back();
select pg_temp.login(1);
select is(pg_temp.agree('{body_photos}') #>> '{body_photos,agreed}', 'true', 'then to photos');
select is(public.save_body_photos(jsonb_build_array(pg_temp.photo('b9000000-0000-4000-8000-000000000012', 'f9000000-0000-4000-8000-000000000001'))) -> 'stored',
  '["b9000000-0000-4000-8000-000000000012"]'::jsonb, 'a photo is stored');
select is(public.submit_checkin('e9000000-0000-4000-8000-000000000011',
  '{"mood": 5, "entry_id": "f9000000-0000-4000-8000-000000000001", "photo_ids": ["b9000000-0000-4000-8000-000000000001"]}') ->> 'ok', 'true', 'a check-in with both goes');
select pg_temp.back();
select pg_temp.login(5);
select is(pg_temp.sees(1), '1/2/1', 'the coach sees the photos and the file');
select pg_temp.back();
select pg_temp.login(3);
select is(pg_temp.sees(1), '0/0/0', 'the gym does not: 01 turned that share off');
select pg_temp.back();

-- withdrawing closes it in the same transaction -----------------------------------
select pg_temp.login(1);
select is(public.withdraw_body_consent('{body}') -> 'on_server', '{"entries": 0, "photos": 0}'::jsonb, '01 withdraws');
select is(public.submit_checkin('e9000000-0000-4000-8000-000000000011', '{"mood": 5, "entry_id": "f9000000-0000-4000-8000-000000000001"}') ->> 'error',
  'consent_required', 'the same check-in is refused now');
select pg_temp.back();
select pg_temp.login(5);
select is(pg_temp.sees(1), '0/0/0', 'the coach sees nothing');
select is((select count(*)::int from public.coach_checkins where body is not null or photo_ids <> '{}'), 0, 'no copy is left in a check-in');
select pg_temp.back();

-- deletes always pass, without a yes ------------------------------------------------
delete from public.member_consents where person_id = 'c9000000-0000-4000-8000-000000000002';
select pg_temp.login(2);
select is(public.save_body_photos('[{"id": "b9000000-0000-4000-8000-000000000002", "deleted": true}]') -> 'deleted',
  '["b9000000-0000-4000-8000-000000000002"]'::jsonb, 'a photo is deleted');
select is(jsonb_array_length(public.save_body_entries(jsonb_build_array(
    '{"id": "f9000000-0000-4000-8000-000000000002", "deleted": true}'::jsonb,
    '{"id": "f9000000-0000-4000-8000-000000000032", "deleted": true}'::jsonb,
    pg_temp.entry('f9000000-0000-4000-8000-000000000022'))) -> 'deleted'), 2, 'measurements too, a gym''s one included, beside a refused one');
select is((select count(*)::int from public.body_entries where deleted_at is null), 1, 'only what was deleted went');
select lives_ok($$ select public.delete_my_body_data() $$, 'erasing everything passes');
select is(pg_temp.sees(2), '0/0/1', 'the rows are gone (the file is the app''s job, then the sweep''s)');
select pg_temp.back();

-- anonymous visitors
set local role anon;
select throws_ok($$ select * from public.body_entries $$, '42501', null, 'anon reads no measurement');
select throws_ok($$ select public.get_body_entries_for('e9000000-0000-4000-8000-000000000001') $$, '42501', null, 'nor through the RPC');
select throws_ok($$ select * from public.coach_checkins $$, '42501', null, 'nor a check-in');
reset role;

select * from finish();
rollback;
