-- 0071: the push queues pick their rows once, so they keep their limit.
--
-- push_claim, announce_claim, member_request_claim and coach_join_claim ran
-- `update ... where id in (select ... limit n for update skip locked)`. The
-- planner may put that subquery on the inner side of a nested loop and run it
-- again for every outer row. Each run skips the rows this update already
-- changed and answers the next ones, so the claim took more than n rows. It
-- happens with default settings when the table's statistics are from a moment
-- when it held about one row (reproduced: push_claim(1) claimed 5 of 5).
--
-- The ids now come from `with picked as materialized (...)`, which runs once
-- per statement, joined to the update. Nothing else in the four functions
-- changes; `create or replace` keeps their grants (service_role only).
-- private.checkin_reminder_due (0058) and private.coach_message_due (0060)
-- already pick in a CTE, which PostgreSQL never folds when it has a locking
-- clause.
--
-- Docs read 2026-12-27 (PostgreSQL 16): SELECT, "WITH Clause" (evaluated once
-- per execution, MATERIALIZED) and "The Locking Clause".
-- Tests: supabase/tests/push_claim_limits.test.sql.

create or replace function public.push_claim(p_limit int default 200)
returns table (
  alert_id bigint,
  gym_id uuid,
  gym_name text,
  kind text,
  amount bigint,
  count bigint,
  at timestamptz,
  sub_id uuid,
  endpoint text,
  p256dh text,
  auth text,
  lang text,
  summary jsonb
)
language sql
volatile
security definer
set search_path = ''
as $$
  update public.gym_alerts s
     set pushed_at = now()
   where s.pushed_at is null and s.at < now() - interval '1 day';

  with picked as materialized (
    select x.id from public.gym_alerts x
     where x.pushed_at is null
     order by x.at, x.id
     limit greatest(1, least(coalesce(p_limit, 200), 1000))
     for update skip locked
  ), claimed as (
    update public.gym_alerts a
       set pushed_at = now()
      from picked p
     where a.id = p.id
    returning a.id, a.gym_id, a.kind, a.amount, a.at, a.refs
  )
  select c.id, c.gym_id, g.name, c.kind, c.amount,
         case when (c.refs ->> 'count') ~ '^[0-9]{1,9}$' then (c.refs ->> 'count')::bigint end,
         c.at, s.id, s.endpoint, s.p256dh, s.auth, s.lang,
         case c.kind
           when 'weekly_summary' then c.refs
           when 'member_request' then jsonb_build_object('kind', c.refs ->> 'kind', 'stuck', c.refs ? 'stuck')
         end
    from claimed c
    join public.gyms g on g.id = c.gym_id and g.deleted_at is null
    join public.memberships m
      on m.gym_id = c.gym_id
     and m.status = 'active'
     and m.person_id is not null
     and (m.role = 'owner' or (m.role = 'captain' and 'desk_reports' = any (m.staff_permissions)))
     and (c.kind <> 'member_request' or m.role = 'owner')
    join public.push_subscriptions s on s.membership_id = m.id
     and (c.kind <> 'weekly_summary' or s.weekly)
   order by c.at desc, c.id desc, s.id
$$;

create or replace function public.announce_claim(p_limit int default 20)
returns table (
  id uuid,
  gym_id uuid,
  gym_name text,
  title text,
  body text,
  tokens jsonb
)
language sql
volatile
security definer
set search_path = ''
as $$
  with picked as materialized (
    select x.id from public.gym_announcements x
      join public.gyms g on g.id = x.gym_id and g.deleted_at is null
     where x.push_claimed_at is null
       and x.created_at > now() - interval '1 hour'
     order by x.created_at, x.id
     limit greatest(1, least(coalesce(p_limit, 20), 100))
     for update of x skip locked
  ), claimed as (
    update public.gym_announcements a
       set push_claimed_at = now()
      from picked p
     where a.id = p.id
    returning a.id, a.gym_id, a.title, a.body
  )
  select c.id, c.gym_id, g.name, c.title, c.body,
         coalesce((
           select jsonb_agg(jsonb_build_object('token', t.token, 'lang', t.lang)
                            order by t.updated_at desc, t.id)
             from public.announcement_recipients r
             join public.memberships m
               on m.id = r.membership_id and m.role = 'trainee' and m.status = 'active'
              and m.person_id is not null
             join public.push_tokens t on t.person_id = m.person_id
            where r.announcement_id = c.id), '[]'::jsonb)
    from claimed c
    join public.gyms g on g.id = c.gym_id
   order by c.id
$$;

create or replace function public.member_request_claim(p_limit int default 20)
returns table (
  id uuid,
  gym_id uuid,
  gym_name text,
  kind text,
  status text,
  tokens jsonb
)
language sql
volatile
security definer
set search_path = ''
as $$
  update public.member_requests q
     set notify_pending = false
   where q.notify_pending
     and (q.updated_at < now() - interval '1 day' or q.status not in ('accepted', 'declined', 'done', 'failed'));

  with picked as materialized (
    select x.id from public.member_requests x
      join public.gyms g on g.id = x.gym_id and g.deleted_at is null
     where x.notify_pending
       and (x.notify_claimed_at is null or x.notify_claimed_at < now() - interval '10 minutes')
     order by x.updated_at, x.id
     limit greatest(1, least(coalesce(p_limit, 20), 100))
     for update of x skip locked
  ), claimed as (
    update public.member_requests q
       set notify_claimed_at = now()
      from picked p
     where q.id = p.id
    returning q.id, q.gym_id, q.kind, q.status, q.person_id
  )
  select c.id, c.gym_id, g.name, c.kind, c.status,
         coalesce((
           select jsonb_agg(jsonb_build_object('token', t.token, 'lang', t.lang)
                            order by t.updated_at desc, t.id)
             from public.push_tokens t
             join public.memberships m
               on m.person_id = t.person_id and m.gym_id = c.gym_id
              and m.role = 'trainee' and m.status = 'active'
            where t.person_id = c.person_id), '[]'::jsonb)
    from claimed c
    join public.gyms g on g.id = c.gym_id
   order by c.id
$$;

create or replace function public.coach_join_claim(p_limit int default 20)
returns table (
  id uuid,
  gym_id uuid,
  coach_name text,
  tokens jsonb
)
language sql
volatile
security definer
set search_path = ''
as $$
  update public.coach_join_requests q
     set notify_pending = false
   where q.notify_pending
     and (q.decided_at is null or q.decided_at < now() - interval '1 day' or q.status <> 'accepted');

  with picked as materialized (
    select x.id from public.coach_join_requests x
      join public.gyms g on g.id = x.gym_id and g.deleted_at is null and g.kind = 'coach'
     where x.notify_pending
       and (x.notify_claimed_at is null or x.notify_claimed_at < now() - interval '10 minutes')
     order by x.decided_at, x.id
     limit greatest(1, least(coalesce(p_limit, 20), 100))
     for update of x skip locked
  ), claimed as (
    update public.coach_join_requests q
       set notify_claimed_at = now()
      from picked p
     where q.id = p.id
    returning q.id, q.gym_id, q.person_id
  )
  select c.id, c.gym_id, g.name,
         coalesce((
           select jsonb_agg(jsonb_build_object('token', t.token, 'lang', t.lang)
                            order by t.updated_at desc, t.id)
             from public.push_tokens t
             join public.memberships m
               on m.person_id = t.person_id and m.gym_id = c.gym_id
              and m.role = 'trainee' and m.status = 'active'
            where t.person_id = c.person_id), '[]'::jsonb)
    from claimed c
    join public.gyms g on g.id = c.gym_id
   order by c.id
$$;
