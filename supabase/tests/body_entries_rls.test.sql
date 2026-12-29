-- Body progress: RLS of body_entries (migration 0055, docs/designs/body_progress.md §3.3).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym A: owner (01), captains 02 (members_view + members_body, all trainees),
--          03 (members_view only), 04 (members_view + members_body, trainee 06 only),
--          trainees 05 (shared, photos), 06 (shared, no photos), 07 (never shared),
--          08 (ended, share row left behind)
--   gym B: owner (09), trainee 10 (shared, photos)
--   11: solo person (no membership), 12: user without a person
-- auth users a9..0NN, people c9..0NN, memberships e9..0NN, gyms d9..0a / d9..0b.
insert into auth.users (id, is_anonymous)
select ('a9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, n in (5, 6, 7, 8, 10)
  from generate_series(1, 12) as n;

insert into public.gyms (id, name) values
  ('d9000000-0000-4000-8000-00000000000a', 'Body Gym A'),
  ('d9000000-0000-4000-8000-00000000000b', 'Body Gym B');

insert into public.people (id, auth_user_id, display_name)
select ('c9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Person ' || n
  from generate_series(1, 11) as n;

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at, ended_at)
select ('e9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       case when n in (9, 10) then 'd9000000-0000-4000-8000-00000000000b'::uuid
            else 'd9000000-0000-4000-8000-00000000000a'::uuid end,
       ('c9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Member ' || n,
       case when n in (1, 9) then 'owner' when n in (2, 3, 4) then 'captain' else 'trainee' end,
       case when n = 8 then 'ended' else 'active' end, now(),
       case when n = 8 then now() else null end
  from generate_series(1, 10) as n;

update public.memberships set staff_permissions = array['members_view', 'members_body']::text[], all_trainees = true
 where id = 'e9000000-0000-4000-8000-000000000002';
update public.memberships set staff_permissions = array['members_view']::text[], all_trainees = true
 where id = 'e9000000-0000-4000-8000-000000000003';
update public.memberships set staff_permissions = array['members_view', 'members_body']::text[], all_trainees = false
 where id = 'e9000000-0000-4000-8000-000000000004';
insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id) values
  ('d9000000-0000-4000-8000-00000000000a', 'e9000000-0000-4000-8000-000000000004', 'e9000000-0000-4000-8000-000000000006');

-- Entries (as the table owner; the RPCs are tested separately)
--   f1: person 05 self   f2: person 05 gym (gym A, author captain 02)   f3: person 06 self
--   f4: person 07 self   f5: person 08 self   f6: person 10 self
--   f7: person 05 self, deleted   f8: person 05 gym entry of gym B
insert into public.body_entries (id, person_id, measured_at, source, kind, author_person_id, gym_id, weight_kg, created_at, updated_at) values
  ('f9000000-0000-4000-8000-000000000001', 'c9000000-0000-4000-8000-000000000005', '2026-11-01T08:00:00Z', 'self', 'manual', 'c9000000-0000-4000-8000-000000000005', null, 80, now(), now()),
  ('f9000000-0000-4000-8000-000000000002', 'c9000000-0000-4000-8000-000000000005', '2026-10-01T08:00:00Z', 'gym', 'inbody', 'c9000000-0000-4000-8000-000000000002', 'd9000000-0000-4000-8000-00000000000a', 82, now(), now()),
  ('f9000000-0000-4000-8000-000000000003', 'c9000000-0000-4000-8000-000000000006', '2026-11-02T08:00:00Z', 'self', 'manual', 'c9000000-0000-4000-8000-000000000006', null, 70, now(), now()),
  ('f9000000-0000-4000-8000-000000000004', 'c9000000-0000-4000-8000-000000000007', '2026-11-03T08:00:00Z', 'self', 'manual', 'c9000000-0000-4000-8000-000000000007', null, 90, now(), now()),
  ('f9000000-0000-4000-8000-000000000005', 'c9000000-0000-4000-8000-000000000008', '2026-11-04T08:00:00Z', 'self', 'manual', 'c9000000-0000-4000-8000-000000000008', null, 75, now(), now()),
  ('f9000000-0000-4000-8000-000000000006', 'c9000000-0000-4000-8000-000000000010', '2026-11-05T08:00:00Z', 'self', 'manual', 'c9000000-0000-4000-8000-000000000010', null, 65, now(), now());
insert into public.body_entries (id, person_id, measured_at, source, kind, author_person_id, gym_id, created_at, updated_at, deleted_at) values
  ('f9000000-0000-4000-8000-000000000007', 'c9000000-0000-4000-8000-000000000005', '2026-09-01T08:00:00Z', 'self', 'manual', 'c9000000-0000-4000-8000-000000000005', null, now(), now(), now());
insert into public.body_entries (id, person_id, measured_at, source, kind, author_person_id, gym_id, weight_kg, created_at, updated_at) values
  ('f9000000-0000-4000-8000-000000000008', 'c9000000-0000-4000-8000-000000000005', '2026-08-01T08:00:00Z', 'gym', 'manual', 'c9000000-0000-4000-8000-000000000009', 'd9000000-0000-4000-8000-00000000000b', 83, now(), now());

--   b1: person 05 photo of f1   b2: person 06 photo of f3   b3: person 10 photo of f6
insert into public.body_photos (id, person_id, entry_id, pose, created_at) values
  ('b9000000-0000-4000-8000-000000000001', 'c9000000-0000-4000-8000-000000000005', 'f9000000-0000-4000-8000-000000000001', 'front', now()),
  ('b9000000-0000-4000-8000-000000000002', 'c9000000-0000-4000-8000-000000000006', 'f9000000-0000-4000-8000-000000000003', 'front', now()),
  ('b9000000-0000-4000-8000-000000000003', 'c9000000-0000-4000-8000-000000000010', 'f9000000-0000-4000-8000-000000000006', 'side', now());

insert into public.body_shares (person_id, grantee_kind, membership_id, photos) values
  ('c9000000-0000-4000-8000-000000000005', 'gym', 'e9000000-0000-4000-8000-000000000005', true),
  ('c9000000-0000-4000-8000-000000000006', 'gym', 'e9000000-0000-4000-8000-000000000006', false),
  ('c9000000-0000-4000-8000-000000000008', 'gym', 'e9000000-0000-4000-8000-000000000008', true),
  ('c9000000-0000-4000-8000-000000000010', 'gym', 'e9000000-0000-4000-8000-000000000010', true);

create function pg_temp.login(p_n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a9000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
    'role', 'authenticated', 'is_anonymous', p_n in (5, 6, 7, 8, 10))::text, true);
  set local role authenticated;
end;
$$;
grant execute on function pg_temp.login(int) to public;

create function pg_temp.anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;
end;
$$;
grant execute on function pg_temp.anon() to public;

create function pg_temp.back() returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('storage.operation', '', true);
end;
$$;
grant execute on function pg_temp.back() to public;

-- Everyone here said yes (0082 refuses and hides body data without it;
-- body_consent_enforced.test.sql covers "without").
insert into public.member_consents (person_id, kind, action, version, locale, sha256, adult_or_guardian)
select p.id, k.kind, 'agree', t.version, t.locale, t.sha256, true
  from public.people p
  cross join unnest(array['body', 'body_photos']) as k(kind)
  cross join (select * from private.consent_texts where locale = 'en' order by version desc limit 1) t;

select plan(41);

-- ---- structure -------------------------------------------------------------
select is((select relrowsecurity from pg_class where oid = 'public.body_entries'::regclass), true, 'RLS is enabled on body_entries');
select is((select not has_table_privilege('anon', 'public.body_entries', 'select')
              and has_table_privilege('authenticated', 'public.body_entries', 'select')
              and not has_table_privilege('authenticated', 'public.body_entries', 'insert')
              and not has_table_privilege('authenticated', 'public.body_entries', 'update')
              and not has_table_privilege('authenticated', 'public.body_entries', 'delete')
              and not has_table_privilege('authenticated', 'public.body_entries', 'truncate')), true,
  'authenticated can only select; anon nothing');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'body_entries' and cmd <> 'SELECT'), 0, 'no insert, update or delete policy: writes are RPC-only');
