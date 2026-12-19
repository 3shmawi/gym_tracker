-- Online coaching C2a: RLS of coach_checkins (migration 0058, docs/designs/online_coaching.md §7, §10).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   persons 01 coach A, 02 coach B, 03 client C1 (A, and trainee of gym G), 04 client C2 (A),
--   05 client of both A and B, 06 owner of the normal gym G, 07 client of B
--   coach spaces: A (d9..0b), B (d9..0c); normal gym G (d9..0a)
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
  ('e9000000-0000-4000-8000-000000000006', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000006', 'Owner G', 'owner', 'active', now()),
  ('e9000000-0000-4000-8000-000000000013', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000003', 'C1 in G', 'trainee', 'active', now()),
  ('e9000000-0000-4000-8000-000000000001', 'd9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000001', 'Coach A', 'owner', 'active', now()),
  ('e9000000-0000-4000-8000-000000000003', 'd9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000003', 'C1', 'trainee', 'active', now()),
  ('e9000000-0000-4000-8000-000000000004', 'd9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000004', 'C2', 'trainee', 'active', now()),
  ('e9000000-0000-4000-8000-000000000005', 'd9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000005', 'C5 in A', 'trainee', 'active', now()),
  ('e9000000-0000-4000-8000-000000000002', 'd9000000-0000-4000-8000-00000000000c', 'c9000000-0000-4000-8000-000000000002', 'Coach B', 'owner', 'active', now()),
  ('e9000000-0000-4000-8000-000000000015', 'd9000000-0000-4000-8000-00000000000c', 'c9000000-0000-4000-8000-000000000005', 'C5 in B', 'trainee', 'active', now()),
  ('e9000000-0000-4000-8000-000000000017', 'd9000000-0000-4000-8000-00000000000c', 'c9000000-0000-4000-8000-000000000007', 'C7', 'trainee', 'active', now());

-- One check-in per client (as the table owner; the RPCs are in coach_checkins.test.sql).
insert into public.coach_checkins (id, gym_id, membership_id, person_id, week_start, submitted_at, updated_at, mood) values
  ('f9000000-0000-4000-8000-000000000003', 'd9000000-0000-4000-8000-00000000000b', 'e9000000-0000-4000-8000-000000000003', 'c9000000-0000-4000-8000-000000000003', '2026-12-12', now(), now(), 3),
  ('f9000000-0000-4000-8000-000000000004', 'd9000000-0000-4000-8000-00000000000b', 'e9000000-0000-4000-8000-000000000004', 'c9000000-0000-4000-8000-000000000004', '2026-12-12', now(), now(), 4),
  ('f9000000-0000-4000-8000-000000000005', 'd9000000-0000-4000-8000-00000000000b', 'e9000000-0000-4000-8000-000000000005', 'c9000000-0000-4000-8000-000000000005', '2026-12-12', now(), now(), 5),
  ('f9000000-0000-4000-8000-000000000015', 'd9000000-0000-4000-8000-00000000000c', 'e9000000-0000-4000-8000-000000000015', 'c9000000-0000-4000-8000-000000000005', '2026-12-12', now(), now(), 2),
  ('f9000000-0000-4000-8000-000000000017', 'd9000000-0000-4000-8000-00000000000c', 'e9000000-0000-4000-8000-000000000017', 'c9000000-0000-4000-8000-000000000007', '2026-12-12', now(), now(), 1);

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
end;
$$;
grant execute on function pg_temp.login(int), pg_temp.anon(), pg_temp.back() to public;
-- The ids of the check-ins the caller can read, as sorted last-two-digit text.
create function pg_temp.seen() returns text language sql stable as $$
  select coalesce(string_agg(right(id::text, 2), ',' order by id), '') from public.coach_checkins
$$;
grant execute on function pg_temp.seen() to public;

select plan(31);

-- anon ----------------------------------------------------------------------
select pg_temp.anon();
select throws_ok($$ select count(*) from public.coach_checkins $$, '42501', null, 'anon has no select on coach_checkins');
select throws_ok($$ insert into public.coach_checkins (gym_id, membership_id, person_id, week_start, submitted_at, updated_at, mood) values ('d9000000-0000-4000-8000-00000000000b', 'e9000000-0000-4000-8000-000000000003', 'c9000000-0000-4000-8000-000000000003', '2026-12-19', now(), now(), 3) $$, '42501', null, 'anon cannot insert');
select pg_temp.back();

-- the client: own only; no writes ---------------------------------------------------------
select pg_temp.login(3);
select is(pg_temp.seen(), '03', 'C1 reads only their own check-in');
select throws_ok($$ insert into public.coach_checkins (gym_id, membership_id, person_id, week_start, submitted_at, updated_at, mood) values ('d9000000-0000-4000-8000-00000000000b', 'e9000000-0000-4000-8000-000000000003', 'c9000000-0000-4000-8000-000000000003', '2026-12-19', now(), now(), 3) $$, '42501', null, 'a client cannot insert a check-in');
select throws_ok($$ update public.coach_checkins set mood = 5 where id = 'f9000000-0000-4000-8000-000000000003' $$, '42501', null, 'a client cannot update a check-in');
select throws_ok($$ update public.coach_checkins set coach_reply = 'hi' where id = 'f9000000-0000-4000-8000-000000000003' $$, '42501', null, 'a client cannot write a coach reply');
select throws_ok($$ delete from public.coach_checkins where id = 'f9000000-0000-4000-8000-000000000003' $$, '42501', null, 'a client cannot delete a check-in');
select is((select count(*)::int from public.coach_checkins where id = 'f9000000-0000-4000-8000-000000000004'), 0, 'C1 cannot read C2''s');
select pg_temp.back();

select pg_temp.login(5);
select is(pg_temp.seen(), '05,15', 'a client of two coaches reads both of their own check-ins');
select pg_temp.back();

-- coach A ---------------------------------------------------------------------------------
select pg_temp.login(1);
select is(pg_temp.seen(), '03,04,05', 'coach A reads the check-ins of their clients, not coach B''s');
select throws_ok($$ update public.coach_checkins set coach_reply = 'hi' where id = 'f9000000-0000-4000-8000-000000000003' $$, '42501', null, 'coach A cannot write a check-in directly (only reply_checkin)');
select throws_ok($$ insert into public.coach_checkins (gym_id, membership_id, person_id, week_start, submitted_at, updated_at, mood) values ('d9000000-0000-4000-8000-00000000000b', 'e9000000-0000-4000-8000-000000000003', 'c9000000-0000-4000-8000-000000000003', '2026-12-19', now(), now(), 3) $$, '42501', null, 'coach A cannot insert one for a client');
select throws_ok($$ delete from public.coach_checkins where id = 'f9000000-0000-4000-8000-000000000003' $$, '42501', null, 'coach A cannot delete one');
select pg_temp.back();

-- coach B ---------------------------------------------------------------------------------
select pg_temp.login(2);
select is(pg_temp.seen(), '15,17', 'coach B reads only their own clients'' check-ins (the shared client''s other one stays hidden)');
select is((select count(*)::int from public.coach_checkins where gym_id = 'd9000000-0000-4000-8000-00000000000b'), 0, 'coach B cannot read coach A''s');
select pg_temp.back();

-- gym owner G -------------------------------------------------------------------------------
select pg_temp.login(6);
select is(pg_temp.seen(), '', 'the owner of a normal gym reads no coach check-in, even of a person who is also their trainee');
select pg_temp.back();

-- a client leaves: the coach loses it, the client keeps it ----------------------------------
update public.memberships set status = 'ended', ended_at = now() where id = 'e9000000-0000-4000-8000-000000000003';
select pg_temp.login(1);
select is(pg_temp.seen(), '04,05', 'after C1 leaves, coach A reads nothing of C1''s');
select pg_temp.back();
select pg_temp.login(3);
select is(pg_temp.seen(), '03', 'and C1 still reads their own');
select pg_temp.back();

-- structure ------------------------------------------------------------------------------------
select is((select relrowsecurity from pg_class where oid = 'public.coach_checkins'::regclass), true, 'RLS is enabled on coach_checkins');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'coach_checkins'), 1, 'one policy (select) and no write policy');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'coach_checkins' and cmd <> 'SELECT'), 0, 'no insert, update or delete policy');
select is((select has_table_privilege('anon', 'public.coach_checkins', 'select')), false, 'anon has no table privilege');
select is((select has_table_privilege('authenticated', 'public.coach_checkins', 'insert') or has_table_privilege('authenticated', 'public.coach_checkins', 'update') or has_table_privilege('authenticated', 'public.coach_checkins', 'delete')), false, 'authenticated has select only');
select is((select has_column_privilege('authenticated', 'public.memberships', 'checkin_weekday', 'select') or has_column_privilege('authenticated', 'public.memberships', 'checkin_reminded_week', 'select') or has_column_privilege('authenticated', 'public.memberships', 'checkin_weekday', 'update')), false, 'the new memberships columns are in no grant');
select is((select has_column_privilege('anon', 'public.memberships', 'checkin_reminded_week', 'select') or has_column_privilege('anon', 'public.memberships', 'checkin_weekday', 'select')), false, 'nor for anon');
select is((select has_column_privilege('authenticated', 'public.coach_spaces', 'checkin_day', 'select')), false, 'coach_spaces.checkin_day is not readable through the API (coach_spaces has no grant)');

-- the person goes: their check-ins go; the membership goes: so do its check-ins
select is((select count(*)::int from public.coach_checkins where membership_id = 'e9000000-0000-4000-8000-000000000017'), 1, 'precondition: C7 has a check-in');
delete from public.memberships where id = 'e9000000-0000-4000-8000-000000000017';
select is((select count(*)::int from public.coach_checkins where membership_id = 'e9000000-0000-4000-8000-000000000017'), 0, 'deleting the membership removes its check-ins (cascade)');
delete from public.people where id = 'c9000000-0000-4000-8000-000000000004';
select is((select count(*)::int from public.coach_checkins where person_id = 'c9000000-0000-4000-8000-000000000004'), 0, 'deleting the person removes their check-ins (cascade)');
select throws_ok($$ update public.memberships set checkin_weekday = 2 where id = 'e9000000-0000-4000-8000-000000000001' $$, '22023', 'coach_client_only', 'a check-in weekday only fits a client row of a coaching space');
select throws_ok($$ update public.memberships set checkin_weekday = 2 where id = 'e9000000-0000-4000-8000-000000000013' $$, '22023', 'coach_client_only', 'not a trainee of a normal gym either');

select * from finish();
rollback;
