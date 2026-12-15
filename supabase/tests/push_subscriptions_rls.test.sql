-- Tests for Azm Desk W7 (pgTAP, migration 0043): push_subscriptions, push_subscribe,
-- push_unsubscribe, push_claim, push_result and gym_alerts.pushed_at.
-- Run: supabase test db   (docs/designs/gym_desk.md §6.15, "W7 decisions (Web Push)")
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: owner (01), captain with desk_reports (02), captain with the four training
--           permissions only (03), trainee (04), captain whose desk_reports is taken away later (06),
--           owner whose membership has ended (07)
--   gym G2: owner (05)
insert into auth.users (id, email, is_anonymous) values
  ('a0000000-0000-4000-8000-000000000001', 'push-owner@example.test', false),
  ('a0000000-0000-4000-8000-000000000002', 'push-captain@example.test', false),
  ('a0000000-0000-4000-8000-000000000003', 'push-captain-plain@example.test', false),
  ('a0000000-0000-4000-8000-000000000004', 'push-trainee@example.test', false),
  ('a0000000-0000-4000-8000-000000000005', 'push-other-owner@example.test', false),
  ('a0000000-0000-4000-8000-000000000006', 'push-captain-lost@example.test', false),
  ('a0000000-0000-4000-8000-000000000007', 'push-ended@example.test', false);

insert into public.gyms (id, name, is_demo) values
  ('d0000000-0000-4000-8000-000000000001', 'Push Gym One', false),
  ('d0000000-0000-4000-8000-000000000002', 'Push Gym Two', false);

insert into public.people (id, auth_user_id, display_name)
select ('c0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('a0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Person ' || n
  from generate_series(1, 7) as n;

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001', 'Owner', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000002', 'Captain Reports', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000003', 'Captain Plain', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000004', 'Trainee', 'trainee', 'active', now()),
  ('e0000000-0000-4000-8000-000000000005', 'd0000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000005', 'Other owner', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000006', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000006', 'Captain Lost', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000007', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000007', 'Ended owner', 'owner', 'active', now());

update public.memberships set staff_permissions = array['desk_reports']
 where id in ('e0000000-0000-4000-8000-000000000002', 'e0000000-0000-4000-8000-000000000006');
update public.memberships set staff_permissions = array['members_view']
 where id = 'e0000000-0000-4000-8000-000000000003';

-- Fixed-length keys (87 and 22 base64url characters)
create temp table fx (p256dh text, auth text);
insert into fx values (repeat('A', 87), repeat('B', 22));
grant select on fx to authenticated, anon, service_role;

select plan(80);

-- Structure --------------------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.push_subscriptions'::regclass), 'RLS is enabled on push_subscriptions');
select is((select count(*)::int from pg_policy where polrelid = 'public.push_subscriptions'::regclass), 2, 'push_subscriptions has two policies (select and delete of own rows)');
select is(
  (select array_agg(c.cmd order by c.cmd) from (select case polcmd when 'r' then 'select' when 'd' then 'delete' else polcmd::text end as cmd
     from pg_policy where polrelid = 'public.push_subscriptions'::regclass) c),
  array['delete', 'select'], 'the two policies are for select and delete only');
select ok(not has_table_privilege('anon', 'public.push_subscriptions', 'select,insert,update,delete'), 'anon has no privileges on push_subscriptions');
select ok(not has_table_privilege('authenticated', 'public.push_subscriptions', 'insert,update'), 'authenticated cannot insert or update push_subscriptions directly');
select has_column('public', 'gym_alerts', 'pushed_at', 'gym_alerts.pushed_at exists');
select ok(
  exists (select 1 from pg_indexes where tablename = 'gym_alerts' and indexname = 'gym_alerts_unpushed_idx' and indexdef ilike '%where (pushed_at is null)%'),
  'the partial index on unsent alerts exists');
