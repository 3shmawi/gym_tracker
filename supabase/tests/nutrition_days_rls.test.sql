-- Nutrition: daily answers, their sync rules and who reads them (0068, docs/designs/nutrition.md).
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

select plan(62);

select is((select relrowsecurity from pg_class where oid = 'public.nutrition_days'::regclass), true, 'RLS is on');
select ok(not has_table_privilege('anon', 'public.nutrition_days', 'select')
      and has_table_privilege('authenticated', 'public.nutrition_days', 'select')
      and not has_table_privilege('authenticated', 'public.nutrition_days', 'insert, update, delete, truncate'), 'authenticated can only select; anon nothing');
select is((select count(*)::int from pg_policies where tablename = 'nutrition_days' and cmd <> 'SELECT'), 0, 'no write policy');

select pg_temp.anon();
select throws_ok($$ select public.save_nutrition_days('[]') $$, '42501', null, 'anon cannot save');
select throws_ok($$ select * from public.nutrition_days $$, '42501', null, 'anon cannot read');
select pg_temp.back();
select pg_temp.login(9);
select throws_ok($$ select public.save_nutrition_days('[]') $$, '42501', 'forbidden', 'nor a user without a person');
select pg_temp.back();

-- ---- saving ------------------------------------------------------------------
select pg_temp.login(3);
select is(pg_temp.send(pg_temp.day(-2, pg_temp.m('a', 3), 'followed', 3000),
                       pg_temp.day(-1, pg_temp.m('a', 3), 'partly', 2000),
                       pg_temp.day(0, pg_temp.m('a', 3), null, 1500, 10),
                       pg_temp.day(0, pg_temp.m('b', 3), 'followed', null),
                       pg_temp.day(0, null, 'not_followed', null)),
  'stored,stored,stored,stored,stored', 'one day per source: two coaches and own targets');
select is((select count(*)::int from public.nutrition_days), 5, 'five rows');
select is((select followed from public.nutrition_days where day = pg_temp.d(0) and membership_id = pg_temp.m('a', 3)), null, 'water alone is not an answer');
select is(pg_temp.send(pg_temp.day(0, pg_temp.m('a', 3), 'followed', 1750, 5)), 'stored', 'a later answer replaces it');
select is(pg_temp.send(pg_temp.day(0, pg_temp.m('a', 3), 'not_followed', 0, 8)), 'newer', 'a late send does not overwrite a newer day');
select results_eq($$ select followed, water_ml from public.nutrition_days where day = pg_temp.d(0) and membership_id = pg_temp.m('a', 3) $$, $$ values ('followed', 1750) $$, 'the newer answer stays');
select is(pg_temp.send(pg_temp.day(0, null, 'partly', null, 0), pg_temp.day(0, null, 'followed', null, 3)), 'stored,newer', 'the same day twice in one call: the newest wins');
select is((select count(*)::int from public.nutrition_days where membership_id is null), 1, 'own targets keep one row a day');
create temp table seq as select id, server_seq from public.nutrition_days where day = pg_temp.d(0) and membership_id = pg_temp.m('a', 3);
select is(pg_temp.send(pg_temp.day(0, pg_temp.m('a', 3), 'followed', 1750, 5)), 'stored', 'sending the same again is fine');
select is((select count(*)::int from public.nutrition_days d join seq using (id, server_seq)), 1, 'and moves no cursor');
select is(pg_temp.send(pg_temp.day(0, pg_temp.m('a', 3), 'partly', 1750, -600)), 'stored', 'a phone clock ten hours ahead');
select ok((select updated_at <= now() from public.nutrition_days where day = pg_temp.d(0) and membership_id = pg_temp.m('a', 3)), 'is kept at the server''s now');
select ok((select d.server_seq > s.server_seq from public.nutrition_days d join seq s using (id)), 'a change moves the pull cursor');
select is(pg_temp.send(pg_temp.day(-1, pg_temp.m('a', 3), null, null, 0)), 'stored', 'an answer can be cleared');
select results_eq($$ select followed, water_ml from public.nutrition_days where day = pg_temp.d(-1) $$, $$ values (null::text, null::int) $$, 'and is then not logged');

