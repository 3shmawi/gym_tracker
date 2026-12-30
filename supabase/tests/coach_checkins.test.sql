-- Online coaching C2a: weekly check-ins (migration 0058, docs/designs/online_coaching.md §6.2, §7, §8, §10).
-- Run: supabase test db   (pgTAP; docs/security.md)
--
-- Covers: the check-in window (Saturday..Friday weeks, the 3-day window), submit_checkin
-- (open/closed, update in place, hostile payloads, the body snapshot, photos), stop_sharing_checkin,
-- the coach's photo access through Storage (can_see_body_object), reply / seen / weekday RPCs,
-- coach_week_checkins, my_checkin_state, the reminder claim, real-time signals and grants.
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   persons 01 coach A, 02 coach B, 03 client C1 (A, and trainee of gym G), 04 client C2 (A),
--   05 client of both A and B, 06 owner of the normal gym G, 07 client of B
insert into auth.users (id, is_anonymous)
select ('a9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, false
  from generate_series(1, 7) as n;
insert into public.people (id, auth_user_id, display_name)
select ('c9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Person ' || n
  from generate_series(1, 7) as n;
insert into public.gyms (id, name, kind) values
  ('d9000000-0000-4000-8000-00000000000a', 'Gym G', 'gym'),
  ('d9000000-0000-4000-8000-00000000000b', 'Coach A', 'coach'),
  ('d9000000-0000-4000-8000-00000000000c', 'Coach B', 'coach');
insert into public.coach_spaces (gym_id, coach_person_id) values
  ('d9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000001'),
  ('d9000000-0000-4000-8000-00000000000c', 'c9000000-0000-4000-8000-000000000002');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e9000000-0000-4000-8000-000000000006', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000006', 'Owner G', 'owner', 'active', '2026-01-01'),
  ('e9000000-0000-4000-8000-000000000013', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000003', 'C1 in G', 'trainee', 'active', '2026-01-01'),
  ('e9000000-0000-4000-8000-000000000001', 'd9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000001', 'Coach A', 'owner', 'active', '2026-01-01'),
  ('e9000000-0000-4000-8000-000000000003', 'd9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000003', 'C1', 'trainee', 'active', '2026-01-01'),
  ('e9000000-0000-4000-8000-000000000004', 'd9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000004', 'C2', 'trainee', 'active', '2026-01-01'),
  ('e9000000-0000-4000-8000-000000000005', 'd9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000005', 'C5 in A', 'trainee', 'active', '2026-01-01'),
  ('e9000000-0000-4000-8000-000000000002', 'd9000000-0000-4000-8000-00000000000c', 'c9000000-0000-4000-8000-000000000002', 'Coach B', 'owner', 'active', '2026-01-01'),
  ('e9000000-0000-4000-8000-000000000015', 'd9000000-0000-4000-8000-00000000000c', 'c9000000-0000-4000-8000-000000000005', 'C5 in B', 'trainee', 'active', '2026-01-01'),
  ('e9000000-0000-4000-8000-000000000017', 'd9000000-0000-4000-8000-00000000000c', 'c9000000-0000-4000-8000-000000000007', 'C7', 'trainee', 'active', '2026-01-01');

-- Body data: entries   e1 C1 (2 days ago, full of numbers, with a note)   e2 C1 (30 days ago)
--   e3 C2   e4 C1 tombstone   e5 C1 (1 day ago, only a waist)
insert into public.body_entries (id, person_id, measured_at, source, kind, author_person_id, weight_kg, body_fat_pct, muscle_kg, waist_cm, visceral_fat, bmr_kcal, note, created_at, updated_at) values
  ('f9000000-0000-4000-8000-000000000001', 'c9000000-0000-4000-8000-000000000003', now() - interval '2 days', 'self', 'inbody', 'c9000000-0000-4000-8000-000000000003', 80, 20.5, 35.25, 90.5, 7, 1800, 'private note', now(), now()),
  ('f9000000-0000-4000-8000-000000000002', 'c9000000-0000-4000-8000-000000000003', now() - interval '30 days', 'self', 'manual', 'c9000000-0000-4000-8000-000000000003', 85, null, null, null, null, null, null, now(), now()),
  ('f9000000-0000-4000-8000-000000000003', 'c9000000-0000-4000-8000-000000000004', now() - interval '1 day', 'self', 'manual', 'c9000000-0000-4000-8000-000000000004', 70, null, null, null, null, null, null, now(), now());
insert into public.body_entries (id, person_id, measured_at, source, kind, author_person_id, created_at, updated_at, deleted_at) values
  ('f9000000-0000-4000-8000-000000000004', 'c9000000-0000-4000-8000-000000000003', now() - interval '1 day', 'self', 'manual', 'c9000000-0000-4000-8000-000000000003', now(), now(), now());
insert into public.body_entries (id, person_id, measured_at, source, kind, author_person_id, waist_cm, created_at, updated_at) values
  ('f9000000-0000-4000-8000-000000000005', 'c9000000-0000-4000-8000-000000000003', now() - interval '1 day', 'self', 'manual', 'c9000000-0000-4000-8000-000000000003', 88, now(), now());
-- Photos: p1..p4 live of C1 (entry e1), p5 live of C2, p6 tombstoned of C1
insert into public.body_photos (id, person_id, entry_id, pose, created_at) values
  ('b9000000-0000-4000-8000-000000000001', 'c9000000-0000-4000-8000-000000000003', 'f9000000-0000-4000-8000-000000000001', 'front', now()),
  ('b9000000-0000-4000-8000-000000000002', 'c9000000-0000-4000-8000-000000000003', 'f9000000-0000-4000-8000-000000000001', 'side', now()),
  ('b9000000-0000-4000-8000-000000000003', 'c9000000-0000-4000-8000-000000000003', 'f9000000-0000-4000-8000-000000000001', 'back', now()),
  ('b9000000-0000-4000-8000-000000000004', 'c9000000-0000-4000-8000-000000000003', 'f9000000-0000-4000-8000-000000000001', 'other', now()),
  ('b9000000-0000-4000-8000-000000000005', 'c9000000-0000-4000-8000-000000000004', 'f9000000-0000-4000-8000-000000000003', 'front', now());
insert into public.body_photos (id, person_id, entry_id, pose, created_at, deleted_at) values
  ('b9000000-0000-4000-8000-000000000006', 'c9000000-0000-4000-8000-000000000003', 'f9000000-0000-4000-8000-000000000001', 'back', now(), now());
insert into storage.objects (bucket_id, name) values
  ('body-photos', 'c9000000-0000-4000-8000-000000000003/b9000000-0000-4000-8000-000000000001.jpg'),
  ('body-photos', 'c9000000-0000-4000-8000-000000000003/b9000000-0000-4000-8000-000000000002.jpg'),
  ('body-photos', 'c9000000-0000-4000-8000-000000000003/b9000000-0000-4000-8000-000000000003.jpg'),
  ('body-photos', 'c9000000-0000-4000-8000-000000000004/b9000000-0000-4000-8000-000000000005.jpg');

create function pg_temp.login(p_n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a9000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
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
create function pg_temp.back() returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('storage.operation', '', true);
end;
$$;
create function pg_temp.svc() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
end;
$$;
grant execute on function pg_temp.login(int), pg_temp.anon(), pg_temp.back(), pg_temp.svc() to public;

create function pg_temp.m(n int) returns uuid language sql immutable as
  $$ select ('e9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid $$;
create function pg_temp.p(n int) returns uuid language sql immutable as
  $$ select ('b9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid $$;
create function pg_temp.e(n int) returns uuid language sql immutable as
  $$ select ('f9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid $$;
create function pg_temp.gid(c text) returns uuid language sql immutable as
  $$ select ('d9000000-0000-4000-8000-00000000000' || c)::uuid $$;
-- The weekday number of today in the coach zone (Africa/Cairo is the default).
create function pg_temp.dow() returns int language sql stable as
  $$ select extract(dow from (now() at time zone 'Africa/Cairo'))::int $$;
-- A client's answer to submit_checkin (as the signed-in caller).
create function pg_temp.sub(p_m int, p_payload jsonb) returns jsonb language sql volatile as
  $$ select public.submit_checkin(pg_temp.m(p_m), p_payload) $$;
create function pg_temp.err(p_m int, p_payload jsonb) returns text language sql volatile as
  $$ select coalesce(public.submit_checkin(pg_temp.m(p_m), p_payload)->>'error', 'ok') $$;
create function pg_temp.ci(p_n int) returns uuid language sql stable security definer as
  $$ select id from public.coach_checkins where membership_id = pg_temp.m(p_n) order by week_start desc limit 1 $$;
create function pg_temp.not_open_yet(p_m int) returns boolean language sql stable security definer as
  $$ select now() < opens from private.checkin_week(pg_temp.m(p_m), now()) $$;
create function pg_temp.wd(p_m int) returns smallint language sql stable security definer as
  $$ select checkin_weekday from public.memberships where id = pg_temp.m(p_m) $$;
create function pg_temp.sd(c text) returns smallint language sql stable security definer as
  $$ select checkin_day from public.coach_spaces where gym_id = pg_temp.gid(c) $$;
create function pg_temp.wk(p_m int) returns date language sql stable security definer as
  $$ select week_start from private.checkin_week(pg_temp.m(p_m), now()) $$;
grant execute on function pg_temp.wk(int), pg_temp.wd(int), pg_temp.sd(text), pg_temp.not_open_yet(int), pg_temp.m(int), pg_temp.p(int), pg_temp.e(int), pg_temp.gid(text), pg_temp.dow(),
  pg_temp.sub(int, jsonb), pg_temp.err(int, jsonb), pg_temp.ci(int) to public;
-- Record the real-time signals instead of sending them (no Realtime service in pgTAP runs).
create temp table rt_sent (topic text, kind text);
grant insert, select on rt_sent to public;
create or replace function public.realtime_signal(p_topic text, p_kind text)
returns void language sql security definer set search_path = '' as $f$
  insert into pg_temp.rt_sent values (p_topic, p_kind)
$f$;

-- Everyone here said yes (0082 refuses and hides body data without it;
-- body_consent_enforced.test.sql covers "without").
insert into public.member_consents (person_id, kind, action, version, locale, sha256, adult_or_guardian)
select p.id, k.kind, 'agree', t.version, t.locale, t.sha256, true
  from public.people p
  cross join unnest(array['body', 'body_photos']) as k(kind)
  cross join (select * from private.consent_texts where locale = 'en' order by version desc limit 1) t;

select plan(302);

-- 1. The window: private.checkin_window (weeks run Saturday..Friday) -------------------------
-- 2026-12-19 is a Saturday. UTC and Asia/Riyadh do not change their offset.
create function pg_temp.w(p_zone text, p_weekday int, p_at text) returns text language sql stable as $$
  select week_start || ' due ' || due || ' ' || to_char(opens at time zone 'UTC', 'MM-DD HH24:MI') || ' ' || to_char(closes at time zone 'UTC', 'MM-DD HH24:MI:SS.MS')
    from private.checkin_window(p_zone, p_weekday, p_at::timestamptz)
$$;
select is(pg_temp.w('UTC', 5, '2026-12-23 12:00Z'), '2026-12-19 due 2026-12-25 12-25 00:00 12-27 23:59:59.999', 'due Friday, Wednesday: this week''s Friday, not open yet');
select is(pg_temp.w('UTC', 5, '2026-12-25 00:00Z'), '2026-12-19 due 2026-12-25 12-25 00:00 12-27 23:59:59.999', 'due Friday: the window opens at local midnight');
select is(pg_temp.w('UTC', 5, '2026-12-24 23:59:59Z'), '2026-12-19 due 2026-12-25 12-25 00:00 12-27 23:59:59.999', 'one second before it opens: same window, not open');
select is(pg_temp.w('UTC', 5, '2026-12-26 10:00Z'), '2026-12-19 due 2026-12-25 12-25 00:00 12-27 23:59:59.999', 'due Friday, on Saturday the window of the week that just ended is still open');
select is(pg_temp.w('UTC', 5, '2026-12-27 23:59:59Z'), '2026-12-19 due 2026-12-25 12-25 00:00 12-27 23:59:59.999', 'and on Sunday until 23:59:59');
select is(pg_temp.w('UTC', 5, '2026-12-28 00:00Z'), '2026-12-26 due 2027-01-01 01-01 00:00 01-03 23:59:59.999', 'Monday: the next week''s window, not open');
select is(pg_temp.w('UTC', 6, '2026-12-19 00:00Z'), '2026-12-19 due 2026-12-19 12-19 00:00 12-21 23:59:59.999', 'due Saturday: week_start is that Saturday');
select is(pg_temp.w('UTC', 6, '2026-12-21 23:00Z'), '2026-12-19 due 2026-12-19 12-19 00:00 12-21 23:59:59.999', 'due Saturday: Monday evening is still open');
select is(pg_temp.w('UTC', 6, '2026-12-22 12:00Z'), '2026-12-19 due 2026-12-19 12-19 00:00 12-21 23:59:59.999', 'due Saturday, Tuesday: closed, still this week''s row');
select is(pg_temp.w('UTC', 6, '2026-12-18 23:59Z'), '2026-12-12 due 2026-12-12 12-12 00:00 12-14 23:59:59.999', 'due Saturday, the Friday before: the previous week, closed');
select is(pg_temp.w('UTC', 0, '2026-12-19 09:00Z'), '2026-12-19 due 2026-12-20 12-20 00:00 12-22 23:59:59.999', 'due Sunday: the day after the week starts');
select is(pg_temp.w('UTC', 4, '2026-12-19 09:00Z'), '2026-12-12 due 2026-12-17 12-17 00:00 12-19 23:59:59.999', 'due Thursday, on Saturday: Thursday''s window (Thu, Fri, Sat) is still open and belongs to the week before');
select is(pg_temp.w('UTC', 4, '2026-12-20 09:00Z'), '2026-12-19 due 2026-12-24 12-24 00:00 12-26 23:59:59.999', 'due Thursday, on Sunday: closed, the next Thursday is the row');
select is(pg_temp.w('Asia/Riyadh', 5, '2026-12-24 20:59:59Z'), '2026-12-19 due 2026-12-25 12-24 21:00 12-27 20:59:59.999', 'Riyadh (UTC+3): 23:59:59 on Thursday is not open');
select is((select (at_ >= opens and at_ <= closes) from private.checkin_window('Asia/Riyadh', 5, '2026-12-24 21:00:00Z') w, (select '2026-12-24 21:00:00Z'::timestamptz at_) a), true, 'Riyadh: local midnight is open');
select is(pg_temp.w('Asia/Riyadh', 5, '2026-12-27 21:00:00Z'), '2026-12-26 due 2027-01-01 12-31 21:00 01-03 20:59:59.999', 'Riyadh: after Sunday 23:59 local the week has moved on');

-- checkin_week: the membership's day, else the space's, else Friday; the coach's zone ------------
select is((select cs.checkin_day from public.coach_spaces cs where cs.gym_id = pg_temp.gid('b')), 5::smallint, 'a space''s default check-in day is Friday');
select is((select count(*)::int from private.checkin_week(pg_temp.m(3), '2026-12-25 12:00Z')), 1, 'checkin_week returns one row');
select is((select due from private.checkin_week(pg_temp.m(3), '2026-12-23 12:00Z')), '2026-12-25'::date, 'checkin_week: the space''s Friday');
update public.coach_spaces set checkin_day = 3 where gym_id = pg_temp.gid('b');
select is((select due from private.checkin_week(pg_temp.m(3), '2026-12-23 12:00Z')), '2026-12-23'::date, 'the space''s day changed to Wednesday');
update public.memberships set checkin_weekday = 1 where id = pg_temp.m(3);
select is((select due from private.checkin_week(pg_temp.m(3), '2026-12-23 12:00Z')), '2026-12-21'::date, 'the client''s own weekday (Monday) wins over the space''s');
select is((select due from private.checkin_week(pg_temp.m(4), '2026-12-23 12:00Z')), '2026-12-23'::date, 'another client keeps the space''s day');
update public.memberships set checkin_weekday = null where id = pg_temp.m(3);
update public.coach_spaces set checkin_day = 5 where gym_id = pg_temp.gid('b');
select is(private.coach_zone(pg_temp.gid('b')), 'Africa/Cairo', 'the zone defaults to Africa/Cairo');
update public.coach_spaces set time_zone = 'Asia/Riyadh' where gym_id = pg_temp.gid('b');
select is(private.coach_zone(pg_temp.gid('b')), 'Asia/Riyadh', 'the zone is the space''s');
select is((select opens at time zone 'UTC' from private.checkin_week(pg_temp.m(3), '2026-12-23 12:00Z')), '2026-12-24 21:00'::timestamp, 'checkin_week uses the space''s zone');
update public.coach_spaces set time_zone = 'Africa/Cairo' where gym_id = pg_temp.gid('b');
select is(private.coach_zone(pg_temp.gid('a')), 'Africa/Cairo', 'a gym without a coach space also gets Africa/Cairo');
select is((select count(*)::int from private.checkin_week(gen_random_uuid(), now())), 0, 'an unknown membership has no window');

-- 2. submit_checkin ----------------------------------------------------------------------------
-- Today is the due day of C1, C2 and C5 (so their window is open) but not of C5 in B.
update public.memberships set checkin_weekday = pg_temp.dow() where id in (pg_temp.m(3), pg_temp.m(4), pg_temp.m(5));
update public.memberships set checkin_weekday = (pg_temp.dow() + 3) % 7 where id = pg_temp.m(15);

select pg_temp.anon();
select throws_ok($$ select public.submit_checkin(pg_temp.m(3), '{"mood":3}') $$, '42501', null, 'anon cannot execute submit_checkin');
select pg_temp.back();

select pg_temp.login(3);
select is(public.submit_checkin(null, '{"mood":3}')->>'error', 'not_found', 'a null membership is not_found');
select is(public.submit_checkin(gen_random_uuid(), '{"mood":3}')->>'error', 'not_found', 'an unknown membership is not_found');
select is(pg_temp.err(4, '{"mood":3}'), 'not_found', 'another person''s membership is not_found');
select is(pg_temp.err(13, '{"mood":3}'), 'not_found', 'a membership of a normal gym is not_found (check-ins are for coaching spaces)');
select is(pg_temp.err(1, '{"mood":3}'), 'not_found', 'the coach''s own owner row is not_found');
select pg_temp.back();
select pg_temp.login(1);
select is(pg_temp.err(3, '{"mood":3}'), 'not_found', 'the coach cannot submit for a client');
select pg_temp.back();

-- closed (the window of C5 in B is not open today)
select pg_temp.login(5);
select is(pg_temp.err(15, '{"mood":3}'), 'closed', 'outside the window: closed');
select is(public.submit_checkin(pg_temp.m(15), '{"mood":3}') ? 'opens', pg_temp.not_open_yet(15), 'opens is in the answer exactly when the window has not opened yet');
select is(pg_temp.err(15, '{"mood":"x"}'), 'closed', 'a closed window is answered before the payload is looked at');
select pg_temp.back();
select is((select count(*)::int from public.coach_checkins), 0, 'nothing was stored by the refused calls');

-- hostile payloads, one by one (C1, open window)
select pg_temp.login(3);
select is(pg_temp.err(3, 'null'::jsonb), 'invalid', 'a null payload is invalid');
select is(pg_temp.err(3, '[3]'), 'invalid', 'an array payload is invalid');
select is(pg_temp.err(3, '"mood"'), 'invalid', 'a string payload is invalid');
select is(pg_temp.err(3, '3'), 'invalid', 'a number payload is invalid');
select is(pg_temp.err(3, '{}'), 'invalid', 'mood is required');
select is(pg_temp.err(3, '{"mood":null}'), 'invalid', 'a null mood is invalid');
select is(pg_temp.err(3, '{"mood":3,"foo":1}'), 'invalid', 'an unknown key is invalid');
select is(pg_temp.err(3, '{"mood":3,"coach_reply":"hi"}'), 'invalid', 'a client cannot send a coach reply');
select is(pg_temp.err(3, '{"mood":3,"body":{"weight_kg":50}}'), 'invalid', 'a client cannot send body numbers');
select is(pg_temp.err(3, '{"mood":3,"week_start":"2026-01-01"}'), 'invalid', 'a client cannot choose the week');
select is(pg_temp.err(3, '{"mood":"3"}'), 'invalid', 'a string mood is invalid');
select is(pg_temp.err(3, '{"mood":2.5}'), 'invalid', 'a float mood is invalid');
select is(pg_temp.err(3, '{"mood":3.0}'), 'invalid', 'even 3.0 is not an integer here');
select is(pg_temp.err(3, '{"mood":6}'), 'invalid', 'mood 6 is invalid');
select is(pg_temp.err(3, '{"mood":0}'), 'invalid', 'mood 0 is invalid');
select is(pg_temp.err(3, '{"mood":-1}'), 'invalid', 'a negative mood is invalid');
select is(pg_temp.err(3, '{"mood":1e2}'), 'invalid', 'an exponent mood is invalid');
select is(pg_temp.err(3, '{"mood":99999999999999999999}'), 'invalid', 'a huge mood is invalid, not an overflow');
select is(pg_temp.err(3, '{"mood":true}'), 'invalid', 'a boolean mood is invalid');
select is(pg_temp.err(3, '{"mood":[3]}'), 'invalid', 'an array mood is invalid');
select is(pg_temp.err(3, '{"mood":{"v":3}}'), 'invalid', 'a nested mood is invalid');
select is(pg_temp.err(3, '{"mood":3,"energy":"4"}'), 'invalid', 'a string energy is invalid');
select is(pg_temp.err(3, '{"mood":3,"sleep":0}'), 'invalid', 'sleep 0 is invalid');
select is(pg_temp.err(3, '{"mood":3,"hunger":6}'), 'invalid', 'hunger 6 is invalid');
select is(pg_temp.err(3, '{"mood":3,"adherence":55}'), 'invalid', 'adherence must be a multiple of 10');
select is(pg_temp.err(3, '{"mood":3,"adherence":110}'), 'invalid', 'adherence 110 is invalid');
select is(pg_temp.err(3, '{"mood":3,"adherence":-10}'), 'invalid', 'a negative adherence is invalid');
select is(pg_temp.err(3, '{"mood":3,"adherence":"50"}'), 'invalid', 'a string adherence is invalid');
select is(pg_temp.err(3, '{"mood":3,"notes":1}'), 'invalid', 'a number as notes is invalid');
select is(pg_temp.err(3, '{"mood":3,"notes":["a"]}'), 'invalid', 'an array as notes is invalid');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'notes', repeat('n', 1001))), 'invalid', '1001 characters of notes are invalid');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'notes', 'a' || chr(7) || 'b')), 'invalid', 'a control character in the notes is invalid');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'notes', 'a' || chr(13) || 'b')), 'invalid', 'a carriage return is a control character');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'notes', 'a' || chr(0x202e) || 'b')), 'invalid', 'a bidi override (U+202E) is invalid');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'notes', 'a' || chr(0x2067) || 'b')), 'invalid', 'a bidi isolate (U+2067) is invalid');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'notes', 'a' || chr(0x200f) || 'b')), 'invalid', 'a right-to-left mark (U+200F) is invalid');
select is(pg_temp.err(3, '{"mood":3,"entry_id":"zzz"}'), 'invalid', 'an entry id that is not a uuid is invalid');
select is(pg_temp.err(3, '{"mood":3,"entry_id":5}'), 'invalid', 'a number as entry id is invalid');
select is(pg_temp.err(3, '{"mood":3,"photo_ids":"x"}'), 'invalid', 'photo_ids must be an array');
select is(pg_temp.err(3, '{"mood":3,"photo_ids":[5]}'), 'invalid', 'a number inside photo_ids is invalid');
select is(pg_temp.err(3, '{"mood":3,"photo_ids":["not-a-uuid"]}'), 'invalid', 'a malformed photo id is invalid');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'entry_id', pg_temp.e(2))), 'invalid_entry', 'an entry measured 30 days ago is refused');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'entry_id', pg_temp.e(3))), 'invalid_entry', 'another person''s entry is refused');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'entry_id', pg_temp.e(4))), 'invalid_entry', 'a deleted entry is refused');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'entry_id', gen_random_uuid())), 'invalid_entry', 'an unknown entry is refused');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'photo_ids', jsonb_build_array(pg_temp.p(5)))), 'invalid_photos', 'another person''s photo is refused');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'photo_ids', jsonb_build_array(pg_temp.p(6)))), 'invalid_photos', 'a tombstoned photo is refused');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'photo_ids', jsonb_build_array(gen_random_uuid()))), 'invalid_photos', 'an unknown photo is refused');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'photo_ids', jsonb_build_array(pg_temp.p(1), pg_temp.p(2), pg_temp.p(3), pg_temp.p(4)))), 'invalid_photos', 'four photos are refused');
select is(pg_temp.err(3, jsonb_build_object('mood', 3, 'photo_ids', jsonb_build_array(pg_temp.p(1), pg_temp.p(1)))), 'invalid_photos', 'the same photo twice is refused');
select pg_temp.back();
select is((select count(*)::int from public.coach_checkins), 0, 'and none of the hostile payloads stored anything');

