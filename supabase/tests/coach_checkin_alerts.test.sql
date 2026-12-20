-- Online coaching C2d: coach_checkin_days + the daily check-ins alert (migration 0059).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixture ---------------------------------------------------------------
--   persons 01 coach A, 02 coach B, 03 client C3 (A), 04 client C4 (A), 05 client C5 (A, left),
--   06 owner of the normal gym G, 07 client C7 (B), 08 client C8 (A, joined 2027-01-09)
insert into auth.users (id, is_anonymous)
select ('a9f90000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, false
  from generate_series(1, 8) as n;
insert into public.people (id, auth_user_id, display_name)
select ('c9f90000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a9f90000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Person ' || n
  from generate_series(1, 8) as n;
insert into public.gyms (id, name, kind) values
  ('d9f90000-0000-4000-8000-00000000000a', 'Gym G', 'gym'),
  ('d9f90000-0000-4000-8000-00000000000b', 'Coach A', 'coach'),
  ('d9f90000-0000-4000-8000-00000000000c', 'Coach B', 'coach');
insert into public.coach_spaces (gym_id, coach_person_id) values
  ('d9f90000-0000-4000-8000-00000000000b', 'c9f90000-0000-4000-8000-000000000001'),
  ('d9f90000-0000-4000-8000-00000000000c', 'c9f90000-0000-4000-8000-000000000002');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e9f90000-0000-4000-8000-000000000006', 'd9f90000-0000-4000-8000-00000000000a', 'c9f90000-0000-4000-8000-000000000006', 'Owner G', 'owner', 'active', '2026-01-01'),
  ('e9f90000-0000-4000-8000-000000000013', 'd9f90000-0000-4000-8000-00000000000a', 'c9f90000-0000-4000-8000-000000000003', 'C3 in G', 'trainee', 'active', '2026-01-01'),
  ('e9f90000-0000-4000-8000-000000000001', 'd9f90000-0000-4000-8000-00000000000b', 'c9f90000-0000-4000-8000-000000000001', 'Coach A', 'owner', 'active', '2026-01-01'),
  ('e9f90000-0000-4000-8000-000000000003', 'd9f90000-0000-4000-8000-00000000000b', 'c9f90000-0000-4000-8000-000000000003', 'Bravo', 'trainee', 'active', '2026-01-01'),
  ('e9f90000-0000-4000-8000-000000000004', 'd9f90000-0000-4000-8000-00000000000b', 'c9f90000-0000-4000-8000-000000000004', 'Alpha', 'trainee', 'active', '2026-01-01'),
  ('e9f90000-0000-4000-8000-000000000005', 'd9f90000-0000-4000-8000-00000000000b', 'c9f90000-0000-4000-8000-000000000005', 'Gone', 'trainee', 'active', '2026-01-01'),
  ('e9f90000-0000-4000-8000-000000000008', 'd9f90000-0000-4000-8000-00000000000b', 'c9f90000-0000-4000-8000-000000000008', 'Late', 'trainee', 'active', '2027-01-09'),
  ('e9f90000-0000-4000-8000-000000000002', 'd9f90000-0000-4000-8000-00000000000c', 'c9f90000-0000-4000-8000-000000000002', 'Coach B', 'owner', 'active', '2026-01-01'),
  ('e9f90000-0000-4000-8000-000000000007', 'd9f90000-0000-4000-8000-00000000000c', 'c9f90000-0000-4000-8000-000000000007', 'C7', 'trainee', 'active', '2026-01-01');

create function pg_temp.login(p_n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a9f90000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
    'role', 'authenticated', 'is_anonymous', false)::text, true);
  set local role authenticated;
end;
$$;
create function pg_temp.anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;
end;
$$;
create function pg_temp.svc() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
end;
$$;
create function pg_temp.back() returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claims', '', true);
end;
$$;
create function pg_temp.m(n int) returns uuid language sql immutable as
  $$ select ('e9f90000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid $$;
create function pg_temp.gid(c text) returns uuid language sql immutable as
  $$ select ('d9f90000-0000-4000-8000-00000000000' || c)::uuid $$;
create function pg_temp.alerts(p_gym text) returns int language sql stable as
  $$ select count(*)::int from public.gym_alerts where gym_id = pg_temp.gid(p_gym) and kind = 'checkins_waiting' $$;
create function pg_temp.reset_alerts() returns void language sql as
  $$ delete from public.gym_alerts where kind = 'checkins_waiting';
     update public.coach_spaces set checkins_alerted_on = null $$;

-- 1. coach_checkin_days ------------------------------------------------------
select pg_temp.login(1);
select is(public.coach_checkin_days(pg_temp.gid('b'))->>'ok', 'true', 'coach A reads the days');
select is((public.coach_checkin_days(pg_temp.gid('b'))->>'space_day')::int, 5, 'the default space day is Friday');
select is(jsonb_array_length(public.coach_checkin_days(pg_temp.gid('b'))->'clients'), 4, 'four active clients (Alpha, Bravo, Gone, Late)');
select is(public.coach_checkin_days(pg_temp.gid('b'))->'clients'->0->>'membership_id', pg_temp.m(4)::text, 'ordered by name: Alpha first');
select is(public.coach_checkin_days(pg_temp.gid('b'))->'clients'->0->'weekday', 'null'::jsonb, 'a client on the space day has a null weekday');
select is(public.set_checkin_day(pg_temp.m(3), 2)->>'ok', 'true', 'the coach sets a weekday for Bravo');
select is(public.set_space_checkin_day(pg_temp.gid('b'), 3)->>'ok', 'true', 'and the space day');
select is((public.coach_checkin_days(pg_temp.gid('b'))->>'space_day')::int, 3, 'the new space day is read');
select is(public.coach_checkin_days(pg_temp.gid('b'))->'clients'->1->'weekday', '2'::jsonb, 'Bravo has weekday 2');
select pg_temp.back();
update public.memberships set status = 'ended', ended_at = now() where id = pg_temp.m(5);
select pg_temp.login(1);
select is(jsonb_array_length(public.coach_checkin_days(pg_temp.gid('b'))->'clients'), 3, 'a client who left is absent');
select is(public.coach_checkin_days(pg_temp.gid('c'))->>'error', 'not_found', 'coach A on space B: not_found');
select is(public.coach_checkin_days(null)->>'error', 'not_found', 'null: not_found');
select pg_temp.login(6);
select is(public.coach_checkin_days(pg_temp.gid('a'))->>'error', 'not_found', 'the owner of a normal gym: not_found');
select pg_temp.login(3);
select is(public.coach_checkin_days(pg_temp.gid('b'))->>'error', 'not_found', 'a client: not_found');
select pg_temp.anon();
select throws_ok($$ select public.coach_checkin_days(gen_random_uuid()) $$, '42501', null, 'anon cannot execute');
select pg_temp.back();
select is(has_function_privilege('authenticated', 'public.coach_checkin_days(uuid)', 'execute'), true, 'authenticated can execute');
select is(has_function_privilege('anon', 'public.coach_checkin_days(uuid)', 'execute'), false, 'anon cannot');
select is(has_column_privilege('authenticated', 'public.memberships', 'checkin_weekday', 'select'), false, 'the weekday column is still in no grant');
select is(has_column_privilege('authenticated', 'public.coach_spaces', 'checkins_alerted_on', 'select'), false, 'the alert marker is in no grant');

-- 2. The daily alert ---------------------------------------------------------
-- A: C3 and C4 wait (2). Not counted: C4's replied week, C3's old week, the client who left,
-- the check-in of C8 from before they joined. B: C7 waits (1). G: a trainee check-in of a normal gym.
update public.memberships set status = 'ended', ended_at = now() where id = pg_temp.m(5);
insert into public.coach_checkins (gym_id, membership_id, person_id, week_start, submitted_at, updated_at, mood, coach_reply, replied_at) values
  (pg_temp.gid('b'), pg_temp.m(3), 'c9f90000-0000-4000-8000-000000000003', '2027-01-02', '2027-01-08 10:00+02', '2027-01-08 10:00+02', 3, null, null),
  (pg_temp.gid('b'), pg_temp.m(4), 'c9f90000-0000-4000-8000-000000000004', '2027-01-02', '2027-01-08 11:00+02', '2027-01-08 11:00+02', 4, null, null),
  (pg_temp.gid('b'), pg_temp.m(4), 'c9f90000-0000-4000-8000-000000000004', '2027-01-09', '2027-01-09 11:00+02', '2027-01-09 11:00+02', 4, 'Well done', '2027-01-09 12:00+02'),
  (pg_temp.gid('b'), pg_temp.m(3), 'c9f90000-0000-4000-8000-000000000003', '2026-12-19', '2026-12-20 10:00+02', '2026-12-20 10:00+02', 3, null, null),
  (pg_temp.gid('b'), pg_temp.m(5), 'c9f90000-0000-4000-8000-000000000005', '2027-01-02', '2027-01-08 10:00+02', '2027-01-08 10:00+02', 3, null, null),
  (pg_temp.gid('b'), pg_temp.m(8), 'c9f90000-0000-4000-8000-000000000008', '2027-01-02', '2027-01-05 10:00+02', '2027-01-05 10:00+02', 3, null, null),
  (pg_temp.gid('c'), pg_temp.m(7), 'c9f90000-0000-4000-8000-000000000007', '2027-01-02', '2027-01-08 10:00+02', '2027-01-08 10:00+02', 3, null, null),
  (pg_temp.gid('a'), pg_temp.m(13), 'c9f90000-0000-4000-8000-000000000003', '2027-01-02', '2027-01-08 10:00+02', '2027-01-08 10:00+02', 3, null, null);

select is(private.coach_checkins_alert_run('2027-01-10 12:00+02'), 0, 'no subscription: no alert');
select is(pg_temp.alerts('b'), 0, '… for coach A');

insert into public.push_subscriptions (membership_id, endpoint, p256dh, auth, lang) values
  (pg_temp.m(1), 'https://fcm.googleapis.com/fcm/send/x', repeat('A', 87), repeat('B', 22), 'en');
select is(private.coach_checkins_alert_run('2027-01-10 12:00+02'), 1, 'coach A has a subscription: one alert');
select is((select kind from public.gym_alerts where gym_id = pg_temp.gid('b') and kind = 'checkins_waiting'), 'checkins_waiting', 'its kind');
select is((select refs from public.gym_alerts where gym_id = pg_temp.gid('b') and kind = 'checkins_waiting'), '{"count":2}'::jsonb,
  'two waiting: replied, old, left, before-joined and other spaces do not count');
select isnt((select seen_at from public.gym_alerts where gym_id = pg_temp.gid('b') and kind = 'checkins_waiting'), null, 'seen_at is set');
select is((select pushed_at from public.gym_alerts where gym_id = pg_temp.gid('b') and kind = 'checkins_waiting'), null, 'pushed_at is null (the push job claims it)');
select is((select checkins_alerted_on from public.coach_spaces where gym_id = pg_temp.gid('b')), '2027-01-10'::date, 'the local date is stored');
select is(private.coach_checkins_alert_run('2027-01-10 15:00+02'), 0, 'a second run the same local day: nothing');

insert into public.push_subscriptions (membership_id, endpoint, p256dh, auth, lang) values
  (pg_temp.m(2), 'https://fcm.googleapis.com/fcm/send/y', repeat('C', 87), repeat('D', 22), 'ar');
select is(private.coach_checkins_alert_run('2027-01-10 16:00+02'), 1, 'space B (subscribed later the same day) gets its own alert');
select is((select refs from public.gym_alerts where gym_id = pg_temp.gid('c') and kind = 'checkins_waiting'), '{"count":1}'::jsonb, 'counted separately');
select is(pg_temp.alerts('a'), 0, 'the normal gym never');
select is(private.coach_checkins_alert_run('2027-01-11 12:00+02'), 2, 'next day: both again');
select is(pg_temp.alerts('b'), 2, 'two alerts for A in total');

-- Hours (the coach's zone is Africa/Cairo, UTC+2 in January).
select is(private.coach_checkins_alert_run('2027-01-12 08:59+02'), 0, '08:59 local: nothing');
select is(private.coach_checkins_alert_run('2027-01-12 21:00+02'), 0, '21:00 local: nothing');
select is(private.coach_checkins_alert_run('2027-01-12 06:30+00'), 0, '08:30 local given in UTC: nothing');
select is(private.coach_checkins_alert_run('2027-01-12 09:00+02'), 2, '09:00 local: both');

-- Nothing waiting: no alert, the date stays null; a later check-in still gets that day's alert.
select pg_temp.reset_alerts();
update public.coach_checkins set coach_reply = 'ok', replied_at = now() where gym_id = pg_temp.gid('c');
select is(private.coach_checkins_alert_run('2027-01-13 10:00+02'), 1, 'B has nothing waiting: only A');
select is((select checkins_alerted_on from public.coach_spaces where gym_id = pg_temp.gid('c')), null, 'B''s date stays null');
update public.coach_checkins set coach_reply = null, replied_at = null where gym_id = pg_temp.gid('c');
select is(private.coach_checkins_alert_run('2027-01-13 14:00+02'), 1, 'a check-in sent later gives that day''s alert at the next run');

-- A deleted space gets nothing.
select pg_temp.reset_alerts();
update public.gyms set deleted_at = now() where id = pg_temp.gid('b');
select is(private.coach_checkins_alert_run('2027-01-14 12:00+02'), 1, 'a deleted space: only B');
select is(pg_temp.alerts('b'), 0, '… nothing for the deleted one');
update public.gyms set deleted_at = null where id = pg_temp.gid('b');

-- 3. push_claim: coach A's subscription gets the alert with its count ----------
select pg_temp.reset_alerts();
select is(private.coach_checkins_alert_run('2027-01-15 12:00+02'), 2, 'fresh alerts for the push test');
select pg_temp.svc();
create temp table claimed on commit drop as select * from public.push_claim();
select pg_temp.back();
select is((select count from claimed where gym_id = pg_temp.gid('b') and kind = 'checkins_waiting'), 2::bigint, 'push_claim sends A''s alert with count 2');
select is((select count(*)::int from claimed where gym_id = pg_temp.gid('b') and endpoint = 'https://fcm.googleapis.com/fcm/send/y'), 0, 'and not to another person''s subscription');
select is((select count from claimed where gym_id = pg_temp.gid('c') and kind = 'checkins_waiting'), 1::bigint, 'B''s alert goes to B');

-- 4. The job and the grants ----------------------------------------------------
select ok((select pg_get_functiondef('public.schedule_maintenance()'::regprocedure) like '%coach-checkins-alert%'), 'schedule_maintenance schedules the alert');
select ok((select prosrc like '%desk-purge%' and prosrc like '%purge-body-tombstones%' from pg_proc where oid = 'public.schedule_maintenance()'::regprocedure), 'and still the older jobs');
select is(has_function_privilege('authenticated', 'private.coach_checkins_alert_run(timestamptz)', 'execute'), false, 'authenticated cannot run the alert');
select is(has_function_privilege('anon', 'private.coach_checkins_alert_run(timestamptz)', 'execute'), false, 'anon cannot');
select is(has_function_privilege('service_role', 'private.coach_checkins_alert_run(timestamptz)', 'execute'), false, 'service_role cannot');

select * from finish();
rollback;
