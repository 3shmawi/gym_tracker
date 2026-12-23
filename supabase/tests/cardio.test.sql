-- Cardio in the plan and the workout: time and distance (migration 0067), pgTAP.
-- Spec: docs/designs/cardio_logging.md. Run: supabase test db   (docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym A: owner (01), captain (02), trainee (03), captain without
--          members_plans (08), a pending trainee (membership 0a)
--   coach space C: coach (05), clients 06, 07, 0b
--   coach space D: coach (09)
-- auth users a0..NN, people c0..NN, memberships e0..NN.
insert into auth.users (id, is_anonymous)
select ('a0000000-0000-4000-8000-0000000000' || n)::uuid, n in ('03', '06', '07', '0b')
  from unnest(array['01', '02', '03', '05', '06', '07', '08', '09', '0b']) as n;
insert into public.people (id, auth_user_id, display_name)
select ('c0000000-0000-4000-8000-0000000000' || n)::uuid, ('a0000000-0000-4000-8000-0000000000' || n)::uuid, 'P' || n
  from unnest(array['01', '02', '03', '05', '06', '07', '08', '09', '0b']) as n;
insert into public.gyms (id, name) values ('d0000000-0000-4000-8000-00000000000a', 'Gym A');
insert into public.gyms (id, name, kind, history_after_end) values
  ('d0000000-0000-4000-8000-00000000000c', 'Coach C', 'coach', 'readable'),
  ('d0000000-0000-4000-8000-00000000000d', 'Coach D', 'coach', 'readable');
insert into public.coach_spaces (gym_id, coach_person_id) values
  ('d0000000-0000-4000-8000-00000000000c', 'c0000000-0000-4000-8000-000000000005'),
  ('d0000000-0000-4000-8000-00000000000d', 'c0000000-0000-4000-8000-000000000009');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at, can_build_own_plan, can_edit_plan, can_edit_targets)
select ('e0000000-0000-4000-8000-0000000000' || m)::uuid, ('d0000000-0000-4000-8000-00000000000' || g)::uuid,
       ('c0000000-0000-4000-8000-0000000000' || m)::uuid, 'M' || m, r, 'active', now(), r = 'trainee', r = 'trainee', r = 'trainee'
  from (values ('01', 'a', 'owner'), ('02', 'a', 'captain'), ('03', 'a', 'trainee'), ('08', 'a', 'captain'),
               ('05', 'c', 'owner'), ('06', 'c', 'trainee'), ('07', 'c', 'trainee'), ('0b', 'c', 'trainee'),
               ('09', 'd', 'owner')) as v (m, g, r);
update public.memberships set staff_permissions = array['members_view'], all_trainees = true
 where id = 'e0000000-0000-4000-8000-000000000008';
insert into public.memberships (id, gym_id, display_name, role, status) values
  ('e0000000-0000-4000-8000-00000000000a', 'd0000000-0000-4000-8000-00000000000a', 'Pending', 'trainee', 'pending');

-- Helpers ------------------------------------------------------------------
create function pg_temp.ex(p_id text default 'e1', p_extra jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object('id', p_id, 'name', jsonb_build_object('ar', p_id, 'en', p_id),
    'sets', 3, 'reps', 10, 'rest', 90, 'step', 2.5, 'superset', false) || p_extra
$$;
create function pg_temp.day(p_id text, variadic p_ex jsonb[]) returns jsonb language sql as $$
  select jsonb_build_object('id', p_id, 'name', jsonb_build_object('ar', p_id, 'en', p_id), 'exercises', to_jsonb(p_ex))
$$;
create function pg_temp.body(variadic p_days jsonb[]) returns jsonb language sql as $$
  select jsonb_build_object('days', to_jsonb(p_days))
$$;
create function pg_temp.one(p_extra jsonb default '{}') returns jsonb language sql as $$
  select pg_temp.body(pg_temp.day('d1', pg_temp.ex('e1', p_extra)))
$$;
create function pg_temp.why(p_extra jsonb) returns text language sql as $$
  select private.plan_problem(pg_temp.one(p_extra))
$$;
create function pg_temp.mid(p_n text) returns uuid language sql immutable as
  $$ select ('e0000000-0000-4000-8000-0000000000' || p_n)::uuid $$;
create function pg_temp.stored(p_n text) returns jsonb language sql stable security definer as
  $$ select body from public.plans where membership_id = pg_temp.mid(p_n) $$;
create function pg_temp.ver(p_n text) returns int language sql stable security definer as
  $$ select version from public.plans where membership_id = pg_temp.mid(p_n) $$;
create function pg_temp.save(p_n text, p_body jsonb) returns jsonb language sql volatile as
  $$ select public.save_plan(pg_temp.mid(p_n), coalesce(pg_temp.ver(p_n), 0), p_body) $$;
create function pg_temp.login(p_n text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a0000000-0000-4000-8000-0000000000' || p_n, 'role', 'authenticated',
    'is_anonymous', p_n in ('03', '06', '07', '0b'))::text, true);
  set local role authenticated;
