-- Effort per set, warm-up sets and the coach's effort target (0069), pgTAP.
-- Spec: docs/designs/set_effort.md. Run: supabase test db   (docs/security.md)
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

create function pg_temp.set(p_extra jsonb) returns text language sql as $$
  select private.sets_problem(jsonb_build_array('{"exercise": "sq", "weight": 100, "reps": 5}'::jsonb || p_extra))
$$;
-- A workout of member 03 on day p_day of May 2026.
create function pg_temp.workout(p_day int, p_sets jsonb) returns void language sql volatile as $$
  insert into public.workout_sessions (client_id, person_id, gym_id, membership_id, day_id, finished_at, sets)
  values ('w' || p_day, 'c0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-00000000000a',
          pg_temp.mid('03'), 'd1', make_timestamptz(2026, 5, p_day, 10, 0, 0, 'UTC'), p_sets)
$$;
grant execute on all functions in schema pg_temp to public;

select plan(39);

-- 1. Plan rules ---------------------------------------------------------
select is(pg_temp.why('{"target_rir": 0}'), null, 'target: the smallest');
select is(pg_temp.why('{"target_rir": 5, "top": 12, "coach_note": "Slow", "target_weight": 60}'), null, 'target: the largest, with every other hint');
select is(pg_temp.why('{"target_rir": 2, "unit": "plate"}'), null, 'target: plates');
select is(pg_temp.why('{"target_rir": 2, "unit": "reps"}'), null, 'target: reps only');
select is(pg_temp.why('{}'), null, 'no target: as before');
select is((select array_agg(distinct pg_temp.why(x::jsonb)) from unnest(array[
  '{"target_rir": -1}', '{"target_rir": 6}', '{"target_rir": 1.5}', '{"target_rir": "2"}', '{"target_rir": true}',
  '{"target_rir": null}', '{"target_rir": []}', '{"target_rir": {}}', '{"target_rir": 1e30}',
  '{"target_rir": "2; drop table plans"}', '{"target_rir": 2, "unit": "seconds"}',
  '{"target_rir": 2, "unit": "cardio", "reps": 1, "secs": 60}']) x),
  array['target rir out of range'], 'bad targets, and holds and cardio, are refused');
select is(pg_temp.why('{"rir": 2}'), 'bad exercise', 'a set key does not belong on an exercise');

-- 2. Set rules ----------------------------------------------------------
select is(pg_temp.set('{}'), null, 'a plain set');
select is(pg_temp.set('{"rir": 0}'), null, 'rir: the smallest');
select is(pg_temp.set('{"rir": 5}'), null, 'rir: the largest');
select is(pg_temp.set('{"warmup": true}'), null, 'a warm-up');
select is((select array_agg(distinct pg_temp.set(x::jsonb)) from unnest(array[
  '{"rir": -1}', '{"rir": 6}', '{"rir": 2.5}', '{"rir": "2"}', '{"rir": null}', '{"rir": true}', '{"rir": []}',
  '{"rir": 1e30}', '{"rir": "2; drop table plans"}',
  '{"warmup": false}', '{"warmup": null}', '{"warmup": 1}', '{"warmup": "true"}', '{"warmup": {}}',
  '{"rir": 2, "warmup": true}', '{"weight": 0, "reps": 1, "secs": 60, "rir": 2}',
  '{"weight": 0, "reps": 1, "meters": 100, "warmup": true}']) x),
  array['bad effort'], 'bad values, both together, and cardio are refused');
select is(pg_temp.set('{"target_rir": 2}'), 'bad set', 'an exercise key does not belong on a set');
select throws_ok($$ select pg_temp.workout(1, '[{"exercise": "sq", "weight": 100, "reps": 5, "rir": 9}]') $$,
  null, null, 'the table refuses it too');

