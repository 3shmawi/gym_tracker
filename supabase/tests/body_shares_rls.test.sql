-- Body progress: RLS of body_shares and set_body_share (migration 0055, docs/designs/body_progress.md §3.3).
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

select plan(38);

select is((select relrowsecurity from pg_class where oid = 'public.body_shares'::regclass), true, 'RLS is enabled on body_shares');
select is((select not has_table_privilege('anon', 'public.body_shares', 'select')
              and has_table_privilege('authenticated', 'public.body_shares', 'select')
              and not has_table_privilege('authenticated', 'public.body_shares', 'insert')
              and not has_table_privilege('authenticated', 'public.body_shares', 'update')
              and not has_table_privilege('authenticated', 'public.body_shares', 'delete')), true, 'authenticated can only select; anon nothing');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'body_shares' and cmd <> 'SELECT'), 0, 'no write policy: sharing goes through set_body_share');
select throws_ok($$ insert into public.body_shares (person_id, grantee_kind, membership_id) values ('c9000000-0000-4000-8000-000000000007', 'gym', 'e9000000-0000-4000-8000-000000000005') $$, '23505', null, 'one share per membership');
select throws_ok($$ insert into public.body_shares (person_id, grantee_kind, membership_id) values ('c9000000-0000-4000-8000-000000000007', 'coach', null) $$, '23514', null, 'only gym shares exist for now');
select throws_ok($$ insert into public.body_shares (person_id, grantee_kind, membership_id) values ('c9000000-0000-4000-8000-000000000007', 'gym', null) $$, '23514', null, 'a gym share needs a membership');

select pg_temp.anon();
select throws_ok($$ select * from public.body_shares $$, '42501', null, 'anon cannot read shares');
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000005', true, false) $$, '42501', null, 'anon cannot call set_body_share');
select pg_temp.back();

select pg_temp.login(12);
select is((select count(*)::int from public.body_shares), 0, 'a user without a person sees no share');
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000005', true, false) $$, '42501', 'forbidden', 'and cannot share');
select pg_temp.back();

select pg_temp.login(5);
select results_eq($$ select membership_id::text from public.body_shares $$, $$ values ('e9000000-0000-4000-8000-000000000005') $$, 'a member sees their own share');
select throws_ok($$ insert into public.body_shares (person_id, grantee_kind, membership_id) values ('c9000000-0000-4000-8000-000000000005', 'gym', 'e9000000-0000-4000-8000-000000000005') $$, '42501', null, 'a member cannot write the table directly');
select throws_ok($$ update public.body_shares set photos = false $$, '42501', null, 'nor update');
select throws_ok($$ delete from public.body_shares $$, '42501', null, 'nor delete');
select pg_temp.back();

select pg_temp.login(7);
select is((select count(*)::int from public.body_shares), 0, 'a member who never shared has no row');
select pg_temp.back();

select pg_temp.login(1);
select results_eq($$ select membership_id::text from public.body_shares order by 1 $$,
  $$ values ('e9000000-0000-4000-8000-000000000005'), ('e9000000-0000-4000-8000-000000000006'), ('e9000000-0000-4000-8000-000000000008') $$,
  'the owner sees the shares of their own gym''s members (to show shared / not shared), not another gym''s');
select pg_temp.back();

select pg_temp.login(3);
select is((select count(*)::int from public.body_shares), 3, 'a captain with members_view sees which members shared (no numbers)');
select pg_temp.back();

select pg_temp.login(4);
select results_eq($$ select membership_id::text from public.body_shares $$, $$ values ('e9000000-0000-4000-8000-000000000006') $$, 'a captain sees only the shares of their own list');
select pg_temp.back();

select pg_temp.login(9);
select results_eq($$ select membership_id::text from public.body_shares $$, $$ values ('e9000000-0000-4000-8000-000000000010') $$, 'the owner of gym B sees only gym B''s share');
select pg_temp.back();

-- ---- set_body_share --------------------------------------------------------------
select pg_temp.login(7);
select is(public.set_body_share('e9000000-0000-4000-8000-000000000007', true, false), '{"on": true, "photos": false}'::jsonb, 'a member shares with their gym');
select is((select photos from public.body_shares where membership_id = 'e9000000-0000-4000-8000-000000000007'), false, 'photos stay off by default');
select is(public.set_body_share('e9000000-0000-4000-8000-000000000007', true, true), '{"on": true, "photos": true}'::jsonb, 'then turns photos on');
select is((select count(*)::int from public.body_shares where membership_id = 'e9000000-0000-4000-8000-000000000007'), 1, 'still one row');
select is(public.set_body_share('e9000000-0000-4000-8000-000000000007', true, null), '{"on": true, "photos": false}'::jsonb, 'a null photos value means off');
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000007', null, false) $$, '22023', 'invalid_body_share', 'a null switch is refused');
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000006', true, false) $$, '42501', 'forbidden', 'a member cannot share for another member');
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-0000000000ff', true, false) $$, '42501', 'forbidden', 'an unknown membership is refused');
select throws_ok($$ select public.set_body_share(null, true, false) $$, '42501', 'forbidden', 'a null membership is refused');
select pg_temp.back();

select pg_temp.login(1);
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000001', true, false) $$, '42501', 'forbidden', 'an owner membership cannot be shared (trainee memberships only)');
select pg_temp.back();
select pg_temp.login(8);
select throws_ok($$ select public.set_body_share('e9000000-0000-4000-8000-000000000008', true, false) $$, '42501', 'forbidden', 'an ended membership cannot be shared');
select pg_temp.back();

select pg_temp.login(7);
select is(public.set_body_share('e9000000-0000-4000-8000-000000000007', false, true), '{"on": false, "photos": false}'::jsonb, 'turning sharing off');
select is((select count(*)::int from public.body_shares where membership_id = 'e9000000-0000-4000-8000-000000000007'), 0, 'deletes the row');
select is(public.set_body_share('e9000000-0000-4000-8000-000000000007', false, false), '{"on": false, "photos": false}'::jsonb, 'and is repeatable');
select is((select count(*)::int from public.body_entries where id = 'f9000000-0000-4000-8000-000000000004'), 1, 'the member''s entries stay when sharing stops');
select pg_temp.back();

-- a share left on a membership that now belongs to another person opens nothing (recovery moves memberships)
update public.memberships set person_id = 'c9000000-0000-4000-8000-000000000011' where id = 'e9000000-0000-4000-8000-000000000006';
select pg_temp.login(1);
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000006'), 0, 'a share whose membership now belongs to someone else shows nothing');
select pg_temp.back();

-- a share ends with its membership (0055 trigger): coming back needs a new yes
update public.memberships set status = 'active' where id = 'e9000000-0000-4000-8000-000000000010';
select is((select count(*)::int from public.body_shares where membership_id = 'e9000000-0000-4000-8000-000000000010'), 1, 'an update that keeps the member active keeps the share');
update public.memberships set status = 'ended' where id = 'e9000000-0000-4000-8000-000000000010';
select is((select count(*)::int from public.body_shares where membership_id = 'e9000000-0000-4000-8000-000000000010'), 0, 'ending the membership deletes its share');
update public.memberships set status = 'active' where id = 'e9000000-0000-4000-8000-000000000010';
select is((select count(*)::int from public.body_shares where membership_id = 'e9000000-0000-4000-8000-000000000010'), 0, 'coming back does not bring the share back');

select * from finish();
rollback;