-- ---- refusals ----------------------------------------------------------------
select is(pg_temp.send(pg_temp.day(-8, null, 'followed', 1), pg_temp.day(1, null, 'followed', 1),
                       pg_temp.day(-9, null, 'followed', 1), pg_temp.day(2, null, 'followed', 1)),
  'stored,stored,day_out_of_range,day_out_of_range', '8 days ago to tomorrow');
select is(pg_temp.send(pg_temp.day(0, pg_temp.m('a', 4), 'followed', 1), pg_temp.day(0, pg_temp.m('b', 2), 'followed', 1), pg_temp.day(0, gen_random_uuid(), 'followed', 1)),
  'not_your_coach,not_your_coach,not_your_coach', 'only for the caller''s own coaching');
select is(pg_temp.send(
    pg_temp.day(0, null, 'yes', 1), pg_temp.day(0, null, 'followed', -1), pg_temp.day(0, null, 'followed', 20001),
    pg_temp.day(0, null, 'followed', 1) || '{"water_ml":1.5}', pg_temp.day(0, null, 'followed', 1) || '{"water_ml":"1"}',
    pg_temp.day(0, null, 'followed', 1) || '{"day":"2026-02-30"}', pg_temp.day(0, null, 'followed', 1) || '{"day":"today"}',
    pg_temp.day(0, null, 'followed', 1) || '{"updated_at":"now"}', pg_temp.day(0, null, 'followed', 1) - 'updated_at',
    pg_temp.day(0, null, 'followed', 1) || '{"membership_id":"x'' or 1=1"}', pg_temp.day(0, null, 'followed', 1) || '{"plan_version":0}',
    pg_temp.day(0, null, 'followed', 1) || '{"meals":{"m1":"o1"}}', pg_temp.day(0, null, 'followed', 1) || '{"person_id":"c7000000-0000-4000-8000-000000000004"}',
    '5', 'null'),
  (select string_agg('invalid_day', ',') from generate_series(1, 15)), 'hostile items are refused one by one');
select throws_ok($$ select public.save_nutrition_days(null) $$, '22023', 'invalid_nutrition_items', 'null is not a list');
select throws_ok($$ select public.save_nutrition_days('{}') $$, '22023', 'invalid_nutrition_items', 'nor an object');
select throws_ok($$ select public.save_nutrition_days((select jsonb_agg(n) from generate_series(1, 101) n)) $$, '22023', 'invalid_nutrition_items', '100 at a time');
select throws_ok($$ insert into public.nutrition_days (person_id, day, updated_at) values ('c7000000-0000-4000-8000-000000000003', now(), now()) $$, '42501', null, 'the table itself is closed');
select pg_temp.back();
select pg_temp.login(7);
select is(pg_temp.send(pg_temp.day(0, pg_temp.m('c', 7), 'followed', 1)), 'not_your_coach', 'a gym has no nutrition days');
select pg_temp.back();

-- ---- who reads ---------------------------------------------------------------
create function pg_temp.sees(p_n int) returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.login(p_n);
  select coalesce(string_agg((day - pg_temp.d(0))::text, ',' order by day), '-') into v from public.nutrition_days;
  perform pg_temp.back();
  return v;
end;
$$;
create function pg_temp.share(p_on boolean, p_today int default 0) returns text language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login(3);
  v := public.set_nutrition_share(pg_temp.m('a', 3), p_on, pg_temp.d(p_today));
  perform pg_temp.back();
  return v ->> 'on';
