-- Consent for body measurements and photos: RLS of member_consents and its
-- functions (migration 0080, docs/designs/body_consent.md §4).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G (d9..0a): trainee 01 (A), trainee 02 (B), captain 03 (members_body,
--   all trainees), owner 04; coaching space (d9..0b): coach 05, client A.
--   06: user without a person; 07: solo, never answers, has data; 08: solo.
-- auth users a9..0NN, people c9..0NN.
insert into auth.users (id, is_anonymous)
select ('a9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, false
  from generate_series(1, 8) as n;
insert into public.people (id, auth_user_id, display_name)
select ('c9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a9000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Person ' || n
  from unnest(array[1, 2, 3, 4, 5, 7, 8]) as n;
insert into public.gyms (id, name, kind) values
  ('d9000000-0000-4000-8000-00000000000a', 'Gym G', 'gym'),
  ('d9000000-0000-4000-8000-00000000000b', 'Coach', 'coach');
insert into public.coach_spaces (gym_id, coach_person_id) values
  ('d9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000005');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e9000000-0000-4000-8000-000000000001', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000001', 'A', 'trainee', 'active', now()),
  ('e9000000-0000-4000-8000-000000000002', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000002', 'B', 'trainee', 'active', now()),
  ('e9000000-0000-4000-8000-000000000003', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000003', 'Captain', 'captain', 'active', now()),
  ('e9000000-0000-4000-8000-000000000004', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000004', 'Owner', 'owner', 'active', now()),
  ('e9000000-0000-4000-8000-000000000005', 'd9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000005', 'Coach', 'owner', 'active', now()),
  ('e9000000-0000-4000-8000-000000000011', 'd9000000-0000-4000-8000-00000000000b', 'c9000000-0000-4000-8000-000000000001', 'A client', 'trainee', 'active', now());
update public.memberships set staff_permissions = array['members_view', 'members_body']::text[], all_trainees = true
 where id = 'e9000000-0000-4000-8000-000000000003';

--   f1, f2: A   f3: B   f4: person 07      b1, b2: A   b3: B   b4: person 07
insert into public.body_entries (id, person_id, measured_at, source, kind, author_person_id, weight_kg, created_at, updated_at)
select ('f9000000-0000-4000-8000-00000000000' || e)::uuid, ('c9000000-0000-4000-8000-00000000000' || p)::uuid,
       now() - (e || ' days')::interval, 'self', 'manual', ('c9000000-0000-4000-8000-00000000000' || p)::uuid, 80, now(), now()
  from (values (1, 1), (2, 1), (3, 2), (4, 7)) as v(e, p);
insert into public.body_photos (id, person_id, entry_id, pose, created_at)
select ('b9000000-0000-4000-8000-00000000000' || b)::uuid, ('c9000000-0000-4000-8000-00000000000' || p)::uuid,
       ('f9000000-0000-4000-8000-00000000000' || e)::uuid, pose, now()
  from (values (1, 1, 1, 'front'), (2, 1, 1, 'side'), (3, 2, 3, 'front'), (4, 7, 4, 'front')) as v(b, p, e, pose);
insert into public.body_shares (person_id, grantee_kind, membership_id, photos) values
  ('c9000000-0000-4000-8000-000000000001', 'gym', 'e9000000-0000-4000-8000-000000000001', true),
  ('c9000000-0000-4000-8000-000000000001', 'gym', 'e9000000-0000-4000-8000-000000000011', true),
  ('c9000000-0000-4000-8000-000000000002', 'gym', 'e9000000-0000-4000-8000-000000000002', true);
insert into public.coach_checkins (id, gym_id, membership_id, person_id, week_start, submitted_at, updated_at, mood, entry_id, body, photo_ids) values
  ('99000000-0000-4000-8000-000000000001', 'd9000000-0000-4000-8000-00000000000b', 'e9000000-0000-4000-8000-000000000011',
   'c9000000-0000-4000-8000-000000000001', '2026-12-12', now(), now(), 3, 'f9000000-0000-4000-8000-000000000001',
   '{"weight_kg": 80}', array['b9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000002']::uuid[]);

-- No published text, whatever later migrations publish.
alter table private.consent_texts disable trigger consent_texts_append_only;
delete from private.consent_texts;
alter table private.consent_texts enable trigger consent_texts_append_only;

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
-- What person n has on the server: entries / photos / shares / consent rows.
create function pg_temp.has(p_n int) returns text language sql stable as $$
  select concat_ws('/',
    (select count(*) from public.body_entries where person_id = p.id),
    (select count(*) from public.body_photos where person_id = p.id),
    (select count(*) from public.body_shares where person_id = p.id),
    (select count(*) from public.member_consents where person_id = p.id))
    from (select ('c9000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'))::uuid as id) p
$$;
-- A person's consent rows, oldest first.
create function pg_temp.answers(p_n int) returns text language sql stable as $$
  select coalesce(string_agg(kind || ':' || action, ',' order by id), '') from public.member_consents
   where person_id = ('c9000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'))::uuid
$$;
grant execute on function pg_temp.has(int), pg_temp.answers(int) to public;

select plan(122);

-- grants ----------------------------------------------------------------------
select is((select relrowsecurity from pg_class where oid = 'public.member_consents'::regclass), true, 'RLS is enabled on member_consents');
select is((select relrowsecurity from pg_class where oid = 'private.consent_texts'::regclass), true, 'and on consent_texts');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'member_consents' and cmd <> 'SELECT'), 0, 'no write policy');
select ok(has_table_privilege('authenticated', 'public.member_consents', 'select'), 'authenticated may select member_consents');
select ok(not has_table_privilege(r, 'public.member_consents', p), r || ' has no ' || p || ' on member_consents')
  from unnest(array['anon', 'authenticated', 'service_role']) r,
       unnest(array['insert', 'update', 'delete', 'truncate']) p;
