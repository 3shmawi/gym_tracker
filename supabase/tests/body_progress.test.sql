-- Body progress: the RPCs, validation, caps, purge and the members_body permission (migration 0055, docs/designs/body_progress.md §3.2, §3.3, §3.7).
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

-- The number of rows a statement changed (a data-modifying CTE cannot sit in a sub-select).
create function pg_temp.affected(p_sql text) returns int language plpgsql as $$
declare n int;
begin
  execute p_sql;
  get diagnostics n = row_count;
  return n;
end;
$$;
grant execute on function pg_temp.affected(text) to public;

-- Everyone here said yes (0082 refuses and hides body data without it;
-- body_consent_enforced.test.sql covers "without").
insert into public.member_consents (person_id, kind, action, version, locale, sha256, adult_or_guardian)
select p.id, k.kind, 'agree', t.version, t.locale, t.sha256, true
  from public.people p
  cross join unnest(array['body', 'body_photos']) as k(kind)
  cross join (select * from private.consent_texts where locale = 'en' order by version desc limit 1) t;

select plan(236);

create function pg_temp.item(p_extra jsonb) returns jsonb language sql as $$
  select '{"id":"f9000000-0000-4000-8000-0000000000aa","measured_at":"2026-12-01T08:00:00Z","weight_kg":80,"created_at":"2026-12-01T08:00:00Z","updated_at":"2026-12-01T08:00:00Z"}'::jsonb || p_extra
$$;
-- The reason a one-item save was refused, or 'stored'.
create function pg_temp.reason(p_item jsonb) returns text language sql as $$
  select coalesce(r -> 'refused' -> 0 ->> 'reason', 'stored') from (select public.save_body_entries(jsonb_build_array(p_item)) as r) x
