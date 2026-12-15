-- Tests for Azm W8b (pgTAP, migration 0045): push_tokens, push_token_save,
-- push_token_delete, announce_claim, announce_result, the 60-day purge and
-- announce_reach.with_push (docs/designs/gym_announcements.md §5 A9-A10).
-- Run: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: owner (01), trainees A (02), B (03), guest (04, anonymous session),
--           ended trainee (05), captain (06)
--   gym G2: owner (07), trainee (08); the gym is deleted later
insert into auth.users (id, email, is_anonymous)
select ('a2000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       case when n = 4 then null else 'tok-' || n || '@example.test' end, n = 4
  from generate_series(1, 8) as n;

insert into public.gyms (id, name, is_demo) values
  ('d3000000-0000-4000-8000-000000000001', 'Token Gym One', false),
  ('d3000000-0000-4000-8000-000000000002', 'Token Gym Two', false);

insert into public.people (id, auth_user_id, display_name)
select ('c2000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a2000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Person ' || n
  from generate_series(1, 8) as n;

create function pg_temp.pid(p_n int) returns uuid language sql as $$
  select ('c2000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'))::uuid $$;
create function pg_temp.mid(p_n int) returns uuid language sql as $$
  select ('e2000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'))::uuid $$;
create function pg_temp.login(p_n int, p_anon boolean default false) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', 'a2000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
                      'role', 'authenticated', 'is_anonymous', p_anon)::text, true)
$$;

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
select pg_temp.mid(n),
       case when n in (7, 8) then 'd3000000-0000-4000-8000-000000000002'::uuid else 'd3000000-0000-4000-8000-000000000001'::uuid end,
       pg_temp.pid(n), 'Member ' || n,
       case when n in (1, 7) then 'owner' when n = 6 then 'captain' else 'trainee' end,
       'active', now()
  from generate_series(1, 8) as n;
update public.memberships set status = 'ended', ended_at = now() where id = pg_temp.mid(5);

create temp table keep (k text primary key, v jsonb);
grant all on keep to authenticated, anon, service_role;

select plan(67);

