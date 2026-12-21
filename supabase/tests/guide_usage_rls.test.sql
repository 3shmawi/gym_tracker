-- In-app guide quota (pgTAP, migration 0063).
-- Run: supabase test db   (docs/designs/in_app_guide.md §7.3)
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, is_anonymous) values
  ('a6300000-0000-4000-8000-000000000001', false),
  ('a6300000-0000-4000-8000-000000000002', false),
  ('a6300000-0000-4000-8000-000000000003', false),
  ('a6300000-0000-4000-8000-000000000004', false);

create function pg_temp.login(p_n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a6300000-0000-4000-8000-00000000000' || p_n,
    'role', 'authenticated', 'is_anonymous', false)::text, true);
  set local role authenticated;
end;
$$;
create function pg_temp.anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;
end;
$$;
create function pg_temp.back() returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claims', '', true);
end;
$$;
-- Take n questions as user p_u; returns the last answer.
create function pg_temp.take(p_n int) returns text language plpgsql as $$
declare r text;
begin
  for i in 1..p_n loop
    r := public.guide_take_quota();
  end loop;
  return r;
end;
$$;
grant execute on function pg_temp.login(int), pg_temp.anon(), pg_temp.back(), pg_temp.take(int) to public;

-- Shape -----------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.guide_usage'::regclass), 'guide_usage has RLS on');
select ok((select relrowsecurity from pg_class where oid = 'public.guide_usage_total'::regclass), 'guide_usage_total has RLS on');
select is((select count(*)::int from pg_policies where tablename in ('guide_usage', 'guide_usage_total')), 0, 'and no policy at all');
select is(private.guide_daily_limit(), 30, 'daily limit is 30');
select is(private.guide_total_limit(), 200, 'total limit is 200');

-- anon ------------------------------------------------------------------
select pg_temp.anon();
select throws_ok($$ select public.guide_take_quota() $$, '42501', null, 'anon cannot take quota');
select throws_ok($$ select public.guide_give_back_quota() $$, '42501', null, 'anon cannot give quota back');
select throws_ok($$ select * from public.guide_usage $$, '42501', null, 'anon cannot read guide_usage');
select throws_ok($$ select * from public.guide_usage_total $$, '42501', null, 'anon cannot read guide_usage_total');
select pg_temp.back();

-- authenticated: no direct table access ------------------------------------
select pg_temp.login(1);
select throws_ok($$ select * from public.guide_usage $$, '42501', null, 'authenticated cannot select guide_usage');
select throws_ok($$ select * from public.guide_usage_total $$, '42501', null, 'authenticated cannot select guide_usage_total');
select throws_ok($$ insert into public.guide_usage (user_id, day) values ('a6300000-0000-4000-8000-000000000001', current_date) $$, '42501', null, 'authenticated cannot insert guide_usage');
select throws_ok($$ insert into public.guide_usage_total (day) values (current_date) $$, '42501', null, 'authenticated cannot insert guide_usage_total');
select throws_ok($$ update public.guide_usage set count = 0 $$, '42501', null, 'authenticated cannot update guide_usage');
select throws_ok($$ update public.guide_usage_total set count = 0 $$, '42501', null, 'authenticated cannot update guide_usage_total');
select throws_ok($$ delete from public.guide_usage $$, '42501', null, 'authenticated cannot delete guide_usage');
select throws_ok($$ delete from public.guide_usage_total $$, '42501', null, 'authenticated cannot delete guide_usage_total');
select throws_ok($$ select private.guide_daily_limit() $$, '42501', null, 'and cannot call the private limits');
select pg_temp.back();

-- The daily limit ---------------------------------------------------------
select pg_temp.login(1);
select is(pg_temp.take(30), 'ok', 'user 1: the 30th question is still ok');
select is(public.guide_take_quota(), 'limit', 'user 1: the 31st is over the limit');
select is(public.guide_take_quota(), 'limit', 'and stays over it');
select public.guide_give_back_quota();
select is(public.guide_take_quota(), 'ok', 'a give back frees exactly one');
select is(public.guide_take_quota(), 'limit', 'and then it is full again');
select pg_temp.back();

select is((select count from public.guide_usage where user_id = 'a6300000-0000-4000-8000-000000000001' and day = (now() at time zone 'utc')::date), 30, 'user 1 counted 30');
select is((select count from public.guide_usage_total where day = (now() at time zone 'utc')::date), 30, 'the total counted 30');

