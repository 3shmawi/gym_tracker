-- Nutrition: the coachs targets, their rules and who reads them (0068, docs/designs/nutrition.md).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   coaching space A: coach 01, clients 03 and 04
--   coaching space B: coach 02, client 05 (03 is also a client here)
--   gym G: owner 06, trainee 07 · 08 trains alone · 09 user without a person
--   anon has no session. Clients are anonymous users, like in the app.
-- users a7..0N, people c7..0N, gyms d7..0a/0b/0c; memberships e7..<space><person>.
insert into auth.users (id, is_anonymous)
select ('a7000000-0000-4000-8000-00000000000' || n)::uuid, n in (3, 4, 5, 7, 8) from generate_series(1, 9) n;
insert into public.people (id, auth_user_id, display_name)
select ('c7000000-0000-4000-8000-00000000000' || n)::uuid,
       ('a7000000-0000-4000-8000-00000000000' || n)::uuid, 'Person ' || n from generate_series(1, 8) n;
insert into public.gyms (id, name, kind) values
  ('d7000000-0000-4000-8000-00000000000a', 'Coach A', 'coach'),
  ('d7000000-0000-4000-8000-00000000000b', 'Coach B', 'coach'),
  ('d7000000-0000-4000-8000-00000000000c', 'Gym G', 'gym');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
select ('e7000000-0000-4000-8000-0000000000' || s || p)::uuid,
       ('d7000000-0000-4000-8000-00000000000' || s)::uuid,
       ('c7000000-0000-4000-8000-00000000000' || p)::uuid, 'Member ' || p, r, 'active', now()
  from (values ('a', 1, 'owner'), ('a', 3, 'trainee'), ('a', 4, 'trainee'),
               ('b', 2, 'owner'), ('b', 5, 'trainee'), ('b', 3, 'trainee'),
               ('c', 6, 'owner'), ('c', 7, 'trainee')) v (s, p, r);

