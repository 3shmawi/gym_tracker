-- Body progress: RLS of body_photos and the body-photos storage policies (migration 0055, docs/designs/body_progress.md §3.3, §3.4).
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

select plan(53);

-- The Storage API sets this when it deletes; a plain SQL delete is blocked otherwise.
set local storage.allow_delete_query = 'true';

-- ---- table ------------------------------------------------------------------------
select is((select relrowsecurity from pg_class where oid = 'public.body_photos'::regclass), true, 'RLS is enabled on body_photos');
select is((select not has_table_privilege('anon', 'public.body_photos', 'select')
              and has_table_privilege('authenticated', 'public.body_photos', 'select')
              and not has_table_privilege('authenticated', 'public.body_photos', 'insert')
              and not has_table_privilege('authenticated', 'public.body_photos', 'update')
              and not has_table_privilege('authenticated', 'public.body_photos', 'delete')), true, 'authenticated can only select; anon nothing');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'body_photos' and cmd <> 'SELECT'), 0, 'no write policy');
select throws_ok($$ insert into public.body_photos (id, person_id, entry_id, pose, created_at)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000006', 'f9000000-0000-4000-8000-000000000001', 'front', now()) $$, '23503', null, 'a photo cannot point at another person''s entry');
select throws_ok($$ insert into public.body_photos (id, person_id, entry_id, pose, created_at)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', 'f9000000-0000-4000-8000-000000000001', 'selfie', now()) $$, '23514', null, 'an unknown pose is refused');
select is((select server_seq > 0 from public.body_photos where id = 'b9000000-0000-4000-8000-000000000001'), true, 'the trigger set server_seq');

select pg_temp.anon();
select throws_ok($$ select * from public.body_photos $$, '42501', null, 'anon cannot read photo rows');
select pg_temp.back();

select pg_temp.login(5);
select results_eq($$ select id::text from public.body_photos $$, $$ values ('b9000000-0000-4000-8000-000000000001') $$, 'a member sees their own photo rows only');
select throws_ok($$ insert into public.body_photos (id, person_id, entry_id, pose, created_at)
  values (gen_random_uuid(), 'c9000000-0000-4000-8000-000000000005', 'f9000000-0000-4000-8000-000000000001', 'back', now()) $$, '42501', null, 'a member cannot insert directly');
select throws_ok($$ update public.body_photos set pose = 'back' $$, '42501', null, 'nor update');
select throws_ok($$ delete from public.body_photos $$, '42501', null, 'nor delete');
select pg_temp.back();

select pg_temp.login(1);
select results_eq($$ select id::text from public.body_photos $$, $$ values ('b9000000-0000-4000-8000-000000000001') $$,
  'the owner sees the photo rows of a member who shared photos (05), not of one who shared numbers only (06), nor of unshared, ended or other-gym members');
select pg_temp.back();

select pg_temp.login(2);
select results_eq($$ select id::text from public.body_photos $$, $$ values ('b9000000-0000-4000-8000-000000000001') $$, 'a captain with members_body sees the same');
select pg_temp.back();

select pg_temp.login(3);
select is((select count(*)::int from public.body_photos), 0, 'a captain without members_body sees nothing');
select pg_temp.back();

select pg_temp.login(4);
select is((select count(*)::int from public.body_photos), 0, 'a captain whose list holds only the number-only member sees no photo');
select pg_temp.back();

select pg_temp.login(9);
select results_eq($$ select id::text from public.body_photos $$, $$ values ('b9000000-0000-4000-8000-000000000003') $$, 'the owner of gym B sees only their trainee''s photo row');
select pg_temp.back();

update public.body_shares set photos = false where membership_id = 'e9000000-0000-4000-8000-000000000005';
select pg_temp.login(1);
select is((select count(*)::int from public.body_photos), 0, 'when the member turns photos off, staff see no photo row');
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000005'), 4, 'the numbers stay visible');
select pg_temp.back();
update public.body_shares set photos = true where membership_id = 'e9000000-0000-4000-8000-000000000005';

-- ---- storage: the body-photos bucket ----------------------------------------------
select is((select public from storage.buckets where id = 'body-photos'), false, 'the body-photos bucket is private');
select results_eq($$ select file_size_limit, allowed_mime_types from storage.buckets where id = 'body-photos' $$,
  $$ values (2097152::bigint, array['image/jpeg']) $$, 'it holds jpeg up to 2 MB');
select is((select count(*)::int from pg_policies where schemaname = 'storage' and tablename = 'objects' and cmd = 'UPDATE'
            and (coalesce(qual, '') || coalesce(with_check, '')) like '%body-photos%'), 0, 'no update policy for the bucket: no overwrite');

-- files: c9..05/b1 (live row), c9..05/aa (no row), c9..06/b2, c9..10/b3, c9..08/c8 (ended member)
insert into public.body_photos (id, person_id, entry_id, pose, created_at) values
  ('b9000000-0000-4000-8000-000000000008', 'c9000000-0000-4000-8000-000000000008', 'f9000000-0000-4000-8000-000000000005', 'front', now());
insert into public.body_photos (id, person_id, entry_id, pose, created_at, deleted_at) values
  ('b9000000-0000-4000-8000-0000000000dd', 'c9000000-0000-4000-8000-000000000005', 'f9000000-0000-4000-8000-000000000001', 'back', now(), now());
insert into storage.objects (bucket_id, name) values
  ('body-photos', 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-000000000001.jpg'),
  ('body-photos', 'c9000000-0000-4000-8000-000000000006/b9000000-0000-4000-8000-000000000002.jpg'),
  ('body-photos', 'c9000000-0000-4000-8000-000000000010/b9000000-0000-4000-8000-000000000003.jpg'),
  ('body-photos', 'c9000000-0000-4000-8000-000000000008/b9000000-0000-4000-8000-000000000008.jpg'),
  ('gym-logos', 'c9000000-0000-4000-8000-000000000005/other.jpg');

select pg_temp.anon();
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'anon sees no photo file');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-000000000001.jpg') $$, '42501', null, 'anon cannot upload');
select pg_temp.back();

select pg_temp.login(5);
select results_eq($$ select name from storage.objects where bucket_id = 'body-photos' $$,
  $$ values ('c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-000000000001.jpg') $$, 'a member lists only their own folder');
select is((select count(*)::int from storage.objects where bucket_id = 'gym-logos'), 0, 'the body policies do not open other buckets');
select pg_temp.back();
delete from storage.objects where bucket_id = 'body-photos' and name like 'c9000000-0000-4000-8000-000000000005/%';
select pg_temp.login(5);
select lives_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-000000000001.jpg') $$, 'a member uploads the file of their live photo row');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-0000000000aa.jpg') $$, '42501', null, 'no photo row for that id: refused');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-0000000000dd.jpg') $$, '42501', null, 'a deleted photo row: refused');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000006/b9000000-0000-4000-8000-000000000002.jpg') $$, '42501', null, 'another person''s folder, even with their row: refused');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-000000000002.jpg') $$, '42501', null, 'my folder with another person''s photo id: refused');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-000000000001.png') $$, '42501', null, 'a name that is not .jpg: refused');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'b9000000-0000-4000-8000-000000000001.jpg') $$, '42501', null, 'a file outside a person folder: refused');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000005/x/b9000000-0000-4000-8000-000000000001.jpg') $$, '42501', null, 'a nested path: refused');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000005/../c9000000-0000-4000-8000-000000000006/b9000000-0000-4000-8000-000000000002.jpg') $$, '42501', null, 'path traversal: refused');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'zzzzzzzz-zzzz-zzzz-zzzz-zzzzzzzzzzzz/zzzzzzzz-zzzz-zzzz-zzzz-zzzzzzzzzzzz.jpg') $$, '42501', null, 'a name of the right shape but not uuids is refused, not an error in a cast');
select is(pg_temp.affected($$ update storage.objects set name = name where bucket_id = 'body-photos' $$), 0, 'no update: a file cannot be overwritten or renamed');
select is(pg_temp.affected($$ delete from storage.objects where bucket_id = 'body-photos' and name like 'c9000000-0000-4000-8000-000000000006/%' $$), 0, 'a member cannot delete another person''s file');
select is(pg_temp.affected($$ delete from storage.objects where bucket_id = 'body-photos' and name like 'c9000000-0000-4000-8000-000000000005/%' $$), 1, 'a member deletes their own file');
select pg_temp.back();
-- A retry after the row was tombstoned: the file of a deleted row can still go.
insert into storage.objects (bucket_id, name) values
  ('body-photos', 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-0000000000dd.jpg');
select pg_temp.login(5);
select is(pg_temp.affected($$ delete from storage.objects where bucket_id = 'body-photos' and name = 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-0000000000dd.jpg' $$), 1, 'a member deletes the file of a tombstoned photo row (retry)');
select pg_temp.back();

-- staff: only the operations that open one file, only for shared photos
insert into storage.objects (bucket_id, name) values
  ('body-photos', 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-000000000001.jpg');
select pg_temp.login(1);
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'staff cannot list: without an open-file operation they see nothing');
set local storage.operation = 'storage.object.list';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'the list operation shows staff nothing');
set local storage.operation = 'storage.object.sign';
select results_eq($$ select name from storage.objects where bucket_id = 'body-photos' $$,
  $$ values ('c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-000000000001.jpg') $$,
  'for a signed URL, the owner sees the file of a member who shared photos (not number-only 06, unshared, ended, other gym)');
set local storage.operation = 'storage.object.get_authenticated';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 1, 'and for a download');
set local storage.operation = 'storage.object.sign_many';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 1, 'and for sign_many');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('body-photos', 'c9000000-0000-4000-8000-000000000005/b9000000-0000-4000-8000-0000000000aa.jpg') $$, '42501', null, 'staff cannot upload');
select is(pg_temp.affected($$ delete from storage.objects where bucket_id = 'body-photos' $$), 0, 'staff cannot delete');
select pg_temp.back();