end;
$$;
select is(pg_temp.sees(1), '-', 'a coach without a share reads nothing');
select is(pg_temp.share(true), 'true', 'the client shares');
select is(pg_temp.sees(1), '0', 'the coach reads from today on: no older day, no other source');
select is(pg_temp.sees(2), '-', 'the client''s other coach reads nothing');
select is(array[pg_temp.sees(4), pg_temp.sees(5), pg_temp.sees(6), pg_temp.sees(8), pg_temp.sees(9)], array['-', '-', '-', '-', '-'], 'nor does anyone else');
select is(pg_temp.share(false), 'false', 'the client stops sharing');
select is(pg_temp.sees(1), '-', 'and today is hidden again');
select is(pg_temp.share(true, -1), 'true', 'sharing from a phone that is still on yesterday');
select is(pg_temp.sees(1), '-1,0', 'starts from the phone''s day');

-- ---- real time ---------------------------------------------------------------
create temp table sent (topic text, kind text);
create or replace function public.realtime_signal(p_topic text, p_kind text) returns void language sql security definer as
$$ insert into pg_temp.sent values (p_topic, p_kind) $$;
select pg_temp.login(3);
select pg_temp.send(pg_temp.day(0, pg_temp.m('a', 3), 'followed', 2000, 0)) \gset
select pg_temp.send(pg_temp.day(0, pg_temp.m('b', 3), 'partly', 2000, 0)) \gset
select pg_temp.send(pg_temp.day(-3, pg_temp.m('a', 3), 'partly', 2000, 0)) \gset
select pg_temp.back();
select results_eq($$ select topic, kind from sent $$, $$ values ('gym:d7000000-0000-4000-8000-00000000000a', 'nutrition') $$, 'only a day the coach may read signals the coach');

-- ---- leaving and coming back -------------------------------------------------
select pg_temp.login(3);
select public.leave_gym(pg_temp.m('a', 3)) \gset
select is(pg_temp.send(pg_temp.day(0, pg_temp.m('a', 3), 'partly', 2500, 0)), 'stored', 'a day ticked before leaving can still be sent');
select ok((select count(*) from public.nutrition_days where membership_id = pg_temp.m('a', 3)) > 0, 'the days stay the person''s');
select pg_temp.back();
select is(pg_temp.sees(1), '-', 'the former coach reads nothing');
update public.memberships set status = 'active', joined_at = now(), ended_at = null where id = pg_temp.m('a', 3);
select is(pg_temp.sees(1), '-', 'coming back does not bring the share back');


-- ---- meal ticks (N2a) --------------------------------------------------------
-- Client 04's day p_d with the ticks p_meals out of p_total meals.
create function pg_temp.tick(p_d int, p_meals jsonb, p_total int, p_followed text default null, p_ago int default 1) returns jsonb language sql stable as
$$ select pg_temp.day(p_d, pg_temp.m('a', 4), p_followed, 500, p_ago) || jsonb_build_object('meals', p_meals, 'meals_total', p_total) $$;
create function pg_temp.row4(p_d int) returns text language sql stable as
$$ select concat_ws(' ', coalesce(followed, '-'), coalesce(meals::text, '-'), coalesce(meals_total::text, '-'))
     from public.nutrition_days where membership_id = pg_temp.m('a', 4) and day = pg_temp.d(p_d) $$;
grant execute on function pg_temp.tick(int, jsonb, int, text, int), pg_temp.row4(int) to public;

select pg_temp.login(4);
select is(pg_temp.send(pg_temp.tick(-1, '{"m1":"o2","m2":"o1"}', 2, 'partly'),
                       pg_temp.tick(-2, '{"m1":"o2"}', 3, 'followed'),
                       pg_temp.tick(-3, '{}', 3, 'followed'),
                       pg_temp.tick(-4, '{"m1":"o1"}', 3, 'not_followed')), 'stored,stored,stored,stored', 'ticks are stored');