-- 3. Who writes the target ----------------------------------------------
select pg_temp.login('02');
select lives_ok($$ select pg_temp.save('03', pg_temp.one('{"target_rir": 2, "coach_note": "Slow"}')) $$, 'a captain sets it');
select is(pg_temp.stored('03') #>> '{days,0,exercises,0,target_rir}', '2', 'it is stored');
reset role;
select pg_temp.login('03');
select lives_ok($$ select pg_temp.save('03', pg_temp.one('{"sets": 4}')) $$, 'an old app saves without it');
select is(pg_temp.stored('03') #> '{days,0,exercises,0}', pg_temp.ex('e1', '{"sets": 4, "target_rir": 2, "coach_note": "Slow"}'), 'and the target stays');
select lives_ok($$ select pg_temp.save('03', pg_temp.one('{"sets": 4, "target_rir": 5}')) $$, 'a trainee sends another');
select is(pg_temp.stored('03') #>> '{days,0,exercises,0,target_rir}', '2', 'and it is ignored');
select lives_ok($$ select pg_temp.save('03', pg_temp.body(pg_temp.day('d1', pg_temp.ex('e1', '{"sets": 4}'), pg_temp.ex('e2', '{"target_rir": 1}')))) $$, 'a trainee adds an exercise with one');
select ok(not (pg_temp.stored('03') #> '{days,0,exercises,1}') ? 'target_rir', 'which is dropped');
select lives_ok($$ select pg_temp.save('03', pg_temp.one('{"unit": "plate"}')) $$, 'a trainee changes the unit to plates');
select is(pg_temp.stored('03') #>> '{days,0,exercises,0,target_rir}', '2', 'the target stays: it counts reps');
select lives_ok($$ select pg_temp.save('03', pg_temp.one('{"unit": "seconds"}')) $$, 'and to a hold');
select ok(not (pg_temp.stored('03') #> '{days,0,exercises,0}') ? 'target_rir', 'a hold has none');
reset role;
select pg_temp.login('08');
select throws_ok($$ select pg_temp.save('03', pg_temp.one('{"target_rir": 1}')) $$, '42501', null, 'a captain without the permission cannot');
reset role;
select pg_temp.login('09');
select throws_ok($$ select pg_temp.save('06', pg_temp.one('{"target_rir": 1}')) $$, '42501', null, 'nor a coach of another space');
reset role;
set local role anon;
select throws_ok($$ select public.save_plan('e0000000-0000-4000-8000-000000000006', 0, '{}') $$, '42501', null, 'nor anon');
reset role;
select is(private.keep_cardio(
    pg_temp.one('{"unit": "cardio", "reps": 1, "secs": 60}'), pg_temp.one('{"reps": 1, "target_rir": 2}')),
  pg_temp.one('{"unit": "cardio", "reps": 1, "secs": 60}'), 'cardio put back carries no target');

-- 4. Templates and ended memberships drop it ----------------------------
insert into public.plan_templates (gym_id, name, body)
values ('d0000000-0000-4000-8000-00000000000a', '{"ar": "ق", "en": "T"}', pg_temp.one('{"target_rir": 3}'));
select is((select body from public.plan_templates limit 1), pg_temp.one(), 'a template keeps no target');
select pg_temp.login('05');
select lives_ok($$ select pg_temp.save('06', pg_temp.one('{"target_rir": 1}')) $$, 'a coach sets one');
reset role;
update public.memberships set status = 'ended' where id = pg_temp.mid('06');
select is(pg_temp.stored('06'), pg_temp.one(), 'an ended membership loses it');

-- 5. Warm-ups count in no figure ----------------------------------------
update public.plans set body = pg_temp.body(pg_temp.day('d1',
  pg_temp.ex('sq'), pg_temp.ex('bp'), pg_temp.ex('row'))) where membership_id = pg_temp.mid('03');
select pg_temp.workout(1, '[{"exercise": "sq", "weight": 90, "reps": 5}]');
-- Two warm-ups (one heavier than the sets), three sets, one skipped set; the
-- bench press has only a warm-up.
select pg_temp.workout(2, '[
  {"exercise": "sq", "weight": 60, "reps": 5, "warmup": true},
  {"exercise": "sq", "weight": 140, "reps": 1, "warmup": true},
  {"exercise": "sq", "weight": 100, "reps": 5, "rir": 3},
  {"exercise": "sq", "weight": 100, "reps": 5, "rir": 1},
  {"exercise": "sq", "weight": 80, "reps": 8, "rir": 0},
  {"exercise": "sq", "weight": 100, "reps": 0},
  {"exercise": "bp", "weight": 40, "reps": 10, "warmup": true}]');
select pg_temp.workout(3, '[
  {"exercise": "sq", "weight": 105, "reps": 5},
  {"exercise": "sq", "weight": 95, "reps": 5, "rir": 2}]');
select pg_temp.workout(4, '[{"exercise": "sq", "weight": 60, "reps": 5, "warmup": true}]');
select pg_temp.login('01');
select results_eq($$ select sets_done, sets_logged, exercises_done, skipped_exercise_ids, warmup_sets
  from public.member_session_stats where membership_id = pg_temp.mid('03') order by finished_at $$,
  $$ values (1, 1, 1, array['bp', 'row'], 0), (3, 4, 1, array['bp', 'row'], 3), (2, 2, 1, array['bp', 'row'], 0),
            (0, 0, 0, array['sq', 'bp', 'row'], 1) $$, 'the workouts');
select results_eq($$ select exercise_id, top_weight, reps_at_top, sets_done, is_record, rir_at_top, warmup_sets
  from public.member_exercise_progress where membership_id = pg_temp.mid('03') order by finished_at $$,
  $$ values ('sq', 90::numeric, 5, 1, false, null::int, 0), ('sq', 100, 5, 3, true, 1, 2), ('sq', 105, 5, 2, true, null, 0) $$,
  'the exercises: no warm-up top weight or record, and none for only warm-ups');
select is((select sum(sets_done)::int from public.member_weekly_attendance where membership_id = pg_temp.mid('03')),
  6, 'the weeks');
reset role;
select pg_temp.login('09');
select is_empty($$ select 1 from public.member_exercise_progress where membership_id = pg_temp.mid('03') $$, 'another coach sees none of it');
select is_empty($$ select 1 from public.member_session_stats where membership_id = pg_temp.mid('03') $$, 'nor the workouts');
reset role;
set local role anon;
select throws_ok('select 1 from public.member_exercise_progress', '42501', null, 'anon reads nothing');
reset role;

select * from finish();
rollback;
