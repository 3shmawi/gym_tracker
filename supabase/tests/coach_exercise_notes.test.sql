-- A coach's note and target weight on a plan exercise (migration 0066), pgTAP.
-- Spec: docs/designs/coach_exercise_notes.md. Run: supabase test db   (docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym A: owner (01), captain (02), trainee (03), captain without
--          members_plans (08), a pending trainee (membership 0a)
--   coach space C: coach (05), clients 06, 07, 0b
--   coach space D: coach (09)
-- auth users a0..NN, people c0..NN, memberships e0..NN. Staff have permanent
-- sessions; clients are anonymous users.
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
create function pg_temp.note(p_note text) returns text language sql as $$
  select pg_temp.why(jsonb_build_object('coach_note', p_note))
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

-- The coach's fields used below, and a plan that has them.
create temp table f as select
  '{"coach_note": "Knees out", "target_weight": 100}'::jsonb as fields,
  pg_temp.one('{"coach_note": "Knees out", "target_weight": 100}') as plan;
grant select on f to public;

select plan(84);

-- 1. The validator ---------------------------------------------------------
select is(pg_temp.why('{}'), null, 'a plan without the keys');
select is(pg_temp.why((select fields from f)), null, 'both keys');
select is(pg_temp.note(repeat('ش', 200)), null, '200 Arabic characters');
select is(pg_temp.note(repeat('💪', 200)), null, '200 emoji');
select is(pg_temp.note(repeat('x', 201)), 'bad coach note', '201 characters');
select is(pg_temp.note(''), 'bad coach note', 'empty');
select is(pg_temp.note('   '), 'bad coach note', 'spaces only');
select is(pg_temp.note(' a'), 'bad coach note', 'a leading space');
select is(pg_temp.note('a' || chr(10)), 'bad coach note', 'a trailing line break');
select is(pg_temp.note(chr(160) || 'a'), 'bad coach note', 'a leading no-break space');
select is(pg_temp.note('a' || chr(160)), 'bad coach note', 'a trailing no-break space');
select is(pg_temp.note('a' || chr(65279)), 'bad coach note', 'a trailing U+FEFF');
select is(pg_temp.note('Knees out' || chr(10) || 'pause 1 s'), null, 'a line break inside');
select is(pg_temp.note('a' || chr(9) || 'b'), 'bad coach note', 'a tab');
select is(pg_temp.note('a' || chr(13) || 'b'), 'bad coach note', 'a carriage return');
select is(pg_temp.note('a' || chr(7) || 'b'), 'bad coach note', 'a control character');
select is(pg_temp.note('a' || chr(8232) || 'b'), 'bad coach note', 'U+2028');
select is(pg_temp.note('a' || chr(8233) || 'b'), 'bad coach note', 'U+2029');
select is(pg_temp.note('a' || chr(8238) || 'b'), 'bad coach note', 'a direction override');
select is(pg_temp.note('a' || chr(8206) || 'b'), 'bad coach note', 'a direction mark');
select is(pg_temp.note('<script>alert(1)</script>''; drop table plans; --'), null, 'HTML and SQL-like text is just text');
select is(pg_temp.why('{"coach_note": 5}'), 'bad coach note', 'a note that is a number');
select is(pg_temp.why('{"coach_note": ["a"]}'), 'bad coach note', 'a note that is an array');
select is(pg_temp.why('{"coach_note": null}'), 'bad coach note', 'a null note');
select is(pg_temp.why('{"target_weight": 0.01}'), null, 'kg: the smallest');
select is(pg_temp.why('{"target_weight": 72.55}'), null, 'kg: two decimals');
select is(pg_temp.why('{"target_weight": 1000, "unit": "kg"}'), null, 'kg: the largest');
select is(pg_temp.why('{"target_weight": 0}'), 'target weight out of range', 'kg: zero');
select is(pg_temp.why('{"target_weight": -5}'), 'target weight out of range', 'kg: negative');
select is(pg_temp.why('{"target_weight": 1000.01}'), 'target weight out of range', 'kg: above the limit');
select is(pg_temp.why('{"target_weight": 1.005}'), 'target weight out of range', 'kg: three decimals');
select is(pg_temp.why('{"target_weight": 7, "unit": "plate"}'), null, 'plate: whole');
select is(pg_temp.why('{"target_weight": 7.5, "unit": "plate"}'), 'target weight out of range', 'plate: a fraction');
select is(pg_temp.why('{"target_weight": 1001, "unit": "plate"}'), 'target weight out of range', 'plate: above the limit');
select is(pg_temp.why('{"target_weight": 5, "unit": "reps"}'), 'target weight out of range', 'never for reps');
select is(pg_temp.why('{"target_weight": 5, "unit": "seconds"}'), 'target weight out of range', 'never for seconds');
select is(pg_temp.why('{"target_weight": "100"}'), 'target weight out of range', 'a string');
select is(pg_temp.why('{"target_weight": "1; drop table plans"}'), 'target weight out of range', 'injection-like text');
select is(pg_temp.why('{"target_weight": null}'), 'target weight out of range', 'a null weight');

-- 2. The helpers -------------------------------------------------------------
select is(private.strip_coach_fields((select plan from f)), pg_temp.one(), 'strip removes both');
select is(
  (select array_agg(private.strip_coach_fields(b) is not distinct from b)
     from unnest(array['1', '"x"', '[]', '{}', '{"days": 1}', '{"days": [1, "x"]}',
                       '{"days": [{"exercises": {}}]}', '{"days": [{"exercises": [1, "coach_note"]}]}',
                       '{"days": [{"exercises": []}]}']::jsonb[]) as b),
  array_fill(true, array[9]), 'strip leaves a wrong shape as it is');
select ok(not exists (
  select 1 from unnest(array['anon', 'authenticated']) as r,
    unnest(array['private.strip_coach_fields(jsonb)', 'private.keep_coach_fields(jsonb, jsonb)',
                 'private.plans_end_coach_fields()']) as fn
   where has_function_privilege(r, fn, 'execute')), 'anon and authenticated cannot run the helpers');

-- 3. Managers ------------------------------------------------------------------
select pg_temp.login('02');
select lives_ok($$ select pg_temp.save('03', (select plan from f)) $$, 'a captain sets the fields');
select is(pg_temp.stored('03'), (select plan from f), 'stored as sent');
select lives_ok($$ select pg_temp.save('0a', (select plan from f)) $$, 'a pending member can get a plan');
select is(pg_temp.stored('0a'), (select plan from f), 'and keeps the fields');
reset role;
select pg_temp.login('08');
select throws_ok($$ select pg_temp.save('03', pg_temp.one()) $$, '42501', 'forbidden', 'a captain without members_plans cannot');
reset role;
select pg_temp.login('09');
select throws_ok($$ select public.save_plan(pg_temp.mid('06'), 0, (select plan from f)) $$, '42501', 'forbidden', 'a coach of another space cannot');
reset role;

-- 4. A client's save -----------------------------------------------------------
select pg_temp.login('03');
select is(pg_temp.save('03', pg_temp.one())->>'version', '1', 'nothing changed: no new version');
select is(pg_temp.save('03', pg_temp.one('{"coach_note": "forged", "target_weight": 1}'))->>'version', '1', 'forged values change nothing');
select lives_ok($$ select pg_temp.save('03', pg_temp.one('{"sets": 4}')) $$, 'an old app changes the sets');
select is(pg_temp.stored('03'), pg_temp.one('{"sets": 4, "coach_note": "Knees out", "target_weight": 100}'), 'the fields stay');
select lives_ok($$ select pg_temp.save('03', pg_temp.one('{"sets": 5, "coach_note": "forged", "target_weight": 1}')) $$, 'a forged save with a real change');
select is(pg_temp.stored('03'), pg_temp.one('{"sets": 5, "coach_note": "Knees out", "target_weight": 100}'), 'keeps the stored values');
select throws_ok($$ select public.save_plan(pg_temp.mid('03'), 1, pg_temp.one()) $$, 'P0001', 'plan_changed', 'a stale save still answers plan_changed');
select lives_ok($$ select pg_temp.save('03', pg_temp.one('{"unit": "plate"}')) $$, 'the unit changes');
select is(pg_temp.stored('03'), pg_temp.one('{"unit": "plate", "coach_note": "Knees out"}'), 'the target goes, the note stays');
reset role;

-- The same exercise id in two days: each keeps its own.
select pg_temp.login('02');
select pg_temp.save('03', pg_temp.body(
  pg_temp.day('d1', pg_temp.ex('e1', '{"coach_note": "one"}'), pg_temp.ex('e2', '{"target_weight": 50}')),
  pg_temp.day('d2', pg_temp.ex('e1', '{"coach_note": "two", "unit": "kg"}'))));
reset role;
select pg_temp.login('03');
select pg_temp.save('03', pg_temp.body(
  pg_temp.day('d2', pg_temp.ex('e1')),
  pg_temp.day('d1', pg_temp.ex('e1'), pg_temp.ex('e2', '{"unit": "kg"}'))));
select is(pg_temp.stored('03'), pg_temp.body(
  pg_temp.day('d2', pg_temp.ex('e1', '{"coach_note": "two"}')),
  pg_temp.day('d1', pg_temp.ex('e1', '{"coach_note": "one"}'), pg_temp.ex('e2', '{"unit": "kg", "target_weight": 50}'))),
  'matched by day and exercise, a missing unit is kg, the sent order is kept');
select pg_temp.save('03', pg_temp.body(pg_temp.day('d1', pg_temp.ex('e2')), pg_temp.day('d2', variadic array[]::jsonb[])));
select is(pg_temp.stored('03'), pg_temp.body(pg_temp.day('d1', pg_temp.ex('e2', '{"target_weight": 50}')), pg_temp.day('d2', variadic array[]::jsonb[])),
  'a deleted exercise takes its fields; an empty day stays empty');
reset role;

-- The rights still hold.
update public.memberships set can_edit_targets = false, can_edit_plan = false where id = pg_temp.mid('03');
select pg_temp.login('03');
select throws_ok($$ select pg_temp.save('03', pg_temp.body(pg_temp.day('d1', pg_temp.ex('e2', '{"sets": 4}')), pg_temp.day('d2', variadic array[]::jsonb[]))) $$,
  '42501', 'forbidden', 'can_edit_targets is enforced');
reset role;
update public.memberships set can_edit_targets = true, can_edit_plan = false where id = pg_temp.mid('03');
select pg_temp.login('03');
select throws_ok($$ select pg_temp.save('03', pg_temp.one()) $$, '42501', 'forbidden', 'can_edit_plan is enforced');
reset role;
update public.memberships set can_edit_plan = true where id = pg_temp.mid('03');

-- A first plan built by the client.
select pg_temp.login('07');
select lives_ok($$ select pg_temp.save('07', (select plan from f)) $$, 'a client builds a first plan');
select is(pg_temp.stored('07'), pg_temp.one(), 'without the fields they sent');
reset role;

-- A merged body over 64 KB: 60 long notes stored, then the client adds 8 days.
create temp table big as
with d as (
  select n, pg_temp.day('d' || n, variadic array(
    select pg_temp.ex('e' || i, case when n <= 2 then jsonb_build_object('coach_note', repeat('ش', 200)) else '{}'::jsonb end)
      from generate_series(1, 30) as i)) as day
    from generate_series(1, 12) as n)
select pg_temp.body(variadic array(select day from d where n <= 2 order by n)) as stored,
       private.strip_coach_fields(pg_temp.body(variadic array(select day from d order by n))) as sent;
grant select on big to public;
select is(private.plan_problem((select sent from big)), null, 'the sent body alone fits');
select is(private.plan_problem((select stored from big)), null, 'so does the stored one');
select pg_temp.login('02');
select lives_ok($$ select pg_temp.save('03', (select stored from big)) $$, 'the captain fills the notes');
reset role;
select pg_temp.login('03');
select throws_ok($$ select pg_temp.save('03', (select sent from big)) $$, '22023', 'invalid_plan: too large', 'the merged body is checked');
reset role;

-- 5. Endings -------------------------------------------------------------------
select pg_temp.login('05');
select pg_temp.save('06', (select plan from f));
select pg_temp.save('07', (select plan from f));
select pg_temp.save('0b', (select plan from f));
reset role;

select pg_temp.login('06');
select lives_ok($$ select public.leave_gym(pg_temp.mid('06')) $$, 'a client leaves');
reset role;
select is(pg_temp.stored('06'), pg_temp.one(), 'leaving removes the fields');
select is((select (version = 2 and updated_by is null) from public.plans where membership_id = pg_temp.mid('06')), true,
  'the version grows, updated_by is empty');

select pg_temp.login('05');
select lives_ok($$ select pg_temp.save('06', (select plan from f)) $$, 'a save that was on its way');
select is(pg_temp.stored('06'), pg_temp.one(), 'after the end: stored without the fields');
select lives_ok($$ update public.memberships set status = 'ended' where id = pg_temp.mid('07') $$, 'the coach removes a client');
select is(pg_temp.stored('07'), pg_temp.one(), 'removal removes the fields');
select is(public.close_coaching('d0000000-0000-4000-8000-00000000000c')->>'ok', 'true', 'the coach closes');
reset role;
select is(pg_temp.stored('0b'), pg_temp.one(), 'closing removes the fields');
select is((select body from public.personal_plans where person_id = 'c0000000-0000-4000-8000-00000000000b'), pg_temp.one(),
  'the copy made by closing has neither');

update public.memberships set status = 'active' where id = pg_temp.mid('06');
select is(pg_temp.stored('06'), pg_temp.one(), 'a client who comes back finds neither');

insert into public.plans (membership_id, body) values (pg_temp.mid('08'), pg_temp.one());
update public.memberships set status = 'ended' where id = pg_temp.mid('08');
select is(pg_temp.ver('08'), 1, 'a plan without the fields keeps its version');

-- 6. Templates -------------------------------------------------------------------
select pg_temp.login('02');
select lives_ok($$ insert into public.plan_templates (gym_id, name, body)
  select 'd0000000-0000-4000-8000-00000000000a', '{"ar": "ق", "en": "T"}', plan from f $$, 'a template is saved from a plan');
select is((select body from public.plan_templates), pg_temp.one(), 'stored without the fields');
update public.plan_templates set body = (select plan from f);
select is((select (version = 1 and body = pg_temp.one()) from public.plan_templates), true, 'a note alone does not raise the version');
select pg_temp.save('03', (select plan from f));
select lives_ok($$ select public.apply_plan_template(pg_temp.mid('03'), (select id from public.plan_templates), pg_temp.ver('03')) $$, 'the template is applied');
select is(pg_temp.stored('03'), pg_temp.one(), 'the applied plan has neither');
reset role;

select * from finish();
rollback;