-- Another user is unaffected ---------------------------------------------------
select pg_temp.login(2);
select is(public.guide_take_quota(), 'ok', 'user 2 can still ask');
select pg_temp.back();
select is((select count from public.guide_usage where user_id = 'a6300000-0000-4000-8000-000000000002'), 1, 'user 2 counted 1');
select is((select count from public.guide_usage_total where day = (now() at time zone 'utc')::date), 31, 'the total is 31');

-- Give back never goes below 0 ----------------------------------------------------
select pg_temp.login(3);
select lives_ok($$ select public.guide_give_back_quota() $$, 'give back with no row is a no-op');
select pg_temp.back();
select is((select count(*)::int from public.guide_usage where user_id = 'a6300000-0000-4000-8000-000000000003'), 0, 'and creates no row');
select is((select count from public.guide_usage_total where day = (now() at time zone 'utc')::date), 31, 'and leaves the total alone');
select pg_temp.login(3);
select is(public.guide_take_quota(), 'ok', 'user 3 asks once');
select public.guide_give_back_quota();
select public.guide_give_back_quota();
select public.guide_give_back_quota();
select pg_temp.back();
select is((select count from public.guide_usage where user_id = 'a6300000-0000-4000-8000-000000000003'), 0, 'repeated give backs stop at 0');
select is((select count from public.guide_usage_total where day = (now() at time zone 'utc')::date), 31, 'the total stops at what the others used');

-- The total limit -------------------------------------------------------------
update public.guide_usage_total set count = 200 where day = (now() at time zone 'utc')::date;
select pg_temp.login(4);
select is(public.guide_take_quota(), 'limit', 'a fresh user is refused when the total is used up');
select pg_temp.back();
select is((select count(*)::int from public.guide_usage where user_id = 'a6300000-0000-4000-8000-000000000004' and count > 0), 0, 'and nothing was counted for them');

-- No user ----------------------------------------------------------------------
select set_config('request.jwt.claims', '', true);
select is(public.guide_take_quota(), 'no_user', 'no uid: no_user');
select lives_ok($$ select public.guide_give_back_quota() $$, 'no uid: give back does nothing');

-- Retention --------------------------------------------------------------------
insert into public.guide_usage (user_id, day, count) values
  ('a6300000-0000-4000-8000-000000000004', (now() at time zone 'utc')::date - 8, 5),
  ('a6300000-0000-4000-8000-000000000004', (now() at time zone 'utc')::date - 7, 5),
  ('a6300000-0000-4000-8000-000000000004', (now() at time zone 'utc')::date - 1, 5);
insert into public.guide_usage_total (day, count) values
  ((now() at time zone 'utc')::date - 8, 5),
  ((now() at time zone 'utc')::date - 7, 5);
select is(private.purge_guide_usage(), 2, 'purge removes the two rows older than 7 days');
select is((select count(*)::int from public.guide_usage where user_id = 'a6300000-0000-4000-8000-000000000004'), 3, 'recent usage rows stay (today, 7 days, 1 day)');
select is((select count(*)::int from public.guide_usage_total), 2, 'today and the 7-day-old total stay');

-- Deleting a user removes their rows ----------------------------------------------
delete from auth.users where id = 'a6300000-0000-4000-8000-000000000001';
select is((select count(*)::int from public.guide_usage where user_id = 'a6300000-0000-4000-8000-000000000001'), 0, 'a deleted user leaves no usage row');

-- Jobs ---------------------------------------------------------------------------
select ok(pg_get_functiondef('public.schedule_maintenance()'::regprocedure) like '%purge-guide-usage%', 'schedule_maintenance schedules the guide purge');
select ok((select prosrc like '%purge-invite-attempts%' and prosrc like '%wipe-demo-data%' and prosrc like '%purge-gym-activity%' and prosrc like '%desk-silent-check%' and prosrc like '%desk-purge%' and prosrc like '%purge-coach-requests%' and prosrc like '%purge-body-tombstones%' and prosrc like '%coach-checkins-alert%' and prosrc like '%purge-coach-threads%' from pg_proc where oid = 'public.schedule_maintenance()'::regprocedure), 'and still every earlier job');
select ok(not has_function_privilege('authenticated', 'public.schedule_maintenance()', 'execute'), 'schedule_maintenance keeps its grants (nobody)');

select * from finish();
rollback;