end;
$$;
grant execute on all functions in schema pg_temp to public;


-- A cardio exercise: 1 round, a 20 minute target unless p_extra says so.
create function pg_temp.cardio(p_id text default 'e1', p_extra jsonb default '{"secs": 1200}') returns jsonb language sql as $$
  select pg_temp.ex(p_id, '{"unit": "cardio", "reps": 1, "sets": 1}'::jsonb || p_extra)
$$;
-- The same exercise as an app that doesn't know cardio sends it.
create function pg_temp.old(p_id text default 'e1', p_extra jsonb default '{}') returns jsonb language sql as $$
  select pg_temp.ex(p_id, '{"reps": 1, "sets": 1}'::jsonb || p_extra)
$$;
create function pg_temp.c(p_extra jsonb) returns text language sql as $$
  select private.plan_problem(pg_temp.body(pg_temp.day('d1', pg_temp.cardio('e1', p_extra))))
$$;
create function pg_temp.d(variadic p_ex jsonb[]) returns jsonb language sql as $$
  select pg_temp.body(pg_temp.day('d1', variadic p_ex))
$$;
create function pg_temp.set(p_extra jsonb default '{}') returns text language sql as $$
  select private.sets_problem(jsonb_build_array(
    '{"exercise": "run", "weight": 0, "reps": 1}'::jsonb || p_extra))
$$;
create function pg_temp.personal(p_body jsonb) returns jsonb language sql volatile as $$
  select public.save_personal_plan(
    coalesce((select version from public.personal_plans where person_id = private.current_person_id()), 0), p_body)
$$;
create function pg_temp.personal_body(p_n text) returns jsonb language sql stable security definer as
  $$ select body from public.personal_plans where person_id = ('c0000000-0000-4000-8000-0000000000' || p_n)::uuid $$;
-- A workout of member 03 on day p_day of May 2026.
create function pg_temp.workout(p_day int, p_sets jsonb) returns void language sql volatile as $$
  insert into public.workout_sessions (client_id, person_id, gym_id, membership_id, day_id, finished_at, sets)
  values ('w' || p_day, 'c0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000a',
          pg_temp.mid('03'), 'd1', make_timestamptz(2026, 5, p_day, 10, 0, 0, 'UTC'), p_sets)
$$;
create function pg_temp.s(p_ex text, p_secs int default null, p_meters int default null,
                          p_weight numeric default 0, p_reps int default 1) returns jsonb language sql as $$
  select jsonb_strip_nulls(jsonb_build_object('exercise', p_ex, 'weight', p_weight, 'reps', p_reps,
                                              'secs', p_secs, 'meters', p_meters))
$$;
grant execute on all functions in schema pg_temp to public;

select plan(63);

-- 1. Plan rules ------------------------------------------------------------
select is(pg_temp.c('{"secs": 1200}'), null, 'a time');
select is(pg_temp.c('{"meters": 5000}'), null, 'a distance');
select is(pg_temp.c('{"secs": 1800, "meters": 5000}'), null, 'both');
select is(pg_temp.c('{"meters": 2000, "dist": "m"}'), null, 'in metres');
select is(pg_temp.c('{"secs": 1}'), null, 'secs: the smallest');
select is(pg_temp.c('{"secs": 36000}'), null, 'secs: the largest');
select is(pg_temp.c('{"meters": 1}'), null, 'meters: the smallest');
select is(pg_temp.c('{"meters": 300000}'), null, 'meters: the largest');
select is(pg_temp.c('{"secs": 60, "coach_note": "Zone 2"}'), null, 'a coach note is allowed');
select is(pg_temp.c('{"secs": 60, "sets": 3}'), null, 'three rounds');

