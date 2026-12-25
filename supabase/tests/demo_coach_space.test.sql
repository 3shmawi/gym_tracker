-- The demo coaching space for App Review (0065): the demo invite, the check-in
-- open every day, and the nightly wipe of its coaching data (pgTAP).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;
select plan(16);

-- Fixture: a demo space and a real one, each made like the developer makes it.
-- auth users b1..(reviewer 01, a real client 02).
insert into auth.users (id, is_anonymous) values
  ('b1000000-0000-4000-8000-000000000001', true),
  ('b1000000-0000-4000-8000-000000000002', true);
create temp table demo as select public.admin_create_coach_space('demo@example.com', 'Azm Demo Coach') as j;
create temp table other as select public.admin_create_coach_space('real@example.com', 'Real Coach') as j;
create temp table ids as select
  (select (j ->> 'gym_id')::uuid from demo) as demo_gym,
  (select (j ->> 'gym_id')::uuid from other) as real_gym;
grant select on ids to authenticated, service_role;
update public.gyms set is_demo = true where id = (select demo_gym from ids);

create temp table code as select public.admin_create_demo_invite((select demo_gym from ids)) as j;
create temp table joined as select public.redeem_invite_core(
  'b1000000-0000-4000-8000-000000000001', (select j ->> 'code' from code),
  '51000000-0000-4000-8000-000000000001', '203.0.113.9') as r;
create temp table reviewer as
  select m.id, m.person_id from public.memberships m
   where m.id = (select (r ->> 'membership_id')::uuid from joined);
grant select on reviewer to authenticated, service_role;

select is((select r ->> 'ok' from joined), 'true', 'the demo code redeems into a demo coaching space');
select results_eq(
  $$ select m.role, m.status from public.memberships m, reviewer r where m.id = r.id $$,
  $$ values ('trainee', 'active') $$, 'as an active trainee, with no coach to accept');

-- A real client of the real space, with the same kinds of rows.
insert into public.people (id, auth_user_id, display_name)
  values ('c0000000-0000-4000-8000-000000000002', 'b1000000-0000-4000-8000-000000000002', 'Client');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
  values ('e0000000-0000-4000-8000-000000000002', (select real_gym from ids),
          'c0000000-0000-4000-8000-000000000002', 'Client', 'trainee', 'active', now());

-- The reviewer uses the app.
set local role authenticated;
set local request.jwt.claims = '{"sub":"b1000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":true}';
select is(public.send_coach_message((select id from reviewer), gen_random_uuid(), 'Hello') ->> 'ok', 'true', 'the reviewer can message');
select is(public.my_checkin_state((select id from reviewer)) ->> 'open', 'true', 'the check-in is open');
select is(public.submit_checkin((select id from reviewer), '{"mood":4}') ->> 'ok', 'true', 'and can be sent');
select throws_ok($$ select public.wipe_demo_data() $$, '42501', null, 'a signed-in user cannot wipe');
reset role;
reset request.jwt.claims;

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.wipe_demo_data() $$, '42501', null, 'anon cannot wipe');
reset role;
reset request.jwt.claims;

-- Open on every day of a week in the demo space; a real space keeps 3 days.
select is((select count(*)::int
             from generate_series(timestamptz '2026-12-19 12:00+02', timestamptz '2026-12-25 12:00+02', interval '1 day') d,
                  reviewer r, lateral private.checkin_week(r.id, d) w
            where d between w.opens and w.closes), 7, 'demo: open every day');
select is((select count(*)::int
             from generate_series(timestamptz '2026-12-19 12:00+02', timestamptz '2026-12-25 12:00+02', interval '1 day') d,
                  lateral private.checkin_week('e0000000-0000-4000-8000-000000000002', d) w
            where d between w.opens and w.closes), 3, 'real: the due day and two more');

-- The rest of the rows, in both spaces.
create temp table both_spaces as
  select (select demo_gym from ids) as gym, id as member, person_id as person from reviewer
  union all
  select (select real_gym from ids), 'e0000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000002';
insert into public.coach_threads (membership_id, gym_id)
  select member, gym from both_spaces on conflict do nothing;
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body)
  select gym, member, 'coach', gen_random_uuid(), 'Reply' from both_spaces;
insert into public.content_reports (message_id, gym_id, reporter_person_id, reason, body_copy, sender, message_created_at)
  select m.id, b.gym, b.person, 'other', m.body, m.sender, m.created_at
    from both_spaces b join public.coach_messages m on m.membership_id = b.member and m.sender = 'coach';
insert into public.coach_checkins (gym_id, membership_id, person_id, week_start, submitted_at, updated_at, mood)
  select gym, member, person, date '2026-01-03', now(), now(), 3 from both_spaces;
insert into public.coach_join_requests (gym_id, person_id, display_name)
  select gym, person, 'Asker' from both_spaces;
insert into public.coach_fees (membership_id, gym_id, monthly_fee)
  select member, gym, 100 from both_spaces;
insert into public.coach_payments (gym_id, membership_id, client_key, amount, method, paid_on, covers_months)
  select gym, member, gen_random_uuid(), 100, 'cash', date '2026-01-03', 1 from both_spaces;

insert into public.nutrition_plans (membership_id, body) select member, '{"targets":{}}' from both_spaces;
insert into public.nutrition_shares (membership_id, person_id, since) select member, person, date '2026-01-03' from both_spaces;
insert into public.nutrition_days (person_id, membership_id, day, followed, updated_at)
  select person, member, date '2026-01-03', 'followed', now() from both_spaces;

create function pg_temp.coaching_rows(p_gym uuid) returns text language sql as $$
  select concat_ws(',',
    (select count(*) from public.coach_threads where gym_id = p_gym),
    (select count(*) from public.coach_messages where gym_id = p_gym),
    (select count(*) from public.content_reports where gym_id = p_gym),
    (select count(*) from public.coach_checkins where gym_id = p_gym),
    (select count(*) from public.coach_join_requests where gym_id = p_gym),
    (select count(*) from public.coach_fees where gym_id = p_gym),
    (select count(*) from public.coach_payments where gym_id = p_gym))
$$;
select is(pg_temp.coaching_rows((select demo_gym from ids)), '1,2,1,2,1,1,1', 'the demo space has rows');

create temp table wiped as select public.wipe_demo_data() as r;
select results_eq(
  $$ select r ->> 'threads', r ->> 'messages', r ->> 'reports', r ->> 'checkins',
            r ->> 'requests', r ->> 'fees', r ->> 'payments' from wiped $$,
  $$ values ('1', '2', '1', '2', '1', '1', '1') $$, 'the wipe counts what it removed');
select is(pg_temp.coaching_rows((select demo_gym from ids)), '0,0,0,0,0,0,0', 'the demo space is clean');
select is(pg_temp.coaching_rows((select real_gym from ids)), '1,1,1,1,1,1,1', 'a real space is untouched');
select results_eq($$ select r ->> 'nutrition_plans', r ->> 'nutrition_days' from wiped $$, $$ values ('1', '1') $$, 'nutrition goes too');
select is((select array[count(*) filter (where m.gym_id = i.demo_gym), count(*) filter (where m.gym_id = i.real_gym)]::int[]
             from ids i, (select membership_id from public.nutrition_plans union all select membership_id from public.nutrition_days
                          union all select membership_id from public.nutrition_shares) n join public.memberships m on m.id = n.membership_id),
  array[0, 3], 'only in the demo space');
select is((select count(*)::int from public.memberships m, reviewer r where m.id = r.id and m.status = 'active'), 1, 'the membership stays');

select * from finish();
rollback;