select pg_temp.login(2);
set local storage.operation = 'storage.object.sign';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 1, 'a captain with members_body opens the same file');
select pg_temp.back();

select pg_temp.login(3);
set local storage.operation = 'storage.object.sign';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'a captain without members_body opens nothing');
select pg_temp.back();

select pg_temp.login(4);
set local storage.operation = 'storage.object.sign';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'a captain out of scope for that member opens nothing');
select pg_temp.back();

select pg_temp.login(9);
set local storage.operation = 'storage.object.sign';
select results_eq($$ select name from storage.objects where bucket_id = 'body-photos' $$,
  $$ values ('c9000000-0000-4000-8000-000000000010/b9000000-0000-4000-8000-000000000003.jpg') $$, 'the owner of gym B opens only their own trainee''s file');
select pg_temp.back();

select pg_temp.login(6);
set local storage.operation = 'storage.object.sign';
select results_eq($$ select name from storage.objects where bucket_id = 'body-photos' $$,
  $$ values ('c9000000-0000-4000-8000-000000000006/b9000000-0000-4000-8000-000000000002.jpg') $$, 'a member opens only their own file');
select pg_temp.back();

update public.body_shares set photos = false where membership_id = 'e9000000-0000-4000-8000-000000000005';
select pg_temp.login(1);
set local storage.operation = 'storage.object.sign';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'when the member turns photos off, staff can no longer open the file');
select pg_temp.back();
update public.body_shares set photos = true where membership_id = 'e9000000-0000-4000-8000-000000000005';

update public.memberships set status = 'ended', ended_at = now() where id = 'e9000000-0000-4000-8000-000000000005';
select pg_temp.login(1);
set local storage.operation = 'storage.object.sign';
select is((select count(*)::int from storage.objects where bucket_id = 'body-photos'), 0, 'when the membership ends, staff can no longer open the file');
select pg_temp.back();

select * from finish();
rollback;
