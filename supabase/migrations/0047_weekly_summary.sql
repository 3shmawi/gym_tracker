-- Azm Desk D2b: the owner's weekly summary. Design: docs/designs/retention_insights.md
-- (§5 K5-K10, §6.2).
--
-- Every Saturday from 09:00 in the gym's time zone, `private.weekly_summary_run()`
-- (called by the hourly `private.desk_silent_check()`) stores one summary of the
-- week that just ended (Saturday ... Friday) per gym with an active desk, and
-- adds one `gym_alerts` row of kind `weekly_summary` (already seen, so it does
-- not raise the unseen badge). The Web Push sender (0043) delivers it to the
-- owner and the `desk_reports` captains, who have not turned it off on that
-- device. The owner's Today page shows the newest summary.
--
--   * gym_weekly_summaries: one row per (gym, week). RLS on, no policies, no
--     grants: only definer functions read and write it. The payload holds
--     integers only (money in piastres, counts): no name, phone or id of a person.
--   * private.report_range_core(gym, from, to): the totals the summary needs,
--     with no auth check, granted to nobody. `public.report_range` (0038) keeps
--     its own body; pgTAP (weekly_summary.test.sql) proves both agree.
--   * push_subscriptions.weekly + push_set_weekly: a per-device opt-out.
--   * push_claim (0043) is re-created with a `summary` column: the alert's refs,
--     only for `weekly_summary`. Every other kind still gets no refs.
--   * desk_silent_check (0039) and desk_purge (0044) are re-created from their
--     newest bodies with one more step each.

-- ---------------------------------------------------------------------------
-- 1. The summary table
-- ---------------------------------------------------------------------------

create table public.gym_weekly_summaries (
  gym_id uuid not null references public.gyms (id) on delete cascade,
  week_start date not null,
  created_at timestamptz not null default now(),
  payload jsonb not null check (jsonb_typeof(payload) = 'object'),
  primary key (gym_id, week_start)
);

