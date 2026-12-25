-- Nutrition: a coach's meal templates and who touches them (0070, docs/designs/nutrition.md).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   coaching space A: coach 01, client 03 · coaching space B: coach 02
--   gym G: owner 06, captain 07, trainee 08 · 09 user without a person
--   anon has no session. Clients are anonymous users, like in the app.
insert into auth.users (id, is_anonymous)
select ('a7000000-0000-4000-8000-00000000000' || n)::uuid, n in (3, 8) from generate_series(1, 9) n;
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
  from (values ('a', 1, 'owner'), ('a', 3, 'trainee'), ('b', 2, 'owner'),
               ('c', 6, 'owner'), ('c', 7, 'captain'), ('c', 8, 'trainee')) v (s, p, r);

create function pg_temp.login(p_n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a7000000-0000-4000-8000-00000000000' || p_n,
    'role', 'authenticated', 'is_anonymous', p_n in (3, 8))::text, true);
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
create function pg_temp.gid(p_s text) returns uuid language sql immutable as
$$ select ('d7000000-0000-4000-8000-00000000000' || p_s)::uuid $$;
create function pg_temp.body(p_name text default 'Lunch') returns jsonb language sql immutable as
$$ select jsonb_build_object(
     'targets', jsonb_build_object('protein_g', 160, 'carbs_g', 210, 'fat_g', 69),
     'meals', jsonb_build_array(jsonb_build_object('id', 'm1', 'name', p_name,
       'options', jsonb_build_array(jsonb_build_object('id', 'o1', 'name', 'Koshary'))))) $$;
create function pg_temp.save(p_s text, p_id uuid, p_base int, p_name text, p_body jsonb default null) returns jsonb language sql as
$$ select public.save_nutrition_template(pg_temp.gid(p_s), p_id, p_base, p_name, coalesce(p_body, pg_temp.body())) $$;
-- The id of a template by name, whoever asks.
create function pg_temp.id(p_name text) returns uuid language sql stable security definer as
$$ select id from public.nutrition_templates where name = p_name $$;
grant execute on function pg_temp.login(int), pg_temp.anon(), pg_temp.back(), pg_temp.gid(text),
  pg_temp.body(text), pg_temp.save(text, uuid, int, text, jsonb), pg_temp.id(text) to public;
create temp table sent (topic text, kind text);
create or replace function public.realtime_signal(p_topic text, p_kind text) returns void language sql security definer as
$$ insert into pg_temp.sent values (p_topic, p_kind) $$;

select plan(39);

select is((select relrowsecurity from pg_class where oid = 'public.nutrition_templates'::regclass), true, 'RLS is on');
select ok(not has_table_privilege('anon', 'public.nutrition_templates', 'select')
      and has_table_privilege('authenticated', 'public.nutrition_templates', 'select')
      and not has_table_privilege('authenticated', 'public.nutrition_templates', 'insert, update, delete, truncate'), 'authenticated can only select; anon nothing');
select is((select count(*)::int from pg_policies where tablename = 'nutrition_templates' and cmd <> 'SELECT'), 0, 'no write policy');
select ok(not has_function_privilege('anon', 'public.save_nutrition_template(uuid,uuid,integer,text,jsonb)', 'execute')
      and not has_function_privilege('anon', 'public.delete_nutrition_template(uuid)', 'execute'), 'anon can execute neither function');

select pg_temp.anon();
select throws_ok($$ select * from public.nutrition_templates $$, '42501', null, 'anon cannot read');
select throws_ok($$ select pg_temp.save('a', null, 0, 'x') $$, '42501', null, 'nor save');
select pg_temp.back();

-- ---- the coach ---------------------------------------------------------------
select pg_temp.login(1);
select is(pg_temp.save('a', null, null, 'Cut') ->> 'version', '1', 'the coach saves a new template');
select is(pg_temp.save('a', pg_temp.id('Cut'), 1, 'Cut') ->> 'version', '1', 'unchanged: same version');
select is(pg_temp.save('a', pg_temp.id('Cut'), 1, 'Cut 2') ->> 'version', '2', 'a new name takes the next one');
select is(pg_temp.save('a', pg_temp.id('Cut 2'), 2, 'Cut 2', pg_temp.body('Dinner')) ->> 'version', '3', 'so does a new body');
select throws_ok($$ select pg_temp.save('a', pg_temp.id('Cut 2'), 2, 'Cut 3') $$, 'P0001', 'template_changed', 'an old version is refused');
select throws_ok($$ select pg_temp.save('a', pg_temp.id('Cut 2'), null, 'Cut 3') $$, 'P0001', 'template_changed', 'so is none');
select throws_ok($$ select pg_temp.save('a', null, 3, 'Cut 3') $$, 'P0001', 'template_changed', 'a new one has no version');
select is((select count(*)::int from public.nutrition_templates), 1, 'the coach reads it');
select throws_ok($$ insert into public.nutrition_templates (gym_id, name, body) values (pg_temp.gid('a'), 'x', '{}') $$, '42501', null, 'no direct insert');
select throws_ok($$ update public.nutrition_templates set name = 'x' $$, '42501', null, 'no direct update');
select throws_ok($$ delete from public.nutrition_templates $$, '42501', null, 'no direct delete');
select throws_ok($$ select pg_temp.save('b', null, 0, 'x') $$, '42501', 'forbidden', 'not in another space');
select throws_ok($$ select public.save_nutrition_template(gen_random_uuid(), null, 0, 'x', pg_temp.body()) $$, '42501', 'forbidden', 'nor an unknown one');
select throws_ok($$ select pg_temp.save('c', null, 0, 'x') $$, '42501', 'forbidden', 'nor a gym');
select throws_ok($$ select pg_temp.save('a', gen_random_uuid(), 1, 'x') $$, '42501', 'forbidden', 'nor an unknown template');