select is(pg_temp.row4(-1), 'followed {"m1": "o2", "m2": "o1"} 2', 'all ticked is followed, whatever was sent');
select is(pg_temp.row4(-2), 'partly {"m1": "o2"} 3', 'some is partly');
select is(pg_temp.row4(-3), '- {} 3', 'none is not logged');
select is(pg_temp.row4(-4), 'not_followed {"m1": "o1"} 3', 'not today is the client''s own choice');
create temp table tick_seq as select server_seq from public.nutrition_days where membership_id = pg_temp.m('a', 4) and day = pg_temp.d(-1);
select is(pg_temp.send(pg_temp.tick(-1, '{"m1":"o2","m2":"o1"}', 2)), 'stored', 'the same ticks again');
select is((select d.server_seq from public.nutrition_days d where d.membership_id = pg_temp.m('a', 4) and d.day = pg_temp.d(-1)),
  (select server_seq from tick_seq), 'move no cursor');
select is(pg_temp.send(pg_temp.tick(-1, '{"m1":"o3","m2":"o1"}', 2)), 'stored', 'another option');
select ok((select d.server_seq > s.server_seq from public.nutrition_days d, tick_seq s where d.membership_id = pg_temp.m('a', 4) and d.day = pg_temp.d(-1)), 'moves it');
select is(pg_temp.send(pg_temp.day(-1, pg_temp.m('a', 4), 'partly', 900, 0)), 'stored', 'an older app, which knows no ticks');
select is(pg_temp.row4(-1), 'partly {"m1": "o3", "m2": "o1"} 2', 'leaves them alone');
select is(pg_temp.send(pg_temp.day(-1, pg_temp.m('a', 4), null, 900, 0) || '{"meals":null,"meals_total":null}'), 'stored', 'explicit nulls read like missing keys');
select is(pg_temp.row4(-1), '- {"m1": "o3", "m2": "o1"} 2', 'and leave them alone too');
select is(pg_temp.send(pg_temp.tick(-1, '{}', 2, null, 0)), 'stored', 'unticking everything');
select is(pg_temp.row4(-1), '- {} 2', 'clears them');
select is(pg_temp.send(pg_temp.tick(-1, '{"m1":"o1"}', 2, null, 5)), 'newer', 'a late tick does not overwrite');
select is(pg_temp.send(
    pg_temp.tick(0, '{"m1":"o1"}', 1) - 'meals_total', pg_temp.tick(0, '{"m1":"o1"}', 1) - 'meals',
    pg_temp.tick(0, '{"m1":"o1","m2":"o1"}', 1), pg_temp.tick(0, '{}', 0), pg_temp.tick(0, '{}', 9),
    pg_temp.tick(0, '{}', 1) || '{"meals_total":"1"}', pg_temp.tick(0, '{}', 1) || '{"meals_total":1.5}',
    pg_temp.tick(0, '{}', 1) || '{"meals_total":1e400}', pg_temp.tick(0, '[]', 1), pg_temp.tick(0, '"m1"', 1),
    pg_temp.tick(0, '5', 1), pg_temp.tick(0, '{"M1":"o1"}', 1), pg_temp.tick(0, '{"m1":"O1"}', 1),
    pg_temp.tick(0, '{"m1":1}', 1), pg_temp.tick(0, '{"m1":null}', 1), pg_temp.tick(0, '{"m1":{"a":null}}', 1),
    pg_temp.tick(0, '{"m1":""}', 1), pg_temp.tick(0, jsonb_build_object(repeat('a', 17), 'o1'), 1),
    pg_temp.tick(0, '{"m1'' or 1=1":"o1"}', 1),
    pg_temp.tick(0, '{}', 1, 'yes')),
  (select string_agg('invalid_day', ',') from generate_series(1, 20)), 'hostile ticks are refused one by one');
select is(pg_temp.send(pg_temp.day(0, null, 'followed', 1) || '{"meals":{"m1":"o1"},"meals_total":1}'), 'invalid_day', 'own targets have no meals');
select pg_temp.back();
delete from public.nutrition_days where membership_id = pg_temp.m('a', 4);

-- ---- deleting the account ----------------------------------------------------
delete from auth.users where id = 'a7000000-0000-4000-8000-000000000003';
select is((select count(*)::int from public.nutrition_days), 0, 'deleting the account deletes the days');

select * from finish();
rollback;