-- a good check-in (C1): numbers from the entry, one photo, trimmed notes
select pg_temp.login(3);
create temp table first_answer as
  select public.submit_checkin(pg_temp.m(3), jsonb_build_object(
    'mood', 4, 'energy', 3, 'sleep', null, 'hunger', 5, 'adherence', 80,
    'notes', E'  Felt good\nthis week  ', 'entry_id', pg_temp.e(1),
    'photo_ids', jsonb_build_array(pg_temp.p(1)))) as r;
grant select on first_answer to public;
select pg_temp.back();
select is((select r->>'ok' from first_answer), 'true', 'a check-in is accepted in the open window');
select is((select (r->>'week_start')::date from first_answer), (select week_start from private.checkin_week(pg_temp.m(3), now())), 'and the answer carries the week_start');
select is((select (r->>'id')::uuid from first_answer), pg_temp.ci(3), 'and the id of the row');
select is((select (mood, energy, sleep, hunger, adherence, notes)::text from public.coach_checkins where id = pg_temp.ci(3)), '(4,3,,5,80,"Felt good
this week")', 'the numbers are stored; notes are trimmed (inner new line kept)');
select is((select (person_id, gym_id, membership_id) = ('c9000000-0000-4000-8000-000000000003'::uuid, pg_temp.gid('b'), pg_temp.m(3)) from public.coach_checkins where id = pg_temp.ci(3)), true, 'the row belongs to the caller, the space and the membership (never taken from the payload)');
select is((select body->>'v' from public.coach_checkins where id = pg_temp.ci(3)), '1', 'the body snapshot has version 1');
select is((select (body->>'weight_kg')::numeric = 80 and (body->>'body_fat_pct')::numeric = 20.5 and (body->>'muscle_kg')::numeric = 35.25 and (body->>'waist_cm')::numeric = 90.5 and (body->>'visceral_fat')::int = 7 and (body->>'bmr_kcal')::int = 1800 and body->>'kind' = 'inbody' from public.coach_checkins where id = pg_temp.ci(3)), true, 'the snapshot holds the entry''s numbers');
select is((select not (body ? 'note') and not (body ? 'chest_cm') and not (body ? 'inbody_score') and not (body::text like '%private%') from public.coach_checkins where id = pg_temp.ci(3)), true, 'it has no note and no empty fields');
select is((select body->>'measured_at' is not null from public.coach_checkins where id = pg_temp.ci(3)), true, 'it says when it was measured');
update public.body_entries set weight_kg = 99, note = 'changed' where id = pg_temp.e(1);
select is((select (body->>'weight_kg')::numeric from public.coach_checkins where id = pg_temp.ci(3)), 80::numeric, 'editing the entry later does not change the snapshot');
select is((select entry_id from public.coach_checkins where id = pg_temp.ci(3)), pg_temp.e(1), 'the check-in remembers which entry');
select is((select photo_ids from public.coach_checkins where id = pg_temp.ci(3)), array[pg_temp.p(1)], 'and the photo ids');
select is((select count(*)::int from rt_sent where topic = 'gym:' || pg_temp.gid('b')::text and kind = 'checkins'), 1, 'the coach''s gym topic got a checkins signal');

-- a second submit in the same week updates the same row; the coach's reply stays
select pg_temp.login(1);
select is(public.reply_checkin(pg_temp.ci(3), '  Great work!  ')->>'ok', 'true', 'the coach replies');
select pg_temp.back();
create temp table before_edit as select id, submitted_at, updated_at from public.coach_checkins where id = pg_temp.ci(3);
select pg_temp.login(3);
select is(pg_temp.err(3, '{"mood":2,"notes":"   "}'), 'ok', 'the client sends it again (blank notes become none)');
select pg_temp.back();
select is((select count(*)::int from public.coach_checkins where membership_id = pg_temp.m(3)), 1, 'still one row for the week');
select is((select c.id = b.id and c.submitted_at = b.submitted_at and c.updated_at >= b.updated_at from public.coach_checkins c, before_edit b where c.membership_id = pg_temp.m(3)), true, 'same id and submitted_at, updated_at not older');
select is((select (mood, energy, notes, entry_id, body, cardinality(photo_ids))::text from public.coach_checkins where id = pg_temp.ci(3)), '(2,,,,,0)', 'the new payload replaced everything else (no entry, no photo, no notes)');
select is((select coach_reply from public.coach_checkins where id = pg_temp.ci(3)), 'Great work!', 'the coach''s reply is kept');
select is((select submit_count from public.coach_checkins where id = pg_temp.ci(3)), 2::smallint, 'it counts the sends');

-- the injection-like text and the emoji are plain text
select pg_temp.login(4);
select is(pg_temp.err(4, jsonb_build_object('mood', 5, 'notes', 'x''); drop table public.coach_checkins;-- 💪')), 'ok', 'an injection-like note is accepted as text');
select pg_temp.back();
select is((select notes from public.coach_checkins where membership_id = pg_temp.m(4)), 'x''); drop table public.coach_checkins;-- 💪', 'and stored as it was');
select is((select count(*)::int from public.coach_checkins), 2, 'the table is still there');

-- at most 20 sends per check-in
select pg_temp.login(5);
select is((select count(*)::int from (select public.submit_checkin(pg_temp.m(5), '{"mood":3}') r from generate_series(1, 25)) x where r->>'error' = 'too_many'), 5, 'the 21st to 25th send of one check-in are refused (too_many)');
select pg_temp.back();

-- 3. stop_sharing_checkin ----------------------------------------------------------------------
select pg_temp.login(3);
select is(pg_temp.err(3, jsonb_build_object('mood', 4, 'entry_id', pg_temp.e(1), 'photo_ids', jsonb_build_array(pg_temp.p(1), pg_temp.p(2), pg_temp.p(3)))), 'ok', 'C1 sends again with an entry and three photos');
select is(public.stop_sharing_checkin(pg_temp.ci(3), 'photo', pg_temp.p(2))->>'ok', 'true', 'stop sharing one photo');
select is((select photo_ids from public.coach_checkins where id = pg_temp.ci(3)), array[pg_temp.p(1), pg_temp.p(3)], 'that id is gone, the others stay');
select is(public.stop_sharing_checkin(pg_temp.ci(3), 'photo', null)->>'error', 'invalid', 'photo without an id is invalid');
select is(public.stop_sharing_checkin(pg_temp.ci(3), 'everything', null)->>'error', 'invalid', 'an unknown what is invalid');
select is(public.stop_sharing_checkin(pg_temp.ci(3), null, null)->>'error', 'invalid', 'a null what is invalid');
select is(public.stop_sharing_checkin(pg_temp.ci(3), 'body')->>'ok', 'true', 'stop sharing the body numbers');
select is((select entry_id is null and body is null and cardinality(photo_ids) = 2 from public.coach_checkins where id = pg_temp.ci(3)), true, 'entry and snapshot are gone, photos stay');
select is(public.stop_sharing_checkin(pg_temp.ci(4), 'all')->>'error', 'not_found', 'not another person''s check-in');
select is(public.stop_sharing_checkin(gen_random_uuid(), 'all')->>'error', 'not_found', 'not an unknown one');
select pg_temp.back();
select pg_temp.login(1);
select is(public.stop_sharing_checkin(pg_temp.ci(3), 'all')->>'error', 'not_found', 'the coach cannot stop the client''s sharing for them (nor anything else)');
select pg_temp.back();

-- 4. The coach opens only the photos of a check-in (Storage select policy) ---------------------------
select pg_temp.login(1);
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'the coach cannot list files (no open-file operation)');
set local storage.operation = 'storage.object.list';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'the list operation shows the coach nothing');
set local storage.operation = 'storage.object.sign';
select results_eq($$ select name from storage.objects where bucket_id = 'body-photos' order by name $$,
  $$ values ('c9000000-0000-4000-8000-000000000003/b9000000-0000-4000-8000-000000000001.jpg'),
            ('c9000000-0000-4000-8000-000000000003/b9000000-0000-4000-8000-000000000003.jpg') $$,
  'to sign, the coach sees the photos in C1''s check-in only (not photo 2, not C2''s)');
