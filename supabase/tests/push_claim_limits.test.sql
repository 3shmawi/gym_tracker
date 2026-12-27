-- The push queues keep their limit under every query plan (pgTAP, migration
-- 0071): push_claim, announce_claim, member_request_claim, coach_join_claim.
-- `update ... where id in (select ... limit n for update skip locked)` lets
-- the planner run the locked subquery once per outer row, and each run skips
-- the rows the same update already changed, so it claimed more than n. The
-- planner does that on its own when the statistics are from a moment when the
-- table held about one row; this file sets that up. Run: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select plan(19);

-- Fixture: five waiting rows in every queue, oldest first ---------------------
insert into public.gyms (id, name, kind) values
  ('d7100000-0000-4000-8000-000000000001', 'Limit Gym', 'gym'),
  ('d7100000-0000-4000-8000-000000000002', 'Limit Coach', 'coach');
insert into auth.users (id, is_anonymous)
select ('a7100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, true from generate_series(1, 5) as n;
insert into public.people (id, auth_user_id, display_name)
select ('c7100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('a7100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Person ' || n
  from generate_series(1, 5) as n;
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
select ('e7100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'd7100000-0000-4000-8000-000000000001',
       ('c7100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Member ' || n, 'trainee', 'active', now()
  from generate_series(1, 5) as n;

insert into public.desk_customers (id, created_at, staff_id, tx_id, name, barcode, source, updated_at, gym_id, desk_id, server_seq)
select 'cust-' || n, 1, 'st1', 'tx-' || n, 'Customer ' || n, 'bc-' || n, 'desk', 1,
       'd7100000-0000-4000-8000-000000000001', 'f7200000-0000-4000-8000-000000000001', n
  from generate_series(1, 5) as n;

-- Anything already waiting would take a place in the limit.
update public.gym_alerts set pushed_at = now() where pushed_at is null;
update public.gym_announcements set push_claimed_at = now() where push_claimed_at is null;
update public.member_requests set notify_pending = false where notify_pending;
update public.coach_join_requests set notify_pending = false where notify_pending;

create function pg_temp.fill(p_from int, p_to int) returns void language sql as $$
  insert into public.gym_alerts (gym_id, at, kind, amount)
  select 'd7100000-0000-4000-8000-000000000001', now() - make_interval(mins => 10 - n), 'ops_gap', n
    from generate_series(p_from, p_to) as n;
  insert into public.gym_announcements (id, gym_id, title, body, audience, recipients, created_at)
  select ('f7100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'd7100000-0000-4000-8000-000000000001',
         'News ' || n, 'Body', 'all', 0, now() - make_interval(mins => 10 - n)
    from generate_series(p_from, p_to) as n;
  insert into public.member_requests (id, gym_id, customer_id, membership_id, person_id, kind, status, server_seq,
                                      subscription_id, updated_at, decided_at, notify_pending)
  select ('b7100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'd7100000-0000-4000-8000-000000000001', 'cust-' || n,
         ('e7100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
         ('c7100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'freeze', 'accepted', n,
         'sub-' || n, now() - make_interval(mins => 10 - n), now(), true
    from generate_series(p_from, p_to) as n;
  insert into public.coach_join_requests (id, gym_id, person_id, display_name, status, decided_at, notify_pending)
  select ('b7200000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'd7100000-0000-4000-8000-000000000002',
         ('c7100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Client ' || n, 'accepted',
         now() - make_interval(mins => 10 - n), true
    from generate_series(p_from, p_to) as n;
$$;
-- The first row, the statistics, then the rest.
select pg_temp.fill(1, 1);
analyze public.gym_alerts, public.gym_announcements, public.member_requests, public.coach_join_requests;
select pg_temp.fill(2, 5);

-- The rows each queue has claimed so far, oldest = 1.
create function pg_temp.alerts() returns int[] language sql as $$
  select coalesce(array_agg(amount::int order by amount), '{}') from public.gym_alerts
   where gym_id = 'd7100000-0000-4000-8000-000000000001' and pushed_at is not null $$;
create function pg_temp.news() returns int[] language sql as $$
  select coalesce(array_agg(right(id::text, 1)::int order by id), '{}') from public.gym_announcements
   where gym_id = 'd7100000-0000-4000-8000-000000000001' and push_claimed_at is not null $$;
create function pg_temp.requests() returns int[] language sql as $$
  select coalesce(array_agg(right(id::text, 1)::int order by id), '{}') from public.member_requests
   where gym_id = 'd7100000-0000-4000-8000-000000000001' and notify_claimed_at is not null $$;
create function pg_temp.joins() returns int[] language sql as $$
  select coalesce(array_agg(right(id::text, 1)::int order by id), '{}') from public.coach_join_requests
   where gym_id = 'd7100000-0000-4000-8000-000000000002' and notify_claimed_at is not null $$;

-- The marks are counted, not only the answer: a row marked and not sent is lost.
select lives_ok($$ select * from public.push_claim(1) $$, 'push_claim(1) runs');
select is(pg_temp.alerts(), '{1}'::int[], 'push_claim(1) marks the oldest alert only');
select lives_ok($$ select * from public.push_claim(2) $$, 'push_claim(2) runs');
select is(pg_temp.alerts(), '{1,2,3}'::int[], 'push_claim(2) marks the next two');
select lives_ok($$ select * from public.push_claim(200) $$, 'push_claim(200) runs');
select is(pg_temp.alerts(), '{1,2,3,4,5}'::int[], 'and the rest is claimed after that');

select is((select array_agg(title) from public.announce_claim(1)), '{News 1}'::text[], 'announce_claim(1) answers the oldest');
select is(pg_temp.news(), '{1}'::int[], 'and marks it only');
select is((select count(*)::int from public.announce_claim(2)), 2, 'announce_claim(2) answers two');
select is(pg_temp.news(), '{1,2,3}'::int[], 'the next two');

select is((select count(*)::int from public.member_request_claim(1)), 1, 'member_request_claim(1) answers one');
select is(pg_temp.requests(), '{1}'::int[], 'the oldest, and marks it only');
select is((select count(*)::int from public.member_request_claim(2)), 2, 'member_request_claim(2) answers two');
select is(pg_temp.requests(), '{1,2,3}'::int[], 'the next two');

select is((select count(*)::int from public.coach_join_claim(1)), 1, 'coach_join_claim(1) answers one');
select is(pg_temp.joins(), '{1}'::int[], 'the oldest, and marks it only');
select is((select count(*)::int from public.coach_join_claim(2)), 2, 'coach_join_claim(2) answers two');
select is(pg_temp.joins(), '{1,2,3}'::int[], 'the next two');

-- A new queue must not bring the pattern back.
select is(
  (select array_agg(p.oid::regprocedure::text order by 1)
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public', 'private')
      and p.prosrc ~* '\min\s*\(\s*select\M[^;]*\mfor\s+(no\s+key\s+)?update\M[^;]*\mskip\s+locked\s*\)'),
  null, 'no function locks rows inside in (select ... for update skip locked)');

select * from finish();
rollback;