alter table public.gym_weekly_summaries enable row level security;
revoke all on table public.gym_weekly_summaries from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. The totals of a date range (the money rules of report_range, 0038)
-- ---------------------------------------------------------------------------
-- {money_in, refunds, money_out, net, new, renewals, flagged}, integers only.
--   * money in / refunds / money out use each row's own business_date; money
--     in ignores voids; money out leaves out voided expenses;
--   * new / renewals: subscriptions created in the range (the gym's clock),
--     not voided, split by "the customer had an earlier subscription that is
--     not voided";
--   * flagged: closed cash sessions opened in the range whose difference is
--     over the gym's alert setting now, with no limit on the count.
create function private.report_range_core(p_gym uuid, p_from date, p_to date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tz text := private.desk_zone(p_gym);
  v_lo bigint := (extract(epoch from (p_from::timestamp at time zone v_tz)) * 1000)::bigint;
  v_hi bigint := (extract(epoch from ((p_to + 1)::timestamp at time zone v_tz)) * 1000)::bigint;
  v_alert bigint;
  v_in bigint;
  v_refunds bigint;
  v_out bigint;
  v_new int;
  v_renewals int;
  v_flagged int;
begin
  select s.cash_diff_alert into v_alert from public.desk_settings s
   where s.gym_id = p_gym and s.id = 'gym';
  v_alert := coalesce(v_alert, 0);

  select coalesce(sum(p.amount) filter (where p.kind = 'payment'), 0)::bigint,
         coalesce(sum(p.amount) filter (where p.kind = 'refund'), 0)::bigint
    into v_in, v_refunds
    from public.desk_payments p
   where p.gym_id = p_gym and p.business_date between p_from and p_to;

  select coalesce(sum(x.amount), 0)::bigint into v_out
    from public.desk_expenses x
   where x.gym_id = p_gym and x.kind = 'expense' and x.business_date between p_from and p_to
     and not exists (
       select 1 from public.desk_expenses v
        where v.gym_id = x.gym_id and v.kind = 'expense_void' and v.void_of = x.id);

  with sold as (
    select exists (
             select 1 from public.desk_subscriptions o
              where o.gym_id = s.gym_id and o.customer_id = s.customer_id
                and (o.created_at, o.id) < (s.created_at, s.id)
                and not private.desk_sub_voided(o.gym_id, o.id)
           ) as renewal
      from public.desk_subscriptions s
     where s.gym_id = p_gym and s.created_at >= v_lo and s.created_at < v_hi
       and not private.desk_sub_voided(s.gym_id, s.id)
  )
  select count(*) filter (where not renewal)::int, count(*) filter (where renewal)::int
    into v_new, v_renewals from sold;

  select count(*)::int into v_flagged
    from public.desk_cash_session_events o
    join public.desk_cash_session_events c
      on c.gym_id = o.gym_id and c.session_id = o.id and c.kind = 'closed'
   where o.gym_id = p_gym and o.kind = 'opened'
     and o.created_at >= v_lo and o.created_at < v_hi
     and abs(coalesce(c.counted, 0) - coalesce(c.expected, 0)) > v_alert;

  return jsonb_build_object(
    'money_in', v_in,
    'refunds', v_refunds,
    'money_out', v_out,
    'net', v_in - v_refunds - v_out,
    'new', v_new,
    'renewals', v_renewals,
    'flagged', v_flagged);
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. One gym's summary of the week that starts on p_week_start
-- ---------------------------------------------------------------------------
-- {v:1, week_start, week_end, as_of, money_in, prev_money_in, change_pct, net,
--  new, renewals, inactive, flagged}. change_pct = round(100 * (in - prev) /
-- prev), null when the week before had no money in. `inactive` counts the
-- "stopped coming" follow-up list today; `as_of` is the desk's last_seen_at.
create function private.weekly_summary_build(p_gym uuid, p_week_start date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_cur jsonb := private.report_range_core(p_gym, p_week_start, p_week_start + 6);
  v_prev jsonb := private.report_range_core(p_gym, p_week_start - 7, p_week_start - 1);
  v_in bigint := (v_cur ->> 'money_in')::bigint;
  v_prev_in bigint := (v_prev ->> 'money_in')::bigint;
  v_today date := (now() at time zone private.desk_zone(p_gym))::date;
  v_seen timestamptz;
  v_inactive int;
begin
  select d.last_seen_at into v_seen from public.gym_desks d
   where d.gym_id = p_gym and d.status = 'active';
  select count(*)::int into v_inactive
    from private.desk_followup(p_gym, v_today) f where f.list = 'inactive';

  return jsonb_build_object(
    'v', 1,
    'week_start', p_week_start,
    'week_end', p_week_start + 6,
    'as_of', v_seen,
    'money_in', v_in,
    'prev_money_in', v_prev_in,
    'change_pct', case when v_prev_in > 0
                       then round(100.0 * (v_in - v_prev_in) / v_prev_in)::int end,
    'net', (v_cur ->> 'net')::bigint,
    'new', (v_cur ->> 'new')::int,
    'renewals', (v_cur ->> 'renewals')::int,
    'inactive', v_inactive,
    'flagged', (v_cur ->> 'flagged')::int);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. The hourly run (design K5)
-- ---------------------------------------------------------------------------
-- For each gym with an active desk and no deletion: in the gym's time zone, on
-- Saturday from 09:00 the week that ended yesterday is due; the catch-up goes
-- on through Sunday and Monday (Monday 23:59 at the latest). Older weeks are
-- never sent. The summary and its alert are made together, once (on conflict
-- do nothing): a second run adds nothing. An error in one gym is logged (gym
-- id only) and the run goes on. Returns how many summaries were made.
-- `p_now` is for tests.
create function private.weekly_summary_run(p_now timestamptz default now())
returns int
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  r record;
  v_local timestamp;
  v_dow int;
  v_week date;
  v_payload jsonb;
  v_made boolean;
  v_n int := 0;
begin
  for r in
    select d.gym_id
      from public.gym_desks d
      join public.gyms g on g.id = d.gym_id and g.deleted_at is null
     where d.status = 'active'
  loop
    begin
      v_local := p_now at time zone private.desk_zone(r.gym_id);
      v_dow := extract(dow from v_local)::int;  -- 0 = Sunday ... 6 = Saturday
      -- Saturday from 09:00, all of Sunday, all of Monday.
      continue when not (
        (v_dow = 6 and v_local::time >= time '09:00') or v_dow in (0, 1));
      -- The Saturday that started the week just ended.
      v_week := v_local::date - (7 + (v_dow + 1) % 7);

      v_payload := private.weekly_summary_build(r.gym_id, v_week);
      v_made := false;
      with ins as (
        insert into public.gym_weekly_summaries (gym_id, week_start, payload)
        values (r.gym_id, v_week, v_payload)
        on conflict (gym_id, week_start) do nothing
        returning 1
      )
      select exists (select 1 from ins) into v_made;

      if v_made then
        -- Already seen: it must not raise the unseen badge. Numbers only.
        insert into public.gym_alerts (gym_id, kind, amount, refs, seen_at)
        values (r.gym_id, 'weekly_summary', (v_payload ->> 'money_in')::bigint,
                jsonb_strip_nulls(jsonb_build_object(
                  'week_start', v_week,
                  'change_pct', v_payload -> 'change_pct',
                  'new', v_payload -> 'new',
                  'inactive', v_payload -> 'inactive')),
                now());
        v_n := v_n + 1;
      end if;
    exception when others then
      raise warning 'weekly_summary gym %', r.gym_id;
    end;
  end loop;
  return v_n;
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. The hourly desk job: the 0039 body plus the weekly summary
-- ---------------------------------------------------------------------------

create or replace function private.desk_silent_check()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n bigint;
begin
  insert into public.gym_alerts (gym_id, kind, reason, refs)
  select d.gym_id, 'desk_silent',
         to_char(coalesce(d.last_seen_at, d.paired_at) at time zone 'UTC', 'YYYY-MM-DD HH24:MI "UTC"'),
         jsonb_build_object('desk_id', d.id)
    from public.gym_desks d
   where d.status = 'active'
     and coalesce(d.last_seen_at, d.paired_at) < now() - interval '24 hours'
     and not exists (
       select 1 from public.gym_alerts a
        where a.gym_id = d.gym_id and a.kind = 'desk_silent'
          and a.refs->>'desk_id' = d.id::text
          and a.at > now() - interval '24 hours'
     );
  get diagnostics v_n = row_count;
  perform private.desk_app_checkin_check();
  perform private.weekly_summary_run();
  return v_n;
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. The new alert kind
-- ---------------------------------------------------------------------------

alter table public.gym_alerts drop constraint gym_alerts_kind_check;
alter table public.gym_alerts add constraint gym_alerts_kind_check check (kind in (
  'void', 'refund', 'check_in_void', 'override', 'discount_over_limit',
  'extended', 'owner_pin_used', 'pin_lockout', 'cash_difference',
  'ops_gap', 'ops_break', 'ops_rollback', 'restore_from_local',
  'desk_conflict', 'late_ops', 'clock_wrong', 'desk_silent', 'desk_paired',
  'app_checkin_pending', 'app_checkin_far', 'weekly_summary'
));

-- ---------------------------------------------------------------------------
-- 7. Per-device opt-out (design K9)
-- ---------------------------------------------------------------------------
-- push_subscribe (0043) keeps `weekly` on a re-subscribe: its upsert does not
-- touch the column.

alter table public.push_subscriptions add column weekly boolean not null default true;

-- Turns the weekly summary on or off for the caller's subscriptions with this
-- endpoint (every gym), scoped like push_unsubscribe.
create function public.push_set_weekly(p_endpoint text, p_on boolean)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_person uuid;
begin
  if auth.uid() is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_endpoint is null or char_length(p_endpoint) > 1000 or p_on is null then
    raise exception 'invalid' using errcode = '22023';
  end if;
  v_person := private.current_person_id();
  update public.push_subscriptions s
     set weekly = p_on
    from public.memberships m
   where s.endpoint = p_endpoint
     and m.id = s.membership_id
     and m.person_id = v_person;
end;
$$;

-- ---------------------------------------------------------------------------
-- 8. push_claim: the 0043 body plus `summary` and the opt-out
-- ---------------------------------------------------------------------------
-- Claims the alerts nobody has sent yet and answers one row per (alert,
-- subscription) for people who are, right now, the gym's owner or a captain
-- with `desk_reports`. Alerts older than a day are marked and never sent.
-- The answer never carries a staff name, a reason or the refs, with one
-- exception: `summary` is the refs of a `weekly_summary` alert (numbers only:
-- week_start, change_pct, new, inactive), and null for every other kind. A
-- `weekly_summary` goes only to subscriptions whose `weekly` is on.
drop function public.push_claim(int);

create function public.push_claim(p_limit int default 200)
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

  with claimed as (
    update public.gym_alerts a
       set pushed_at = now()
     where a.id in (
       select x.id from public.gym_alerts x
        where x.pushed_at is null
        order by x.at, x.id
        limit greatest(1, least(coalesce(p_limit, 200), 1000))
        for update skip locked)
    returning a.id, a.gym_id, a.kind, a.amount, a.at, a.refs
  )
  select c.id, c.gym_id, g.name, c.kind, c.amount,
         case when (c.refs ->> 'count') ~ '^[0-9]{1,9}$' then (c.refs ->> 'count')::bigint end,
         c.at, s.id, s.endpoint, s.p256dh, s.auth, s.lang,
         case when c.kind = 'weekly_summary' then c.refs end
    from claimed c
    join public.gyms g on g.id = c.gym_id and g.deleted_at is null
    join public.memberships m
      on m.gym_id = c.gym_id
     and m.status = 'active'
     and m.person_id is not null
     and (m.role = 'owner' or (m.role = 'captain' and 'desk_reports' = any (m.staff_permissions)))
    join public.push_subscriptions s on s.membership_id = m.id
     and (c.kind <> 'weekly_summary' or s.weekly)
   order by c.at desc, c.id desc, s.id
$$;

-- ---------------------------------------------------------------------------
-- 9. The Today card: the newest summary (owner, or captain with desk_reports)
-- ---------------------------------------------------------------------------
-- The payload of the newest summary, or null when there is none or it was made
-- more than 14 days ago.
create function public.weekly_summary_latest(p_gym uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym is null or auth.uid() is null or not private.can_reports(p_gym) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return (
    select w.payload
      from public.gym_weekly_summaries w
     where w.gym_id = p_gym and w.created_at > now() - interval '14 days'
     order by w.week_start desc
     limit 1);
end;
$$;

-- ---------------------------------------------------------------------------
-- 10. Retention (design K10): the 0045 purge plus the summaries (1 year)
-- ---------------------------------------------------------------------------

create or replace function private.desk_purge()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n bigint := 0;
  v_k bigint;
begin
  update public.desk_txs set payload = null
   where payload is not null and status in ('rejected', 'held', 'blocked', 'dropped')
     and received_at < now() - interval '90 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  delete from public.desk_pairing_attempts where at < now() - interval '7 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  delete from public.desk_pairings where expires_at < now() - interval '1 day';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  delete from public.desk_push_limits where minute < now() - interval '1 hour';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  -- Announcements: 90 days, and at once for a soft-deleted gym. The recipients
  -- go with them (cascade).
  delete from public.gym_announcements
   where created_at < now() - interval '90 days'
      or gym_id in (select g.id from public.gyms g where g.deleted_at is not null);
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  -- Push tokens a phone has not refreshed for 60 days.
  delete from public.push_tokens where updated_at < now() - interval '60 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  -- Weekly summaries: one year.
  delete from public.gym_weekly_summaries where week_start < current_date - 365;
  get diagnostics v_k = row_count;
  return v_n + v_k;
end;
$$;

-- ---------------------------------------------------------------------------
-- 11. Grants
-- ---------------------------------------------------------------------------

revoke all on function private.report_range_core(uuid, date, date),
  private.weekly_summary_build(uuid, date), private.weekly_summary_run(timestamptz)
  from public, anon, authenticated, service_role;

revoke all on function public.push_set_weekly(text, boolean), public.weekly_summary_latest(uuid)
  from public, anon;
grant execute on function public.push_set_weekly(text, boolean), public.weekly_summary_latest(uuid)
  to authenticated;

revoke all on function public.push_claim(int) from public, anon, authenticated;
grant execute on function public.push_claim(int) to service_role;