select is((select count(*)::int from public.gym_alerts where pushed_at is null), 0, 'no alert is waiting right after the migration');
select is(
  (select count(*)::int from unnest(array['public.push_claim(integer)', 'public.push_result(uuid[],uuid[])']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('authenticated', f.sig, 'execute')
       or not has_function_privilege('service_role', f.sig, 'execute')),
  0, 'push_claim and push_result run for the service role only');
select is(
  (select count(*)::int from unnest(array['public.push_subscribe(uuid,text,text,text,text)', 'public.push_unsubscribe(text)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute') or not has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'push_subscribe and push_unsubscribe run for authenticated only');
select ok(
  not exists (select 1 from pg_proc p, unnest(p.proargnames) as n(name)
               where p.oid = 'public.push_claim(integer)'::regprocedure and n.name in ('staff_name', 'reason', 'refs')),
  'push_claim returns no staff name, reason or refs');

-- anon ---------------------------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.push_subscriptions $$, '42501', null, 'anon cannot read push_subscriptions');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/a', repeat('A', 87), repeat('B', 22), 'en') $$,
  '42501', null, 'anon cannot call push_subscribe');
select throws_ok($$ select public.push_unsubscribe('https://fcm.googleapis.com/fcm/send/a') $$, '42501', null, 'anon cannot call push_unsubscribe');
select throws_ok($$ select * from public.push_claim(10) $$, '42501', null, 'anon cannot call push_claim');
select throws_ok($$ select public.push_result('{}', '{}') $$, '42501', null, 'anon cannot call push_result');
reset role;
reset request.jwt.claims;

-- A trainee and a captain without desk_reports -------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/t', (select p256dh from fx), (select auth from fx), 'en') $$,
  '42501', 'forbidden', 'a trainee cannot subscribe');
select throws_ok($$ select public.push_claim(10) $$, '42501', null, 'a signed-in user cannot call push_claim');
select throws_ok($$ select public.push_result('{}', '{}') $$, '42501', null, 'a signed-in user cannot call push_result');
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/c', (select p256dh from fx), (select auth from fx), 'en') $$,
  '42501', 'forbidden', 'a captain without desk_reports cannot subscribe');
reset role;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
set local role authenticated;
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/o', (select p256dh from fx), (select auth from fx), 'en') $$,
  '42501', 'forbidden', 'the owner of another gym cannot subscribe to this gym');
select throws_ok($$ select public.push_subscribe(null, 'https://fcm.googleapis.com/fcm/send/o', (select p256dh from fx), (select auth from fx), 'en') $$,
  '42501', 'forbidden', 'a null gym is forbidden');
reset role;
select is((select count(*)::int from public.push_subscriptions), 0, 'no row was made by the refused calls');

-- The owner and the desk_reports captain ----------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/owner-phone', (select p256dh from fx), (select auth from fx), 'en') $$,
  'the owner can subscribe');
select lives_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://web.push.apple.com/owner-iphone', (select p256dh from fx), (select auth from fx), 'ar') $$,
  'the owner can add a second phone (Apple)');
select lives_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/owner-phone', (select p256dh from fx), (select auth from fx), 'ar') $$,
  'subscribing the same endpoint again is an update');
select is((select count(*)::int from public.push_subscriptions), 2, 'the owner sees two rows');
select is((select lang from public.push_subscriptions where endpoint like '%owner-phone'), 'ar', 'the second call changed the language');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://updates.push.services.mozilla.com/wpush/v2/captain-phone', (select p256dh from fx), (select auth from fx), 'en') $$,
  'a captain with desk_reports can subscribe');
select is((select count(*)::int from public.push_subscriptions), 1, 'the captain sees only the own row');
select is((select count(*)::int from public.push_subscriptions where endpoint like '%owner%'), 0, 'the captain cannot see the owner''s rows');
with gone as (delete from public.push_subscriptions where endpoint like '%owner%' returning 1)
select is((select count(*)::int from gone), 0, 'the captain cannot delete the owner''s rows');
select throws_ok($$ insert into public.push_subscriptions (membership_id, endpoint, p256dh, auth, lang) values ('e0000000-0000-4000-8000-000000000002', 'https://fcm.googleapis.com/fcm/send/x', repeat('A', 87), repeat('B', 22), 'en') $$,
  '42501', null, 'a direct insert is refused');
select throws_ok($$ update public.push_subscriptions set lang = 'en' $$, '42501', null, 'a direct update is refused');
reset role;
select is((select count(*)::int from public.push_subscriptions where membership_id = 'e0000000-0000-4000-8000-000000000001'), 2, 'the owner''s rows are still there');

-- Other hosts that are allowed
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://eu.push.apple.com/abc', (select p256dh from fx), (select auth from fx), 'en') $$, 'a *.push.apple.com host is allowed');
select lives_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://par02p.notify.windows.com/?token=abc', (select p256dh from fx), (select auth from fx), 'en') $$, 'a *.notify.windows.com host is allowed');