set local storage.operation = 'storage.object.get_authenticated';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 2, 'and to download');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000003/b9000000-0000-4000-8000-000000000004.jpg') $$, '42501', null, 'the coach cannot upload');
select pg_temp.back();
select pg_temp.login(2);
set local storage.operation = 'storage.object.sign';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'coach B never sees them');
select pg_temp.back();
select pg_temp.login(6);
set local storage.operation = 'storage.object.sign';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'the owner of the normal gym (where C1 is also a trainee) never sees them');
select pg_temp.back();
select pg_temp.login(3);
select is(public.stop_sharing_checkin(pg_temp.ci(3), 'photo', pg_temp.p(3))->>'ok', 'true', 'C1 stops sharing photo 3');
select pg_temp.back();
select pg_temp.login(1);
set local storage.operation = 'storage.object.sign';
select results_eq($$ select name from storage.objects where bucket_id = 'body-photos' $$,
  $$ values ('c9000000-0000-4000-8000-000000000003/b9000000-0000-4000-8000-000000000001.jpg') $$, 'the coach no longer sees photo 3');
select pg_temp.back();
-- a tombstoned photo leaves the check-in, a deleted row too
update public.body_photos set deleted_at = now() where id = pg_temp.p(1);
select is((select photo_ids from public.coach_checkins where id = pg_temp.ci(3)), '{}'::uuid[], 'tombstoning a photo removes it from the check-in');
select pg_temp.login(3);
select is(pg_temp.err(3, jsonb_build_object('mood', 4, 'photo_ids', jsonb_build_array(pg_temp.p(2), pg_temp.p(4)))), 'ok', 'C1 shares photos 2 and 4');
select pg_temp.back();
delete from public.body_photos where id = pg_temp.p(4);
select is((select photo_ids from public.coach_checkins where id = pg_temp.ci(3)), array[pg_temp.p(2)], 'deleting a photo row removes it too');
select pg_temp.login(1);
set local storage.operation = 'storage.object.sign';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 1, 'the coach sees photo 2 now');
select pg_temp.back();
-- the client leaves: the coach loses the photo
update public.memberships set status = 'ended', ended_at = now() where id = pg_temp.m(3);
select pg_temp.login(1);
set local storage.operation = 'storage.object.sign';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'after the client left the coach sees no photo');
select is((select count(*)::int from public.coach_checkins where membership_id = pg_temp.m(3)), 0, 'nor the check-in');
select pg_temp.back();
select pg_temp.login(3);
select is(public.stop_sharing_checkin(pg_temp.ci(3), 'all')->>'ok', 'true', 'the client can still stop sharing after leaving');
select is((select count(*)::int from public.coach_checkins where membership_id = pg_temp.m(3)), 1, 'and keeps reading their check-in');
select is((select coach_reply from public.coach_checkins where membership_id = pg_temp.m(3)), 'Great work!', 'with the coach''s reply');
select is(pg_temp.err(3, '{"mood":3}'), 'not_found', 'but cannot submit once they left');
select pg_temp.back();
update public.memberships set status = 'active', ended_at = null where id = pg_temp.m(3);