create function pg_temp.login(p_n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a7000000-0000-4000-8000-00000000000' || p_n,
    'role', 'authenticated', 'is_anonymous', p_n in (3, 4, 5, 7, 8))::text, true);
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
-- m('a', 3): the membership of person 3 in space A. d(-1): yesterday (UTC).
create function pg_temp.m(p_s text, p_p int) returns uuid language sql immutable as
$$ select ('e7000000-0000-4000-8000-0000000000' || p_s || p_p)::uuid $$;
create function pg_temp.d(p_n int) returns date language sql stable as
$$ select (now() at time zone 'utc')::date + p_n $$;
create function pg_temp.body(p int, c int, f int) returns jsonb language sql immutable as
$$ select jsonb_build_object('targets', jsonb_build_object('protein_g', p, 'carbs_g', c, 'fat_g', f, 'water_ml', 3000)) $$;
-- One day as the phone sends it, changed p_ago minutes ago.
create function pg_temp.day(p_d int, p_m uuid, p_followed text, p_water int, p_ago int default 1) returns jsonb language sql stable as
$$ select jsonb_build_object('day', pg_temp.d(p_d), 'membership_id', p_m, 'followed', p_followed,
     'water_ml', p_water, 'plan_version', 1, 'updated_at', to_char((now() - make_interval(mins => p_ago)) at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')) $$;
-- "stored", "newer" or the refusal reason, per item.
create function pg_temp.send(variadic p_items jsonb[]) returns text language sql as
$$ select string_agg(coalesce(e ->> 'reason', e ->> 'result'), ',' order by ord)
     from jsonb_array_elements(public.save_nutrition_days(to_jsonb(p_items)) -> 'results') with ordinality x (e, ord) $$;
grant execute on function pg_temp.login(int), pg_temp.anon(), pg_temp.back(), pg_temp.m(text, int), pg_temp.d(int),
  pg_temp.body(int, int, int), pg_temp.day(int, uuid, text, int, int), pg_temp.send(jsonb[]) to public;

select plan(65);

select is((select relrowsecurity from pg_class where oid = 'public.nutrition_plans'::regclass), true, 'RLS is on');
select ok(not has_table_privilege('anon', 'public.nutrition_plans', 'select')
      and has_table_privilege('authenticated', 'public.nutrition_plans', 'select')
      and not has_table_privilege('authenticated', 'public.nutrition_plans', 'insert, update, delete, truncate'), 'authenticated can only select; anon nothing');
select is((select count(*)::int from pg_policies where tablename = 'nutrition_plans' and cmd <> 'SELECT'), 0, 'no write policy');

-- ---- the coach writes --------------------------------------------------------
select pg_temp.anon();
select throws_ok($$ select public.save_nutrition_plan('e7000000-0000-4000-8000-0000000000a3', 0, '{}') $$, '42501', null, 'anon cannot save');
select throws_ok($$ select * from public.nutrition_plans $$, '42501', null, 'anon cannot read');
select pg_temp.back();

select pg_temp.login(1);
select is(public.save_nutrition_plan(pg_temp.m('a', 3), 0, pg_temp.body(160, 210, 69) || '{"note":"Protein first."}') ->> 'version', '1', 'the coach saves targets and a note');
select is(public.save_nutrition_plan(pg_temp.m('a', 3), 1, pg_temp.body(160, 210, 69) || '{"note":"Protein first."}') ->> 'version', '1', 'the same body again changes nothing');
select is(public.save_nutrition_plan(pg_temp.m('a', 3), 1, pg_temp.body(150, 210, 69)) ->> 'version', '2', 'a change takes the next version');
select throws_ok($$ select public.save_nutrition_plan(pg_temp.m('a', 3), 1, pg_temp.body(160, 210, 69)) $$, 'P0001', 'plan_changed', 'an old version is refused');
select throws_ok($$ select public.save_nutrition_plan(pg_temp.m('a', 3), null, pg_temp.body(160, 210, 69)) $$, '22023', null, 'a version is needed');
select throws_ok($$ select public.save_nutrition_plan(pg_temp.m('b', 5), 0, pg_temp.body(160, 210, 69)) $$, '42501', 'forbidden', 'not for another coach''s client');
select throws_ok($$ select public.save_nutrition_plan(pg_temp.m('b', 3), 0, pg_temp.body(160, 210, 69)) $$, '42501', 'forbidden', 'nor for their own client''s place at another coach');
select throws_ok($$ select public.save_nutrition_plan(pg_temp.m('a', 1), 0, pg_temp.body(160, 210, 69)) $$, '42501', 'forbidden', 'nor for the coach''s own membership');
select throws_ok($$ select public.save_nutrition_plan(null, 0, pg_temp.body(160, 210, 69)) $$, '42501', 'forbidden', 'nor for nobody');
select throws_ok($$ update public.nutrition_plans set version = 9 $$, '42501', null, 'the table itself is closed');
select pg_temp.back();
select pg_temp.login(6);
select throws_ok($$ select public.save_nutrition_plan(pg_temp.m('c', 7), 0, pg_temp.body(160, 210, 69)) $$, '42501', 'forbidden', 'a gym owner has no nutrition plans');
select pg_temp.back();
select pg_temp.login(3);
select throws_ok($$ select public.save_nutrition_plan(pg_temp.m('a', 3), 2, pg_temp.body(160, 210, 69)) $$, '42501', 'forbidden', 'a client cannot change the coach''s plan');
select pg_temp.back();

-- ---- who reads ---------------------------------------------------------------
create function pg_temp.sees(p_n int) returns int language plpgsql as $$
declare n int;
begin
  perform pg_temp.login(p_n);
  select count(*) into n from public.nutrition_plans;
  perform pg_temp.back();
  return n;
end;
$$;
select is(array(select pg_temp.sees(n) from generate_series(1, 9) n order by n), array[1, 0, 1, 0, 0, 0, 0, 0, 0], 'only the client and their coach read the plan');

-- ---- limits ------------------------------------------------------------------
select is(private.nutrition_problem(pg_temp.body(100, 193, 3), false), 'calories too low', '1,199 kcal is refused');
select is(private.nutrition_problem(pg_temp.body(100, 200, 0), false), null, '1,200 kcal is fine');
select is(private.nutrition_problem(pg_temp.body(600, 900, 0), false), null, '6,000 kcal is fine');
select is(private.nutrition_problem(pg_temp.body(601, 900, 0), false), 'calories too high', 'more is refused');
select is(private.nutrition_problem(pg_temp.body(1001, 0, 0), false), 'protein out of range', 'protein limit');
select is(private.nutrition_problem(pg_temp.body(0, 1001, 0), false), 'carbs out of range', 'carbs limit');
select is(private.nutrition_problem(pg_temp.body(0, 0, 401), false), 'fat out of range', 'fat limit');
select is(private.nutrition_problem(pg_temp.body(-1, 500, 0), false), 'protein out of range', 'nothing below 0');
select is(private.nutrition_problem(jsonb_set(pg_temp.body(160, 210, 69), '{targets,water_ml}', '10001'), false), 'water out of range', 'water limit');
select is(private.nutrition_problem('{"targets":{"protein_g":160,"carbs_g":210,"fat_g":69}}', false), null, 'water is optional');
select is(private.nutrition_problem('{"targets":{"protein_g":160.5,"carbs_g":210,"fat_g":69}}', false), 'protein out of range', 'whole grams only');
select is(private.nutrition_problem('{"targets":{"protein_g":"160","carbs_g":210,"fat_g":69}}', false), 'protein out of range', 'numbers, not text');
select is(private.nutrition_problem('{"targets":{"protein_g":160,"carbs_g":210}}', false), 'fat out of range', 'all three are needed');
select is(private.nutrition_problem('{"targets":{"protein_g":160,"carbs_g":210,"fat_g":69,"kcal":5}}', false), 'bad targets', 'calories are never sent');
select is(private.nutrition_problem('{"targets":[]}', false), 'bad targets', 'targets are an object');
select is(private.nutrition_problem(pg_temp.body(160, 210, 69) || '{"meals":[]}', false), 'bad meals', 'an empty list of meals is refused');
select is(private.nutrition_problem('[]', false), 'not an object', 'an array is not a plan');
select is(private.nutrition_problem(null, false), 'not an object', 'nor is null');
select is(private.nutrition_problem(pg_temp.body(160, 210, 69) || jsonb_build_object('note', repeat('x', 500)), false), null, 'a note of 500 is fine');
select is(private.nutrition_problem(pg_temp.body(160, 210, 69) || jsonb_build_object('note', repeat('x', 501)), false), 'bad note', '501 is not');
select is(private.nutrition_problem(pg_temp.body(160, 210, 69) || '{"note":""}', false), 'bad note', 'nor an empty one');
select is(private.nutrition_problem(pg_temp.body(160, 210, 69) || '{"note":" x"}', false), 'bad note', 'nor an untrimmed one');
select is(private.nutrition_problem(pg_temp.body(160, 210, 69) || jsonb_build_object('note', 'a' || U&'\202E' || 'b'), false), 'bad note', 'nor one that reorders the text');
select is(private.nutrition_problem(pg_temp.body(160, 210, 69) || '{"note":5}', false), 'bad note', 'nor a number');
select is(private.nutrition_problem(pg_temp.body(160, 210, 69) || '{"note":"''; drop table people; --"}', false), null, 'SQL in a note is only text');
select pg_temp.login(1);
select throws_ok($$ select public.save_nutrition_plan(pg_temp.m('a', 3), 2, pg_temp.body(100, 193, 3)) $$, '22023', 'invalid_nutrition: calories too low', 'the save says why it refused');


-- ---- meals (N2a) -------------------------------------------------------------
select pg_temp.back();
-- One option, one meal, a plan with the given meals.
create function pg_temp.opt(p_id text, p_extra jsonb default '{}') returns jsonb language sql immutable as
$$ select jsonb_build_object('id', p_id, 'name', 'Koshary') || p_extra $$;
create function pg_temp.meal(p_id text, p_options jsonb default null) returns jsonb language sql immutable as
$$ select jsonb_build_object('id', p_id, 'name', 'Lunch',
     'options', coalesce(p_options, jsonb_build_array(pg_temp.opt('o1')))) $$;
create function pg_temp.plan_with(p_meals jsonb) returns jsonb language sql immutable as
$$ select pg_temp.body(160, 210, 69) || jsonb_build_object('meals', p_meals) $$;
create function pg_temp.n_meals(p int) returns jsonb language sql immutable as
$$ select jsonb_agg(pg_temp.meal('m' || n)) from generate_series(1, p) n $$;
create function pg_temp.n_options(p int) returns jsonb language sql immutable as
$$ select jsonb_agg(pg_temp.opt('o' || n)) from generate_series(1, p) n $$;
-- The plan's verdict on one bad option, and on one bad meal.
create function pg_temp.bad_option(p jsonb) returns text language sql immutable as
$$ select private.nutrition_problem(pg_temp.plan_with(jsonb_build_array(pg_temp.meal('m1', jsonb_build_array(p)))), false) $$;
create function pg_temp.bad_meal(p jsonb) returns text language sql immutable as
$$ select private.nutrition_problem(pg_temp.plan_with(jsonb_build_array(p)), false) $$;

select is(private.nutrition_problem(pg_temp.plan_with(jsonb_build_array(pg_temp.meal('m1', jsonb_build_array(
    pg_temp.opt('o1', '{"foods":"Rice 200 g\nلحمة 150 g","protein_g":55,"carbs_g":72,"fat_g":23}'),
    pg_temp.opt('o2'))))), false), null, 'a meal with options, with and without foods and macros');
select is(private.nutrition_problem(pg_temp.plan_with(pg_temp.n_meals(8)), false), null, '8 meals are fine');
select is(private.nutrition_problem(pg_temp.plan_with(pg_temp.n_meals(9)), false), 'bad meals', '9 are not');
select is(pg_temp.bad_meal(pg_temp.meal('m1', pg_temp.n_options(6))), null, '6 options are fine');
select is(pg_temp.bad_meal(pg_temp.meal('m1', pg_temp.n_options(7))), 'bad meals', '7 are not');
select is(array(select private.nutrition_problem(pg_temp.plan_with(v), false) from unnest(array[
    'null', '5', '"x"', '{}', 'true', '[null]', '[5]', '["x"]', '[[]]', '[{}]']::jsonb[]) v),
  array_fill('bad meals'::text, array[10]), 'meals that are not a list of meals');
select is(array(select pg_temp.bad_meal(v) from unnest(array[
    pg_temp.meal('m1') - 'id', pg_temp.meal('m1') - 'name', pg_temp.meal('m1') - 'options',
    pg_temp.meal('m1') || '{"kcal":5}', pg_temp.meal('m1') || '{"id":1}', pg_temp.meal('m1') || '{"id":null}',
    pg_temp.meal(''), pg_temp.meal('M1'), pg_temp.meal(repeat('a', 17)), pg_temp.meal(E'm1\n'), pg_temp.meal('m-1'),
    pg_temp.meal('m1') || '{"name":5}', pg_temp.meal('m1') || '{"name":""}', pg_temp.meal('m1') || '{"name":" x"}',
    pg_temp.meal('m1') || '{"name":"a\nb"}', pg_temp.meal('m1') || jsonb_build_object('name', repeat('x', 61)),
    pg_temp.meal('m1') || jsonb_build_object('name', 'a' || U&'\202E' || 'b'),
    pg_temp.meal('m1') || jsonb_build_object('name', 'a' || U&'\2028' || 'b'),
    pg_temp.meal('m1') || '{"name":"a\tb"}',
    pg_temp.meal('m1') || '{"options":{}}', pg_temp.meal('m1') || '{"options":"x"}',
    pg_temp.meal('m1') || '{"options":[]}', pg_temp.meal('m1') || '{"options":[5]}',
    pg_temp.meal('m1') || '{"options":[null]}',
    pg_temp.meal('m1', jsonb_build_array(pg_temp.opt('o1'), pg_temp.opt('o1')))]) v),
  array_fill('bad meals'::text, array[25]), 'hostile meals are refused, none raises');
select is(private.nutrition_problem(pg_temp.plan_with(jsonb_build_array(pg_temp.meal('m1'), pg_temp.meal('m1'))), false), 'bad meals', 'meal ids are unique');
select is(private.nutrition_problem(pg_temp.plan_with(jsonb_build_array(pg_temp.meal('m1'), pg_temp.meal('m2'))), false), null, 'option ids only within their meal');
select is(array(select pg_temp.bad_option(v) from unnest(array[
    pg_temp.opt('o1') - 'id', pg_temp.opt('o1') - 'name', pg_temp.opt('O1'), pg_temp.opt('o1', '{"id":[]}'),
    pg_temp.opt('o1', '{"kcal":5}'), pg_temp.opt('o1', '{"name":{}}'),
    pg_temp.opt('o1', '{"foods":5}'), pg_temp.opt('o1', '{"foods":null}'), pg_temp.opt('o1', '{"foods":""}'),
    pg_temp.opt('o1', '{"foods":"x "}'), pg_temp.opt('o1', jsonb_build_object('foods', repeat('x', 301))),
    pg_temp.opt('o1', jsonb_build_object('foods', 'a' || U&'\2066' || 'b')),
    pg_temp.opt('o1', jsonb_build_object('foods', 'a' || U&'\2029' || 'b')),
    pg_temp.opt('o1', '{"protein_g":1}'), pg_temp.opt('o1', '{"protein_g":1,"carbs_g":2}'),
    pg_temp.opt('o1', '{"protein_g":null,"carbs_g":null,"fat_g":null}'),
    pg_temp.opt('o1', '{"protein_g":"1","carbs_g":2,"fat_g":3}'),
    pg_temp.opt('o1', '{"protein_g":1.5,"carbs_g":2,"fat_g":3}'),
    pg_temp.opt('o1', '{"protein_g":-1,"carbs_g":2,"fat_g":3}'),
    pg_temp.opt('o1', '{"protein_g":1001,"carbs_g":2,"fat_g":3}'),
    pg_temp.opt('o1', '{"protein_g":1,"carbs_g":1001,"fat_g":3}'),
    pg_temp.opt('o1', '{"protein_g":1,"carbs_g":2,"fat_g":401}'),
    pg_temp.opt('o1', '{"protein_g":1e400,"carbs_g":2,"fat_g":3}'),
    pg_temp.opt('o1', '{"protein_g":true,"carbs_g":[],"fat_g":{}}')]) v),
  array_fill('bad meals'::text, array[24]), 'hostile options are refused, none raises');
select is(pg_temp.bad_option(pg_temp.opt('o1', jsonb_build_object('foods', repeat('ف', 300), 'name', repeat('x', 60)))), null, 'names of 60 and foods of 300 are fine');
select is(private.nutrition_problem(pg_temp.plan_with(pg_temp.n_meals(1)), true), 'bad shape', 'own targets have no meals');
select pg_temp.login(8);
select throws_ok($$ select public.save_personal_nutrition(0, pg_temp.plan_with(pg_temp.n_meals(1))) $$, '22023', 'invalid_nutrition: bad shape', 'and saving them says so');
select pg_temp.back();
select pg_temp.login(1);
select is(public.save_nutrition_plan(pg_temp.m('a', 4), 0, pg_temp.plan_with(pg_temp.n_meals(2))) ->> 'version', '1', 'the coach saves a plan with meals');
select throws_ok($$ select public.save_nutrition_plan(pg_temp.m('a', 4), 1, pg_temp.plan_with(pg_temp.n_meals(9))) $$, '22023', 'invalid_nutrition: bad meals', 'and is told when they are wrong');
select pg_temp.back();
delete from public.nutrition_plans where membership_id = pg_temp.m('a', 4);
select pg_temp.login(1);

-- ---- removing, leaving -------------------------------------------------------
select is(public.save_nutrition_plan(pg_temp.m('a', 3), 2, null) ->> 'version', '0', 'the coach can remove the plan');
select is((select count(*)::int from public.nutrition_plans), 0, 'and it is gone');
select is(public.save_nutrition_plan(pg_temp.m('a', 3), 0, pg_temp.body(160, 210, 69)) ->> 'version', '1', 'and set a new one');
select pg_temp.back();
select pg_temp.login(3);
select public.leave_gym(pg_temp.m('a', 3)) \gset
select is((select count(*)::int from public.nutrition_plans), 0, 'a former client no longer has it');
select pg_temp.back();
select is((select count(*)::int from public.nutrition_plans), 0, 'the plan was deleted when the client left');
select pg_temp.login(1);
select throws_ok($$ select public.save_nutrition_plan(pg_temp.m('a', 3), 0, pg_temp.body(160, 210, 69)) $$, '42501', 'forbidden', 'the coach cannot write to a former client');
select pg_temp.back();

select * from finish();
rollback;
