-- Online coaching, server part C1a (pgTAP, migration 0054; docs/designs/online_coaching.md).
-- Run: supabase test db   (pgTAP; docs/security.md)
--
-- Covers: admin_create_coach_space and the pending owner invite, kind/guards, the coach
-- link (create, rotate, pause, status, limits), redeem_invite_core with a coach link,
-- join requests (list, decide, limits, expiry, return), isolation between coaches and
-- gyms, solo sharing, the current-stay rule, the contact phone, close_coaching, hostile
-- input and the real-time signal.
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
-- auth users a9..0NN (people c9.., gyms made by the functions under test):
--   01 coach 1      02 coach 2       03 client A (anonymous, person exists)
--   04 client B     05 client C      06 owner of gym G      07 captain of gym G
--   08 D (limits)   09 E             11 unconfirmed e-mail  12 coach 4 (declines)
--   13 joins G with a 6-character code   14 F (declined)    15 expiring request
--   16 real-time    17 captain invitee   18 coach 3         100+ fake requesters
-- Gym G is a normal gym: owner 06, captain 07 (every permission), trainee A.
insert into auth.users (id, email, email_confirmed_at, is_anonymous)
select ('a9000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       case n when 1 then 'Coach1@X.test' when 2 then 'coach2@x.test' when 6 then 'gowner@x.test'
                when 7 then 'gcap@x.test' when 12 then 'coach4@x.test' when 17 then 'cap17@x.test'
                when 18 then 'coach3@x.test' when 11 then 'unconf@x.test' end,
       case when n in (1, 2, 6, 7, 12, 17, 18) then now() end,
       n not in (1, 2, 6, 7, 11, 12, 17, 18)
  from unnest(array[1,2,3,4,5,6,7,8,9,11,12,13,14,15,16,17,18]) as n;
insert into public.people (id, auth_user_id, display_name)
select ('c9000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('a9000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       case n when 3 then 'Ahmed A' else 'Person ' || n end
  from unnest(array[3,6,7]) as n;
insert into public.gyms (id, name) values ('d9000000-0000-4000-8000-00000000000a', 'Gym G');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e9000000-0000-4000-8000-000000000006', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000006', 'Owner G', 'owner', 'active', now()),
  ('e9000000-0000-4000-8000-000000000003', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000003', 'Trainee A in G', 'trainee', 'active', now());
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at, staff_permissions, all_trainees) values
  ('e9000000-0000-4000-8000-000000000007', 'd9000000-0000-4000-8000-00000000000a', 'c9000000-0000-4000-8000-000000000007', 'Captain G', 'captain', 'active', now(),
   array['templates_exercises', 'members_view', 'members_plans', 'members_manage'], true);

-- Helpers (temp, executable by everyone; they only read fixtures) ----------
create temp table g (k text primary key, id uuid not null);
create temp table codes (k text primary key, code text not null);
grant all on g, codes to public;
create function pg_temp.uid(n int) returns uuid language sql immutable as
  $$ select ('a9000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.inst(n int) returns uuid language sql immutable as
  $$ select ('b9000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.gid(p_k text) returns uuid language sql stable security definer as
  $$ select id from pg_temp.g where k = p_k $$;
create function pg_temp.pid(n int) returns uuid language sql stable security definer as
  $$ select id from public.people where auth_user_id = pg_temp.uid(n) $$;
create function pg_temp.mid(p_k text, n int) returns uuid language sql stable security definer as
  $$ select m.id from public.memberships m where m.gym_id = pg_temp.gid(p_k) and m.person_id = pg_temp.pid(n) $$;
create function pg_temp.omid(p_k text) returns uuid language sql stable security definer as
  $$ select m.id from public.memberships m where m.gym_id = pg_temp.gid(p_k) and m.role = 'owner' $$;
create function pg_temp.cap17() returns uuid language sql stable security definer as
  $$ select m.id from public.memberships m where m.display_name = 'Cap 17' $$;
create function pg_temp.rname(p_id uuid) returns text language sql stable security definer as
  $$ select display_name from public.coach_join_requests where id = p_id $$;
create function pg_temp.rid(p_k text, n int) returns uuid language sql stable security definer as
  $$ select r.id from public.coach_join_requests r where r.gym_id = pg_temp.gid(p_k) and r.person_id = pg_temp.pid(n)
      order by (r.status = 'pending') desc, r.created_at desc, r.id limit 1 $$;
create function pg_temp.login(n int, p_anon boolean default false) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', pg_temp.uid(n), 'role', 'authenticated', 'is_anonymous', p_anon)::text, true);
  set local role authenticated;
end;
$$;
create function pg_temp.rd(n int, p_k text) returns jsonb language sql volatile as
  $$ select public.redeem_invite_core(pg_temp.uid(n), (select code from pg_temp.codes where k = p_k), pg_temp.inst(n), '203.0.113.9') $$;
create function pg_temp.rdc(n int, p_code text) returns jsonb language sql volatile as
  $$ select public.redeem_invite_core(pg_temp.uid(n), p_code, pg_temp.inst(n), '203.0.113.9') $$;
grant execute on function pg_temp.rname(uuid), pg_temp.omid(text), pg_temp.cap17(), pg_temp.uid(int), pg_temp.inst(int), pg_temp.gid(text), pg_temp.pid(int),
  pg_temp.mid(text, int), pg_temp.rid(text, int), pg_temp.login(int, boolean),
  pg_temp.rd(int, text), pg_temp.rdc(int, text) to public;

select plan(390);

-- 1. admin_create_coach_space ---------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.admin_create_coach_space('x@x.test', 'N') $$, '42501', null, 'anon cannot execute admin_create_coach_space');
select throws_ok($$ select public.admin_resend_coach_invite(gen_random_uuid()) $$, '42501', null, 'anon cannot execute admin_resend_coach_invite');
select throws_ok($$ select public.purge_coach_requests() $$, '42501', null, 'anon cannot execute purge_coach_requests');
reset role;
select pg_temp.login(1);
select throws_ok($$ select public.admin_create_coach_space('x@x.test', 'N') $$, '42501', null, 'a signed-in user cannot execute admin_create_coach_space');
select throws_ok($$ select public.admin_resend_coach_invite(gen_random_uuid()) $$, '42501', null, 'a signed-in user cannot execute admin_resend_coach_invite');
select throws_ok($$ select public.purge_coach_requests() $$, '42501', null, 'a signed-in user cannot execute purge_coach_requests');
reset role;

set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.admin_create_coach_space('x@x.test', '')->>'error', 'invalid_name', 'an empty name is refused');
select is(public.admin_create_coach_space('x@x.test', '   ')->>'error', 'invalid_name', 'a blank name is refused');
select is(public.admin_create_coach_space('x@x.test', null)->>'error', 'invalid_name', 'a null name is refused');
select is(public.admin_create_coach_space('x@x.test', repeat('n', 61))->>'error', 'invalid_name', 'a 61-character name is refused');
select is(public.admin_create_coach_space('x@x.test', repeat('n', 10000))->>'error', 'invalid_name', 'a 10 KB name is refused');
select is(public.admin_create_coach_space('x@x.test', 'Bad' || chr(7) || 'Name')->>'error', 'invalid_name', 'a control character in the name is refused');
select is(public.admin_create_coach_space('', 'N')->>'error', 'invalid_email', 'an empty e-mail is refused');
select is(public.admin_create_coach_space(null, 'N')->>'error', 'invalid_email', 'a null e-mail is refused');
select is(public.admin_create_coach_space('no-at-sign', 'N')->>'error', 'invalid_email', 'an e-mail without @ is refused');
select is(public.admin_create_coach_space('a b@x.test', 'N')->>'error', 'invalid_email', 'an e-mail with a space is refused');
select is(public.admin_create_coach_space(repeat('a', 300) || '@x.test', 'N')->>'error', 'invalid_email', 'an overlong e-mail is refused');
reset role;
select is((select count(*)::int from public.gyms where kind = 'coach'), 0, 'refused calls created nothing');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.admin_create_coach_space('q@x.test', 'Quote''; drop table x;--')->>'ok', 'true', 'an injection-like name is stored as plain text');
reset role;
select is((select count(*)::int from public.gyms where name = 'Quote''; drop table x;--' and kind = 'coach'), 1, 'and the table is still there');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.admin_create_coach_space('q2@x.test', '💪 ' || repeat('é', 40))->>'ok', 'true', 'an emoji name is accepted');
reset role;
create temp table made as select public.admin_create_coach_space(' Coach1@X.test ', ' Coach One ') as r;
insert into g select 'c1', (r->>'gym_id')::uuid from made;
insert into g select 'c2', (public.admin_create_coach_space('coach2@x.test', 'Coach Two')->>'gym_id')::uuid;
insert into g select 'c2b', (public.admin_create_coach_space('COACH2@x.test', 'Coach Two B')->>'gym_id')::uuid;
insert into g select 'c3', (public.admin_create_coach_space('coach3@x.test', 'Full Space')->>'gym_id')::uuid;
insert into g select 'c4', (public.admin_create_coach_space('coach4@x.test', 'Coach Four')->>'gym_id')::uuid;
insert into g select 'c5', (public.admin_create_coach_space('unconf@x.test', 'Unconfirmed')->>'gym_id')::uuid;
select is((select r->>'ok' from made), 'true', 'the developer creates a coaching space');
select is((select (r->>'membership_id')::uuid from made), pg_temp.omid('c1'), 'and gets the pending owner membership id');
select is((select (kind = 'coach' and name = 'Coach One' and history_after_end = 'readable') from public.gyms where id = pg_temp.gid('c1')), true, 'the gym is kind coach, trimmed name, readable history');
select is((select (invited_email::text = 'coach1@x.test' and coach_person_id is null and time_zone = 'Africa/Cairo' and max_clients = 30 and not link_paused) from public.coach_spaces where gym_id = pg_temp.gid('c1')), true, 'coach_spaces holds the invited e-mail (lower-cased) and the defaults');
select is((select (role = 'owner' and status = 'pending' and person_id is null and display_name = 'Coach One' and invited_email::text = 'coach1@x.test' and invite_expires_at > now() + interval '6 days 23 hours' and invite_expires_at <= now() + interval '7 days') from public.memberships where gym_id = pg_temp.gid('c1')), true, 'the owner row is pending with a 7-day invite');
select is((select display_name from public.memberships where gym_id = (select id from public.gyms where name like '💪%')), left('💪 ' || repeat('é', 40), 40), 'the owner display name is the first 40 characters');
select throws_ok($$ insert into public.memberships (gym_id, display_name, role, status, invited_email, invite_sent_at, invite_expires_at) values ('d9000000-0000-4000-8000-00000000000a', 'Pending Owner', 'owner', 'pending', 'o@x.test', now(), now() + interval '7 days') $$, '23514', null, 'a pending owner with an invite is impossible in a normal gym');
select throws_ok($$ update public.gyms set kind = 'gym' where id = pg_temp.gid('c1') $$, '22023', 'kind_fixed', 'a coach space can never become a gym');
select throws_ok($$ update public.gyms set kind = 'coach' where id = 'd9000000-0000-4000-8000-00000000000a' $$, '22023', 'kind_fixed', 'a gym can never become a coach space');
select throws_ok($$ update public.gyms set history_after_end = 'locked' where id = pg_temp.gid('c1') $$, '23514', null, 'a coach space always keeps readable history');
select throws_ok($$ insert into public.gyms (name, kind, history_after_end) values ('Locked Coach', 'coach', 'locked') $$, '23514', null, 'and cannot be created locked');
select throws_ok($$ insert into public.gyms (name, kind) values ('Odd', 'studio') $$, '23514', null, 'the kind must be gym or coach');
select throws_ok($$ insert into public.coach_spaces (gym_id) values ('d9000000-0000-4000-8000-00000000000a') $$, '22023', 'not_a_coach_gym', 'a coach_spaces row needs a coach gym');
select throws_ok($$ update public.coach_spaces set time_zone = 'Mars/Base' where gym_id = pg_temp.gid('c1') $$, '22023', 'invalid_time_zone', 'the time zone must exist');
select lives_ok($$ update public.coach_spaces set time_zone = 'Europe/Berlin' where gym_id = pg_temp.gid('c1') $$, 'a real time zone is accepted');
select lives_ok($$ update public.coach_spaces set time_zone = 'Africa/Cairo' where gym_id = pg_temp.gid('c1') $$, 'and can be put back');
select throws_ok($$ update public.coach_spaces set max_clients = 0 where gym_id = pg_temp.gid('c1') $$, '23514', null, 'max_clients must be 1 or more');
select throws_ok($$ update public.coach_spaces set max_clients = 1001 where gym_id = pg_temp.gid('c1') $$, '23514', null, 'max_clients is at most 1000');
select is(public.admin_resend_coach_invite(gen_random_uuid())->>'error', 'not_found', 'resending an unknown space is not_found');
select is(public.admin_resend_coach_invite('d9000000-0000-4000-8000-00000000000a')->>'error', 'not_found', 'resending a normal gym is not_found');
update public.memberships set invite_expires_at = now() + interval '1 hour' where gym_id = pg_temp.gid('c4');
select is(public.admin_resend_coach_invite(pg_temp.gid('c4'))->>'ok', 'true', 'the developer resends an invite');
select is((select invite_expires_at > now() + interval '6 days 23 hours' from public.memberships where gym_id = pg_temp.gid('c4')), true, 'and the invite has 7 days again');