$$;
create function pg_temp.ts(p_interval interval) returns text language sql as $$
  select to_char((now() + p_interval) at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
$$;
grant execute on function pg_temp.item(jsonb), pg_temp.reason(jsonb), pg_temp.ts(interval) to public;

-- ============ 1. The 6th permission ============================================
select is((select count(*)::int from public.memberships where role = 'captain' and 'members_body' = any (staff_permissions)), 2, 'only the captains the fixture gave it to have members_body: it is in no default');
select throws_ok($$ update public.memberships set staff_permissions = array['members_body'] where id = 'e9000000-0000-4000-8000-000000000003' $$, '23514', null, 'members_body without members_view is refused');
select lives_ok($$ update public.memberships set staff_permissions = array['members_view', 'members_body'] where id = 'e9000000-0000-4000-8000-000000000003' $$, 'members_body with members_view is accepted');
select throws_ok($$ update public.memberships set staff_permissions = array['members_view','members_view','members_view','members_view','members_view','members_view','members_view'] where id = 'e9000000-0000-4000-8000-000000000003' $$, '23514', null, 'more than six entries are refused');
select lives_ok($$ update public.memberships set staff_permissions = array['templates_exercises','members_view','members_plans','members_manage','desk_reports','members_body'] where id = 'e9000000-0000-4000-8000-000000000003' $$, 'all six permissions fit');
update public.memberships set staff_permissions = array['members_view'] where id = 'e9000000-0000-4000-8000-000000000003';
insert into public.memberships (id, gym_id, display_name, role, status) values
  ('e9000000-0000-4000-8000-0000000000c1', 'd9000000-0000-4000-8000-00000000000a', 'New Captain', 'captain', 'pending');
select is((select staff_permissions = array['templates_exercises','members_view','members_plans','members_manage']::text[] from public.memberships where id = 'e9000000-0000-4000-8000-0000000000c1'), true, 'a new captain starts with the four training permissions, not members_body');
select throws_ok($$ select private.clean_staff_permissions(array['members_body']) $$, '22023', 'invalid_permissions', 'clean_staff_permissions: members_body needs members_view');
select is(private.clean_staff_permissions(array['members_body', 'members_view']), array['members_view', 'members_body']::text[], 'clean_staff_permissions accepts it, in canonical order');
select throws_ok($$ select private.clean_staff_permissions(array['members_view', 'bogus']) $$, '22023', 'invalid_permissions', 'an unknown name is still refused');
select pg_temp.login(1);
select throws_ok($$ select public.set_staff_access('e9000000-0000-4000-8000-000000000003', array['members_body'], true, '{}') $$, '22023', 'invalid_permissions', 'set_staff_access: members_body needs members_view');
select lives_ok($$ select public.set_staff_access('e9000000-0000-4000-8000-000000000003', array['members_body', 'members_view'], true, '{}') $$, 'the owner turns it on for a captain');
select is((select staff_permissions from public.memberships where id = 'e9000000-0000-4000-8000-000000000003'), array['members_view', 'members_body']::text[], 'and it is stored in canonical order');
select is(private.can('d9000000-0000-4000-8000-00000000000a', 'members_body'), true, 'private.can: an owner has it');
select is(private.can_for('members_body', 'e9000000-0000-4000-8000-000000000005'), true, 'private.can_for: an owner has it on any member');
select throws_ok($$ select private.can_for('members_bodyx', 'e9000000-0000-4000-8000-000000000005') $$, '22023', 'invalid_permission', 'an unknown name is refused');
select is((select count(*)::int from private.visible_trainees('d9000000-0000-4000-8000-00000000000a', 'members_body')), 9, 'visible_trainees accepts the name (owner: every membership of the gym)');
select pg_temp.back();
select pg_temp.login(3);
select is(private.can('d9000000-0000-4000-8000-00000000000a', 'members_body'), true, 'the captain it was given to has it');
select pg_temp.back();
update public.memberships set staff_permissions = array['members_view'] where id = 'e9000000-0000-4000-8000-000000000003';
select pg_temp.login(3);
select is(private.can('d9000000-0000-4000-8000-00000000000a', 'members_body'), false, 'and without it, not');
select pg_temp.back();

-- ============ 2. get_body_entries_for (before any write) ==========================
select pg_temp.login(1);
select is((select public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') ->> 'shared'), 'true', 'the owner reads a member who shared');
select is((select public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') ->> 'photos'), 'true', 'and sees that photos are shared');
select is((select jsonb_array_length(public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') -> 'entries')), 3, 'live entries only (the tombstone is not listed)');
select is((select public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') -> 'entries' -> 0 ->> 'id'), 'f9000000-0000-4000-8000-000000000008', 'ordered by measured_at');
select is((select (public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') -> 'entries' -> 0) ? 'person_id'), false, 'no person or author ids in the entries');
select is((select public.get_body_entries_for('e9000000-0000-4000-8000-000000000006') ->> 'photos'), 'false', 'number-only share: photos false');
select is((select public.get_body_entries_for('e9000000-0000-4000-8000-000000000007')), '{"shared": false, "photos": false, "entries": []}'::jsonb, 'a member who did not share: nothing');
select throws_ok($$ select public.get_body_entries_for('e9000000-0000-4000-8000-000000000008') $$, '42501', 'forbidden', 'an ended membership: forbidden');
select throws_ok($$ select public.get_body_entries_for('e9000000-0000-4000-8000-000000000010') $$, '42501', 'forbidden', 'a member of another gym: forbidden');
select throws_ok($$ select public.get_body_entries_for('e9000000-0000-4000-8000-000000000001') $$, '42501', 'forbidden', 'an owner membership (not a trainee): forbidden');
select throws_ok($$ select public.get_body_entries_for(null) $$, '42501', 'forbidden', 'null: forbidden');
select pg_temp.back();
select pg_temp.login(2);
select is((select jsonb_array_length(public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') -> 'entries')), 3, 'a captain with members_body reads too');
select pg_temp.back();
select pg_temp.login(3);
select throws_ok($$ select public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') $$, '42501', 'forbidden', 'a captain without members_body: forbidden');
select pg_temp.back();
select pg_temp.login(4);
select throws_ok($$ select public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') $$, '42501', 'forbidden', 'a captain out of scope: forbidden');
select is((select jsonb_array_length(public.get_body_entries_for('e9000000-0000-4000-8000-000000000006') -> 'entries')), 1, 'but in scope: reads');
select pg_temp.back();
select pg_temp.login(9);
select throws_ok($$ select public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') $$, '42501', 'forbidden', 'the owner of another gym: forbidden');
select pg_temp.back();
select pg_temp.login(5);
select throws_ok($$ select public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') $$, '42501', 'forbidden', 'the member themselves use the table, not the staff RPC');
select pg_temp.back();
select pg_temp.anon();
select throws_ok($$ select public.get_body_entries_for('e9000000-0000-4000-8000-000000000005') $$, '42501', null, 'anon: refused');
select pg_temp.back();

-- ============ 3. Staff add, edit, delete: save_body_entry_for ==========================
select pg_temp.login(1);
select is(public.save_body_entry_for('e9000000-0000-4000-8000-000000000005',
  '{"id":"f9000000-0000-4000-8000-0000000000e1","measured_at":"2026-12-10T08:00:00Z","kind":"inbody","weight_kg":81.2,"body_fat_pct":18.4,"muscle_kg":36.1,"visceral_fat":7,"bmr_kcal":1800,"inbody_score":80,"note":"monthly"}'::jsonb),
  '{"id": "f9000000-0000-4000-8000-0000000000e1", "status": "stored"}'::jsonb, 'the owner adds an InBody entry for a member who shared');
select pg_temp.back();
select is((select source || ':' || gym_id::text || ':' || author_person_id::text || ':' || person_id::text from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000e1'),
  'gym:d9000000-0000-4000-8000-00000000000a:c9000000-0000-4000-8000-000000000001:c9000000-0000-4000-8000-000000000005', 'it is a gym entry of the member, authored by the owner');
select is((select created_at > now() - interval '1 minute' and kind = 'inbody' and visceral_fat = 7 from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000e1'), true, 'the server set the times; numbers kept');
select is((select count(*)::int from public.gym_activity where kind = 'body_entry_added' and target_membership_id = 'e9000000-0000-4000-8000-000000000005' and details = '{}'::jsonb and actor_role = 'owner'), 1, 'one activity row, with no numbers');

select pg_temp.login(2);
select is((select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005',
  '{"id":"f9000000-0000-4000-8000-0000000000e1","measured_at":"2026-12-10T08:00:00Z","kind":"inbody","weight_kg":81.0,"body_fat_pct":18.0}'::jsonb) ->> 'status'), 'stored', 'a captain with members_body edits a gym entry');
select pg_temp.back();
select is((select weight_kg::text || ':' || author_person_id::text from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000e1'), '81.000:c9000000-0000-4000-8000-000000000001', 'it changed; the author is still the first one');
select is((select count(*)::int from public.gym_activity where kind = 'body_entry_edited' and target_membership_id = 'e9000000-0000-4000-8000-000000000005'), 1, 'the edit is logged');
select is((select count(*)::int from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000e1' and (muscle_kg is not null or note is not null)), 0, 'the staff version replaces the stored one');

select pg_temp.login(1);
select is((select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005',
  '{"id":"f9000000-0000-4000-8000-000000000002","measured_at":"2026-10-01T08:00:00Z","weight_kg":81.5}'::jsonb) ->> 'status'), 'stored', 'a gym entry made earlier by the same gym can be edited');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-000000000001","measured_at":"2026-11-01T08:00:00Z","weight_kg":50}'::jsonb) $$, '42501', 'forbidden', 'staff cannot edit the member''s own entry');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-000000000001","deleted":true}'::jsonb) $$, '42501', 'forbidden', 'nor delete it');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-000000000008","measured_at":"2026-08-01T08:00:00Z","weight_kg":50}'::jsonb) $$, '42501', 'forbidden', 'nor a gym entry of another gym');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-000000000003","measured_at":"2026-11-01T08:00:00Z","weight_kg":50}'::jsonb) $$, '42501', 'forbidden', 'nor an entry of another member (id reuse)');
select is((select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e1","deleted":true}'::jsonb) ->> 'status'), 'deleted', 'the owner deletes a gym entry');
select is((select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e1","deleted":true}'::jsonb) ->> 'status'), 'deleted', 'again: still fine');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e1","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '22023', 'invalid_body_entry', 'a deleted entry cannot be edited');
select is((select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000ee","deleted":true}'::jsonb) ->> 'status'), 'deleted', 'deleting an id that does not exist is fine');
select is((select count(*)::int from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000ee'), 0, 'and creates nothing');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000007', '{"id":"f9000000-0000-4000-8000-0000000000e2","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', 'not_shared', 'a member who did not share: not_shared');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000008', '{"id":"f9000000-0000-4000-8000-0000000000e2","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', 'forbidden', 'an ended membership: forbidden');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000010', '{"id":"f9000000-0000-4000-8000-0000000000e2","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', 'forbidden', 'a member of another gym: forbidden');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000001', '{"id":"f9000000-0000-4000-8000-0000000000e2","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', 'forbidden', 'an owner membership: forbidden');
select throws_ok($$ select public.save_body_entry_for(null, '{"id":"f9000000-0000-4000-8000-0000000000e2","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', 'forbidden', 'null membership: forbidden');
-- invalid input
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e2","measured_at":"2026-12-10T08:00:00Z","weight_kg":81,"created_at":"2020-01-01T00:00:00Z"}'::jsonb) $$, '22023', 'invalid_body_entry', 'staff cannot set created_at');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e2","measured_at":"2026-12-10T08:00:00Z","weight_kg":81,"source":"self"}'::jsonb) $$, '22023', 'invalid_body_entry', 'nor the source (unknown key)');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e2","measured_at":"2026-12-10T08:00:00Z","weight_kg":5}'::jsonb) $$, '22023', 'invalid_body_entry', 'a weight out of range');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e2","measured_at":"2026-12-10T08:00:00Z","weight_kg":"81"}'::jsonb) $$, '22023', 'invalid_body_entry', 'a number sent as a string');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e2","measured_at":"2026-12-10T08:00:00Z","note":"no numbers"}'::jsonb) $$, '22023', 'invalid_body_entry', 'no metric at all');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '[]'::jsonb) $$, '22023', 'invalid_body_entry', 'not an object');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', null) $$, '22023', 'invalid_body_entry', 'null');
select pg_temp.back();

select pg_temp.login(4);
select is((select public.save_body_entry_for('e9000000-0000-4000-8000-000000000006', '{"id":"f9000000-0000-4000-8000-0000000000e3","measured_at":"2026-12-10T08:00:00Z","weight_kg":71}'::jsonb) ->> 'status'), 'stored', 'a captain adds for a trainee on their list');
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e4","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', 'forbidden', 'but not for one outside their list');
select pg_temp.back();
select pg_temp.login(3);
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e4","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', 'forbidden', 'a captain without members_body: forbidden');
select pg_temp.back();
select pg_temp.login(9);
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e4","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', 'forbidden', 'the owner of another gym: forbidden');
select pg_temp.back();
select pg_temp.login(5);
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e4","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', 'forbidden', 'the member cannot use the staff RPC for themselves');
select pg_temp.back();
select pg_temp.login(12);
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e4","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', 'forbidden', 'a user without a person: forbidden');
select pg_temp.back();
select pg_temp.anon();
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000005', '{"id":"f9000000-0000-4000-8000-0000000000e4","measured_at":"2026-12-10T08:00:00Z","weight_kg":81}'::jsonb) $$, '42501', null, 'anon: refused');
select pg_temp.back();
select is((select count(*)::int from public.body_entries where id in ('f9000000-0000-4000-8000-0000000000e2', 'f9000000-0000-4000-8000-0000000000e4')), 0, 'none of the refused calls wrote anything');
select is((select count(*)::int from public.gym_activity where kind like 'body_entry_%' and details <> '{}'::jsonb), 0, 'no activity row carries numbers');

-- the member turns sharing off: staff can no longer add
delete from public.body_shares where membership_id = 'e9000000-0000-4000-8000-000000000006';
select pg_temp.login(1);
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000006', '{"id":"f9000000-0000-4000-8000-0000000000e5","measured_at":"2026-12-10T08:00:00Z","weight_kg":71}'::jsonb) $$, '42501', 'not_shared', 'after the member turns sharing off: not_shared');
select pg_temp.back();
insert into public.body_shares (person_id, grantee_kind, membership_id, photos) values ('c9000000-0000-4000-8000-000000000006', 'gym', 'e9000000-0000-4000-8000-000000000006', false);

-- ============ 4. save_body_entries: the member's own entries ===========================
select pg_temp.anon();
select throws_ok($$ select public.save_body_entries('[]') $$, '42501', null, 'anon cannot save entries');
select pg_temp.back();
select pg_temp.login(12);
select throws_ok($$ select public.save_body_entries('[]') $$, '42501', 'forbidden', 'a user without a person: forbidden');
select pg_temp.back();

select pg_temp.login(5);
select throws_ok($$ select public.save_body_entries('{}') $$, '22023', 'invalid_body_items', 'not an array');
select throws_ok($$ select public.save_body_entries('null'::jsonb) $$, '22023', 'invalid_body_items', 'JSON null');
select throws_ok($$ select public.save_body_entries(null) $$, '22023', 'invalid_body_items', 'SQL null');
select throws_ok($$ select public.save_body_entries('"text"') $$, '22023', 'invalid_body_items', 'a string');
select throws_ok($$ select public.save_body_entries((select jsonb_agg(pg_temp.item(jsonb_build_object('id', 'f1000000-0000-4000-8000-' || lpad(i::text, 12, '0')))) from generate_series(1, 101) i)) $$, '22023', 'invalid_body_items', '101 items');
select throws_ok($$ select public.save_body_entries(jsonb_build_array(pg_temp.item('{}'), pg_temp.item('{"weight_kg":70}'))) $$, '22023', 'invalid_body_items', 'a repeated id');
select is(public.save_body_entries('[]'), '{"stored": [], "deleted": [], "refused": []}'::jsonb, 'an empty list is fine');

select is(public.save_body_entries(jsonb_build_array(
  pg_temp.item('{"id":"f9000000-0000-4000-8000-0000000000a1","kind":"inbody","weight_kg":79.5,"body_fat_pct":20.1,"muscle_kg":35.25,"waist_cm":85.5,"visceral_fat":8,"bmr_kcal":1750,"inbody_score":77,"body_water_kg":45.55,"note":"after run"}'),
  pg_temp.item('{"id":"f9000000-0000-4000-8000-0000000000a2","weight_kg":78,"body_fat_pct":null,"note":null}')
)), '{"stored": ["f9000000-0000-4000-8000-0000000000a1", "f9000000-0000-4000-8000-0000000000a2"], "deleted": [], "refused": []}'::jsonb, 'a member saves their entries');
select is((select source || ':' || coalesce(gym_id::text, 'none') || ':' || author_person_id::text || ':' || kind || ':' || weight_kg::text || ':' || body_water_kg::text || ':' || muscle_kg::text from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000a1'),
  'self:none:c9000000-0000-4000-8000-000000000005:inbody:79.500:45.55:35.250', 'stored as a self entry, no gym, authored by the member');
select is((select kind from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000a2'), 'manual', 'the kind defaults to manual');

create temp table seq_before as select server_seq from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000a1';
grant select on seq_before to public;
select is((public.save_body_entries(jsonb_build_array(pg_temp.item('{"id":"f9000000-0000-4000-8000-0000000000a1","weight_kg":79.0,"updated_at":"2026-12-02T08:00:00Z"}'))) -> 'stored' ->> 0), 'f9000000-0000-4000-8000-0000000000a1', 'saving the same id again replaces it');
select is((select weight_kg::text || ':' || coalesce(muscle_kg::text, 'null') || ':' || kind from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000a1'), '79.000:null:manual', 'the phone''s version replaces the stored one');
select is((select server_seq > (select server_seq from seq_before) from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000a1'), true, 'and server_seq moved forward');
select is((select count(*)::int from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000a1'), 1, 'no duplicate');

select is(public.save_body_entries('[{"id":"f9000000-0000-4000-8000-0000000000a2","deleted":true},{"id":"f9000000-0000-4000-8000-0000000000bb","deleted":true}]'),
  '{"stored": [], "deleted": ["f9000000-0000-4000-8000-0000000000a2", "f9000000-0000-4000-8000-0000000000bb"], "refused": []}'::jsonb, 'deleting: an existing id and a missing one');
select is((select weight_kg is null and body_fat_pct is null and note is null and deleted_at is not null from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000a2'), true, 'a deleted entry is a tombstone without numbers');
select is((select count(*)::int from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000bb'), 0, 'a missing id creates nothing');
select is(jsonb_array_length(public.save_body_entries('[{"id":"f9000000-0000-4000-8000-0000000000a2","deleted":true}]') -> 'deleted'), 1, 'deleting twice is fine');
select is(jsonb_array_length(public.save_body_entries(jsonb_build_array(pg_temp.item('{"id":"f9000000-0000-4000-8000-0000000000a2","weight_kg":77}'))) -> 'stored'), 1, 'an own tombstone can be saved again');
select is((select deleted_at is null and weight_kg = 77 from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000a2'), true, 'and is live again');

-- boundaries that are accepted
select is(pg_temp.reason(pg_temp.item('{"weight_kg":20}')), 'stored', 'weight 20 is accepted');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":400}')), 'stored', 'weight 400 is accepted');
select is(pg_temp.reason(pg_temp.item(jsonb_build_object('note', repeat('x', 200)))), 'stored', 'a 200 character note is accepted');
select is(pg_temp.reason(pg_temp.item('{"measured_at":"2015-01-01T00:00:00Z"}')), 'stored', 'measured_at 2015-01-01 is accepted');
select is(pg_temp.reason(pg_temp.item(jsonb_build_object('measured_at', pg_temp.ts(interval '12 hours')))), 'stored', 'tomorrow is accepted');
select is(pg_temp.reason(pg_temp.item('{"measured_at":"2026-12-01T10:00:00+02:00"}')), 'stored', 'an offset is accepted');
select is(pg_temp.reason(pg_temp.item('{"measured_at":"2026-12-01T08:00:00.123Z"}')), 'stored', 'fractional seconds are accepted');
select is(pg_temp.reason((pg_temp.item('{}') - 'weight_kg') || '{"waist_cm":10,"neck_cm":300,"inbody_score":0,"visceral_fat":30,"bmr_kcal":5000}'), 'stored', 'tape and InBody boundaries are accepted');

-- hostile input: each refused, nothing stored
select is(pg_temp.reason(pg_temp.item('{"weight_kg":"NaN"}')), 'invalid_body_entry', 'NaN (as text)');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":"Infinity"}')), 'invalid_body_entry', 'Infinity (as text)');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":"-Infinity"}')), 'invalid_body_entry', '-Infinity (as text)');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":"80"}')), 'invalid_body_entry', 'a number sent as a string');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":true}')), 'invalid_body_entry', 'a boolean as a number');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":[80]}')), 'invalid_body_entry', 'an array as a number');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":{"v":80}}')), 'invalid_body_entry', 'an object as a number');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":-5}')), 'invalid_body_entry', 'negative');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":0}')), 'invalid_body_entry', 'zero');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":19.99}')), 'invalid_body_entry', 'just under the range');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":400.01}')), 'invalid_body_entry', 'just over the range');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":1e309}')), 'invalid_body_entry', '1e309');
select is(pg_temp.reason(pg_temp.item('{"weight_kg":1e30}')), 'invalid_body_entry', 'huge');
select is(pg_temp.reason(pg_temp.item('{"body_fat_pct":1.9}')), 'invalid_body_entry', 'body fat below 2');
select is(pg_temp.reason(pg_temp.item('{"waist_cm":9.9}')), 'invalid_body_entry', 'a tape value below 10');
select is(pg_temp.reason(pg_temp.item('{"neck_cm":300.1}')), 'invalid_body_entry', 'a tape value above 300');
select is(pg_temp.reason(pg_temp.item('{"visceral_fat":7.5}')), 'invalid_body_entry', 'a fraction for an integer column');
select is(pg_temp.reason(pg_temp.item('{"bmr_kcal":499}')), 'invalid_body_entry', 'bmr below 500');
select is(pg_temp.reason(pg_temp.item('{"inbody_score":101}')), 'invalid_body_entry', 'score above 100');
select is(pg_temp.reason((pg_temp.item('{}') - 'weight_kg')), 'invalid_body_entry', 'no metric at all');
select is(pg_temp.reason((pg_temp.item('{}') - 'weight_kg') || '{"weight_kg":null,"note":"only a note"}'), 'invalid_body_entry', 'only nulls and a note');
select is(pg_temp.reason(pg_temp.item(jsonb_build_object('note', repeat('x', 201)))), 'invalid_body_entry', 'a 201 character note');
select is(pg_temp.reason(pg_temp.item('{"note":""}')), 'invalid_body_entry', 'an empty note');
select is(pg_temp.reason(pg_temp.item(jsonb_build_object('note', 'a' || chr(1) || 'b'))), 'invalid_body_entry', 'a control character in the note');
select is(pg_temp.reason(pg_temp.item(jsonb_build_object('note', 'a' || chr(10) || 'b'))), 'invalid_body_entry', 'a new line in the note');
select is(pg_temp.reason(pg_temp.item(jsonb_build_object('note', 'a' || chr(9) || 'b'))), 'invalid_body_entry', 'a tab in the note');
select is(pg_temp.reason(pg_temp.item('{"note":5}')), 'invalid_body_entry', 'a number as a note');
select is(pg_temp.reason(pg_temp.item('{"note":"x''); drop table public.body_entries; --"}')), 'stored', 'an injection-like note is only text');
select is(pg_temp.reason(pg_temp.item('{"kind":"scale"}')), 'invalid_body_entry', 'an unknown kind');
select is(pg_temp.reason(pg_temp.item('{"kind":5}')), 'invalid_body_entry', 'a number as kind');
select is(pg_temp.reason(pg_temp.item('{"server_seq":1}')), 'invalid_body_entry', 'a client cannot send server_seq (unknown key)');
select is(pg_temp.reason(pg_temp.item('{"person_id":"c9000000-0000-4000-8000-000000000006"}')), 'invalid_body_entry', 'nor person_id');
select is(pg_temp.reason(pg_temp.item('{"source":"gym"}')), 'invalid_body_entry', 'nor source');
select is(pg_temp.reason(pg_temp.item('{"gym_id":"d9000000-0000-4000-8000-00000000000a"}')), 'invalid_body_entry', 'nor gym_id');
select is(pg_temp.reason(pg_temp.item('{"deleted_at":"2026-01-01T00:00:00Z"}')), 'invalid_body_entry', 'nor deleted_at');
select is(pg_temp.reason(pg_temp.item('{"deleted":"yes"}')), 'invalid_body_entry', 'deleted must be a boolean');
select is(pg_temp.reason(pg_temp.item('{"measured_at":"2014-12-31T23:59:59Z"}')), 'invalid_body_entry', 'measured_at before 2015');
select is(pg_temp.reason(pg_temp.item(jsonb_build_object('measured_at', pg_temp.ts(interval '2 days')))), 'invalid_body_entry', 'measured_at two days ahead');
select is(pg_temp.reason(pg_temp.item('{"measured_at":"now"}')), 'invalid_body_entry', 'measured_at "now"');
select is(pg_temp.reason(pg_temp.item('{"measured_at":"infinity"}')), 'invalid_body_entry', 'measured_at "infinity"');
select is(pg_temp.reason(pg_temp.item('{"measured_at":"2026-13-45T00:00:00Z"}')), 'invalid_body_entry', 'an impossible date');
select is(pg_temp.reason(pg_temp.item('{"measured_at":"2026-12-01"}')), 'invalid_body_entry', 'a date without a time or offset');
select is(pg_temp.reason(pg_temp.item('{"measured_at":20261201}')), 'invalid_body_entry', 'a number as a date');
select is(pg_temp.reason((pg_temp.item('{}') - 'measured_at')), 'invalid_body_entry', 'no measured_at');
select is(pg_temp.reason((pg_temp.item('{}') - 'created_at')), 'invalid_body_entry', 'no created_at');
select is(pg_temp.reason(pg_temp.item('{"updated_at":"2026-11-30T08:00:00Z"}')), 'invalid_body_entry', 'updated_at before created_at');
select is(pg_temp.reason(pg_temp.item(jsonb_build_object('updated_at', pg_temp.ts(interval '3 days')))), 'invalid_body_entry', 'updated_at in the future');
select is(pg_temp.reason(pg_temp.item('{"id":"not-a-uuid"}')), 'invalid_body_entry', 'a bad id');
select is(pg_temp.reason(pg_temp.item('{"id":"F9000000-0000-4000-8000-0000000000AA"}')), 'invalid_body_entry', 'an upper-case id');
select is(pg_temp.reason(pg_temp.item('{"id":"../../etc/passwd"}')), 'invalid_body_entry', 'a path in the id');
select is(pg_temp.reason(pg_temp.item('{"id":5}')), 'invalid_body_entry', 'a number as id');
select is(pg_temp.reason('"just text"'), 'invalid_body_entry', 'an item that is not an object');
select is(pg_temp.reason('[1,2]'), 'invalid_body_entry', 'an array item');
select is(pg_temp.reason('null'), 'invalid_body_entry', 'a null item');
select is(public.save_body_entries(jsonb_build_array(pg_temp.item('{"weight_kg":"x"}'), pg_temp.item('{"id":"f9000000-0000-4000-8000-0000000000ac","weight_kg":81}')))
  -> 'refused' -> 0, '{"id": "f9000000-0000-4000-8000-0000000000aa", "reason": "invalid_body_entry"}'::jsonb, 'a refused item names its id');
select is(jsonb_array_length(public.save_body_entries(jsonb_build_array(pg_temp.item('{"id":"f9000000-0000-4000-8000-0000000000ad","weight_kg":"x"}'), pg_temp.item('{"id":"f9000000-0000-4000-8000-0000000000ae","weight_kg":81}'))) -> 'stored'), 1, 'one bad item does not stop the others');
select is((select count(*)::int from public.body_entries where id = 'f9000000-0000-4000-8000-0000000000ad'), 0, 'and the bad one wrote nothing');

-- other people's ids and gym entries
select is(pg_temp.reason(pg_temp.item('{"id":"f9000000-0000-4000-8000-000000000003","weight_kg":50}')), 'invalid_body_entry', 'an id that belongs to another person is refused');
select is(pg_temp.reason('{"id":"f9000000-0000-4000-8000-000000000003","deleted":true}'), 'invalid_body_entry', 'also to delete it');
select is(pg_temp.reason(pg_temp.item('{"id":"f9000000-0000-4000-8000-000000000002","weight_kg":50}')), 'gym_entry', 'a member cannot edit a gym entry');
select is((select weight_kg from public.body_entries where id = 'f9000000-0000-4000-8000-000000000002'), 81.5, 'it is unchanged');
select is(jsonb_array_length(public.save_body_entries('[{"id":"f9000000-0000-4000-8000-000000000008","deleted":true}]') -> 'deleted'), 1, 'but can delete it');
select is((select deleted_at is not null and weight_kg is null and source = 'gym' from public.body_entries where id = 'f9000000-0000-4000-8000-000000000008'), true, 'it becomes a tombstone (source kept)');
select is(pg_temp.reason(pg_temp.item('{"id":"f9000000-0000-4000-8000-000000000008","weight_kg":50}')), 'gym_entry', 'a deleted gym entry cannot be brought back by the member');
select pg_temp.back();
select is((select weight_kg from public.body_entries where id = 'f9000000-0000-4000-8000-000000000003'), 70.000, 'the other person''s entry is unchanged');
select is((select deleted_at is null from public.body_entries where id = 'f9000000-0000-4000-8000-000000000003'), true, 'and not deleted');

-- ============ 5. save_body_photos ======================================================
select pg_temp.anon();
select throws_ok($$ select public.save_body_photos('[]') $$, '42501', null, 'anon cannot save photo rows');
select pg_temp.back();
select pg_temp.login(12);
select throws_ok($$ select public.save_body_photos('[]') $$, '42501', 'forbidden', 'a user without a person: forbidden');
select pg_temp.back();
select pg_temp.login(5);
select throws_ok($$ select public.save_body_photos('{}') $$, '22023', 'invalid_body_items', 'not an array');
select throws_ok($$ select public.save_body_photos(jsonb_build_array('{"id":"b9000000-0000-4000-8000-0000000000a1"}'::jsonb, '{"id":"b9000000-0000-4000-8000-0000000000a1"}'::jsonb)) $$, '22023', 'invalid_body_items', 'a repeated id');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000a1","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"side","created_at":"2026-12-01T08:00:00Z"}]'),
  '{"stored": ["b9000000-0000-4000-8000-0000000000a1"], "deleted": [], "refused": []}'::jsonb, 'a member saves a photo row for their own entry');
select is((select person_id::text || ':' || pose from public.body_photos where id = 'b9000000-0000-4000-8000-0000000000a1'), 'c9000000-0000-4000-8000-000000000005:side', 'stored for the member');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000a1","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"back","created_at":"2026-12-01T08:00:00Z"}]') -> 'stored' ->> 0, 'b9000000-0000-4000-8000-0000000000a1', 'saving it again updates the pose');
select is((select pose from public.body_photos where id = 'b9000000-0000-4000-8000-0000000000a1'), 'back', 'the pose changed');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000a2","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"front","created_at":"2026-12-01T08:00:00Z"}]') -> 'stored' ->> 0, 'b9000000-0000-4000-8000-0000000000a2', 'a second photo on the entry (the fixture already has one)');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000a3","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"other","created_at":"2026-12-01T08:00:00Z"}]') -> 'refused' -> 0 ->> 'reason', 'too_many_body_photos', 'a fourth live photo on one entry is refused');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000a2","deleted":true},{"id":"b9000000-0000-4000-8000-0000000000a3","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"other","created_at":"2026-12-01T08:00:00Z"}]') -> 'stored' ->> 0, 'b9000000-0000-4000-8000-0000000000a3', 'after deleting one, a new one fits (same call, in order)');
select is((select deleted_at is not null from public.body_photos where id = 'b9000000-0000-4000-8000-0000000000a2'), true, 'deleting tombstones the row');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000a2","deleted":true}]') -> 'deleted' ->> 0, 'b9000000-0000-4000-8000-0000000000a2', 'deleting twice is fine');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000a2","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"front","created_at":"2026-12-01T08:00:00Z"}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'a deleted photo is not brought back');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000cc","deleted":true}]') -> 'deleted' ->> 0, 'b9000000-0000-4000-8000-0000000000cc', 'a missing id counts as deleted');
select is((select count(*)::int from public.body_photos where id = 'b9000000-0000-4000-8000-0000000000cc'), 0, 'and creates nothing');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000b1","entry_id":"f9000000-0000-4000-8000-000000000003","pose":"front","created_at":"2026-12-01T08:00:00Z"}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'another person''s entry is refused');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000b2","entry_id":"f9000000-0000-4000-8000-000000000007","pose":"front","created_at":"2026-12-01T08:00:00Z"}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'a deleted entry is refused');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000b3","entry_id":"f9000000-0000-4000-8000-0000000000ff","pose":"front","created_at":"2026-12-01T08:00:00Z"}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'a missing entry is refused');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-000000000002","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"front","created_at":"2026-12-01T08:00:00Z"}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'another person''s photo id is refused');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-000000000002","deleted":true}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'also to delete it');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000a1","entry_id":"f9000000-0000-4000-8000-0000000000a1","pose":"back","created_at":"2026-12-01T08:00:00Z"}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'a photo does not move to another entry');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000b4","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"selfie","created_at":"2026-12-01T08:00:00Z"}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'an unknown pose is refused');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000b5","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"front","created_at":"2026-12-01T08:00:00Z","path":"../x"}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'a path key is refused (the path is derived)');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000b6","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"front","created_at":"2010-01-01T00:00:00Z"}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'a created_at before 2015 is refused');
select is(public.save_body_photos('[{"id":"../../b","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"front","created_at":"2026-12-01T08:00:00Z"}]') -> 'refused' -> 0, '{"id": null, "reason": "invalid_body_photo"}'::jsonb, 'a path as the photo id is refused');
select is(public.save_body_photos('["x", 5, null]') -> 'refused', '[{"id":null,"reason":"invalid_body_photo"},{"id":null,"reason":"invalid_body_photo"},{"id":null,"reason":"invalid_body_photo"}]'::jsonb, 'items that are not objects are refused');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000b7","entry_id":"f9000000-0000-4000-8000-000000000001","pose":"front","created_at":"2026-12-01T08:00:00Z","deleted":"no"}]') -> 'refused' -> 0 ->> 'reason', 'invalid_body_photo', 'deleted must be a boolean');
select pg_temp.back();

-- deleting an entry takes its photo rows with the entry's tombstone? No: the rows stay until the member deletes them.

-- ============ 6. Caps =====================================================================
insert into public.body_entries (id, person_id, measured_at, source, kind, author_person_id, weight_kg, created_at, updated_at)
select ('f2000000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid, 'c9000000-0000-4000-8000-000000000011', now() - (i || ' hours')::interval, 'self', 'manual',
       'c9000000-0000-4000-8000-000000000011', 70, now(), now()
  from generate_series(1, 5000) i;
insert into public.body_photos (id, person_id, entry_id, pose, created_at)
select ('b2000000-0000-4000-8000-' || lpad(((e - 1) * 3 + p)::text, 12, '0'))::uuid, 'c9000000-0000-4000-8000-000000000011',
       ('f2000000-0000-4000-8000-' || lpad(e::text, 12, '0'))::uuid, 'front', now()
  from generate_series(1, 100) e, generate_series(1, 3) p;
select pg_temp.login(11);
select is(pg_temp.reason(pg_temp.item('{"id":"f9000000-0000-4000-8000-0000000000d1"}')), 'too_many_body_entries', 'the 5,001st live entry is refused');
select is(pg_temp.reason(pg_temp.item('{"id":"f2000000-0000-4000-8000-000000000001","weight_kg":71}')), 'stored', 'but an existing entry can still be edited at the cap');
select is(jsonb_array_length(public.save_body_entries('[{"id":"f2000000-0000-4000-8000-000000000002","deleted":true}]') -> 'deleted'), 1, 'deleting frees a place');
select is(pg_temp.reason(pg_temp.item('{"id":"f9000000-0000-4000-8000-0000000000d1"}')), 'stored', 'a new entry fits again');
select is(pg_temp.reason(pg_temp.item('{"id":"f9000000-0000-4000-8000-0000000000d2"}')), 'too_many_body_entries', 'and the cap holds');
select is(public.save_body_entries(jsonb_build_array(pg_temp.item('{"id":"f2000000-0000-4000-8000-000000000002","weight_kg":72}'))) -> 'refused' -> 0 ->> 'reason', 'too_many_body_entries', 'bringing a tombstone back counts as a new entry');
select is(public.save_body_photos('[{"id":"b9000000-0000-4000-8000-0000000000d3","entry_id":"f2000000-0000-4000-8000-000000000101","pose":"front","created_at":"2026-12-01T08:00:00Z"}]') -> 'refused' -> 0 ->> 'reason', 'too_many_body_photos', 'the 301st live photo is refused');
select is(public.save_body_photos('[{"id":"b2000000-0000-4000-8000-000000000001","deleted":true},{"id":"b9000000-0000-4000-8000-0000000000d3","entry_id":"f2000000-0000-4000-8000-000000000101","pose":"front","created_at":"2026-12-01T08:00:00Z"}]') -> 'stored' ->> 0, 'b9000000-0000-4000-8000-0000000000d3', 'after a delete, one more fits');
select is(jsonb_array_length(public.save_body_entries((select jsonb_agg(pg_temp.item(jsonb_build_object('id', 'f2000000-0000-4000-8000-' || lpad(i::text, 12, '0'), 'weight_kg', 73))) from generate_series(3, 102) i)) -> 'stored'), 100, 'a call of exactly 100 items is accepted');
select pg_temp.back();

-- staff cap
select pg_temp.login(7);
select public.set_body_share('e9000000-0000-4000-8000-000000000007', true, false);
select pg_temp.back();
insert into public.body_entries (id, person_id, measured_at, source, kind, author_person_id, weight_kg, created_at, updated_at)
select ('f3000000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid, 'c9000000-0000-4000-8000-000000000007', now() - (i || ' hours')::interval, 'self', 'manual',
       'c9000000-0000-4000-8000-000000000007', 70, now(), now()
  from generate_series(1, 5000) i;
select pg_temp.login(1);
select throws_ok($$ select public.save_body_entry_for('e9000000-0000-4000-8000-000000000007', '{"id":"f9000000-0000-4000-8000-0000000000e6","measured_at":"2026-12-10T08:00:00Z","weight_kg":71}'::jsonb) $$, '22023', 'too_many_body_entries', 'staff cannot push a member past the cap');
select pg_temp.back();

-- ============ 7. Real-time signals ====================================================
select has_trigger('public', 'body_entries', 'rt_body_entries', 'body_entries trigger');
select has_trigger('public', 'body_photos', 'rt_body_photos', 'body_photos trigger');
select has_trigger('public', 'body_shares', 'rt_body_shares', 'body_shares trigger');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('rt_body_entries', 'rt_body_photos', 'rt_body_shares')
              and p.prosrc like '%''body''%' and p.prosrc not like '%jsonb_build_object%' and p.prosrc like '%exception when others%'), 3, 'the triggers send only kind body, through realtime_signal, and never raise');
-- Supabase's realtime.send adds the message's own `id` to the stored payload;
-- everything else must be exactly {kind}.
select is((select count(*)::int from realtime.messages where payload ? 'kind' and payload ->> 'kind' = 'body' and (payload - 'id') <> '{"kind": "body"}'::jsonb), 0, 'a body signal carries only {kind} (vacuous where Realtime has no partition)');
select ok((select count(*) from realtime.messages where payload ->> 'kind' = 'body') = 0
          or exists (select 1 from realtime.messages where topic = 'person:c9000000-0000-4000-8000-000000000005' and (payload - 'id') = '{"kind": "body"}'::jsonb),
  'a staff entry signals the member''s person topic (when Realtime stores signals)');

-- ============ 8. Purge ===================================================================
insert into public.body_photos (id, person_id, entry_id, pose, created_at, deleted_at) values
  ('b9000000-0000-4000-8000-0000000000f1', 'c9000000-0000-4000-8000-000000000005', 'f9000000-0000-4000-8000-000000000001', 'other', now(), now() - interval '181 days'),
  ('b9000000-0000-4000-8000-0000000000f2', 'c9000000-0000-4000-8000-000000000005', 'f9000000-0000-4000-8000-000000000001', 'other', now(), now() - interval '179 days');
update public.body_entries set deleted_at = now() - interval '181 days' where id = 'f9000000-0000-4000-8000-000000000007';
select pg_temp.login(1);
select throws_ok($$ select private.purge_body_tombstones() $$, '42501', null, 'a signed-in user cannot run the purge');
select pg_temp.back();
select pg_temp.anon();
select throws_ok($$ select private.purge_body_tombstones() $$, '42501', null, 'anon cannot run the purge');
select pg_temp.back();
set local role service_role;
select throws_ok($$ select private.purge_body_tombstones() $$, '42501', null, 'not even service_role');
reset role;
select is(private.purge_body_tombstones(), 2, 'the owner role purges one old entry tombstone and one old photo tombstone');
select is((select count(*)::int from public.body_entries where id = 'f9000000-0000-4000-8000-000000000007'), 0, 'the old entry tombstone is gone');
select is((select count(*)::int from public.body_photos where id = 'b9000000-0000-4000-8000-0000000000f1'), 0, 'the old photo tombstone is gone');
select is((select count(*)::int from public.body_photos where id = 'b9000000-0000-4000-8000-0000000000f2'), 1, 'a recent photo tombstone stays');
select is((select count(*)::int from public.body_entries where id = 'f9000000-0000-4000-8000-000000000008' and deleted_at is not null), 1, 'a recent entry tombstone stays');
select is((select count(*)::int from public.body_entries where id = 'f9000000-0000-4000-8000-000000000001'), 1, 'live entries stay');
select ok((select prosrc like '%purge_body_tombstones%' from pg_proc where oid = 'public.schedule_maintenance()'::regprocedure), 'schedule_maintenance runs the purge daily');
select ok((select prosrc like '%desk-purge%' and prosrc like '%wipe-demo-data%' and prosrc like '%purge-gym-activity%' and prosrc like '%purge-invite-attempts%' and prosrc like '%desk-silent-check%' and prosrc like '%purge-coach-requests%' from pg_proc where oid = 'public.schedule_maintenance()'::regprocedure), 'and still every older job');

-- ============ 9. Erasing ===================================================================
create temp table pre_delete as
  select (select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000011') as entries,
         (select count(*)::int from public.body_photos where person_id = 'c9000000-0000-4000-8000-000000000011') as photos;
grant select on pre_delete to public;
select pg_temp.anon();
select throws_ok($$ select public.delete_my_body_data() $$, '42501', null, 'anon cannot erase');
select pg_temp.back();
select pg_temp.login(12);
select throws_ok($$ select public.delete_my_body_data() $$, '42501', 'forbidden', 'a user without a person: forbidden');
select pg_temp.back();
select pg_temp.login(11);
select is(public.delete_my_body_data(), (select jsonb_build_object('entries_deleted', entries, 'photos_deleted', photos, 'shares_deleted', 0) from pre_delete), 'delete_my_body_data returns what it removed');
select is((select count(*)::int from public.body_entries) + (select count(*)::int from public.body_photos), 0, 'the person has no row left');
select pg_temp.back();
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000006'), 2, 'nobody else''s data was touched');

select pg_temp.login(6);
select is(public.delete_my_backup() -> 'body_deleted', '2'::jsonb, 'delete_my_backup also erases the body data (entries counted)');
select is((public.delete_my_backup() ? 'sessions_deleted') and (public.delete_my_backup() ? 'notes_deleted'), true, 'and still reports sessions and notes');
select is((select count(*)::int from public.body_entries) + (select count(*)::int from public.body_photos) + (select count(*)::int from public.body_shares), 0, 'entries, photos and the share are gone');
select pg_temp.back();
select pg_temp.login(1);
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000006'), 0, 'and staff see nothing of that member');
select pg_temp.back();

select * from finish();
rollback;