-- ---- hostile input -----------------------------------------------------------
select pg_temp.back();
select is((select count(*)::int from unnest(array[null, '', ' x', 'x ', E'a\nb', E'a\tb', repeat('x', 61), 'a' || U&'\202E' || 'b', 'a' || U&'\2028' || 'b']) v
            where not private.nutrition_text_ok(to_jsonb(v), 60, false)), 9, 'bad names');
select pg_temp.login(1);
select throws_ok($$ select pg_temp.save('a', null, 0, '') $$, '22023', 'invalid_nutrition: bad name', 'the save says so');
select throws_ok($$ select public.save_nutrition_template(pg_temp.gid('a'), null, 0, 'x', null) $$, '22023', 'invalid_nutrition: not an object', 'a body is needed');
select throws_ok($$ select pg_temp.save('a', null, 0, 'x', pg_temp.body() - 'meals') $$, '22023', 'invalid_nutrition: no meals', 'a template has meals');
select throws_ok($$ select pg_temp.save('a', null, 0, 'x', pg_temp.body() || '{"meals":"x"}') $$, '22023', 'invalid_nutrition: bad meals', 'good ones');
select throws_ok($$ select pg_temp.save('a', null, 0, 'x', pg_temp.body() - 'targets') $$, '22023', 'invalid_nutrition: bad targets', 'and targets');
select pg_temp.back();

-- ---- everyone else -----------------------------------------------------------
create function pg_temp.sees(p_n int) returns int language plpgsql as $$
declare n int;
begin
  perform pg_temp.login(p_n);
  select count(*) into n from public.nutrition_templates;
  perform pg_temp.back();
  return n;
end;
$$;
select is(array(select pg_temp.sees(n) from generate_series(1, 9) n order by n), array[1, 0, 0, 0, 0, 0, 0, 0, 0], 'only the space''s coach reads');
select pg_temp.login(2);
select throws_ok($$ select pg_temp.save('a', pg_temp.id('Cut 2'), 3, 'Mine') $$, '42501', 'forbidden', 'another coach cannot change it');
select throws_ok($$ select pg_temp.save('b', pg_temp.id('Cut 2'), 3, 'Mine') $$, '42501', 'forbidden', 'nor move it into their space');
select throws_ok($$ select public.delete_nutrition_template(pg_temp.id('Cut 2')) $$, '42501', 'forbidden', 'nor delete it');
select pg_temp.back();
select pg_temp.login(3);
select throws_ok($$ select pg_temp.save('a', null, 0, 'x') $$, '42501', 'forbidden', 'a client cannot save');
select throws_ok($$ select public.delete_nutrition_template(pg_temp.id('Cut 2')) $$, '42501', 'forbidden', 'or delete');
select pg_temp.back();
select pg_temp.login(6);
select throws_ok($$ select pg_temp.save('c', null, 0, 'x') $$, '42501', 'forbidden', 'a gym''s owner has no templates');
select pg_temp.back();
select pg_temp.login(7);
select throws_ok($$ select public.delete_nutrition_template(pg_temp.id('Cut 2')) $$, '42501', 'forbidden', 'nor its staff any say');
select pg_temp.back();

-- ---- the cap, real time, deleting --------------------------------------------
select pg_temp.login(1);
select count(pg_temp.save('a', null, 0, 'T' || n)) from generate_series(2, 50) n \gset
select throws_ok($$ select pg_temp.save('a', null, 0, 'T51') $$, 'P0001', 'too_many_templates', '50 per space');
select is(pg_temp.save('a', pg_temp.id('T2'), 1, 'T2b') ->> 'version', '2', 'a full space can still be edited');
select pg_temp.back();
truncate sent;
select pg_temp.login(1);
select is(public.delete_nutrition_template(pg_temp.id('T3')), true, 'the coach deletes one');
select pg_temp.back();
select results_eq($$ select topic, kind from sent $$, $$ values ('gym:d7000000-0000-4000-8000-00000000000a', 'nutrition') $$, 'a change signals the coach''s page');

select * from finish();
rollback;