select is((select array_agg(distinct pg_temp.c(x)) from unnest(array[
  '{"secs": 0}', '{"secs": 36001}', '{"secs": -1}', '{"secs": 1.5}', '{"secs": "60"}', '{"secs": true}',
  '{"secs": null}', '{"secs": []}', '{"secs": "1; drop table plans"}', '{"secs": 1e30}',
  '{"meters": 0}', '{"meters": 300001}', '{"meters": 10.5}', '{"meters": "5000"}', '{"meters": false}',
  '{"meters": null}', '{"meters": {}}', '{"secs": 60, "meters": null}', '{"secs": null, "meters": 100}',
  '{}', '{"dist": "m"}',
  '{"meters": 100, "dist": "km"}', '{"meters": 100, "dist": "M"}', '{"meters": 100, "dist": null}',
  '{"meters": 100, "dist": 1}', '{"meters": 100, "dist": "m''; --"}',
  '{"secs": 60, "reps": 2}', '{"secs": 60, "top": 1}', '{"secs": 60, "top": 5}']::jsonb[]) as x),
  array['bad cardio target'], 'every bad cardio target is refused');
select is(pg_temp.c('{"secs": 60, "target_weight": 5}'), 'target weight out of range', 'no target weight');
select is(pg_temp.c('{"secs": 60, "speed": 5}'), 'bad exercise', 'an unknown key');
select is(pg_temp.c('{"secs": 60, "reps": "1"}'), 'reps out of range', 'reps as text');

select is((select array_agg(distinct pg_temp.why(x)) from unnest(array[
  '{"secs": 60}', '{"meters": 100}', '{"dist": "m"}', '{"secs": null}', '{"unit": "kg", "secs": 60}',
  '{"unit": "seconds", "secs": 60}', '{"unit": "reps", "meters": 100}', '{"meters": "<script>"}']::jsonb[]) as x),
  array['bad cardio target'], 'the keys belong to cardio alone');
select is(pg_temp.why('{"unit": "Cardio", "secs": 60, "reps": 1}'), 'bad unit', 'the unit is exact');

-- 2. Set rules ---------------------------------------------------------------
select is(pg_temp.set('{"secs": 1780}'), null, 'a time');
select is(pg_temp.set('{"meters": 5000}'), null, 'a distance');
select is(pg_temp.set('{"secs": 1780, "meters": 5000}'), null, 'both');
select is(pg_temp.set('{"secs": 1, "meters": 1}'), null, 'the smallest');
select is(pg_temp.set('{"secs": 36000, "meters": 300000}'), null, 'the largest');
select is((select array_agg(distinct pg_temp.set(x)) from unnest(array[
  '{"secs": 0}', '{"secs": 36001}', '{"secs": 1.5}', '{"secs": "60"}', '{"secs": null}', '{"secs": true}',
  '{"meters": 0}', '{"meters": 300001}', '{"meters": 0.5}', '{"meters": "5 km"}', '{"meters": null}',
  '{"meters": "1; drop table plans"}', '{"secs": 60, "meters": null}',
  '{"secs": 60, "weight": 5}', '{"secs": 60, "reps": 0}', '{"secs": 60, "reps": 2}']::jsonb[]) as x),
  array['bad cardio result'], 'every bad cardio result is refused');
select is(pg_temp.set('{"secs": 60, "pace": 5}'), 'bad set', 'an extra key');
select is(pg_temp.set('{"secs": 60, "weight": "0"}'), 'weight out of range', 'weight as text');
select is(pg_temp.set('{"weight": 100, "reps": 8}'), null, 'an old set is still fine');

-- 3. A client's old app --------------------------------------------------------
select ok(not exists (
  select 1 from unnest(array['anon', 'authenticated']) as r
   where has_function_privilege(r, 'private.keep_cardio(jsonb, jsonb)', 'execute')),
  'anon and authenticated cannot run the helper');

create temp table f as select
  pg_temp.d(pg_temp.cardio('e1', '{"secs": 1800, "meters": 5000, "dist": "m"}'), pg_temp.ex('e2')) as plan,
  pg_temp.d(pg_temp.old('e1'), pg_temp.ex('e2')) as old;
grant select on f to public;

select pg_temp.login('07');
select lives_ok($$ select pg_temp.save('07', (select old from f)) $$, 'a first save: nothing to keep');
select is(pg_temp.stored('07'), (select old from f), 'stored as sent');
reset role;

select pg_temp.login('02');
select lives_ok($$ select pg_temp.save('03', (select plan from f)) $$, 'a captain prescribes cardio');
reset role;
select pg_temp.login('03');
select is(pg_temp.save('03', (select old from f))->>'version', '1', 'an unchanged old-app save: no new version');
select is(pg_temp.save('03', pg_temp.d(pg_temp.old('e1', '{"unit": "kg", "target_weight": 20, "top": 5}'), pg_temp.ex('e2')))->>'version', '1',
  'a sent target weight and top are dropped');