-- the snapshot survives the deletion of the entry
select pg_temp.login(3);
select is(pg_temp.err(3, jsonb_build_object('mood', 4, 'entry_id', pg_temp.e(5))), 'ok', 'C1 sends the entry with only a waist');
select pg_temp.back();
delete from public.body_entries where id = pg_temp.e(5);
select is((select (body->>'waist_cm')::numeric from public.coach_checkins where id = pg_temp.ci(3)), 88::numeric, 'deleting the entry does not change the snapshot');

-- 5. reply_checkin, mark_checkin_seen -------------------------------------------------------------------
select pg_temp.anon();
select throws_ok($$ select public.reply_checkin(gen_random_uuid(), 'x') $$, '42501', null, 'anon cannot reply');
select throws_ok($$ select public.mark_checkin_seen(gen_random_uuid()) $$, '42501', null, 'anon cannot mark seen');
select pg_temp.back();
select pg_temp.login(2);
select is(public.reply_checkin(pg_temp.ci(4), 'Hi')->>'error', 'not_found', 'coach B cannot reply to coach A''s client');
select is(public.mark_checkin_seen(pg_temp.ci(4))->>'error', 'not_found', 'nor mark it seen');
select pg_temp.back();
select pg_temp.login(4);
select is(public.reply_checkin(pg_temp.ci(4), 'Self')->>'error', 'not_found', 'a client cannot reply to their own check-in');
select is(public.mark_checkin_seen(pg_temp.ci(4))->>'error', 'not_found', 'nor mark it seen');
select pg_temp.back();
select pg_temp.login(6);
select is(public.reply_checkin(pg_temp.ci(4), 'Hi')->>'error', 'not_found', 'the owner of another gym cannot reply');
select pg_temp.back();
select pg_temp.login(1);
select is(public.reply_checkin(gen_random_uuid(), 'Hi')->>'error', 'not_found', 'an unknown check-in is not_found');
select is(public.reply_checkin(null, 'Hi')->>'error', 'not_found', 'a null check-in is not_found');
select is(public.reply_checkin(pg_temp.ci(4), '')->>'error', 'invalid', 'an empty reply is refused');
select is(public.reply_checkin(pg_temp.ci(4), '   ')->>'error', 'invalid', 'a blank reply is refused');
select is(public.reply_checkin(pg_temp.ci(4), null)->>'error', 'invalid', 'a null reply is refused');
select is(public.reply_checkin(pg_temp.ci(4), repeat('r', 1001))->>'error', 'invalid', 'a 1001-character reply is refused');
select is(public.reply_checkin(pg_temp.ci(4), 'a' || chr(7))->>'error', 'invalid', 'a control character is refused');
select is(public.reply_checkin(pg_temp.ci(4), 'a' || chr(0x202e) || 'b')->>'error', 'invalid', 'a bidi override is refused');
select is((select coach_reply is null and seen_by_coach_at is null from public.coach_checkins where id = pg_temp.ci(4)), true, 'refused replies changed nothing');
select is(public.reply_checkin(pg_temp.ci(4), repeat('r', 1000))->>'ok', 'true', 'a 1000-character reply is accepted');
select is((select replied_at is not null and seen_by_coach_at is not null from public.coach_checkins where id = pg_temp.ci(4)), true, 'a reply also marks the check-in seen');
select is(public.reply_checkin(pg_temp.ci(4), E'Line one\nline two')->>'ok', 'true', 'a reply can be replaced, with a new line');
select is((select coach_reply from public.coach_checkins where id = pg_temp.ci(4)), E'Line one\nline two', 'the new text is stored');
select is((select count(*)::int from rt_sent where topic = 'person:c9000000-0000-4000-8000-000000000004' and kind = 'checkins'), 2, 'the client''s person topic got a checkins signal for each reply');
select is(public.reply_checkin(pg_temp.ci(3), 'To a client who left')->>'ok', 'true', 'C1 is active again: a reply works');
select pg_temp.back();
-- mark seen
update public.coach_checkins set seen_by_coach_at = null where id = pg_temp.ci(5);
select pg_temp.login(1);
select is(public.mark_checkin_seen(pg_temp.ci(5))->>'ok', 'true', 'the coach marks a check-in seen');
create temp table seen_at as select seen_by_coach_at as t from public.coach_checkins where id = pg_temp.ci(5);
select is((select t is not null from seen_at), true, 'it is set');
select is(public.mark_checkin_seen(pg_temp.ci(5))->>'ok', 'true', 'marking it again is fine');
select is((select seen_by_coach_at = (select t from seen_at) from public.coach_checkins where id = pg_temp.ci(5)), true, 'and does not move the time');
select is(public.mark_checkin_seen(gen_random_uuid())->>'error', 'not_found', 'an unknown check-in is not_found');
select pg_temp.back();

