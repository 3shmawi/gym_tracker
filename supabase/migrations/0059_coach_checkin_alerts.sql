-- Online coaching C2d: the coach reads the check-in days, and gets one daily
-- Web Push when check-ins wait for a reply (docs/designs/online_coaching.md §6.2).
--
--   * coach_checkin_days(gym): the space's default weekday and each active client's
--     own weekday (null = the space's day). The two columns stay in no table grant;
--     only this owner-only function reads them.
--   * coach_spaces.checkins_alerted_on + the alert kind `checkins_waiting` + the hourly
--     job private.coach_checkins_alert_run(): at most one alert per coaching space per
--     local date, between 09:00 and 21:00 of the coach's zone, only when the coach has
--     alerts on this phone and at least one check-in (a client's current stay, last
--     14 days) waits for a reply. The alert carries a count, never a name.
--   * push_claim (0048) is unchanged: it already sends any alert to the gym's active
--     owner and reads refs.count.
--
-- Docs read 2026-12-20: PostgreSQL 16 "AT TIME ZONE" (timestamptz -> local timestamp,
-- DST-safe), SELECT ... FOR UPDATE SKIP LOCKED; Supabase pg_cron `cron.schedule`
-- (re-scheduling a job with the same name updates it). Web Push is unchanged from 0043.

-- ---------------------------------------------------------------------------
-- 1. The check-in days (owner only)
-- ---------------------------------------------------------------------------
create function public.coach_checkin_days(p_gym uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym is null or not private.i_own_coach(p_gym) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object(
    'ok', true,
    'space_day', (select cs.checkin_day from public.coach_spaces cs where cs.gym_id = p_gym),
    'clients', coalesce((
      select jsonb_agg(jsonb_build_object('membership_id', m.id, 'weekday', m.checkin_weekday)
                       order by m.display_name, m.id)
        from public.memberships m
       where m.gym_id = p_gym and m.role = 'trainee' and m.status = 'active'
    ), '[]'::jsonb));
end;
$$;

revoke all on function public.coach_checkin_days(uuid) from public, anon;
grant execute on function public.coach_checkin_days(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 2. The alert kind and the once-a-day marker
-- ---------------------------------------------------------------------------
alter table public.coach_spaces add column checkins_alerted_on date;
comment on column public.coach_spaces.checkins_alerted_on is
  'The coach''s local date the daily check-ins alert was made for. Server only.';

alter table public.gym_alerts drop constraint gym_alerts_kind_check;
alter table public.gym_alerts add constraint gym_alerts_kind_check check (kind in (
  'void', 'refund', 'check_in_void', 'override', 'discount_over_limit',
  'extended', 'owner_pin_used', 'pin_lockout', 'cash_difference',
  'ops_gap', 'ops_break', 'ops_rollback', 'restore_from_local',
  'desk_conflict', 'late_ops', 'clock_wrong', 'desk_silent', 'desk_paired',
  'app_checkin_pending', 'app_checkin_far', 'weekly_summary', 'member_request',
  'door_code_changed', 'checkins_waiting'
));

-- ---------------------------------------------------------------------------
-- 3. The daily alert (hourly job; takes the time so pgTAP can test fixed moments)
-- ---------------------------------------------------------------------------
create function private.coach_checkins_alert_run(p_at timestamptz default now())
returns int
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_space record;
  v_local timestamp;
  v_n int;
  v_made int := 0;
begin
  for v_space in
    select cs.gym_id
      from public.coach_spaces cs
      join public.gyms g on g.id = cs.gym_id and g.kind = 'coach' and g.deleted_at is null
     order by cs.gym_id
  loop
    begin
      v_local := p_at at time zone private.coach_zone(v_space.gym_id);
      continue when v_local::time < time '09:00' or v_local::time >= time '21:00';

      -- Lock the row so two overlapping runs make one alert; skip it when taken.
      perform 1
        from public.coach_spaces cs
       where cs.gym_id = v_space.gym_id
         and cs.checkins_alerted_on is distinct from v_local::date
         for update skip locked;
      continue when not found;

      -- The coach has alerts on this phone (a later subscription still gets it today).
      continue when not exists (
        select 1
          from public.memberships o
          join public.push_subscriptions s on s.membership_id = o.id
         where o.gym_id = v_space.gym_id and o.role = 'owner' and o.status = 'active'
           and o.person_id is not null);

      select count(*) into v_n
        from public.coach_checkins c
        join public.memberships m on m.id = c.membership_id
       where c.gym_id = v_space.gym_id
         and m.role = 'trainee' and m.status = 'active'
         and c.coach_reply is null
         and c.submitted_at >= m.joined_at
         and c.week_start >= v_local::date - 14;
      continue when v_n = 0;

      update public.coach_spaces
         set checkins_alerted_on = v_local::date
       where gym_id = v_space.gym_id
         and checkins_alerted_on is distinct from v_local::date;
      continue when not found;

      insert into public.gym_alerts (gym_id, kind, refs, seen_at)
      values (v_space.gym_id, 'checkins_waiting', jsonb_build_object('count', v_n), p_at);
      v_made := v_made + 1;
    exception when others then
      raise warning 'coach_checkins_alert % failed', v_space.gym_id;
    end;
  end loop;
  return v_made;
end;
$$;

revoke all on function private.coach_checkins_alert_run(timestamptz)
  from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. The job (0055 body + the hourly alert). The deploy workflow runs
--    `select public.schedule_maintenance();` after `db push`.
-- ---------------------------------------------------------------------------
create or replace function public.schedule_maintenance()
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    return 'pg_cron is not enabled: nothing scheduled';
  end if;
  perform cron.schedule('purge-invite-attempts', '17 3 * * *', 'select public.purge_invite_attempts()');
  perform cron.schedule('wipe-demo-data', '43 2 * * *', 'select public.wipe_demo_data()');
  perform cron.schedule('purge-gym-activity', '29 3 * * *', 'select public.purge_gym_activity()');
  perform cron.schedule('desk-silent-check', '17 * * * *', 'select private.desk_silent_check()');
  perform cron.schedule('desk-purge', '41 3 * * *', 'select private.desk_purge()');
  perform cron.schedule('purge-coach-requests', '53 3 * * *', 'select public.purge_coach_requests()');
  perform cron.schedule('purge-body-tombstones', '59 3 * * *', 'select private.purge_body_tombstones()');
  perform cron.schedule('coach-checkins-alert', '23 * * * *', 'select private.coach_checkins_alert_run()');
  return 'scheduled';
end;
$$;

revoke all on function public.schedule_maintenance() from public, anon, authenticated, service_role;