-- 2. the pending owner sees nothing; accepting ---------------------------------
select pg_temp.login(1);
select is((select count(*)::int from public.memberships), 0, 'a pending owner sees no membership');
select is((select count(*)::int from public.gyms), 0, 'a pending owner sees no gym');
select throws_ok($$ select * from public.coach_clients(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'a pending owner cannot list clients');
select is((select count(*)::int from public.my_captain_invites()), 1, 'the invitee sees one invite');
select is((select kind from public.my_captain_invites()), 'coach', 'and it is a coach invite');
select is((select gym_name from public.my_captain_invites()), 'Coach One', 'with the space name');
reset role;
select pg_temp.login(2);
select is((select count(*)::int from public.my_captain_invites() where gym_id = pg_temp.gid('c1')), 0, 'another coach does not see coach 1''s invite');
select throws_ok($$ select public.answer_captain_invite(pg_temp.omid('c1'), true) $$, '22023', 'invite_not_found', 'another coach cannot accept coach 1''s invite');
reset role;
select pg_temp.login(11);
select is((select count(*)::int from public.my_captain_invites()), 0, 'an unconfirmed e-mail sees no invite');
select throws_ok($$ select public.answer_captain_invite(pg_temp.omid('c5'), true) $$, '42501', 'forbidden', 'an unconfirmed e-mail cannot accept');
reset role;
select pg_temp.login(1, true);
select is((select count(*)::int from public.my_captain_invites()), 0, 'an anonymous session of the coach sees no invite');
select throws_ok($$ select public.answer_captain_invite(pg_temp.omid('c1'), true) $$, '42501', 'forbidden', 'and cannot accept');
reset role;
select pg_temp.login(1);
select lives_ok($$ select public.answer_captain_invite(pg_temp.omid('c1'), true) $$, 'the coach accepts the coaching invite');
select lives_ok($$ select public.answer_captain_invite(pg_temp.omid('c1'), true) $$, 'accepting again is idempotent');
reset role;
select is((select (m.status = 'active' and m.person_id = pg_temp.pid(1) and m.invited_email is null and m.invite_expires_at is null and m.joined_at is not null) from public.memberships m where m.gym_id = pg_temp.gid('c1')), true, 'the owner row is active with the invite columns cleared');
select is((select (coach_person_id = pg_temp.pid(1) and invited_email is null) from public.coach_spaces where gym_id = pg_temp.gid('c1')), true, 'the space knows its coach and forgot the e-mail');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c1')), 0, 'nothing is logged for the coach owner');
select pg_temp.login(1);
select is((select count(*)::int from public.my_captain_invites()), 0, 'the accepted invite is gone from the list');
select is((select count(*)::int from public.gyms where kind = 'coach'), 1, 'the coach now sees their space');
reset role;
select pg_temp.login(2);
select lives_ok($$ select public.answer_captain_invite(pg_temp.omid('c2'), true) $$, 'coach 2 accepts their space');
select throws_ok($$ select public.answer_captain_invite(pg_temp.omid('c2b'), true) $$, '23505', 'already_coach', 'a second coaching space for the same person is refused');
reset role;
select is((select status from public.memberships where gym_id = pg_temp.gid('c2b')), 'pending', 'and the second invite stays pending');
select throws_ok($$ update public.coach_spaces set coach_person_id = pg_temp.pid(2) where gym_id = pg_temp.gid('c2b') $$, '23505', null, 'the index also keeps one space per person');
select pg_temp.login(12);
select lives_ok($$ select public.answer_captain_invite(pg_temp.omid('c4'), false) $$, 'a coach can decline');
reset role;
select is((select status from public.memberships where gym_id = pg_temp.gid('c4')), 'ended', 'a declined invite ends the row');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c4')), 0, 'and logs nothing');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.admin_create_coach_space('coach1@x.test', 'Again')->>'error', 'already_coach', 'a confirmed e-mail that already owns a space gets already_coach');
select is(public.admin_create_coach_space('COACH2@X.TEST', 'Again')->>'error', 'already_coach', 'whatever the case of the e-mail');
reset role;

-- 3. Guards on gym-only features ---------------------------------------------
select throws_ok($$ insert into public.gym_desks (gym_id, device_name, key_hash) values (pg_temp.gid('c1'), 'Desk', repeat('b', 64)) $$, '22023', 'not_a_gym', 'a coach space cannot get a desk');
select throws_ok($$ insert into public.gym_pay_options (gym_id) values (pg_temp.gid('c1')) $$, '22023', 'not_a_gym', 'a coach space cannot get pay options');
select lives_ok($$ insert into public.gym_pay_options (gym_id) values ('d9000000-0000-4000-8000-00000000000a') $$, 'a normal gym still can');
select lives_ok($$ insert into public.gym_desks (gym_id, device_name, key_hash) values ('d9000000-0000-4000-8000-00000000000a', 'Desk', repeat('c', 64)) $$, 'and still gets a desk');
select pg_temp.login(1);
select throws_ok($$ select public.invite_captain(pg_temp.gid('c1'), 'Cap', 'cap@x.test', array['members_view'], true, '{}'::uuid[]) $$, '22023', 'not_supported', 'a coach space has no captains in v1');
select throws_ok($$ select public.leave_gym(pg_temp.mid('c1', 1)) $$, '22023', 'owner_cannot_leave', 'the coach cannot leave their own space');
reset role;
select is((select status from public.memberships where id = pg_temp.mid('c1', 1)), 'active', 'and stays the owner');
select pg_temp.login(6);
select throws_ok($$ select public.revoke_captain_invite(pg_temp.omid('c2b')) $$, '42501', 'forbidden', 'a gym owner cannot revoke a coach owner invite');
reset role;
select pg_temp.login(2);
select throws_ok($$ select public.revoke_captain_invite(pg_temp.omid('c2b')) $$, '42501', 'forbidden', 'nor can the owner of another coach space');
select throws_ok($$ select public.create_invite(pg_temp.omid('c2b'), 'join') $$, '42501', 'forbidden', 'nobody can make a join code for a pending coach owner');
reset role;
select is((select status from public.memberships where gym_id = pg_temp.gid('c2b')), 'pending', 'the pending coach owner invite is untouched');
select pg_temp.login(6);
select lives_ok($$ select public.invite_captain('d9000000-0000-4000-8000-00000000000a', 'Cap 17', 'cap17@x.test', array['members_view'], true, '{}'::uuid[]) $$, 'a normal gym still invites a captain');
reset role;
select pg_temp.login(17);
select is((select kind from public.my_captain_invites()), 'captain', 'and the invite kind is captain');
select lives_ok($$ select public.answer_captain_invite(pg_temp.cap17(), true) $$, 'the captain accepts as before');
reset role;
select is((select count(*)::int from public.gym_activity where gym_id = 'd9000000-0000-4000-8000-00000000000a' and kind = 'captain_joined'), 1, 'and captain_joined is still logged');

-- 4. The coach link ------------------------------------------------------------
select pg_temp.login(1);
select lives_ok($$ insert into codes select 'c1a', (public.create_coach_link(pg_temp.gid('c1'))->>'code') $$, 'the coach creates a link');
reset role;
select is((select length(code) from codes where k = 'c1a'), 8, 'the code has 8 characters');
select matches((select code from codes where k = 'c1a'), '^[A-HJKMNP-Z2-9]{8}$', 'from the 31-letter alphabet');
select is((select count(*)::int from public.invites where gym_id = pg_temp.gid('c1') and kind = 'coach_link' and membership_id is null and expires_at is null and used_at is null and revoked_at is null), 1, 'one unrevoked link, no member, no expiry');
select is((select code_hmac = private.hash_invite_code((select code from codes where k = 'c1a')) from public.invites where gym_id = pg_temp.gid('c1') and kind = 'coach_link'), true, 'only the HMAC is stored');
select is((select count(*)::int from public.invites where encode(code_hmac, 'hex') like '%' || lower((select code from codes where k = 'c1a')) || '%'), 0, 'and the code is not in the table');
select pg_temp.login(1);
select is((select (public.coach_link_status(pg_temp.gid('c1')))->>'has_link'), 'true', 'status says there is a link');
select is((select (public.coach_link_status(pg_temp.gid('c1')))->>'paused'), 'false', 'and it is not paused');
select is((select position((select code from codes where k = 'c1a') in public.coach_link_status(pg_temp.gid('c1'))::text)), 0, 'status never contains the code');
select is((select count(*)::int from public.invites), 0, 'the coach cannot read the invites table');
select is(public.create_coach_link(pg_temp.gid('c2'))->>'error', 'forbidden', 'another coach cannot create a link for this space');
select is(public.pause_coach_link(pg_temp.gid('c2'), true)->>'error', 'forbidden', 'nor pause it');
select is(public.coach_link_status(pg_temp.gid('c2'))->>'error', 'forbidden', 'nor read its status');
select is(public.create_coach_link(null)->>'error', 'forbidden', 'a null space is forbidden');
select is(public.create_coach_link(pg_temp.gid('c3'))->>'error', 'forbidden', 'a coach cannot make a link for a space they do not own');
reset role;
select pg_temp.login(2);
select is(public.create_coach_link(pg_temp.gid('c1'))->>'error', 'forbidden', 'coach 2 cannot create a link for coach 1');
select is(public.pause_coach_link(pg_temp.gid('c1'), true)->>'error', 'forbidden', 'coach 2 cannot pause coach 1''s link');
select is(public.coach_link_status(pg_temp.gid('c1'))->>'error', 'forbidden', 'coach 2 cannot read coach 1''s link status');
reset role;
select pg_temp.login(7);
select is(public.create_coach_link(pg_temp.gid('c1'))->>'error', 'forbidden', 'the captain of a gym cannot create a coach link');
reset role;
select pg_temp.login(6);
select is(public.create_coach_link('d9000000-0000-4000-8000-00000000000a')->>'error', 'forbidden', 'the owner of a normal gym cannot create a coach link in it');
select is(public.create_coach_link(pg_temp.gid('c1'))->>'error', 'forbidden', 'nor in a coach space');
reset role;
select pg_temp.login(1, true);
select is(public.create_coach_link(pg_temp.gid('c1'))->>'error', 'forbidden', 'a coach on an anonymous session cannot create a link');
select is(public.pause_coach_link(pg_temp.gid('c1'), true)->>'error', 'forbidden', 'nor pause');
select is(public.coach_link_status(pg_temp.gid('c1'))->>'error', 'forbidden', 'nor read the status');
reset role;
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.create_coach_link(pg_temp.gid('c1')) $$, '42501', null, 'anon cannot execute create_coach_link');
select throws_ok($$ select public.pause_coach_link(pg_temp.gid('c1'), true) $$, '42501', null, 'anon cannot execute pause_coach_link');
select throws_ok($$ select public.coach_link_status(pg_temp.gid('c1')) $$, '42501', null, 'anon cannot execute coach_link_status');
reset role;
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c1') and kind = 'coach_link_created'), 1, 'the creation is in the activity log');
select pg_temp.login(2);
select lives_ok($$ insert into codes select 'c2a', (public.create_coach_link(pg_temp.gid('c2'))->>'code') $$, 'coach 2 creates their own link');
reset role;
select pg_temp.login(1);
select lives_ok($$ insert into codes select 'c1b', (public.create_coach_link(pg_temp.gid('c1'))->>'code') $$, 'the coach rotates the link');
reset role;
select isnt((select code from codes where k = 'c1b'), (select code from codes where k = 'c1a'), 'the new code differs');
select is((select count(*)::int from public.invites where gym_id = pg_temp.gid('c1') and kind = 'coach_link' and revoked_at is null), 1, 'only one link is live');
select is((select count(*)::int from public.invites where gym_id = pg_temp.gid('c1') and kind = 'coach_link' and revoked_at is not null), 1, 'the old one is revoked');
select throws_ok($$ insert into public.invites (gym_id, kind, code_hmac) values ('d9000000-0000-4000-8000-00000000000a', 'coach_link', private.hash_invite_code('ABCDEFGH')) $$, '23514', null, 'a coach link needs a coach space');
select throws_ok($$ insert into public.invites (gym_id, kind, code_hmac, expires_at) values (pg_temp.gid('c1'), 'coach_link', private.hash_invite_code('ABCDEFGJ'), now() + interval '1 day') $$, '23514', null, 'a coach link has no expiry');
select throws_ok($$ insert into public.invites (gym_id, kind, code_hmac, membership_id) values (pg_temp.gid('c1'), 'coach_link', private.hash_invite_code('ABCDEFGK'), pg_temp.mid('c1', 1)) $$, '23514', null, 'a coach link has no membership');
select throws_ok($$ update public.invites set used_at = now(), bound_install_id = gen_random_uuid() where gym_id = pg_temp.gid('c1') and kind = 'coach_link' and revoked_at is null $$, '23514', null, 'a coach link is never marked used');
select pg_temp.login(1);
select is(public.pause_coach_link(pg_temp.gid('c1'), true)->>'ok', 'true', 'the coach pauses the link');
select is(public.coach_link_status(pg_temp.gid('c1'))->>'paused', 'true', 'status says paused');
select is(public.pause_coach_link(pg_temp.gid('c1'), null)->>'error', 'invalid', 'a null pause flag is refused');
reset role;
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(3, 'c1b')->>'reason', 'revoked', 'a paused link answers revoked');
reset role;
select pg_temp.login(1);
select is(public.pause_coach_link(pg_temp.gid('c1'), false)->>'ok', 'true', 'the coach resumes the link');
reset role;
select is((select details::text from public.gym_activity where gym_id = pg_temp.gid('c1') and kind = 'coach_link_paused' order by id limit 1), '{"paused": true}', 'the pause is logged with the flag only');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c1') and kind = 'coach_link_created'), 2, 'the rotation is logged too');