select is((select server_seq > 0 from public.body_entries where id = 'f9000000-0000-4000-8000-000000000001'), true, 'the trigger set server_seq');
select is((select count(distinct server_seq)::int from public.body_entries), 8, 'every row got its own server_seq');

-- ---- table checks (as the table owner) ------------------------------------
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at, weight_kg)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', now(), 'self', now(), now(), 19) $$, '23514', null, 'weight below 20 is refused by the table');
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at, waist_cm)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', now(), 'self', now(), now(), 9) $$, '23514', null, 'a tape value below 10 is refused');
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at, neck_cm)
  values (gen_random_uuid(), 'c9000-0000-4000-8000-000000000005', now(), 'self', now(), now(), 301) $$, '22P02', null, 'a bad uuid is refused');
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at, neck_cm)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', now(), 'self', now(), now(), 301) $$, '23514', null, 'a tape value above 300 is refused');
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', now(), 'self', now(), now()) $$, '23514', null, 'a live entry needs a metric');
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at, weight_kg, gym_id)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', now(), 'self', now(), now(), 80, 'd9000000-0000-4000-8000-00000000000a') $$, '23514', null, 'a self entry has no gym');
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at, weight_kg, note)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', now(), 'self', now(), now(), 80, E'a\u0001b') $$, '23514', null, 'a control character in the note is refused');
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at, deleted_at, weight_kg)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', now(), 'self', now(), now(), now(), 80) $$, '23514', null, 'a tombstone keeps no numbers');