select lives_ok($$ select pg_temp.save('03', pg_temp.d(pg_temp.old('e1', '{"rest": 30, "reps": 8}'), pg_temp.ex('e2'))) $$,
  'an old app changes the rest');
select is(pg_temp.stored('03'),
  pg_temp.d(pg_temp.cardio('e1', '{"secs": 1800, "meters": 5000, "dist": "m", "rest": 30}'), pg_temp.ex('e2')),
  'the target stays, the rest is stored');
select lives_ok($$ select pg_temp.save('03', pg_temp.d(pg_temp.cardio('e1', '{"secs": 900}'), pg_temp.ex('e2'))) $$,
  'a new app changes the target');
select is(pg_temp.stored('03'), pg_temp.d(pg_temp.cardio('e1', '{"secs": 900}'), pg_temp.ex('e2')),
  'secs changed, the distance is gone');
reset role;

-- A manager on an old app.
select pg_temp.login('02');
select pg_temp.save('03', (select plan from f));
select lives_ok($$ select pg_temp.save('03', pg_temp.d(pg_temp.ex('e2'), pg_temp.old('e1', '{"sets": 3}'))) $$, 'a manager saves from an old app');
select is(pg_temp.stored('03'),
  pg_temp.d(pg_temp.ex('e2'), pg_temp.cardio('e1', '{"secs": 1800, "meters": 5000, "dist": "m", "sets": 3}')),
  'the target stays, the sent order and sets are stored');
select lives_ok($$ select pg_temp.save('03', pg_temp.d(pg_temp.ex('e2'))) $$, 'the exercise is deleted');
select is(pg_temp.stored('03'), pg_temp.d(pg_temp.ex('e2')), 'and stays deleted');
select pg_temp.save('03', (select plan from f));
select pg_temp.save('03', pg_temp.body(pg_temp.day('d1', pg_temp.ex('e2')), pg_temp.day('d2', pg_temp.old('e1'))));
select is(pg_temp.stored('03'), pg_temp.body(pg_temp.day('d1', pg_temp.ex('e2')), pg_temp.day('d2', pg_temp.old('e1'))),
  'moved to another day by an old app: a kg exercise');

-- Delete, then the same id again: the stored plan no longer has it.
select pg_temp.save('03', (select plan from f));
select pg_temp.save('03', pg_temp.d(pg_temp.ex('e2')));
select pg_temp.save('03', (select old from f));
select is(pg_temp.stored('03'), (select old from f), 'deleted then added again: nothing to bring back');
-- Re-added with its own target.
select pg_temp.save('03', (select plan from f));
select is(pg_temp.stored('03'), (select plan from f), 'the same id as cardio again');
reset role;

-- 4. Rights ------------------------------------------------------------------------
update public.memberships set can_edit_targets = true, can_edit_plan = false where id = pg_temp.mid('03');
select pg_temp.login('03');
select lives_ok($$ select pg_temp.save('03', pg_temp.d(pg_temp.cardio('e1', '{"secs": 600}'), pg_temp.ex('e2'))) $$,
  'targets only: a cardio target can change');
select throws_ok($$ select pg_temp.save('03', pg_temp.d(pg_temp.cardio('e1', '{"secs": 600}'), pg_temp.ex('e2'), pg_temp.cardio('e3'))) $$,
  '42501', 'forbidden', 'targets only: no new exercise');
select throws_ok($$ select pg_temp.save('03', pg_temp.d(pg_temp.cardio('e1', '{"secs": 0}'), pg_temp.ex('e2'))) $$,
  '22023', 'invalid_plan: bad cardio target', 'a bad target is refused');
reset role;
update public.memberships set can_edit_plan = true where id = pg_temp.mid('03');

-- 5. An ended membership --------------------------------------------------------------
select pg_temp.login('05');
select pg_temp.save('06', (select plan from f));
reset role;
update public.memberships set status = 'ended' where id = pg_temp.mid('06');
select pg_temp.login('05');
select lives_ok($$ select pg_temp.save('06', (select old from f)) $$, 'a manager saves on an ended membership');
select is(pg_temp.stored('06'), (select plan from f), 'the target stays');
reset role;

-- 6. The personal plan ------------------------------------------------------------------
select pg_temp.login('03');
select lives_ok($$ select pg_temp.personal((select old from f)) $$, 'a first personal plan');
select is(pg_temp.personal_body('03'), (select old from f), 'stored as sent');
select is(pg_temp.personal((select plan from f))->>'version', '2', 'a new app adds the targets');
select is(pg_temp.personal((select old from f))->>'version', '2', 'an unchanged old-app save: no new version');
select is(pg_temp.personal(pg_temp.d(pg_temp.old('e1', '{"rest": 30}'), pg_temp.ex('e2')))->>'version', '3', 'an old app changes the rest');
select is(pg_temp.personal_body('03'),
  pg_temp.d(pg_temp.cardio('e1', '{"secs": 1800, "meters": 5000, "dist": "m", "rest": 30}'), pg_temp.ex('e2')),
  'the target is kept');