-- Hostile input ---------------------------------------------------------------------------------
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'http://fcm.googleapis.com/fcm/send/a', (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'http is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://example.com/fcm/send/a', (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'another host is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com@evil.example/x', (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'userinfo that hides the host is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://user:pw@fcm.googleapis.com/x', (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'userinfo is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com:8443/x', (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'a port is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/x y', (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'whitespace is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/x' || chr(10) || 'y', (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'a line break is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/' || repeat('a', 975), (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'an endpoint over 1000 characters is refused');
select lives_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/' || repeat('a', 973), (select p256dh from fx), (select auth from fx), 'en') $$, 'an endpoint of exactly 1000 characters is accepted');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://evilpush.apple.com/x', (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'a look-alike Apple host is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://notify.windows.com.evil.example/x', (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'a look-alike Windows host is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/x''; drop table public.gyms; --', (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'an injection-like endpoint is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', null, (select p256dh from fx), (select auth from fx), 'en') $$, '22023', 'invalid', 'a null endpoint is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/x', repeat('A', 86), (select auth from fx), 'en') $$, '22023', 'invalid', 'a short p256dh is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/x', repeat('A', 86) || '=', (select auth from fx), 'en') $$, '22023', 'invalid', 'a padded p256dh is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/x', (select p256dh from fx), repeat('B', 21), 'en') $$, '22023', 'invalid', 'a short auth is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/x', (select p256dh from fx), '''; drop table x; --', 'en') $$, '22023', 'invalid', 'an injection-like auth is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/x', (select p256dh from fx), null, 'en') $$, '22023', 'invalid', 'a null auth is refused');
select throws_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/x', (select p256dh from fx), (select auth from fx), 'fr') $$, '22023', 'invalid', 'an unknown language is refused');
reset role;

-- A shared browser: the endpoint goes to the last person to turn alerts on -------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://web.push.apple.com/owner-iphone', (select p256dh from fx), (select auth from fx), 'en') $$,
  'the captain turns alerts on in the owner''s browser');
reset role;
select is(
  (select array_agg(membership_id order by membership_id) from public.push_subscriptions where endpoint = 'https://web.push.apple.com/owner-iphone'),
  array['e0000000-0000-4000-8000-000000000002'::uuid], 'the endpoint now belongs to the captain only');

-- push_unsubscribe -------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.push_unsubscribe('https://updates.push.services.mozilla.com/wpush/v2/captain-phone') $$, 'unsubscribing an endpoint of someone else is a quiet no-op');
reset role;
select is((select count(*)::int from public.push_subscriptions where endpoint like '%captain-phone'), 1, 'the captain''s row is untouched');
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select lives_ok($$ select public.push_unsubscribe('https://updates.push.services.mozilla.com/wpush/v2/captain-phone') $$, 'the captain unsubscribes');
reset role;
select is((select count(*)::int from public.push_subscriptions where endpoint like '%captain-phone'), 0, 'the row is gone');

-- At most 10 phones per membership (the oldest go) ----------------------------------------------------
delete from public.push_subscriptions;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
do $$
begin
  for n in 1..12 loop
    perform public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/cap-' || n, repeat('A', 87), repeat('B', 22), 'en');
  end loop;
end $$;
select is((select count(*)::int from public.push_subscriptions), 10, 'a membership keeps at most 10 subscriptions');
select ok(
  (select count(*) = 0 from public.push_subscriptions where endpoint in ('https://fcm.googleapis.com/fcm/send/cap-1', 'https://fcm.googleapis.com/fcm/send/cap-2'))
  and (select count(*) = 1 from public.push_subscriptions where endpoint = 'https://fcm.googleapis.com/fcm/send/cap-12'),
  'the two oldest were deleted, the newest kept');
reset role;

-- push_claim ---------------------------------------------------------------------------------------------
delete from public.push_subscriptions;
-- owner (01) and captain (02) on G1, the other owner (05) on G2 through the RPC; the rest straight into the table
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
do $$ begin perform public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/claim-owner', (select p256dh from fx), (select auth from fx), 'en'); end $$;
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
do $$ begin perform public.push_subscribe('d0000000-0000-4000-8000-000000000001', 'https://fcm.googleapis.com/fcm/send/claim-captain', (select p256dh from fx), (select auth from fx), 'ar'); end $$;
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":false}';
do $$ begin perform public.push_subscribe('d0000000-0000-4000-8000-000000000002', 'https://fcm.googleapis.com/fcm/send/claim-g2', (select p256dh from fx), (select auth from fx), 'en'); end $$;
reset role;
-- a captain who had desk_reports and lost it, a trainee, an ended owner, and a captain without the permission: rows exist, nothing may be sent
insert into public.push_subscriptions (membership_id, endpoint, p256dh, auth, lang)
select m, 'https://fcm.googleapis.com/fcm/send/claim-' || m, repeat('A', 87), repeat('B', 22), 'en'
  from unnest(array['e0000000-0000-4000-8000-000000000006', 'e0000000-0000-4000-8000-000000000004',
                    'e0000000-0000-4000-8000-000000000007', 'e0000000-0000-4000-8000-000000000003']::uuid[]) as m;
update public.memberships set staff_permissions = '{}' where id = 'e0000000-0000-4000-8000-000000000006';
update public.memberships set status = 'ended', ended_at = now() where id = 'e0000000-0000-4000-8000-000000000007';

-- three fresh alerts and one stale alert for G1, one for G2
insert into public.gym_alerts (gym_id, at, kind, staff_name, amount, reason, refs) values
  ('d0000000-0000-4000-8000-000000000001', now() - interval '3 minutes', 'void', 'Secret Staff', 15000, 'secret reason', '{}'),
  ('d0000000-0000-4000-8000-000000000001', now() - interval '2 minutes', 'cash_difference', 'Secret Staff', -500, null, '{}'),
  ('d0000000-0000-4000-8000-000000000001', now() - interval '1 minutes', 'late_ops', null, 4, null, '{"count": 4}'),
  ('d0000000-0000-4000-8000-000000000001', now() - interval '2 days', 'refund', 'Old Staff', 100, null, '{}'),
  ('d0000000-0000-4000-8000-000000000002', now() - interval '1 minutes', 'desk_paired', null, null, 'Front PC', '{}');
select is((select count(*)::int from public.gym_alerts where pushed_at is null), 5, 'new alerts wait to be sent (pushed_at is null)');

create temp table claimed as select * from public.push_claim(200);
set local role service_role;
select lives_ok($$ select * from public.push_claim(5) $$, 'push_claim runs for the service role');
reset role;
select is((select count(*)::int from claimed), 7, 'three G1 alerts for two people plus the G2 alert for one person');
select is(
  (select array_agg(distinct endpoint order by endpoint) from claimed),
  array['https://fcm.googleapis.com/fcm/send/claim-captain', 'https://fcm.googleapis.com/fcm/send/claim-g2', 'https://fcm.googleapis.com/fcm/send/claim-owner'],
  'only the current owner and desk_reports captains are returned');
select is((select count(*)::int from claimed where kind = 'refund'), 0, 'the stale alert is not sent');
select is((select count(*)::int from claimed where gym_name = 'Push Gym Two' and endpoint like '%claim-g2'), 1, 'a gym''s alert goes to that gym''s people only');
select is((select count from claimed where kind = 'late_ops' limit 1), 4::bigint, 'the count comes from refs');
select is((select amount from claimed where kind = 'void' limit 1), 15000::bigint, 'the amount is returned');
select is((select count(*)::int from public.gym_alerts where pushed_at is null), 0, 'every alert, the stale one too, is marked');
select is((select count(*)::int from public.push_claim(200)), 0, 'a second claim finds nothing');

insert into public.gym_alerts (gym_id, at, kind) values
  ('d0000000-0000-4000-8000-000000000001', now() - interval '2 minutes', 'ops_gap'),
  ('d0000000-0000-4000-8000-000000000001', now() - interval '1 minutes', 'ops_break');
select is((select count(distinct alert_id)::int from public.push_claim(1)), 1, 'the limit is respected');
select is((select count(distinct alert_id)::int from public.push_claim(200)), 1, 'the rest is claimed next time');

-- push_result ---------------------------------------------------------------------------------------------------
create temp table ids as
  select (select id from public.push_subscriptions where endpoint like '%claim-owner') as ok_id,
         (select id from public.push_subscriptions where endpoint like '%claim-captain') as gone_id;
grant select on ids to service_role;
set local role service_role;
select lives_ok($$ select public.push_result(array[(select ok_id from ids)], array[(select gone_id from ids)]) $$, 'the service role can call push_result');
reset role;
select ok((select last_ok_at is not null from public.push_subscriptions where endpoint like '%claim-owner'), 'push_result marks a delivered subscription');
select is((select count(*)::int from public.push_subscriptions where endpoint like '%claim-captain'), 0, 'push_result deletes a gone subscription');
set local role service_role;
select lives_ok($$ select public.push_result(null, null) $$, 'push_result accepts null arrays');
reset role;

select * from finish();
rollback;