-- Access ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from unnest(array['public.push_token_save(text,text,text)', 'public.push_token_delete(text)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('public', f.sig, 'execute')
       or not has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the token RPCs run for authenticated, never for anon');
select is(
  (select count(*)::int
     from unnest(array['public.announce_claim(int)', 'public.announce_result(uuid,int,int,text[])']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('public', f.sig, 'execute')
       or has_function_privilege('authenticated', f.sig, 'execute')
       or not has_function_privilege('service_role', f.sig, 'execute')),
  0, 'the sender RPCs run for the service role only');
select is(
  (select count(*)::int from pg_proc p
    where p.oid in ('public.push_token_save(text,text,text)'::regprocedure, 'public.push_token_delete(text)'::regprocedure,
                    'public.announce_claim(int)'::regprocedure, 'public.announce_result(uuid,int,int,text[])'::regprocedure)
      and p.prosecdef and p.proconfig = array['search_path=""']),
  4, 'the RPCs are definers with an empty search_path');

-- anon / signed-out -----------------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.push_token_save('abcdefghij-token', 'android', 'en') $$, '42501', null, 'anon cannot save a token');
select throws_ok($$ select public.push_token_delete('abcdefghij-token') $$, '42501', null, 'anon cannot delete a token');
select throws_ok($$ select * from public.announce_claim(10) $$, '42501', null, 'anon cannot claim');
reset role;
select pg_temp.login(2);
set local role authenticated;
select throws_ok($$ select * from public.announce_claim(10) $$, '42501', null, 'a signed-in user cannot claim');
select throws_ok($$ select public.announce_result(gen_random_uuid(), 1, 0, array[]::text[]) $$, '42501', null, 'a signed-in user cannot record a result');
reset role;
set local request.jwt.claims = '{"role":"authenticated"}';
set local role authenticated;
select throws_ok($$ select public.push_token_save('abcdefghij-token', 'android', 'en') $$, '42501', null, 'a session without a user cannot save a token');
reset role;

-- Hostile and wrong input (the table is untouched) ---------------------------------------------
select pg_temp.login(2);
set local role authenticated;
select is(public.push_token_save(null, 'android', 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'a null token is invalid');
select is(public.push_token_save('', 'android', 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'an empty token is invalid');
select is(public.push_token_save('short', 'android', 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'a 5 character token is invalid');
select is(public.push_token_save(repeat('a', 4097), 'android', 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'a 4097 character token is invalid');
select is(public.push_token_save('abcdefghij klmno', 'android', 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'a token with a space is invalid');
select is(public.push_token_save(E'abcdefghij\nklmno', 'android', 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'a token with a newline is invalid');
select is(public.push_token_save('abcdefghij''; drop table x; --', 'android', 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'an injection-like token is invalid');
select is(public.push_token_save('<script>alert(1)</script>', 'android', 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'markup is invalid');
select is(public.push_token_save('abcdefghij/klmno', 'android', 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'a slash is invalid');
select is(public.push_token_save('abcdefghij-token', 'windows', 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'an unknown platform is invalid');
select is(public.push_token_save('abcdefghij-token', null, 'en'), '{"ok": false, "error": "invalid"}'::jsonb, 'a null platform is invalid');
select is(public.push_token_save('abcdefghij-token', 'android', 'fr'), '{"ok": false, "error": "invalid"}'::jsonb, 'an unknown language is invalid');
select is(public.push_token_save('abcdefghij-token', 'android', null), '{"ok": false, "error": "invalid"}'::jsonb, 'a null language is invalid');
reset role;
select is((select count(*)::int from public.push_tokens), 0, 'no hostile input was stored');

-- The shared device: A saves T, B saves T -> A has none ------------------------------------------
select pg_temp.login(2);
set local role authenticated;
select is(public.push_token_save('shared-device-token-T', 'android', 'en'), '{"ok": true}'::jsonb, 'A saves a token');
select is(public.push_token_save('shared-device-token-T', 'android', 'en'), '{"ok": true}'::jsonb, 'saving it again is fine');
reset role;
select is((select count(*)::int from public.push_tokens where person_id = pg_temp.pid(2)), 1, 'A has one row (an upsert, not a duplicate)');
select pg_temp.login(3);
set local role authenticated;
select is(public.push_token_save('shared-device-token-T', 'android', 'ar'), '{"ok": true}'::jsonb, 'B saves the same token');
reset role;
select is((select count(*)::int from public.push_tokens where person_id = pg_temp.pid(2)), 0, 'A has none now');
select is((select count(*)::int from public.push_tokens where person_id = pg_temp.pid(3) and lang = 'ar'), 1, 'B has it, with B''s language');
select is((select count(*)::int from public.push_tokens where token = 'shared-device-token-T'), 1, 'the token exists once');

-- A cannot delete B's token ---------------------------------------------------------------------
select pg_temp.login(2);
set local role authenticated;
select is(public.push_token_delete('shared-device-token-T'), '{"ok": true}'::jsonb, 'A "deletes" B''s token without an error');
select is(public.push_token_delete(null), '{"ok": true}'::jsonb, 'a null token is a no-op');
reset role;
select is((select count(*)::int from public.push_tokens where token = 'shared-device-token-T'), 1, 'B''s token is still there');
select pg_temp.login(3);
set local role authenticated;
select is(public.push_token_delete('shared-device-token-T'), '{"ok": true}'::jsonb, 'B deletes the own token');
reset role;
select is((select count(*)::int from public.push_tokens), 0, 'it is gone');

-- A guest can save --------------------------------------------------------------------------------
select pg_temp.login(4, true);
set local role authenticated;
select is(public.push_token_save('guest-device-token-1', 'android', 'en'), '{"ok": true}'::jsonb, 'a guest trainee saves a token');
reset role;
select is((select count(*)::int from public.push_tokens where person_id = pg_temp.pid(4)), 1, 'the guest has a row');

-- At most 5 per person: the oldest go ---------------------------------------------------------------
select pg_temp.login(2);
set local role authenticated;
select public.push_token_save('phone-token-' || n, 'android', 'en') from generate_series(1, 7) as n;
reset role;
select is((select count(*)::int from public.push_tokens where person_id = pg_temp.pid(2)), 5, 'a person keeps at most 5 tokens');
select is((select count(*)::int from public.push_tokens where token in ('phone-token-1', 'phone-token-2')), 0, 'the two oldest were dropped');
select is((select count(*)::int from public.push_tokens where token in ('phone-token-3', 'phone-token-7')), 2, 'the newest are kept');

-- announce_claim --------------------------------------------------------------------------------------
-- Announcements (inserted as the table owner, so the times can be chosen):
--   f1 (G1, now): recipients A (02), B (03), guest (04), ended (05), captain (06)
--   f2 (G1, 2 hours old): A
--   f3 (G2, now, the gym is deleted later): 08
insert into public.push_tokens (person_id, platform, token, lang) values
  (pg_temp.pid(3), 'android', 'tok-b-0123456789', 'ar'),
  (pg_temp.pid(5), 'android', 'tok-ended-0123456789', 'en'),
  (pg_temp.pid(8), 'android', 'tok-g2-0123456789', 'en'),
  (pg_temp.pid(6), 'android', 'tok-captain-0123456789', 'en');
insert into public.gym_announcements (id, gym_id, title, body, audience, recipients, created_at) values
  ('f2000000-0000-4000-8000-000000000001', 'd3000000-0000-4000-8000-000000000001', 'News one', 'Body one', 'all', 5, now()),
  ('f2000000-0000-4000-8000-000000000002', 'd3000000-0000-4000-8000-000000000001', 'Old news', 'Body two', 'all', 1, now() - interval '2 hours'),
  ('f2000000-0000-4000-8000-000000000003', 'd3000000-0000-4000-8000-000000000002', 'Gym two news', 'Body three', 'all', 1, now());
insert into public.announcement_recipients (announcement_id, membership_id) values
  ('f2000000-0000-4000-8000-000000000001', pg_temp.mid(2)),
  ('f2000000-0000-4000-8000-000000000001', pg_temp.mid(3)),
  ('f2000000-0000-4000-8000-000000000001', pg_temp.mid(4)),
  ('f2000000-0000-4000-8000-000000000001', pg_temp.mid(5)),
  ('f2000000-0000-4000-8000-000000000001', pg_temp.mid(6)),
  ('f2000000-0000-4000-8000-000000000002', pg_temp.mid(2)),
  ('f2000000-0000-4000-8000-000000000003', pg_temp.mid(8));
update public.gyms set deleted_at = now() where id = 'd3000000-0000-4000-8000-000000000002';

create temp table claimed as select * from public.announce_claim(10);
grant select on claimed to service_role;
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select lives_ok($$ select * from public.announce_claim(0) $$, 'announce_claim runs for the service role (a limit of 0 means 1)');
reset role;
-- announce_claim(0) above claimed nothing: only f1 was claimable and the claim before took it.
select is((select count(*)::int from claimed), 1, 'only the fresh announcement of a live gym is claimed');
select is((select id from claimed), 'f2000000-0000-4000-8000-000000000001'::uuid, 'it is the right one');
select is((select gym_name from claimed), 'Token Gym One', 'the gym name is returned');
select is((select title || '/' || body from claimed), 'News one/Body one', 'the text is returned');
select is(
  (select array_agg(t->>'token' order by t->>'token') from claimed, jsonb_array_elements(claimed.tokens) as t),
  array['guest-device-token-1', 'phone-token-3', 'phone-token-4', 'phone-token-5', 'phone-token-6', 'phone-token-7', 'tok-b-0123456789']::text[],
  'the tokens of the active trainees (guest included); not the ended member, not the captain');
select is((select t->>'lang' from claimed, jsonb_array_elements(claimed.tokens) as t where t->>'token' = 'tok-b-0123456789'), 'ar', 'each token carries its language');
select isnt((select push_claimed_at from public.gym_announcements where id = 'f2000000-0000-4000-8000-000000000001'), null, 'the claim is recorded');
select is((select push_claimed_at from public.gym_announcements where id = 'f2000000-0000-4000-8000-000000000002'), null, 'an announcement older than an hour is never claimed');
select is((select push_claimed_at from public.gym_announcements where id = 'f2000000-0000-4000-8000-000000000003'), null, 'an announcement of a deleted gym is not claimed');
set local role service_role;
select is((select count(*)::int from public.announce_claim(10)), 0, 'a second claim finds nothing');
reset role;

-- announce_result -------------------------------------------------------------------------------------
set local role service_role;
select lives_ok($$ select public.announce_result('f2000000-0000-4000-8000-000000000001', 5, 2, array['phone-token-7', 'unknown-token-xyz']) $$, 'the service role records a result');
select lives_ok($$ select public.announce_result('f2000000-0000-4000-8000-000000000002', null, -3, null) $$, 'null and negative counts are accepted');
reset role;
select is((select push_sent || '/' || push_failed from public.gym_announcements where id = 'f2000000-0000-4000-8000-000000000001'), '5/2', 'the counts are stored');
select is((select push_sent || '/' || push_failed from public.gym_announcements where id = 'f2000000-0000-4000-8000-000000000002'), '0/0', 'a null or negative count is stored as 0');
select is((select count(*)::int from public.push_tokens where token = 'phone-token-7'), 0, 'a dead token is deleted');
select is((select count(*)::int from public.push_tokens where token = 'phone-token-6'), 1, 'the other tokens stay');

-- The list state after a result (push.state) -------------------------------------------------------------
select pg_temp.login(1);
set local role authenticated;
select is(
  (select e->'push'->>'state' from jsonb_array_elements(public.gym_announcements_list('d3000000-0000-4000-8000-000000000001')->'items') e
    where e->>'id' = 'f2000000-0000-4000-8000-000000000001'),
  'sent', 'the owner''s list shows the announcement as sent');
reset role;

-- announce_reach.with_push -----------------------------------------------------------------------------
-- The owner of G1 needs trainees with tokens: A (02) has 4 tokens left, B (03), guest (04); the ended
-- member and the captain do not count.
select pg_temp.login(1);
set local role authenticated;
select is((public.announce_reach('d3000000-0000-4000-8000-000000000001')->>'with_push')::int, 3, 'with_push counts the active trainees that have a token');
select is((public.announce_reach('d3000000-0000-4000-8000-000000000001')->>'all')::int, 3, 'all counts the active trainees');
select ok(public.announce_reach('d3000000-0000-4000-8000-000000000001') ? 'time_zone', 'announce_reach still answers time_zone');
reset role;
delete from public.push_tokens where person_id = pg_temp.pid(4);
select pg_temp.login(1);
set local role authenticated;
select is((public.announce_reach('d3000000-0000-4000-8000-000000000001')->>'with_push')::int, 2, 'a trainee without a token is not counted');
reset role;

-- Cascade: deleting a person removes the tokens ---------------------------------------------------------------
delete from public.people where id = pg_temp.pid(8);
select is((select count(*)::int from public.push_tokens where token = 'tok-g2-0123456789'), 0, 'deleting the person removes the tokens');

-- Retention: 60 days ---------------------------------------------------------------------------------------------
update public.push_tokens set updated_at = now() - interval '61 days' where token = 'phone-token-3';
update public.push_tokens set updated_at = now() - interval '59 days' where token = 'phone-token-4';
select ok(private.desk_purge() >= 1, 'the purge reports its work');
select is((select count(*)::int from public.push_tokens where token = 'phone-token-3'), 0, 'a token unused for 61 days is purged');
select is((select count(*)::int from public.push_tokens where token = 'phone-token-4'), 1, 'a token unused for 59 days is kept');
select is((select count(*)::int from public.gym_announcements where gym_id = 'd3000000-0000-4000-8000-000000000002'), 0, 'the purge still deletes the announcements of a deleted gym');

select * from finish();
rollback;