-- 6. set_checkin_day, set_space_checkin_day ----------------------------------------------------------------
select pg_temp.login(1);
select is(public.set_checkin_day(pg_temp.m(4), 2)->>'ok', 'true', 'the coach sets a client''s weekday');
select is(pg_temp.wd(4), 2::smallint, 'it is stored');
select is(public.set_checkin_day(pg_temp.m(4), 7)->>'error', 'invalid', 'weekday 7 is invalid');
select is(public.set_checkin_day(pg_temp.m(4), -1)->>'error', 'invalid', 'weekday -1 is invalid');
select is(public.set_checkin_day(pg_temp.m(4), null)->>'ok', 'true', 'null puts the client back on the space''s day');
select is(pg_temp.wd(4) is null, true, 'and clears it');
select is(public.set_checkin_day(pg_temp.m(15), 2)->>'error', 'not_found', 'not for a client of another coach');
select is(public.set_checkin_day(pg_temp.m(1), 2)->>'error', 'not_found', 'not for the owner row');
select is(public.set_space_checkin_day(pg_temp.gid('b'), 3)->>'ok', 'true', 'the owner sets the space''s weekday');
select is(pg_temp.sd('b'), 3::smallint, 'it is stored');
select is(public.set_space_checkin_day(pg_temp.gid('b'), 7)->>'error', 'invalid', 'weekday 7 is invalid for the space');
select is(public.set_space_checkin_day(pg_temp.gid('b'), null)->>'error', 'invalid', 'a space needs a weekday (null is invalid)');
select is(public.set_space_checkin_day(pg_temp.gid('c'), 3)->>'error', 'not_found', 'not another coach''s space');
select is(public.set_space_checkin_day(pg_temp.gid('a'), 3)->>'error', 'not_found', 'not a normal gym');
select pg_temp.back();
update public.coach_spaces set checkin_day = 5 where gym_id = pg_temp.gid('b');
select pg_temp.login(3);
select is(public.set_checkin_day(pg_temp.m(3), 2)->>'error', 'not_found', 'a client cannot set their own weekday');
select is(public.set_space_checkin_day(pg_temp.gid('b'), 2)->>'error', 'not_found', 'nor the space''s');
select pg_temp.back();
select pg_temp.login(2);
select is(public.set_checkin_day(pg_temp.m(4), 2)->>'error', 'not_found', 'coach B cannot set coach A''s client');
select is(public.set_space_checkin_day(pg_temp.gid('b'), 2)->>'error', 'not_found', 'nor coach A''s space');
select pg_temp.back();
select pg_temp.anon();
select throws_ok($$ select public.set_checkin_day(pg_temp.m(4), 2) $$, '42501', null, 'anon cannot set a weekday');
select throws_ok($$ select public.set_space_checkin_day(pg_temp.gid('b'), 2) $$, '42501', null, 'anon cannot set the space''s weekday');
select pg_temp.back();