select ok(not has_table_privilege('anon', 'public.member_consents', 'select'), 'anon has no select on member_consents');
select ok(not has_table_privilege(r, 'private.consent_texts', 'select, insert, update, delete, truncate'), r || ' has nothing on consent_texts')
  from unnest(array['anon', 'authenticated', 'service_role']) r;
select ok(not has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'), f || ' is not for API roles')
  from unnest(array['private.current_consent_text()', 'private.has_consent(uuid, text)',
    'private.body_consent_state(uuid)', 'private.consent_kinds_ok(text[])']) f;

select pg_temp.anon();
select throws_ok($$ select * from public.member_consents $$, '42501', null, 'anon cannot read consents');
select throws_ok($$ select public.my_body_consent() $$, '42501', null, 'anon cannot call my_body_consent');
select throws_ok($$ select public.give_body_consent('{body}', '2026-12-29', 'en', true) $$, '42501', null, 'anon cannot call give_body_consent');
select throws_ok($$ select public.withdraw_body_consent('{body}') $$, '42501', null, 'anon cannot call withdraw_body_consent');
select pg_temp.back();

select pg_temp.login(6);
select throws_ok($$ select public.my_body_consent() $$, '42501', 'forbidden', 'a user without a person: my_body_consent');
select throws_ok($$ select public.give_body_consent('{body}', '2026-12-29', 'en', true) $$, '42501', 'forbidden', 'and give');
select throws_ok($$ select public.withdraw_body_consent('{body}') $$, '42501', 'forbidden', 'and withdraw');
select pg_temp.back();

-- before a text is published ----------------------------------------------------
select pg_temp.login(1);
select is(public.my_body_consent() -> 'version', 'null'::jsonb, 'no text: version is null');
select is(public.my_body_consent() -> 'on_server', '{"entries": 2, "photos": 2}'::jsonb, 'what is already on the server is counted');
select throws_ok($$ select public.give_body_consent('{body}', '2026-12-29', 'en', true) $$, '22023', 'consent_not_ready', 'no text: nothing to agree to');
select pg_temp.back();

insert into private.consent_texts (version, locale, sha256) values ('2026-12-29', 'en', repeat('a', 64));
select pg_temp.login(1);
select is(public.my_body_consent() -> 'version', 'null'::jsonb, 'one language only: still no version');
select throws_ok($$ select public.give_body_consent('{body}', '2026-12-29', 'en', true) $$, '22023', 'consent_not_ready', 'one language only: still not ready');
select pg_temp.back();
insert into private.consent_texts (version, locale, sha256) values ('2026-12-29', 'ar', repeat('b', 64));

-- hostile and refused input -------------------------------------------------------
select pg_temp.login(1);
select is(public.my_body_consent() ->> 'version', '2026-12-29', 'both languages: the version counts');
select throws_ok(format('select public.give_body_consent(%s, %L, %L, true)', k, '2026-12-29', 'en'), '22023', 'invalid_consent', 'give refuses kinds ' || k)
  from unnest(array['null::text[]', $q$'{}'::text[]$q$, $q$array['weight']$q$, $q$array['BODY']$q$,
    $q$array['body''; drop table public.member_consents;--']$q$, $q$array['body', 'body']$q$,
    $q$array[null]::text[]$q$, $q$array['body', null]$q$, $q$array['body', 'body_photos', 'body']$q$,
    $q$array[array['body', 'body_photos']]$q$, $q$array[array['body']]$q$]) k;
select throws_ok(format('select public.withdraw_body_consent(%s)', k), '22023', 'invalid_consent', 'withdraw refuses kinds ' || k)
  from unnest(array['null::text[]', $q$'{}'::text[]$q$, $q$array['weight']$q$, $q$array['body', 'body']$q$,
    $q$array[null]::text[]$q$, $q$array[array['body', 'body_photos']]$q$]) k;
select throws_ok($$ select public.give_body_consent('{body}', '2026-12-29', 'fr', true) $$, '22023', 'invalid_consent', 'an unknown locale is refused');
select throws_ok($$ select public.give_body_consent('{body}', '2026-12-29', null, true) $$, '22023', 'invalid_consent', 'a null locale is refused');
select throws_ok($$ select public.give_body_consent('{body}', null, 'en', true) $$, '22023', 'invalid_consent', 'a null version is refused');
select throws_ok($$ select public.give_body_consent('{body}', '2026-01-01', 'en', true) $$, '22023', 'consent_outdated', 'another version is refused');
select throws_ok($$ select public.give_body_consent('{body}', repeat('9', 5000), 'en', true) $$, '22023', 'consent_outdated', 'and a very long one');
select throws_ok($$ select public.give_body_consent('{body}', '2026-12-29', 'en', false) $$, '22023', 'age_required', 'no age answer: false');
select throws_ok($$ select public.give_body_consent('{body}', '2026-12-29', 'en', null) $$, '22023', 'age_required', 'no age answer: null');
select throws_ok($$ select public.give_body_consent('{body_photos}', '2026-12-29', 'en', true) $$, '22023', 'body_required', 'photos need measurements');
select is(pg_temp.answers(1), '', 'none of that wrote a row');

-- agreeing ----------------------------------------------------------------------
select is(public.give_body_consent('{body}', '2026-12-29', 'ar', true) #>> '{body,agreed}', 'true', 'A agrees to measurements');
select results_eq($$ select kind, action, version, locale, sha256, adult_or_guardian from public.member_consents $$,
  $$ values ('body', 'agree', '2026-12-29', 'ar', repeat('b', 64), true) $$, 'one row, with the server''s fingerprint of that language');
select lives_ok($$ select public.give_body_consent('{body}', '2026-12-29', 'en', true) $$, 'the same yes again is accepted');
select is(pg_temp.answers(1), 'body:agree', 'and adds no row');
select is(public.give_body_consent('{body_photos}', '2026-12-29', 'en', true) #>> '{body_photos,agreed}', 'true', 'photos, once measurements are agreed');
select is((select sha256 from public.member_consents where kind = 'body_photos'), repeat('a', 64), 'with the English fingerprint');
select throws_ok($$ insert into public.member_consents (person_id, kind, action) values ('c9000000-0000-4000-8000-000000000001', 'body', 'withdraw') $$, '42501', null, 'A cannot insert directly');
select throws_ok($$ update public.member_consents set action = 'agree' $$, '42501', null, 'nor update');
select throws_ok($$ delete from public.member_consents $$, '42501', null, 'nor delete');
select throws_ok($$ select * from private.consent_texts $$, '42501', null, 'nor read the texts table');
select is((select count(*)::int from public.member_consents), 2, 'A reads their own rows');
select pg_temp.back();

select pg_temp.login(2);
select is((select count(*)::int from public.member_consents), 0, 'another member reads none of them');
select pg_temp.back();
select pg_temp.login(3);
select is((select count(*)::int from public.member_consents), 0, 'a captain with members_body reads none');
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000001'), 2, 'though the captain reads A''s shared entries');
select pg_temp.back();
select pg_temp.login(4);
select is((select count(*)::int from public.member_consents), 0, 'the gym owner reads none');
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000001'), 2, 'the owner reads A''s shared entries');
select pg_temp.back();
select pg_temp.login(5);
select is((select count(*)::int from public.member_consents), 0, 'the coach reads none');
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000001'), 2, 'the coach reads A''s shared entries');
select pg_temp.back();
select pg_temp.login(6);
select is((select count(*)::int from public.member_consents), 0, 'a user without a person reads none');
select pg_temp.back();

-- B agrees to both in one call; agreeing shares nothing
select pg_temp.login(8);
select is(public.give_body_consent('{body_photos,body}', '2026-12-29', 'en', true) #>> '{body_photos,agreed}', 'true', 'both in one call works');
select is(pg_temp.answers(8), 'body:agree,body_photos:agree', 'measurements first');
select pg_temp.back();
select is(pg_temp.has(8), '0/0/0/2', 'giving consent creates no share');
select pg_temp.login(2);
select lives_ok($$ select public.give_body_consent('{body,body_photos}', '2026-12-29', 'en', true) $$, 'B agrees too');
select pg_temp.back();
select is(pg_temp.has(2), '1/1/1/2', 'B: one entry, one photo, one share, two answers');

-- withdrawing photos ----------------------------------------------------------------
select pg_temp.login(1);
select is(public.withdraw_body_consent('{body_photos}') #>> '{body_photos,agreed}', 'false', 'A withdraws photos');
select is(public.my_body_consent() #>> '{body,agreed}', 'true', 'measurements stay agreed');
select pg_temp.back();
select is(pg_temp.has(1), '2/0/2/3', 'photo rows gone; entries and shares stay');
select is((select count(*)::int from public.body_shares where person_id = 'c9000000-0000-4000-8000-000000000001' and photos), 0, 'no share includes photos');
select is((select photo_ids from public.coach_checkins), '{}'::uuid[], 'the photos left the check-in');
select is((select entry_id from public.coach_checkins), 'f9000000-0000-4000-8000-000000000001'::uuid, 'its measurement stays');

-- withdrawing measurements: photos again first, to see them go with it
select pg_temp.login(1);
select lives_ok($$ select public.give_body_consent('{body_photos}', '2026-12-29', 'en', true) $$, 'A agrees to photos again');
select pg_temp.back();
insert into public.body_photos (id, person_id, entry_id, pose, created_at) values
  ('b9000000-0000-4000-8000-000000000005', 'c9000000-0000-4000-8000-000000000001', 'f9000000-0000-4000-8000-000000000001', 'front', now());
update public.body_shares set photos = true where person_id = 'c9000000-0000-4000-8000-000000000001';
update public.coach_checkins set photo_ids = array['b9000000-0000-4000-8000-000000000005']::uuid[];

select pg_temp.login(1);
select is(public.withdraw_body_consent('{body}') -> 'on_server', '{"entries": 0, "photos": 0}'::jsonb, 'A withdraws measurements');
select is(public.my_body_consent() #>> '{body,agreed}', 'false', 'measurements withdrawn');
select is(public.my_body_consent() #>> '{body_photos,agreed}', 'false', 'photos withdrawn with them');
select pg_temp.back();
select is(pg_temp.has(1), '0/0/0/6', 'entries, photo rows and shares are gone');
select is(pg_temp.answers(1), 'body:agree,body_photos:agree,body_photos:withdraw,body_photos:agree,body:withdraw,body_photos:withdraw', 'the history is kept');
select results_eq($$ select entry_id, body, photo_ids, mood::int from public.coach_checkins $$,
  $$ values (null::uuid, null::jsonb, '{}'::uuid[], 3) $$, 'the check-in keeps the answers, not the numbers or photos');
select pg_temp.login(3);
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000001'), 0, 'the captain reads nothing now');
select pg_temp.back();
select pg_temp.login(4);
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000001'), 0, 'nor the owner');
select pg_temp.back();
select pg_temp.login(5);
select is((select count(*)::int from public.body_entries where person_id = 'c9000000-0000-4000-8000-000000000001'), 0, 'nor the coach');
select pg_temp.back();
select is(pg_temp.has(2), '1/1/1/2', 'B''s data, share and answers are untouched');

select pg_temp.login(1);
select lives_ok($$ select public.withdraw_body_consent('{body,body_photos}') $$, 'withdrawing again is accepted');
select pg_temp.back();
select is(pg_temp.has(1), '0/0/0/6', 'and adds no row');
select pg_temp.login(1);
select is(public.give_body_consent('{body}', '2026-12-29', 'en', true) #>> '{body,agreed}', 'true', 'A can agree again');
select is(public.my_body_consent() #>> '{body_photos,agreed}', 'false', 'photos stay withdrawn');
select pg_temp.back();
select ok(private.has_consent('c9000000-0000-4000-8000-000000000001', 'body'), 'has_consent is true again');
select ok(not private.has_consent('c9000000-0000-4000-8000-000000000001', 'body_photos'), 'and false for photos');

-- never answered, but data from before the question ------------------------------------
select ok(not private.has_consent('c9000000-0000-4000-8000-000000000007', 'body'), 'never answered is no consent');
select is(pg_temp.has(7), '1/1/0/0', 'person 07 has data and no answer');
select pg_temp.login(7);
select lives_ok($$ select public.withdraw_body_consent('{body}') $$, 'they can withdraw');
select pg_temp.back();
select is(pg_temp.has(7), '0/0/0/2', 'their data is deleted');
select is(pg_temp.answers(7), 'body:withdraw,body_photos:withdraw', 'and both withdrawals are written');
delete from public.people where id = 'c9000000-0000-4000-8000-000000000007';
select is(pg_temp.answers(7), '', 'deleting the person removes their answers');

-- the daily limit: only a yes is limited ------------------------------------------------
delete from public.member_consents where person_id = 'c9000000-0000-4000-8000-000000000008';
insert into public.member_consents (person_id, kind, action, at)
select 'c9000000-0000-4000-8000-000000000008', 'body_photos', 'withdraw', now() - interval '25 hours' from generate_series(1, 60);
insert into public.member_consents (person_id, kind, action)
select 'c9000000-0000-4000-8000-000000000008', 'body_photos', 'withdraw' from generate_series(1, 49);
select pg_temp.login(8);
select lives_ok($$ select public.give_body_consent('{body}', '2026-12-29', 'en', true) $$, 'the 50th row of the day is allowed (older rows do not count)');
select throws_ok($$ select public.give_body_consent('{body_photos}', '2026-12-29', 'en', true) $$, '22023', 'too_many_consents', 'the next yes is refused');
select is(public.withdraw_body_consent('{body}') #>> '{body,agreed}', 'false', 'withdrawing still works');
select pg_temp.back();

-- the texts never change, even for the table owner ---------------------------------------
select throws_ok($$ update private.consent_texts set sha256 = repeat('c', 64) $$, '42501', 'append_only', 'a text cannot be updated');
select throws_ok($$ delete from private.consent_texts $$, '42501', 'append_only', 'nor deleted');
select throws_ok($$ truncate private.consent_texts cascade $$, '42501', 'append_only', 'nor truncated');

select * from finish();
rollback;