select pg_temp.personal(pg_temp.d(pg_temp.ex('e2')));
select is(pg_temp.personal_body('03'), pg_temp.d(pg_temp.ex('e2')), 'a deleted exercise stays deleted');
select lives_ok($$ select pg_temp.personal(pg_temp.one()) $$, 'a plan from before still saves');
reset role;
select pg_temp.login('07');
select lives_ok($$ select pg_temp.save('07', pg_temp.one()) $$, 'and as a gym plan');
reset role;

-- 7. The progress view ---------------------------------------------------------------------
-- Workout 1: a bare 20 kg x 1 before any cardio, and a lift.
select pg_temp.workout(1, jsonb_build_array(pg_temp.s('run', p_weight => 10), pg_temp.s('bench', p_weight => 50, p_reps => 8)));
-- Workout 2: the longer distance wins, then the faster of equal ones.
select pg_temp.workout(2, jsonb_build_array(pg_temp.s('run', 100, 1000), pg_temp.s('run', 1900, 5000),
  pg_temp.s('run', 1800, 5000), pg_temp.s('run', p_meters => 5000), pg_temp.s('run', 9000),
  pg_temp.s('bench', p_weight => 60, p_reps => 8)));
-- Workout 3: no distance at all, the longer time.
select pg_temp.workout(3, jsonb_build_array(pg_temp.s('run', 600), pg_temp.s('run', 900), pg_temp.s('run', 300)));
-- Workout 4: an old app logs a heavier bare set.
select pg_temp.workout(4, jsonb_build_array(pg_temp.s('run', p_weight => 20)));
-- Workout 5: an untimed distance beats a shorter timed one.
select pg_temp.workout(5, jsonb_build_array(pg_temp.s('run', 100, 1000), pg_temp.s('run', p_meters => 2000)));

select pg_temp.login('02');
create temp view v as
  select extract(day from finished_at at time zone 'UTC')::int as n, *
    from public.member_exercise_progress where membership_id = pg_temp.mid('03');
select results_eq($$ select n, cardio_secs, cardio_meters, is_cardio, is_record, sets_done from v where exercise_id = 'run' order by n $$,
  $$ values (1, null::int, null::int, true, false, 1), (2, 1800, 5000, true, false, 5), (3, 900, null::int, true, false, 3),
            (4, null::int, null::int, true, false, 1), (5, null::int, 2000, true, false, 2) $$,
  'best round, bare sets, no weight record for cardio');
select results_eq($$ select n, cardio_secs, cardio_meters, is_cardio, is_record, top_weight from v where exercise_id = 'bench' order by n $$,
  $$ values (1, null::int, null::int, false, false, 50::numeric), (2, null::int, null::int, false, true, 60::numeric) $$,
  'a strength record still works');
reset role;
drop view v;

select ok((select reloptions @> array['security_invoker=true'] from pg_class where oid = 'public.member_exercise_progress'::regclass),
  'the view still runs as the reader');
select pg_temp.login('09');
select is((select count(*)::int from public.member_exercise_progress), 0, 'another gym reads nothing');
reset role;
set local role anon;
select throws_ok($$ select * from public.member_exercise_progress $$, '42501', null, 'anon cannot read it');
reset role;

-- A workout from before, and a cardio one, uploaded by the member.
select pg_temp.login('03');
select lives_ok($$ insert into public.workout_sessions (client_id, person_id, day_id, finished_at, sets)
  values ('solo', 'c0000000-0000-4000-8000-000000000003', 'd1', now(),
          '[{"exercise": "bench", "weight": 50, "reps": 8}, {"exercise": "run", "weight": 0, "reps": 1, "secs": 60}]') $$,
  'an old set and a cardio set are accepted');
select throws_ok($$ insert into public.workout_sessions (client_id, person_id, day_id, finished_at, sets)
  values ('bad', 'c0000000-0000-4000-8000-000000000003', 'd1', now(),
          '[{"exercise": "run", "weight": 100, "reps": 1, "secs": 60}]') $$,
  '22023', 'invalid_session: bad cardio result', 'a bad cardio set is refused');
reset role;

select * from finish();
rollback;