-- 7. coach_week_checkins and my_checkin_state --------------------------------------------------------------------
-- Fixed times, week 2026-12-19. C1 weekday Wednesday (and submitted in that week), C2 Sunday, C5 Friday.
update public.coach_checkins set week_start = '2026-12-19' where membership_id = pg_temp.m(3);
update public.memberships set checkin_weekday = 0 where id = pg_temp.m(4);
update public.memberships set checkin_weekday = 5 where id = pg_temp.m(5);
update public.memberships set checkin_weekday = 3 where id = pg_temp.m(3);
update public.memberships set checkin_weekday = null where gym_id = pg_temp.gid('c');
delete from public.coach_checkins where membership_id <> pg_temp.m(3);
select is((select string_agg(display_name || ':' || state, ',' order by display_name) from private.coach_week_core(pg_temp.gid('b'), '2026-12-23 12:00Z') c join public.memberships m on m.id = c.membership_id), 'C1:submitted,C2:missed,C5 in A:not_yet', 'Wednesday noon: submitted, missed (Sunday''s window closed), not yet (Friday)');
select is((select string_agg(display_name || ':' || state, ',' order by display_name) from private.coach_week_core(pg_temp.gid('b'), '2026-12-25 12:00Z') c join public.memberships m on m.id = c.membership_id), 'C1:submitted,C2:missed,C5 in A:open', 'Friday noon: C5''s window is open');
select is((select string_agg(display_name || ':' || state, ',' order by display_name) from private.coach_week_core(pg_temp.gid('b'), '2026-12-27 12:00Z') c join public.memberships m on m.id = c.membership_id), 'C1:not_yet,C2:open,C5 in A:open', 'Sunday noon: Friday''s window spills over, Sunday''s is open, and C1 is in the next week');
select is((select checkin_id from private.coach_week_core(pg_temp.gid('b'), '2026-12-23 12:00Z') where membership_id = pg_temp.m(3)), pg_temp.ci(3), 'a submitted row carries the check-in id');
select is((select count(*)::int from private.coach_week_core(pg_temp.gid('b'), '2026-12-23 12:00Z') where checkin_id is null), 2, 'the others have none');
select is((select string_agg(state, ',') from private.coach_week_core(pg_temp.gid('c'), '2026-12-23 12:00Z')), 'not_yet,not_yet', 'coach B''s clients (the space''s Friday) are not yet due on Wednesday');
update public.memberships set joined_at = '2026-12-28' where id = pg_temp.m(4);
select is((select state from private.coach_week_core(pg_temp.gid('b'), '2026-12-23 12:00Z') where membership_id = pg_temp.m(4)), 'not_yet', 'a client who joined after the window closed is not marked missed');
update public.memberships set joined_at = '2026-01-01' where id = pg_temp.m(4);
select is((select count(*)::int from private.coach_week_core(pg_temp.gid('b'), '2026-12-23 12:00Z') c join public.memberships m on m.id = c.membership_id where m.status <> 'active'), 0, 'only active clients are listed');
select pg_temp.login(1);
select is((select count(*)::int from public.coach_week_checkins(pg_temp.gid('b'))), 3, 'the coach reads one row per active client');
select is((select count(*)::int from public.coach_week_checkins(pg_temp.gid('c'))), 0, 'and none for another coach''s space');
select pg_temp.back();
select pg_temp.login(3);
select is((select count(*)::int from public.coach_week_checkins(pg_temp.gid('b'))), 0, 'a client gets no rows');
select pg_temp.back();
select pg_temp.login(6);
select is((select count(*)::int from public.coach_week_checkins(pg_temp.gid('a'))), 0, 'the owner of a normal gym gets no rows');
select pg_temp.back();
select pg_temp.anon();
select throws_ok($$ select * from public.coach_week_checkins(pg_temp.gid('b')) $$, '42501', null, 'anon cannot call coach_week_checkins');
select pg_temp.back();

-- my_checkin_state (the real now(): C2 and C5 are due today)
update public.memberships set checkin_weekday = pg_temp.dow() where id in (pg_temp.m(4), pg_temp.m(5));
update public.memberships set checkin_weekday = (pg_temp.dow() + 3) % 7 where id = pg_temp.m(15);
select pg_temp.login(5);
select is((select (public.my_checkin_state(pg_temp.m(5))->>'open')::boolean), true, 'my_checkin_state: the window is open today');
select is((select (public.my_checkin_state(pg_temp.m(5))->>'submitted')::boolean), false, 'nothing sent yet');
select is(pg_temp.err(5, '{"mood":3}'), 'ok', 'C5 sends a check-in');
select is((select (public.my_checkin_state(pg_temp.m(5))->>'submitted')::boolean), true, 'now it says submitted');
select is((public.my_checkin_state(pg_temp.m(5))->>'week_start')::date, pg_temp.wk(5), 'it carries the week_start');
select is((public.my_checkin_state(pg_temp.m(5))->>'due')::date, (now() at time zone 'Africa/Cairo')::date, 'the due date is today');
select is((public.my_checkin_state(pg_temp.m(5))->>'opens')::timestamptz <= now() and (public.my_checkin_state(pg_temp.m(5))->>'closes')::timestamptz > now(), true, 'opens and closes frame now');
select is((public.my_checkin_state(pg_temp.m(5))->>'checkin_id')::uuid, pg_temp.ci(5), 'and the check-in id');
select is(public.my_checkin_state(pg_temp.m(15))->>'open', 'false', 'for C5 in B (not due today) the window is closed');
select is(public.my_checkin_state(pg_temp.m(15))->>'submitted', 'false', 'and nothing is submitted');
select is(public.my_checkin_state(pg_temp.m(4))->>'error', 'not_found', 'another person''s membership is not_found');
select pg_temp.back();
select pg_temp.login(1);
select is(public.my_checkin_state(pg_temp.m(3))->>'error', 'not_found', 'the coach cannot read a client''s state (this is the client''s view)');
select pg_temp.back();
select pg_temp.anon();
select throws_ok($$ select public.my_checkin_state(pg_temp.m(3)) $$, '42501', null, 'anon cannot call my_checkin_state');
select pg_temp.back();

