-- Demo coaching space for App Review (docs/features/online_coaching.md).
--
-- A coaching space (gyms.kind 'coach') marked is_demo works with the demo
-- invite of 0010 as it is. Two things change for it:
--   * the nightly wipe_demo_data() also clears the reviewer's coaching data;
--   * its weekly check-in is open every day, so a review on any weekday can
--     send one (a real space keeps its due day + 2 days window).
--
-- No new tables, grants or policies.

-- 0058 body; only v_day differs: in a demo space the due day is always "today"
-- in the coach's zone, so the window that holds p_at is open.
create or replace function private.checkin_week(p_membership uuid, p_at timestamptz default now())
returns table (week_start date, due date, opens timestamptz, closes timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_day int;
begin
  select m.gym_id,
         case when g.is_demo
           then extract(dow from (p_at at time zone private.coach_zone(m.gym_id)))::int
           else coalesce(m.checkin_weekday, cs.checkin_day, 5)
         end
    into v_gym, v_day
    from public.memberships m
    join public.gyms g on g.id = m.gym_id
    left join public.coach_spaces cs on cs.gym_id = m.gym_id
   where m.id = p_membership;
  if not found then
    return;
  end if;
  return query select * from private.checkin_window(private.coach_zone(v_gym), v_day, p_at);
end;
$$;

revoke all on function private.checkin_week(uuid, timestamptz) from public, anon, authenticated;

-- 0010 body + the coaching data of demo spaces. Memberships, people, body data
-- and Storage objects stay: they belong to the person.
create or replace function public.wipe_demo_data()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sessions bigint;
  v_plans bigint;
  v_reports bigint;
  v_messages bigint;
  v_threads bigint;
  v_checkins bigint;
  v_requests bigint;
  v_payments bigint;
  v_fees bigint;
begin
  delete from public.workout_sessions
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_sessions = row_count;
  delete from public.plans
   where membership_id in (
     select m.id from public.memberships m join public.gyms g on g.id = m.gym_id where g.is_demo
   );
  get diagnostics v_plans = row_count;
  -- Reports first: they hold a copy of the message text.
  delete from public.content_reports
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_reports = row_count;
  delete from public.coach_messages
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_messages = row_count;
  delete from public.coach_threads
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_threads = row_count;
  delete from public.coach_checkins
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_checkins = row_count;
  delete from public.coach_join_requests
   where status = 'pending' and gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_requests = row_count;
  delete from public.coach_payments
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_payments = row_count;
  delete from public.coach_fees
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_fees = row_count;
  return jsonb_build_object(
    'sessions', v_sessions, 'plans', v_plans,
    'reports', v_reports, 'messages', v_messages, 'threads', v_threads,
    'checkins', v_checkins, 'requests', v_requests,
    'payments', v_payments, 'fees', v_fees
  );
end;
$$;

revoke all on function public.wipe_demo_data() from public, anon, authenticated;
grant execute on function public.wipe_demo_data() to service_role;