-- 5. Redeeming a coach link -----------------------------------------------------
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(3, 'c1a')->>'reason', 'revoked', 'the old (rotated) code is revoked');
select is(pg_temp.rdc(3, 'ABCDEFG')->>'reason', 'not_found', 'a 7-character code is not found');
select is(pg_temp.rdc(3, 'ABCDEFGHJ')->>'reason', 'not_found', 'a 9-character code is not found');
select is(pg_temp.rdc(3, 'ABCDEFGH')->>'reason', 'not_found', 'an unknown 8-character code is not found');
select is(pg_temp.rdc(3, '''; drop table x;--')->>'reason', 'not_found', 'an injection-like code is not found');
select is(pg_temp.rdc(3, repeat('A', 10000))->>'reason', 'not_found', 'a 10 KB code is not found');
select is(public.redeem_invite_core(null, 'ABCDEFGH', pg_temp.inst(3), 'x')->>'reason', 'invalid', 'a null user is invalid');
create temp table r_a as select pg_temp.rd(3, 'c1b') as r;
create temp table r_a2 as select pg_temp.rd(3, 'c1b') as r;
grant all on r_a, r_a2 to public;
reset role;
select is((select r->>'ok' from r_a), 'true', 'A opens the link');
select is((select r->>'requested' from r_a), 'true', 'and gets a request, not a membership');
select is((select (r ? 'gym') or (r ? 'membership_id') from r_a), false, 'the answer has no gym or membership');
select is((select r #>> '{coach,name}' from r_a), 'Coach One', 'it names the coach');
select is((select r #>> '{coach,id}' from r_a), pg_temp.gid('c1')::text, 'and carries the space id');
select is((select array_agg(k order by k) from r_a, jsonb_object_keys(r->'coach') k), array['brand_color', 'id', 'logo_path', 'logo_updated_at', 'name'], 'with the coach card fields only');
select is((select r->>'request_id' from r_a), (select r->>'request_id' from r_a2), 'opening it again returns the same request');
select is((select count(*)::int from public.coach_join_requests where person_id = pg_temp.pid(3)), 1, 'only one request exists');
select is((select (status = 'pending' and display_name = 'Ahmed A' and gym_id = pg_temp.gid('c1')) from public.coach_join_requests where person_id = pg_temp.pid(3)), true, 'it is pending, named after the person');
select is((select count(*)::int from public.memberships where gym_id = pg_temp.gid('c1') and person_id = pg_temp.pid(3)), 0, 'and no membership was created');
select is((select count(*)::int from public.invite_attempts where auth_user_id = pg_temp.uid(3) and ok), 2, 'both successes are recorded');
select is((select count(*)::int from public.invite_attempts where auth_user_id = pg_temp.uid(3) and not ok), 7, 'and the failures too');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(4, 'c1b')->>'ok', 'true', 'B opens the link (a person is created)');
select is(pg_temp.rd(5, 'c1b')->>'ok', 'true', 'C opens coach 1''s link');
select is(pg_temp.rd(5, 'c2a')->>'ok', 'true', 'and coach 2''s link');
reset role;
select is((select display_name from public.coach_join_requests where person_id = pg_temp.pid(4)), 'Client', 'a person with no name is called Client');
select is((select display_name from public.people where id = pg_temp.pid(4)), null, 'and the person row keeps a null name');

-- own requests, rename, cancel ---------------------------------------------------
select pg_temp.login(3, true);
select is((select count(*)::int from public.my_coach_join_requests()), 1, 'A sees their one request');
select is((select (coach_name = 'Coach One' and status = 'pending') from public.my_coach_join_requests()), true, 'with the coach name and status');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), '  Ahmed Ali  ')->>'ok', 'true', 'A renames their request');
select is(pg_temp.rname(pg_temp.rid('c1', 3)), 'Ahmed Ali', 'the name is trimmed');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), '')->>'error', 'bad_name', 'an empty name is refused');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), null)->>'error', 'bad_name', 'a null name is refused');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), repeat('x', 41))->>'error', 'bad_name', 'a 41-character name is refused');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), repeat('x', 10000))->>'error', 'bad_name', 'a 10 KB name is refused');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), 'Bad' || chr(7) || 'Name')->>'error', 'bad_name', 'a control character is refused');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), 'Tab' || chr(9) || 'Name')->>'error', 'bad_name', 'a tab is refused');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), 'Line' || chr(10) || 'Break')->>'error', 'bad_name', 'a line break is refused');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), 'Ahmed''; drop table x;--')->>'ok', 'true', 'an injection-like name is plain text');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), '💪 Ahmed')->>'ok', 'true', 'an emoji name is fine');
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), 'Ahmed Ali')->>'ok', 'true', 'and A settles on a name');
select is(public.set_coach_request_name(gen_random_uuid(), 'X')->>'error', 'not_found', 'an unknown request is not_found');
select is(public.cancel_coach_join_request(gen_random_uuid())->>'error', 'not_found', 'cancelling an unknown request is not_found');
reset role;
select pg_temp.login(4, true);
select is(public.set_coach_request_name(pg_temp.rid('c1', 3), 'Hijack')->>'error', 'not_found', 'B cannot rename A''s request');
select is(public.cancel_coach_join_request(pg_temp.rid('c1', 3))->>'error', 'not_found', 'B cannot cancel A''s request');
select is((select count(*)::int from public.my_coach_join_requests()), 1, 'B sees only their own request');
select is(public.set_coach_request_name(pg_temp.rid('c1', 4), 'Bassem')->>'ok', 'true', 'B names themselves');
reset role;
select pg_temp.login(5, true);
select is((select count(*)::int from public.my_coach_join_requests()), 2, 'C sees both requests');
select is(public.set_coach_request_name(pg_temp.rid('c1', 5), 'Carl')->>'ok', 'true', 'C names their request to coach 1');
select is(public.set_coach_request_name(pg_temp.rid('c2', 5), 'Carl')->>'ok', 'true', 'and to coach 2');
reset role;
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.my_coach_join_requests() $$, '42501', null, 'anon cannot execute my_coach_join_requests');
select throws_ok($$ select public.cancel_coach_join_request(gen_random_uuid()) $$, '42501', null, 'anon cannot execute cancel_coach_join_request');
select throws_ok($$ select public.set_coach_request_name(gen_random_uuid(), 'x') $$, '42501', null, 'anon cannot execute set_coach_request_name');
select throws_ok($$ select public.coach_join_requests_list(pg_temp.gid('c1')) $$, '42501', null, 'anon cannot execute coach_join_requests_list');
select throws_ok($$ select public.coach_join_request_decide(gen_random_uuid(), true) $$, '42501', null, 'anon cannot execute coach_join_request_decide');
reset role;

-- limits: too_many_requests (D) and requests_full (E) ----------------------------
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(8, 'c1b')->>'ok', 'true', 'D''s first request');
reset role;
select pg_temp.login(8, true);
select is(public.cancel_coach_join_request(pg_temp.rid('c1', 8))->>'ok', 'true', 'D cancels it');
select is(public.cancel_coach_join_request(pg_temp.rid('c1', 8))->>'error', 'already_decided', 'cancelling twice says already_decided');
reset role;
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(8, 'c1b')->>'ok', 'true', 'D''s second request');
reset role;
select pg_temp.login(8, true);
select is(public.cancel_coach_join_request(pg_temp.rid('c1', 8))->>'ok', 'true', 'D cancels again');
reset role;
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(8, 'c1b')->>'ok', 'true', 'D''s third request');
reset role;
select pg_temp.login(8, true);
select is(public.cancel_coach_join_request(pg_temp.rid('c1', 8))->>'ok', 'true', 'D cancels a third time');
reset role;
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(8, 'c1b')->>'reason', 'too_many_requests', 'the fourth request in a day is refused');
reset role;
select is((select count(*)::int from public.coach_join_requests where person_id = pg_temp.pid(8)), 3, 'only three requests exist');
select is((select count(*)::int from public.invite_attempts where auth_user_id = pg_temp.uid(8) and not ok), 1, 'the refusal is recorded as a failed attempt');

insert into auth.users (id, is_anonymous)
select ('a9000000-0000-4000-8000-' || lpad((100 + n)::text, 12, '0'))::uuid, true from generate_series(1, 50) n;
insert into public.people (id, auth_user_id, display_name)
select ('c9000000-0000-4000-8000-' || lpad((100 + n)::text, 12, '0'))::uuid,
       ('a9000000-0000-4000-8000-' || lpad((100 + n)::text, 12, '0'))::uuid, 'Fan ' || n from generate_series(1, 50) n;
insert into public.coach_join_requests (gym_id, person_id, display_name)
select pg_temp.gid('c3'), ('c9000000-0000-4000-8000-' || lpad((100 + n)::text, 12, '0'))::uuid, 'Fan ' || n from generate_series(1, 50) n;
insert into public.invites (gym_id, kind, code_hmac) values (pg_temp.gid('c3'), 'coach_link', private.hash_invite_code('PQRSTUVW'));
insert into codes values ('c3a', 'PQRSTUVW');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(9, 'c3a')->>'reason', 'requests_full', 'the 51st open request is refused');
reset role;
select is((select count(*)::int from public.coach_join_requests where gym_id = pg_temp.gid('c3')), 50, 'and was not stored');
select is((select count(*)::int from public.invite_attempts where auth_user_id = pg_temp.uid(9) and not ok), 1, 'it is recorded as a failed attempt');
update public.coach_join_requests set created_at = now() - interval '15 days' where id = (select id from public.coach_join_requests where gym_id = pg_temp.gid('c3') order by display_name limit 1);
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(9, 'c3a')->>'ok', 'true', 'once an old request expires there is room again');
reset role;
-- A 6-character join code still works --------------------------------------------
select pg_temp.login(6);
select lives_ok($$ insert into codes select 'join', (public.create_invite(public.add_trainee('d9000000-0000-4000-8000-00000000000a', 'Joiner'), 'join')->>'code') $$, 'the gym owner makes a 6-character join code');
reset role;
select is((select length(code) from codes where k = 'join'), 6, 'it has 6 characters');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(13, 'join')->>'ok', 'true', 'the 6-character code still joins');
select is(pg_temp.rd(13, 'join')->>'role', 'trainee', 'as a trainee of the gym');
select is(pg_temp.rdc(14, (select code from codes where k = 'join'))->>'reason', 'used', 'and cannot be reused');
reset role;

-- 6. Listing and deciding -----------------------------------------------------------
select pg_temp.login(1);
select is((select count(*)::int from public.coach_join_requests_list(pg_temp.gid('c1'))), 3, 'coach 1 lists three open requests');
select is((select array_agg(display_name order by display_name) from public.coach_join_requests_list(pg_temp.gid('c1'))), array['Ahmed Ali', 'Bassem', 'Carl'], 'with the names the clients gave');
reset role;
select pg_temp.login(2);
select is((select count(*)::int from public.coach_join_requests_list(pg_temp.gid('c2'))), 1, 'coach 2 lists only their own request');
select throws_ok($$ select * from public.coach_join_requests_list(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'coach 2 cannot list coach 1''s requests');
select is(public.coach_join_request_decide(pg_temp.rid('c1', 3), true)->>'error', 'not_found', 'coach 2 cannot decide coach 1''s request');
reset role;
select pg_temp.login(6);
select throws_ok($$ select * from public.coach_join_requests_list(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'a gym owner cannot list requests');
select is(public.coach_join_request_decide(pg_temp.rid('c1', 3), true)->>'error', 'not_found', 'a gym owner cannot decide');
reset role;
select pg_temp.login(7);
select throws_ok($$ select * from public.coach_join_requests_list(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'a captain cannot list requests');
reset role;
select pg_temp.login(1, true);
select throws_ok($$ select * from public.coach_join_requests_list(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'a coach on an anonymous session cannot list');
select is(public.coach_join_request_decide(pg_temp.rid('c1', 3), true)->>'error', 'not_found', 'nor decide');
reset role;
select pg_temp.login(3, true);
select is(public.coach_join_request_decide(pg_temp.rid('c1', 3), true)->>'error', 'not_found', 'the requester cannot accept their own request');
select throws_ok($$ select * from public.coach_join_requests_list(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'nor list');
reset role;
select pg_temp.login(1);
select is(public.coach_join_request_decide(pg_temp.rid('c1', 3), null)->>'error', 'invalid', 'a null answer is refused');
select is(public.coach_join_request_decide(gen_random_uuid(), true)->>'error', 'not_found', 'an unknown request is not_found');
select is(public.coach_join_request_decide(null, true)->>'error', 'not_found', 'a null request is not_found');
reset role;
update public.coach_spaces set max_clients = 1 where gym_id = pg_temp.gid('c1');
select pg_temp.login(1);
select is(public.coach_join_request_decide(pg_temp.rid('c1', 3), true)->>'ok', 'true', 'the coach accepts A');
select is(public.coach_join_request_decide(pg_temp.rid('c1', 4), true)->>'error', 'client_limit', 'the client limit refuses B');
reset role;
select is((select status from public.coach_join_requests where id = pg_temp.rid('c1', 4)), 'pending', 'and B''s request stays pending');
update public.coach_spaces set max_clients = 30 where gym_id = pg_temp.gid('c1');
select pg_temp.login(1);
select is(public.coach_join_request_decide(pg_temp.rid('c1', 4), true)->>'ok', 'true', 'with room again the coach accepts B');
select is(public.coach_join_request_decide(pg_temp.rid('c1', 5), true)->>'ok', 'true', 'and C');
select is(public.coach_join_request_decide(pg_temp.rid('c1', 3), true)->>'error', 'already_decided', 'accepting twice says already_decided');
select is(public.coach_join_request_decide(pg_temp.rid('c1', 3), false)->>'error', 'already_decided', 'declining an accepted request too');
reset role;
select is((select (role = 'trainee' and status = 'active' and can_edit_targets and not can_edit_plan and not can_build_own_plan and created_by = pg_temp.pid(1) and joined_at is not null and display_name = 'Ahmed Ali' and share_solo_since is null) from public.memberships where id = pg_temp.mid('c1', 3)), true, 'A is an active trainee with the default flags');
select is((select (status = 'accepted' and membership_id = pg_temp.mid('c1', 3) and decided_at is not null) from public.coach_join_requests where person_id = pg_temp.pid(3) and gym_id = pg_temp.gid('c1')), true, 'the request is accepted and points at the membership');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c1') and kind = 'member_added'), 0, 'member_added is suppressed');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c1') and kind = 'client_request_accepted' and target_membership_id = pg_temp.mid('c1', 3) and details = '{}'::jsonb and actor_role = 'owner'), 1, 'one client_request_accepted row, with the membership as target');
select is((select count(*)::int from public.coach_join_requests where gym_id = pg_temp.gid('c1') and status = 'pending'), 0, 'no request is left open');
-- decline
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(14, 'c1b')->>'ok', 'true', 'F opens the link');
reset role;
select pg_temp.login(1);
select is(public.coach_join_request_decide(pg_temp.rid('c1', 14), false)->>'ok', 'true', 'the coach declines F');
select is(public.coach_join_request_decide(pg_temp.rid('c1', 14), true)->>'error', 'already_decided', 'and cannot then accept');
reset role;
select is((select status from public.coach_join_requests where person_id = pg_temp.pid(14)), 'declined', 'the request is declined');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c1') and kind = 'client_request_declined' and target_membership_id is null and details = '{}'::jsonb), 1, 'one client_request_declined row, no target');
select is((select count(*)::int from public.memberships where person_id = pg_temp.pid(14)), 0, 'F did not become a member');
-- active member opens the link again: conflict
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(3, 'c1b')->>'reason', 'conflict', 'an active member opening the link gets conflict');
reset role;
-- a stale pending request for an active member: already_member
insert into public.coach_join_requests (id, gym_id, person_id, display_name) values ('f9000000-0000-4000-8000-000000000001', pg_temp.gid('c1'), pg_temp.pid(3), 'Ahmed Again');
select pg_temp.login(1);
select is(public.coach_join_request_decide('f9000000-0000-4000-8000-000000000001', true)->>'error', 'already_member', 'a request from an active member says already_member');
reset role;
select is((select status from public.coach_join_requests where id = 'f9000000-0000-4000-8000-000000000001'), 'cancelled', 'and is closed as cancelled');
-- expiry after 14 days
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(15, 'c1b')->>'ok', 'true', 'person 15 opens the link');
reset role;
update public.coach_join_requests set created_at = now() - interval '15 days' where person_id = pg_temp.pid(15);
select pg_temp.login(15, true);
select is((select status from public.my_coach_join_requests()), 'expired', 'the requester sees it as expired');
reset role;
select pg_temp.login(1);
select is((select count(*)::int from public.coach_join_requests_list(pg_temp.gid('c1')) where display_name = 'Client'), 0, 'the coach''s list no longer shows it');
reset role;
select is((select status from public.coach_join_requests where person_id = pg_temp.pid(15)), 'expired', 'it is stored as expired');
select pg_temp.login(1);
select is(public.coach_join_request_decide(pg_temp.rid('c1', 15), true)->>'error', 'already_decided', 'an expired request cannot be accepted');
reset role;
select pg_temp.login(15, true);
select is(public.cancel_coach_join_request(pg_temp.rid('c1', 15))->>'error', 'already_decided', 'nor cancelled');
select is(public.set_coach_request_name(pg_temp.rid('c1', 15), 'Late')->>'error', 'already_decided', 'nor renamed');
reset role;
-- purge
insert into public.coach_join_requests (gym_id, person_id, display_name, status, created_at, decided_at)
values (pg_temp.gid('c1'), pg_temp.pid(15), 'Old decided', 'declined', now() - interval '200 days', now() - interval '100 days'),
       (pg_temp.gid('c1'), pg_temp.pid(14), 'Recent decided', 'declined', now() - interval '200 days', now() - interval '10 days');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(public.purge_coach_requests()->>'deleted', '1', 'the purge deletes only decisions older than 90 days');
reset role;
select is((select count(*)::int from public.coach_join_requests where display_name = 'Recent decided'), 1, 'a recent decision stays');
select is((select count(*)::int from public.coach_join_requests where display_name = 'Old decided'), 0, 'an old one goes');
select is((select count(*)::int from public.coach_join_requests where gym_id = pg_temp.gid('c3') and status = 'expired'), 1, 'the purge expires old open requests everywhere');

-- 7. Sessions: isolation, solo sharing, the current stay ----------------------------
-- memberships: A, B, C in coach 1; C also in coach 2 (accepted below)
select pg_temp.login(2);
select is(public.coach_join_request_decide(pg_temp.rid('c2', 5), true)->>'ok', 'true', 'coach 2 accepts C');
reset role;
insert into public.workout_sessions (client_id, person_id, gym_id, membership_id, day_id, finished_at, sets) values
  ('a-old',   pg_temp.pid(3), pg_temp.gid('c1'), pg_temp.mid('c1', 3), 'd1', now() - interval '3 days', '[{"exercise":"bench","reps":5,"weight":50}]'),
  ('a-stay',  pg_temp.pid(3), pg_temp.gid('c1'), pg_temp.mid('c1', 3), 'd1', now() + interval '1 hour', '[{"exercise":"bench","reps":5,"weight":55}]'),
  ('a-gym',   pg_temp.pid(3), 'd9000000-0000-4000-8000-00000000000a', 'e9000000-0000-4000-8000-000000000003', 'd1', now() + interval '1 hour', '[{"exercise":"squat","reps":5,"weight":80}]'),
  ('b-stay',  pg_temp.pid(4), pg_temp.gid('c1'), pg_temp.mid('c1', 4), 'd1', now() + interval '1 hour', '[{"exercise":"bench","reps":8,"weight":40}]'),
  ('c-c1',    pg_temp.pid(5), pg_temp.gid('c1'), pg_temp.mid('c1', 5), 'd1', now() + interval '1 hour', '[{"exercise":"bench","reps":8,"weight":30}]'),
  ('c-c2',    pg_temp.pid(5), pg_temp.gid('c2'), pg_temp.mid('c2', 5), 'd1', now() + interval '1 hour', '[{"exercise":"row","reps":8,"weight":30}]'),
  ('a-solo-old', pg_temp.pid(3), null, null, 'd1', now() - interval '1 day', '[{"exercise":"curl","reps":10,"weight":10}]'),
  ('a-solo-new', pg_temp.pid(3), null, null, 'd1', now() + interval '2 hours', '[{"exercise":"curl","reps":10,"weight":12}]');
select pg_temp.login(1);
select is((select array_agg(client_id order by client_id) from public.workout_sessions), array['a-stay', 'b-stay', 'c-c1'], 'coach 1 reads the current stay of their clients, nothing else');
select is((select count(*)::int from public.workout_sessions where client_id = 'a-old'), 0, 'a session finished before the client joined is not readable');
select is((select count(*)::int from public.workout_sessions where client_id in ('a-gym', 'c-c2', 'a-solo-old', 'a-solo-new')), 0, 'neither gym sessions, coach 2''s sessions nor solo ones (sharing is off)');
reset role;
select pg_temp.login(2);
select is((select array_agg(client_id order by client_id) from public.workout_sessions), array['c-c2'], 'coach 2 reads only C''s sessions in their own space');
reset role;
select pg_temp.login(7);
select is((select array_agg(client_id order by client_id) from public.workout_sessions), array['a-gym'], 'the captain of G reads exactly A''s gym session as before');
reset role;
select pg_temp.login(6);
select is((select array_agg(client_id order by client_id) from public.workout_sessions), array['a-gym'], 'and so does the owner of G');
reset role;
select pg_temp.login(3, true);
select is((select count(*)::int from public.workout_sessions), 5, 'A reads all their own sessions (coaching, gym and solo)');
reset role;
select pg_temp.login(4, true);
select is((select array_agg(client_id order by client_id) from public.workout_sessions), array['b-stay'], 'B reads only their own');
reset role;
-- sharing
select pg_temp.login(4, true);
select is(public.set_coach_sharing(pg_temp.mid('c1', 3), true)->>'error', 'not_found', 'B cannot switch A''s sharing');
reset role;
select pg_temp.login(1);
select is(public.set_coach_sharing(pg_temp.mid('c1', 3), true)->>'error', 'not_found', 'the coach cannot switch it either');
reset role;
select pg_temp.login(7);
select is(public.set_coach_sharing(pg_temp.mid('c1', 3), true)->>'error', 'not_found', 'nor can the captain of G');
reset role;
select pg_temp.login(3, true);
select is(public.set_coach_sharing('e9000000-0000-4000-8000-000000000003', true)->>'error', 'not_coach', 'sharing is refused on a gym membership');
select is(public.set_coach_sharing(pg_temp.mid('c1', 3), null)->>'error', 'invalid', 'a null switch is refused');
select is(public.set_coach_sharing(gen_random_uuid(), true)->>'error', 'not_found', 'an unknown membership is not_found');
select is(public.set_coach_sharing(pg_temp.mid('c1', 3), true)->>'ok', 'true', 'A turns sharing on');
select is((select share_solo_since is not null from public.memberships where id = pg_temp.mid('c1', 3)), true, 'A can read the switch');
select throws_ok($$ update public.memberships set share_solo_since = null where id = pg_temp.mid('c1', 3) $$, '42501', null, 'but cannot write it directly');
reset role;
select pg_temp.login(1);
select is((select array_agg(client_id order by client_id) from public.workout_sessions), array['a-solo-new', 'a-stay', 'b-stay', 'c-c1'], 'the coach now also reads A''s solo sessions finished after the switch');
select is((select count(*)::int from public.workout_sessions where client_id = 'a-solo-old'), 0, 'but not the older ones');
reset role;
select pg_temp.login(2);
select is((select array_agg(client_id order by client_id) from public.workout_sessions), array['c-c2'], 'coach 2 still sees none of it');
reset role;
select pg_temp.login(6);
select is((select array_agg(client_id order by client_id) from public.workout_sessions), array['a-gym'], 'nor does the owner of G');
reset role;
select pg_temp.login(7);
select is((select count(*)::int from public.workout_sessions where gym_id is null), 0, 'nor does the captain of G (no solo rows at all)');
reset role;
select pg_temp.login(1);
select is((select (shares_solo and last_workout_at = (select max(finished_at) from public.workout_sessions where client_id = 'a-solo-new')) from public.coach_clients(pg_temp.gid('c1')) where membership_id = pg_temp.mid('c1', 3)), true, 'coach_clients shows sharing and the newest workout');
reset role;
select pg_temp.login(3, true);
select is(public.set_coach_sharing(pg_temp.mid('c1', 3), false)->>'ok', 'true', 'A turns sharing off');
reset role;
select pg_temp.login(1);
select is((select count(*)::int from public.workout_sessions where gym_id is null), 0, 'the coach reads no solo session again');
reset role;
select is((select share_solo_since from public.memberships where id = pg_temp.mid('c1', 3)), null, 'the switch is null');
select throws_ok($$ update public.memberships set share_solo_since = now() where id = 'e9000000-0000-4000-8000-000000000003' $$, '22023', 'coach_client_only', 'a gym membership cannot hold the switch');
select throws_ok($$ update public.memberships set share_solo_since = now() where id = pg_temp.mid('c1', 1) $$, '22023', 'coach_client_only', 'nor the coach''s own row');
select pg_temp.login(3, true);
select is(public.set_coach_sharing(pg_temp.mid('c1', 3), true)->>'ok', 'true', 'A turns it on again for the next steps');
reset role;

-- 8. The contact phone ----------------------------------------------------------------
select pg_temp.login(1);
select is(public.set_client_phone(pg_temp.mid('c1', 4), ' ٠١٠ ٠٠٠-١٢٣ (٤٥٦) ')->>'ok', 'true', 'the coach saves a phone with Arabic digits');
select is((select contact_phone from public.coach_clients(pg_temp.gid('c1')) where membership_id = pg_temp.mid('c1', 4)), '010000123456', 'it is stored as plain digits');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '+20 (100) 000-0000')->>'ok', 'true', 'a + number with spaces and brackets');
select is((select contact_phone from public.coach_clients(pg_temp.gid('c1')) where membership_id = pg_temp.mid('c1', 4)), '+201000000000', 'is cleaned');
select is(public.set_client_phone(pg_temp.mid('c1', 5), '۰۱۰۰۰۱۲۳۴۵۶')->>'ok', 'true', 'Persian digits too');
select is((select contact_phone from public.coach_clients(pg_temp.gid('c1')) where membership_id = pg_temp.mid('c1', 5)), '01000123456', 'and are converted');
select is(public.set_client_phone(pg_temp.mid('c1', 3), '01000123456')->>'ok', 'true', 'A gets a phone too (for the return test)');
select is(public.set_client_phone(pg_temp.mid('c1', 4), 'abc')->>'error', 'bad_phone', 'letters are refused');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '12345')->>'error', 'bad_phone', 'five digits are refused');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '٠١٢٣٤')->>'error', 'bad_phone', 'five Arabic digits too');
select is(public.set_client_phone(pg_temp.mid('c1', 4), repeat('1', 20))->>'error', 'bad_phone', 'twenty digits are refused');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '++201000000000')->>'error', 'bad_phone', 'two plus signs are refused');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '+')->>'error', 'bad_phone', 'a lone plus is refused');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '0100000000''; drop table x;--')->>'error', 'bad_phone', 'an injection-like string is refused');
select is(public.set_client_phone(pg_temp.mid('c1', 4), 'tel:01000000000')->>'error', 'bad_phone', 'a tel: link is refused');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '0100000' || chr(7) || '000')->>'error', 'bad_phone', 'a control character is refused');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '💪0100000000')->>'error', 'bad_phone', 'an emoji is refused');
select is(public.set_client_phone(pg_temp.mid('c1', 4), repeat('1', 10000))->>'error', 'bad_phone', 'a 10 KB string is refused');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '0100 0000 000 ext')->>'error', 'bad_phone', 'trailing text is refused');
select is((select contact_phone from public.coach_clients(pg_temp.gid('c1')) where membership_id = pg_temp.mid('c1', 4)), '+201000000000', 'refused calls changed nothing');
select is(public.set_client_phone(pg_temp.mid('c1', 5), '  ')->>'ok', 'true', 'blank clears the phone');
select is(public.set_client_phone(pg_temp.mid('c1', 5), null)->>'ok', 'true', 'null clears too');
select is((select contact_phone from public.coach_clients(pg_temp.gid('c1')) where membership_id = pg_temp.mid('c1', 5)), null, 'it is empty');
select is(public.set_client_phone(gen_random_uuid(), '01000123456')->>'error', 'not_found', 'an unknown membership is not_found');
select is(public.set_client_phone(pg_temp.mid('c1', 1), '01000123456')->>'error', 'not_found', 'the coach''s own row is not a client');
select is((select count(*)::int from public.coach_clients(pg_temp.gid('c1'))), 3, 'coach_clients lists the three active clients');
select is((select array_agg(has_plan) from public.coach_clients(pg_temp.gid('c1'))), array[false, false, false], 'none has a plan yet');
reset role;
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c1') and kind = 'client_phone_set'), 6, 'each saved or cleared phone is logged');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c1') and kind = 'client_phone_set' and details = '{}'::jsonb and details::text !~ '[0-9]{6}'), 6, 'with no details and never the number');
select is((select count(*)::int from public.gym_activity where details::text ~ '0100|\+20'), 0, 'no number is anywhere in the activity log');
select pg_temp.login(2);
select is(public.set_client_phone(pg_temp.mid('c1', 4), '01000123456')->>'error', 'not_found', 'coach 2 cannot set a phone');
select throws_ok($$ select * from public.coach_clients(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'coach 2 cannot list coach 1''s clients');
select is((select count(*)::int from public.memberships where gym_id = pg_temp.gid('c1')), 0, 'coach 2 sees none of coach 1''s memberships');
select throws_ok($$ select contact_phone from public.memberships $$, '42501', null, 'coach 2 cannot select contact_phone');
reset role;
select pg_temp.login(1);
select throws_ok($$ select contact_phone from public.memberships $$, '42501', null, 'not even the coach can select contact_phone directly');
select throws_ok($$ select * from public.memberships $$, '42501', null, 'nor select *');
select throws_ok($$ update public.memberships set contact_phone = '01000123456' where id = pg_temp.mid('c1', 4) $$, '42501', null, 'nor write it');
select throws_ok($$ insert into public.memberships (gym_id, display_name, role, contact_phone) values (pg_temp.gid('c1'), 'X', 'trainee', '01000123456') $$, '42501', null, 'nor insert it');
reset role;
select pg_temp.login(3, true);
select throws_ok($$ select contact_phone from public.memberships $$, '42501', null, 'client A cannot select contact_phone');
select throws_ok($$ select * from public.coach_clients(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'client A cannot list clients');
reset role;
select pg_temp.login(4, true);
select throws_ok($$ select contact_phone from public.memberships $$, '42501', null, 'client B cannot select contact_phone');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '01000123456')->>'error', 'not_found', 'client B cannot set their own phone');
reset role;
select pg_temp.login(6);
select throws_ok($$ select contact_phone from public.memberships $$, '42501', null, 'the owner of G cannot select contact_phone');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '01000123456')->>'error', 'not_found', 'nor set a coach client''s phone');
select throws_ok($$ select * from public.coach_clients(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'nor list coach clients');
reset role;
select pg_temp.login(7);
select throws_ok($$ select contact_phone from public.memberships $$, '42501', null, 'the captain of G cannot select contact_phone');
select throws_ok($$ select * from public.coach_clients(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'nor list coach clients');
reset role;
select pg_temp.login(1, true);
select throws_ok($$ select * from public.coach_clients(pg_temp.gid('c1')) $$, '42501', 'forbidden', 'the coach on an anonymous session cannot list clients');
select is(public.set_client_phone(pg_temp.mid('c1', 4), '01000123456')->>'error', 'not_found', 'nor set a phone');
reset role;
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.set_client_phone(gen_random_uuid(), '1') $$, '42501', null, 'anon cannot execute set_client_phone');
select throws_ok($$ select public.set_coach_sharing(gen_random_uuid(), true) $$, '42501', null, 'anon cannot execute set_coach_sharing');
select throws_ok($$ select * from public.coach_clients(gen_random_uuid()) $$, '42501', null, 'anon cannot execute coach_clients');
select throws_ok($$ select public.close_coaching(gen_random_uuid()) $$, '42501', null, 'anon cannot execute close_coaching');
reset role;
select throws_ok($$ update public.memberships set contact_phone = '01000123456' where id = 'e9000000-0000-4000-8000-000000000003' $$, '22023', 'coach_client_only', 'a gym trainee cannot hold a contact phone');
select throws_ok($$ update public.memberships set contact_phone = '01000123456' where id = pg_temp.mid('c1', 1) $$, '22023', 'coach_client_only', 'nor the coach''s own row');
select throws_ok($$ update public.memberships set contact_phone = 'abc' where id = pg_temp.mid('c1', 4) $$, '23514', null, 'the column has its own format check');

-- 9. Leaving and coming back (the current stay) -----------------------------------------
select pg_temp.login(3, true);
select lives_ok($$ select public.leave_gym(pg_temp.mid('c1', 3)) $$, 'A leaves coach 1');
reset role;
select pg_temp.login(1);
select is((select count(*)::int from public.workout_sessions where person_id = pg_temp.pid(3)), 0, 'the coach reads none of A''s workouts once A has left');
select is((select count(*)::int from public.coach_clients(pg_temp.gid('c1'))), 2, 'and A is no longer a listed client');
reset role;
select pg_temp.login(3, true);
select is((select count(*)::int from public.workout_sessions), 5, 'A still reads all their own sessions (history stays readable)');
select is(public.set_coach_sharing(pg_temp.mid('c1', 3), true)->>'error', 'not_found', 'an ended member cannot switch sharing');
reset role;
update public.workout_sessions set finished_at = finished_at - interval '2 days' where membership_id = pg_temp.mid('c1', 3);
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(3, 'c1b')->>'ok', 'true', 'A opens the link again');
reset role;
select pg_temp.login(1);
select is(public.coach_join_request_decide(pg_temp.rid('c1', 3), true)->>'membership_id', pg_temp.mid('c1', 3)::text, 'accepting re-activates the same membership');
reset role;
select is((select (status = 'active' and ended_at is null and ended_by is null and share_solo_since is null and contact_phone is null and can_edit_targets and not can_edit_plan and not can_build_own_plan and display_name = 'Ahmed A' and joined_at is not null) from public.memberships where id = pg_temp.mid('c1', 3)), true, 'with sharing off, no phone, default flags and a fresh stay');
select is((select count(*)::int from public.memberships where gym_id = pg_temp.gid('c1') and person_id = pg_temp.pid(3)), 1, 'there is still one membership row');
insert into public.workout_sessions (client_id, person_id, gym_id, membership_id, day_id, finished_at, sets)
values ('a-new-stay', pg_temp.pid(3), pg_temp.gid('c1'), pg_temp.mid('c1', 3), 'd1', now() + interval '3 hours', '[{"exercise":"bench","reps":5,"weight":60}]');
select pg_temp.login(1);
select is((select array_agg(client_id order by client_id) from public.workout_sessions where person_id = pg_temp.pid(3)), array['a-new-stay'], 'the coach reads only what was finished in the new stay');
reset role;
select pg_temp.login(3, true);
select is((select count(*)::int from public.workout_sessions), 6, 'A reads everything they ever logged');
reset role;

-- 10. Plans, close_coaching, account deletion ---------------------------------------------
insert into public.plans (membership_id, body) values
  (pg_temp.mid('c1', 3), '{"x":"coach-A"}'), (pg_temp.mid('c1', 4), '{"x":"coach-B"}');
insert into public.personal_plans (person_id, body) values (pg_temp.pid(3), '{"x":"own-A"}');
select pg_temp.login(1);
select is((select array_agg(has_plan order by display_name) from public.coach_clients(pg_temp.gid('c1'))), array[true, true, false], 'has_plan follows the coach''s plans');
reset role;
select is(public.account_deletion_blockers(pg_temp.uid(1))->>'blocked', 'true', 'before closing, the coach''s account deletion is blocked');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(16, 'c1b')->>'ok', 'true', 'a request is open when the coach closes');
reset role;
select pg_temp.login(2);
select is(public.close_coaching(pg_temp.gid('c1'))->>'error', 'forbidden', 'coach 2 cannot close coach 1''s coaching');
reset role;
select pg_temp.login(6);
select is(public.close_coaching(pg_temp.gid('c1'))->>'error', 'forbidden', 'a gym owner cannot');
select is(public.close_coaching('d9000000-0000-4000-8000-00000000000a')->>'error', 'forbidden', 'nobody can close a normal gym this way');
reset role;
select pg_temp.login(1, true);
select is(public.close_coaching(pg_temp.gid('c1'))->>'error', 'forbidden', 'a coach on an anonymous session cannot');
reset role;
select is((select count(*)::int from public.memberships where gym_id = pg_temp.gid('c1') and status = 'active'), 4, 'nothing changed yet (coach and three clients)');
select pg_temp.login(1);
select is(public.close_coaching(pg_temp.gid('c1'))::text, '{"ok": true, "ended": 3}', 'the coach closes: three clients ended');
select is(public.close_coaching(pg_temp.gid('c1'))::text, '{"ok": true, "ended": 0}', 'closing again ends nobody');
select is(public.coach_link_status(pg_temp.gid('c1'))->>'has_link', 'false', 'the link is revoked');
select is(public.coach_link_status(pg_temp.gid('c1'))->>'paused', 'true', 'and paused');
select is((select count(*)::int from public.coach_join_requests_list(pg_temp.gid('c1'))), 0, 'no request is open');
reset role;
select is((select count(*)::int from public.memberships where gym_id = pg_temp.gid('c1') and role = 'trainee' and status = 'ended' and ended_by = pg_temp.pid(1) and ended_at is not null), 3, 'every client is ended by the coach');
select is((select status from public.memberships where id = pg_temp.mid('c1', 1)), 'active', 'the coach stays the owner');
select is((select status from public.coach_join_requests where person_id = pg_temp.pid(16)), 'cancelled', 'the open request is cancelled');
select is((select body::text from public.personal_plans where person_id = pg_temp.pid(4)), '{"x": "coach-B"}', 'B had no personal plan: the coach''s plan is copied');
select is((select body::text from public.personal_plans where person_id = pg_temp.pid(3)), '{"x": "own-A"}', 'A had one: it is kept');
select is((select count(*)::int from public.personal_plans where person_id = pg_temp.pid(5)), 0, 'C had no coach plan: nothing is copied');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c1') and kind = 'coaching_closed' and details = '{"ended": 3}'::jsonb), 1, 'one coaching_closed row, with the count');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gid('c1') and kind = 'member_ended'), 0, 'member_ended rows are suppressed');
set local role service_role;
set local request.jwt.claims = '{"role":"service_role"}';
select is(pg_temp.rd(16, 'c1b')->>'reason', 'revoked', 'the old link no longer works');
reset role;
select is(public.account_deletion_blockers(pg_temp.uid(1))->>'blocked', 'false', 'afterwards the coach can delete their account');
select pg_temp.login(1);
select is((select count(*)::int from public.workout_sessions), 0, 'the coach reads no client workout after closing');
reset role;
select pg_temp.login(3, true);
select is((select count(*)::int from public.workout_sessions), 6, 'and the clients keep theirs');
reset role;

-- 11. Real-time -----------------------------------------------------------------------------
select pg_temp.login(2);
select is((select public.realtime_can_listen('gym:' || pg_temp.gid('c1')::text)), false, 'coach 2 cannot listen to coach 1''s gym topic');
select is((select public.realtime_can_listen('gym:' || pg_temp.gid('c2')::text)), true, 'coach 2 listens to their own');
reset role;
select pg_temp.login(3, true);
select is((select public.realtime_can_listen('gym:' || pg_temp.gid('c1')::text)), false, 'a client cannot listen to the coach''s gym topic');
reset role;
select pg_temp.login(1);
select is((select public.realtime_can_listen('gym:' || pg_temp.gid('c1')::text)), true, 'the coach listens to their gym topic');
reset role;
select set_config('azm.rt.k' || md5('gym:' || pg_temp.gid('c2')::text || ':requests'), '', true);
select set_config('azm.rt.k' || md5('person:' || pg_temp.pid(8)::text || ':requests'), '', true);
create temp table rt0 as select
  (select count(*) from realtime.messages where topic = 'gym:' || pg_temp.gid('c2')::text and payload = '{"kind": "requests"}'::jsonb) as g,
  (select count(*) from realtime.messages where topic = 'person:' || pg_temp.pid(8)::text and payload = '{"kind": "requests"}'::jsonb) as p;
select lives_ok($$ insert into public.coach_join_requests (gym_id, person_id, display_name) values (pg_temp.gid('c2'), pg_temp.pid(8), 'Signal') $$, 'a request is inserted');
select is((select count(*)::int from realtime.messages where topic = 'gym:' || pg_temp.gid('c2')::text and payload = '{"kind": "requests"}'::jsonb), (select g + 1 from rt0)::int, 'the coach''s gym topic got one more requests signal, with only the kind');
select is((select count(*)::int from realtime.messages where topic = 'person:' || pg_temp.pid(8)::text and payload = '{"kind": "requests"}'::jsonb), (select p + 1 from rt0)::int, 'the requester''s person topic too');
select has_trigger('public', 'coach_join_requests', 'rt_coach_join_requests', 'the signal trigger exists');

-- Pending trainees are listed; the daily link limit ---------------------------------------------
select pg_temp.login(2);
select lives_ok($$ select public.add_trainee(pg_temp.gid('c2'), 'Pending Pat') $$, 'a coach can still add a client by name');
select is((select array_agg(status order by status) from public.coach_clients(pg_temp.gid('c2'))), array['active', 'pending'], 'coach_clients lists active and pending clients');
select is((select (joined_at is null and last_workout_at is null and not shares_solo and not has_plan) from public.coach_clients(pg_temp.gid('c2')) where status = 'pending'), true, 'a pending client has no stay, workout or plan');
select is((select last_workout_at is not null from public.coach_clients(pg_temp.gid('c2')) where status = 'active'), true, 'an active one shows the newest workout');
select lives_ok($$ select public.create_coach_link(pg_temp.gid('c2')) from generate_series(1, 9) $$, 'coach 2 makes nine more links (ten today)');
select is(public.create_coach_link(pg_temp.gid('c2'))->>'error', 'rate_limited', 'the eleventh link of the day is refused');
select is(public.coach_link_status(pg_temp.gid('c2'))->>'has_link', 'true', 'the last link stays live');
reset role;
select is((select count(*)::int from public.invites where gym_id = pg_temp.gid('c2') and kind = 'coach_link' and revoked_at is null), 1, 'and only one link is live');

-- 12. Everything callable is closed to anon ------------------------------------------------
select is((select count(*)::int from unnest(array[
  'public.admin_create_coach_space(text,text)', 'public.admin_resend_coach_invite(uuid)',
  'public.create_coach_link(uuid)', 'public.pause_coach_link(uuid,boolean)', 'public.coach_link_status(uuid)',
  'public.coach_join_requests_list(uuid)', 'public.coach_join_request_decide(uuid,boolean)',
  'public.my_coach_join_requests()', 'public.cancel_coach_join_request(uuid)',
  'public.set_coach_request_name(uuid,text)', 'public.set_client_phone(uuid,text)',
  'public.set_coach_sharing(uuid,boolean)', 'public.coach_clients(uuid)', 'public.close_coaching(uuid)',
  'public.purge_coach_requests()', 'public.my_captain_invites()', 'public.answer_captain_invite(uuid,boolean)'
]) f where has_function_privilege('anon', f::regprocedure, 'execute')), 0, 'anon can execute none of the new or changed functions');
select is((select count(*)::int from unnest(array[
  'public.admin_create_coach_space(text,text)', 'public.admin_resend_coach_invite(uuid)', 'public.purge_coach_requests()'
]) f where has_function_privilege('authenticated', f::regprocedure, 'execute')), 0, 'authenticated can execute none of the admin ones');
select is((select count(*)::int from unnest(array[
  'public.admin_create_coach_space(text,text)', 'public.admin_resend_coach_invite(uuid)', 'public.purge_coach_requests()'
]) f where has_function_privilege('service_role', f::regprocedure, 'execute')), 3, 'only service_role can');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname in ('admin_create_coach_space', 'admin_resend_coach_invite', 'create_coach_link', 'pause_coach_link', 'coach_link_status', 'coach_join_requests_list', 'coach_join_request_decide', 'my_coach_join_requests', 'cancel_coach_join_request', 'set_coach_request_name', 'set_client_phone', 'set_coach_sharing', 'coach_clients', 'close_coaching', 'purge_coach_requests', 'my_captain_invites', 'answer_captain_invite', 'leave_gym', 'create_invite', 'invite_captain')
    and (not p.prosecdef or p.proconfig is distinct from array['search_path=""'])), 0, 'every one is security definer with an empty search_path');

select * from finish();
rollback;