-- ---- anon: nothing ---------------------------------------------------------------
select pg_temp.anon();
select throws_ok($$ select * from public.body_entries $$, '42501', null, 'anon cannot read entries');
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at, weight_kg)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', now(), 'self', now(), now(), 80) $$, '42501', null, 'anon cannot write entries');
select pg_temp.back();

-- ---- a user without a person ----------------------------------------------------
select pg_temp.login(12);
select is((select count(*)::int from public.body_entries), 0, 'a user without a person sees nothing');
select pg_temp.back();

-- ---- a member: their own rows only ------------------------------------------
select pg_temp.login(5);
select is((select count(*)::int from public.body_entries), 4, 'a member sees their own rows (self, gym, gym of another gym, tombstone) and nobody else''s');
select is((select count(*)::int from public.body_entries where person_id <> 'c9000000-0000-4000-8000-000000000005'), 0, 'none of another person');
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at, weight_kg)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', now(), 'self', now(), now(), 80) $$, '42501', null, 'a member cannot insert directly');
select throws_ok($$ update public.body_entries set weight_kg = 50 where id = 'f9000000-0000-4000-8000-000000000001' $$, '42501', null, 'a member cannot update directly');
select throws_ok($$ update public.body_entries set weight_kg = 50 where id = 'f9000000-0000-4000-8000-000000000002' $$, '42501', null, 'a member cannot edit a gym entry directly');
select throws_ok($$ delete from public.body_entries where id = 'f9000000-0000-4000-8000-000000000001' $$, '42501', null, 'a member cannot delete directly');
select pg_temp.back();

select pg_temp.login(6);
select results_eq($$ select id::text from public.body_entries $$, $$ values ('f9000000-0000-4000-8000-000000000003') $$, 'a member with a share still sees only their own rows');
select pg_temp.back();

select pg_temp.login(7);
select results_eq($$ select id::text from public.body_entries $$, $$ values ('f9000000-0000-4000-8000-000000000004') $$, 'a member who shared nothing sees only their own');
select pg_temp.back();

