-- In-app guide quota (docs/designs/in_app_guide.md §7.3, migration 0063).
--
-- The `guide` Edge Function asks the model only after `guide_take_quota()`
-- says 'ok', and gives the count back when the model fails. Nothing about the
-- question or the answer is stored: only how many were asked today, per user
-- and in total. The tables have RLS on and no policy: only the two security
-- definer functions below touch them.

-- ---------------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------------
create table public.guide_usage (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  count int not null default 0 check (count >= 0),
  primary key (user_id, day)
);

create table public.guide_usage_total (
  day date primary key,
  count int not null default 0 check (count >= 0)
);

alter table public.guide_usage enable row level security;
alter table public.guide_usage_total enable row level security;

revoke all on table public.guide_usage from anon, authenticated;
revoke all on table public.guide_usage_total from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. The limits: the only place they live
-- ---------------------------------------------------------------------------
create function private.guide_daily_limit()
returns int
language sql
immutable
as $$ select 30 $$;

create function private.guide_total_limit()
returns int
language sql
immutable
as $$ select 200 $$;

revoke all on function private.guide_daily_limit() from public, anon, authenticated, service_role;
revoke all on function private.guide_total_limit() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Take one question from today's quota
--    'ok' | 'limit' | 'no_user'. Both counters move together, or neither.
-- ---------------------------------------------------------------------------
create function public.guide_take_quota()
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_day date := (now() at time zone 'utc')::date;
  v_user int;
  v_total int;
begin
  if v_uid is null then
    return 'no_user';
  end if;

  -- Make sure both rows exist, then lock them in a fixed order (total first,
  -- then the user) so two requests can't deadlock or both pass the check.
  insert into public.guide_usage_total (day) values (v_day) on conflict do nothing;
  insert into public.guide_usage (user_id, day) values (v_uid, v_day) on conflict do nothing;

  select count into v_total from public.guide_usage_total where day = v_day for update;
  select count into v_user from public.guide_usage where user_id = v_uid and day = v_day for update;

  if v_user >= private.guide_daily_limit() or v_total >= private.guide_total_limit() then
    return 'limit';
  end if;

  update public.guide_usage_total set count = count + 1 where day = v_day;
  update public.guide_usage set count = count + 1 where user_id = v_uid and day = v_day;
  return 'ok';
end;
$$;

revoke all on function public.guide_take_quota() from public, anon;
grant execute on function public.guide_take_quota() to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Give one back when the model did not answer (never below 0)
-- ---------------------------------------------------------------------------
create function public.guide_give_back_quota()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_day date := (now() at time zone 'utc')::date;
begin
  if v_uid is null then
    return;
  end if;
  -- Only when the user has a counted question today: otherwise the total
  -- would drop for a question that was never counted.
  update public.guide_usage set count = count - 1
   where user_id = v_uid and day = v_day and count > 0;
  if found then
    update public.guide_usage_total set count = count - 1
     where day = v_day and count > 0;
  end if;
end;
$$;

revoke all on function public.guide_give_back_quota() from public, anon;
grant execute on function public.guide_give_back_quota() to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Retention: keep a week, the daily job removes the rest
-- ---------------------------------------------------------------------------
create function private.purge_guide_usage()
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_day date := (now() at time zone 'utc')::date - 7;
  v_n int;
  v_k int;
begin
  delete from public.guide_usage where day < v_day;
  get diagnostics v_n = row_count;
  delete from public.guide_usage_total where day < v_day;
  get diagnostics v_k = row_count;
  return v_n + v_k;
end;
$$;

revoke all on function private.purge_guide_usage() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6. The jobs (0060 body + the guide purge)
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
  perform cron.schedule('purge-coach-threads', '7 4 * * *', 'select private.purge_coach_threads()');
  perform cron.schedule('purge-guide-usage', '13 4 * * *', 'select private.purge_guide_usage()');
  return 'scheduled';
end;
$$;

revoke all on function public.schedule_maintenance() from public, anon, authenticated, service_role;