-- 8. The reminder push ----------------------------------------------------------------------------------------
-- Cairo is UTC+2 in December: 10:00 local = 08:00Z. Friday 2026-12-25 is the due day of the space (checkin_day 5).
update public.memberships set checkin_weekday = null where gym_id in (pg_temp.gid('b'), pg_temp.gid('c'));
insert into public.push_tokens (person_id, platform, token, lang) values
  ('c9000000-0000-4000-8000-000000000003', 'android', 'tokenC1-android-0000', 'ar'),
  ('c9000000-0000-4000-8000-000000000003', 'ios', 'tokenC1-ios-00000000', 'en'),
  ('c9000000-0000-4000-8000-000000000005', 'ios', 'tokenC5-ios-00000000', 'en'),
  ('c9000000-0000-4000-8000-000000000006', 'ios', 'tokenG-ios-000000000', 'en');
-- C2 (person 04) has no device. C1 already sent last week's, not this one's.
delete from public.coach_checkins;
insert into public.coach_checkins (gym_id, membership_id, person_id, week_start, submitted_at, updated_at, mood) values
  (pg_temp.gid('b'), pg_temp.m(5), 'c9000000-0000-4000-8000-000000000005', '2026-12-19', now(), now(), 3);
select is((select count(*)::int from private.checkin_reminder_due('2026-12-25 07:59:59Z')), 0, 'before 10:00 local: no reminder');
select is((select count(*)::int from private.checkin_reminder_due('2026-12-23 08:00:00Z')), 0, 'not on another day of the week');
select is((select count(*)::int from public.memberships where checkin_reminded_week is not null), 0, 'and nothing was claimed');
create temp table due1 as select * from private.checkin_reminder_due('2026-12-25 08:00:00Z');
grant select on due1 to public;
select is((select count(*)::int from due1), 2, 'at 10:00 local on the due day: two memberships are claimed');
select is((select array_agg(membership_id order by membership_id) from due1), array[pg_temp.m(3), pg_temp.m(15)], 'C1 in A and C5 in B: open window, nothing sent, a device');
select is((select gym_id from due1 where membership_id = pg_temp.m(3)), pg_temp.gid('b'), 'with the space''s id');
select is((select coach_name from due1 where membership_id = pg_temp.m(3)), 'Coach A', 'and the coach space''s name');
select is((select jsonb_array_length(tokens) from due1 where membership_id = pg_temp.m(3)), 2, 'both of C1''s devices');
select is((select tokens @> '[{"token":"tokenC1-android-0000","lang":"ar"}]'::jsonb and not (tokens::text like '%tokenC5%') and not (tokens::text like '%tokenG%') from due1 where membership_id = pg_temp.m(3)), true, 'only C1''s own tokens, with their language');
select is((select checkin_reminded_week from public.memberships where id = pg_temp.m(3)), '2026-12-19'::date, 'the claim is the week_start');
select is((select count(*)::int from private.checkin_reminder_due('2026-12-25 08:05:00Z')), 0, 'a second claim in the same week finds nothing');
select is((select count(*)::int from private.checkin_reminder_due('2026-12-26 10:00:00Z')), 0, 'the next day (window open, not the due day) finds nothing');
select is((select checkin_reminded_week is null from public.memberships where id = pg_temp.m(5)), true, 'C5 in A (submitted) was not claimed');
select is((select checkin_reminded_week is null from public.memberships where id = pg_temp.m(4)), true, 'C2 (no device) was not claimed, so a later device still gets it');
insert into public.push_tokens (person_id, platform, token, lang) values ('c9000000-0000-4000-8000-000000000004', 'ios', 'tokenC2-ios-00000000', 'en');
select is((select count(*)::int from private.checkin_reminder_due('2026-12-25 15:00:00Z')), 1, 'C2 registers a device in the afternoon: claimed then');
select is((select count(*)::int from private.checkin_reminder_due('2027-01-01 08:00:00Z')), 4, 'the next week: all four with a device and nothing sent');
select is((select checkin_reminded_week from public.memberships where id = pg_temp.m(3)), '2026-12-26'::date, 'with the new week_start');
update public.memberships set status = 'ended', ended_at = now() where id = pg_temp.m(4);
select is((select count(*)::int from private.checkin_reminder_due('2027-01-08 08:00:00Z')), 3, 'an ended client is not reminded (C1, C5 in A and C5 in B are)');
update public.gyms set deleted_at = now() where id = pg_temp.gid('b');
select is((select count(*)::int from private.checkin_reminder_due('2027-01-15 08:00:00Z')), 1, 'a deleted coach space sends none (only coach B''s client is left)');
update public.gyms set deleted_at = null where id = pg_temp.gid('b');
select is((select count(*)::int from private.checkin_reminder_due('2027-01-15 08:00:00Z', 1)), 1, 'the limit is respected');
select is((select count(*)::int from private.checkin_reminder_due('2027-01-22 08:00:00Z', 0)), 1, 'a limit of 0 is raised to 1');
select is((select count(*)::int from private.checkin_reminder_due('2027-01-29 08:00:00Z', 100000)), 3, 'a huge limit is clamped, and still sends all there is');
update public.coach_spaces set time_zone = 'Asia/Riyadh' where gym_id = pg_temp.gid('b');
select is((select count(*)::int from private.checkin_reminder_due('2027-02-05 06:59:59Z')), 0, 'the coach''s zone decides: 09:59 in Riyadh');
select is((select count(*)::int from private.checkin_reminder_due('2027-02-05 07:00:00Z')), 2, 'and 10:00 in Riyadh');
update public.coach_spaces set time_zone = 'Africa/Cairo' where gym_id = pg_temp.gid('b');

-- the real claim: service_role only
select pg_temp.anon();
select throws_ok($$ select * from public.checkin_reminder_claim() $$, '42501', null, 'anon cannot claim reminders');
select throws_ok($$ select public.checkin_reminder_result(array['x']) $$, '42501', null, 'anon cannot report results');
select pg_temp.back();
select pg_temp.login(3);
select throws_ok($$ select * from public.checkin_reminder_claim() $$, '42501', null, 'a signed-in user cannot claim reminders');
select throws_ok($$ select public.checkin_reminder_result(array['tokenC1-ios-00000000']) $$, '42501', null, 'nor delete tokens');
select pg_temp.back();
select pg_temp.svc();
select lives_ok($$ select * from public.checkin_reminder_claim(5) $$, 'service_role can claim (whoever is due now)');
select lives_ok($$ select public.checkin_reminder_result(array['tokenC1-ios-00000000', 'unknown']) $$, 'and report dead tokens');
select lives_ok($$ select public.checkin_reminder_result(null) $$, 'a null list is fine');
select pg_temp.back();
select is((select count(*)::int from public.push_tokens where token = 'tokenC1-ios-00000000'), 0, 'the dead token is gone');
select is((select count(*)::int from public.push_tokens where token = 'tokenC5-ios-00000000'), 1, 'the others stay');

-- 9. Grants and function hygiene -------------------------------------------------------------------------------------
select is((select count(*)::int from unnest(array[
  'public.submit_checkin(uuid,jsonb)', 'public.stop_sharing_checkin(uuid,text,uuid)', 'public.reply_checkin(uuid,text)',
  'public.mark_checkin_seen(uuid)', 'public.set_checkin_day(uuid,integer)', 'public.set_space_checkin_day(uuid,integer)',
  'public.coach_week_checkins(uuid)', 'public.my_checkin_state(uuid)', 'public.checkin_reminder_claim(integer)',
  'public.checkin_reminder_result(text[])'
]) f where has_function_privilege('anon', f::regprocedure, 'execute')), 0, 'anon can execute none of the new functions');
select is((select count(*)::int from unnest(array['public.checkin_reminder_claim(integer)', 'public.checkin_reminder_result(text[])'])
  f where has_function_privilege('authenticated', f::regprocedure, 'execute')), 0, 'authenticated cannot execute the reminder functions');
select is((select count(*)::int from unnest(array['public.checkin_reminder_claim(integer)', 'public.checkin_reminder_result(text[])'])
  f where has_function_privilege('service_role', f::regprocedure, 'execute')), 2, 'service_role can');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname in ('submit_checkin', 'stop_sharing_checkin', 'reply_checkin', 'mark_checkin_seen', 'set_checkin_day', 'set_space_checkin_day', 'coach_week_checkins', 'my_checkin_state', 'checkin_reminder_claim', 'checkin_reminder_result')
    and (not p.prosecdef or p.proconfig is distinct from array['search_path=""'])), 0, 'every new public function is security definer with an empty search_path');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private' and p.proname in ('coach_zone', 'checkin_week', 'coach_week_core', 'checkin_reminder_due', 'checkin_photo_gone', 'can_see_body_object', 'body_object_photo')
    and (not p.prosecdef and p.proname not in ('body_object_photo') or p.proconfig is distinct from array['search_path=""'])), 0, 'the private helpers have an empty search_path (and the data readers are security definer)');