-- ---- staff -------------------------------------------------------------------------
select pg_temp.login(1);
select results_eq($$ select id::text from public.body_entries order by id $$,
  $$ values ('f9000000-0000-4000-8000-000000000001'), ('f9000000-0000-4000-8000-000000000002'), ('f9000000-0000-4000-8000-000000000003'),
            ('f9000000-0000-4000-8000-000000000007'), ('f9000000-0000-4000-8000-000000000008') $$,
  'the owner sees the entries of the two trainees who shared (05, 06): not 07 (no share), 08 (ended), gym B''s 10');
select is((select count(*)::int from public.body_entries where person_id in ('c9000000-0000-4000-8000-000000000007', 'c9000000-0000-4000-8000-000000000008', 'c9000000-0000-4000-8000-000000000010')), 0, 'no unshared, ended or other-gym member');
select throws_ok($$ insert into public.body_entries (id, person_id, measured_at, source, created_at, updated_at, weight_kg)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', now(), 'gym', now(), now(), 80) $$, '42501', null, 'the owner cannot insert directly either');
select throws_ok($$ update public.body_entries set weight_kg = 50 where id = 'f9000000-0000-4000-8000-000000000002' $$, '42501', null, 'nor update directly');
select pg_temp.back();

select pg_temp.login(2);
select is((select count(*)::int from public.body_entries), 5, 'a captain with members_body (all trainees) sees the same');
select pg_temp.back();

select pg_temp.login(3);
select is((select count(*)::int from public.body_entries), 0, 'a captain without members_body sees nothing (members_view is not enough)');
select pg_temp.back();

select pg_temp.login(4);
select results_eq($$ select id::text from public.body_entries $$, $$ values ('f9000000-0000-4000-8000-000000000003') $$, 'a captain sees only the trainees on their list');
select pg_temp.back();

select pg_temp.login(9);
select results_eq($$ select id::text from public.body_entries $$, $$ values ('f9000000-0000-4000-8000-000000000006') $$, 'the owner of gym B sees only gym B''s trainee');
select pg_temp.back();

select pg_temp.login(10);
select results_eq($$ select id::text from public.body_entries $$, $$ values ('f9000000-0000-4000-8000-000000000006') $$, 'a trainee of gym B sees only their own');
select pg_temp.back();

select pg_temp.login(11);
select is((select count(*)::int from public.body_entries), 0, 'a solo person without entries sees nothing');
select pg_temp.back();

-- ---- turning things off stops the access at once ------------------------------------
update public.memberships set staff_permissions = array['members_view']::text[] where id = 'e9000000-0000-4000-8000-000000000002';
select pg_temp.login(2);
select is((select count(*)::int from public.body_entries), 0, 'a captain who loses members_body sees nothing');
select pg_temp.back();
update public.memberships set staff_permissions = array['members_view', 'members_body']::text[] where id = 'e9000000-0000-4000-8000-000000000002';

delete from public.body_shares where membership_id = 'e9000000-0000-4000-8000-000000000006';
select pg_temp.login(1);
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000006'), 0, 'when the member turns sharing off, staff see nothing');
select pg_temp.back();

update public.memberships set status = 'ended', ended_at = now() where id = 'e9000000-0000-4000-8000-000000000005';
select pg_temp.login(1);
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000005'), 0, 'when the membership ends, staff see nothing');
select pg_temp.back();
select pg_temp.login(5);
select is((select count(*)::int from public.body_entries), 4, 'the member still sees their own rows after leaving');
select pg_temp.back();

-- ---- helper: null-safe, never raises -----------------------------------------------
select pg_temp.login(1);
select is(private.can_see_body(null, false), false, 'can_see_body(null) is false');
select is(private.can_see_body('c9000000-0000-4000-8000-0000000000ff', true), false, 'can_see_body(unknown person) is false');
select pg_temp.back();
select pg_temp.anon();
select throws_ok($$ select private.can_see_body('c9000000-0000-4000-8000-000000000005', false) $$, '42501', null, 'anon cannot call the helper');
select pg_temp.back();

select * from finish();
rollback;