select is((select count(*)::int from unnest(array['private.coach_zone(uuid)', 'private.checkin_week(uuid,timestamptz)', 'private.coach_week_core(uuid,timestamptz)', 'private.checkin_reminder_due(timestamptz,integer)'])
  f where has_function_privilege('authenticated', f::regprocedure, 'execute') or has_function_privilege('anon', f::regprocedure, 'execute')), 0, 'the private time and claim helpers are not callable by API roles');

-- 10. "Delete my body data" clears the check-in snapshots, keeps the answers -----------------------------------------
insert into public.coach_checkins (gym_id, membership_id, person_id, week_start, submitted_at, updated_at, mood, entry_id, body, photo_ids)
select m.gym_id, m.id, m.person_id, '2020-01-04', now(), now(), 3, gen_random_uuid(), '{"v":1,"weight_kg":80}'::jsonb, array[gen_random_uuid()]
  from public.memberships m where m.id = pg_temp.m(3);
select lives_ok($$ select private.delete_body_data((select person_id from public.memberships where id = pg_temp.m(3))) $$, 'delete_body_data runs');
select is((select count(*)::int from public.coach_checkins c join public.memberships m on m.id = pg_temp.m(3)
  where c.person_id = m.person_id and (c.body is not null or c.entry_id is not null or cardinality(c.photo_ids) > 0)), 0, 'no snapshot or photo id is left in the person''s check-ins');
select is((select mood from public.coach_checkins where membership_id = pg_temp.m(3) and week_start = '2020-01-04'), 3::smallint, 'the answers stay');


-- 11. The nutrition result (0070): client 05 is in space A (m5) and in space B (m15) ---------------------------------
delete from public.coach_checkins;
update public.memberships set checkin_weekday = pg_temp.dow() where id in (pg_temp.m(5), pg_temp.m(15));
create function pg_temp.due() returns date language sql stable security definer as
  $$ select due from private.checkin_week(pg_temp.m(5), now()) $$;
create function pg_temp.nut() returns jsonb language sql stable security definer as
  $$ select nutrition from public.coach_checkins where membership_id = pg_temp.m(5) $$;
create function pg_temp.counts() returns text language sql stable security definer as
  $$ select concat_ws(' ', (pg_temp.nut()->>'from')::date - pg_temp.due(), (pg_temp.nut()->>'to')::date - pg_temp.due(),
       pg_temp.nut()->>'followed', pg_temp.nut()->>'partly', pg_temp.nut()->>'not_followed', pg_temp.nut()->>'not_logged') $$;
create function pg_temp.send5() returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.login(5);
  v := pg_temp.err(5, '{"mood":4}');
  perform pg_temp.back();
  return v;
end;
$$;
create function pg_temp.stop5(p_what text, p_who int default 5) returns text language plpgsql as $$
declare v jsonb; v_id uuid := pg_temp.ci(5);
begin
  perform pg_temp.login(p_who);
  v := public.stop_sharing_checkin(v_id, p_what);
  perform pg_temp.back();
  return coalesce(v->>'error', 'ok');
end;
$$;
create function pg_temp.add_day(p_m int, p_d int, p_followed text) returns void language sql as $$
  insert into public.nutrition_days (person_id, membership_id, day, followed, water_ml, updated_at)
  values ('c9000000-0000-4000-8000-000000000005', case when p_m is not null then pg_temp.m(p_m) end,
          pg_temp.due() + p_d, p_followed, 500, now())
$$;

select is(pg_temp.send5(), 'ok', 'the payload of an older app still works');
select is(pg_temp.nut(), null, 'no share: no nutrition result');
insert into public.nutrition_shares (membership_id, person_id, since) values (pg_temp.m(5), 'c9000000-0000-4000-8000-000000000005', pg_temp.due() - 10);
select pg_temp.add_day(5, -3, null) \gset
select is(pg_temp.send5(), 'ok', 'sent with a share');
select is(pg_temp.nut(), null, 'but no plan and only water: still nothing');
insert into public.nutrition_plans (membership_id, body) values (pg_temp.m(5), '{"targets":{}}');
select is(pg_temp.send5(), 'ok', 'sent with a plan');
select is(pg_temp.counts(), '-7 -1 0 0 0 7', 'a plan and nothing answered: seven days not logged');
select count(pg_temp.add_day(m, d, f)::text) as added from (values
  (5, -8, 'followed'), (5, -7, 'followed'), (5, -6, 'followed'), (5, -5, 'partly'), (5, -4, 'not_followed'),
  (5, -1, 'followed'), (5, 0, 'followed'), (15, -2, 'followed'), (15, -6, 'partly'), (null, -2, 'followed')) v (m, d, f) \gset
select is(pg_temp.send5(), 'ok', 're-sent');
select is(pg_temp.counts(), '-7 -1 3 1 1 2', 'the 7 days before the check-in day, of this coaching only; water alone is not logged');
select is((select array_agg(k order by k) from jsonb_object_keys(pg_temp.nut()) k),
  array['followed', 'from', 'not_followed', 'not_logged', 'partly', 'to', 'v'], 'counts and dates only');
select pg_temp.login(1);
select is((select nutrition->>'followed' from public.coach_checkins where membership_id = pg_temp.m(5)), '3', 'the coach reads it');
select throws_ok($$ select * from private.checkin_nutrition_removed $$, '42501', null, 'but not who took one back');
select pg_temp.back();
update public.nutrition_shares set since = pg_temp.due() - 3 where membership_id = pg_temp.m(5);
select is(pg_temp.send5(), 'ok', 're-sent after sharing mid-week');
select is(pg_temp.counts(), '-3 -1 1 0 0 2', 'the period starts at the share''s first day');
update public.nutrition_shares set since = pg_temp.due() where membership_id = pg_temp.m(5);
select is(pg_temp.send5(), 'ok', 're-sent after sharing today');
select is(pg_temp.nut(), null, 'an empty period: nothing');
update public.nutrition_shares set since = pg_temp.due() - 10 where membership_id = pg_temp.m(5);
select is(pg_temp.send5(), 'ok', 'and back');

select is(pg_temp.stop5('nutrition', 3), 'not_found', 'another client cannot take it back');
select is(pg_temp.stop5('nutrition', 1), 'not_found', 'nor the coach');
select is(pg_temp.counts(), '-7 -1 3 1 1 2', 'it is still there');
select is(pg_temp.stop5('nutrition'), 'ok', 'the client takes it back');
select is(pg_temp.nut(), null, 'it is gone');
select is(pg_temp.send5(), 'ok', 'a re-send');
select is(pg_temp.nut(), null, 'does not bring it back');
delete from public.coach_checkins;
select is((select count(*)::int from private.checkin_nutrition_removed), 0, 'the note goes with the check-in');
select is(pg_temp.send5(), 'ok', 'a new check-in');
select ok(pg_temp.nut() is not null, 'has it again');
select is(pg_temp.stop5('all'), 'ok', 'all is taken back');
select is(pg_temp.nut(), null, 'with the nutrition result');
select is(pg_temp.send5(), 'ok', 'a re-send');
select is(pg_temp.nut(), null, 'stays without it');

delete from public.coach_checkins;
select is(pg_temp.send5(), 'ok', 'sent while sharing');
select ok(pg_temp.nut() is not null, 'with a result');
select pg_temp.login(5);
select public.set_nutrition_share(pg_temp.m(5), false, current_date) \gset
select pg_temp.back();
select is(pg_temp.nut(), null, 'turning sharing off takes back the counts already sent');
select is(pg_temp.send5(), 'ok', 'a re-send without a share');
select is(pg_temp.nut(), null, 'sends none');
insert into public.nutrition_shares (membership_id, person_id, since)
  select id, person_id, pg_temp.due() - 10 from public.memberships where id = pg_temp.m(5);
select is(pg_temp.send5(), 'ok', 'sharing again');

delete from public.coach_checkins;
select is(pg_temp.send5(), 'ok', 'once more');
select ok(pg_temp.nut() is not null, 'with a result');
select pg_temp.login(5);
select public.delete_my_backup() \gset
select pg_temp.back();
select is(pg_temp.nut(), null, 'erasing the backup removes it');
select is((select mood from public.coach_checkins where membership_id = pg_temp.m(5)), 4::smallint, 'the check-in stays');
select is(pg_temp.send5(), 'ok', 'a re-send after erasing');
select is(pg_temp.nut(), null, 'has nothing to count');

select * from finish();
rollback;
