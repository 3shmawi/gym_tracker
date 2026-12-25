-- Nutrition: the clients yes (0068, docs/designs/nutrition.md).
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

select plan(24);

select is((select relrowsecurity from pg_class where oid = 'public.nutrition_shares'::regclass), true, 'RLS is on');
select ok(not has_table_privilege('anon', 'public.nutrition_shares', 'select')
      and has_table_privilege('authenticated', 'public.nutrition_shares', 'select')
      and not has_table_privilege('authenticated', 'public.nutrition_shares', 'insert, update, delete, truncate'), 'authenticated can only select; anon nothing');
select is((select count(*)::int from pg_policies where tablename = 'nutrition_shares' and cmd <> 'SELECT'), 0, 'no write policy');

select pg_temp.anon();
select throws_ok($$ select public.set_nutrition_share('e7000000-0000-4000-8000-0000000000a3', true, current_date) $$, '42501', null, 'anon cannot share');
select throws_ok($$ select * from public.nutrition_shares $$, '42501', null, 'anon cannot read');
select pg_temp.back();

select pg_temp.login(1);
select throws_ok($$ select public.set_nutrition_share(pg_temp.m('a', 3), true, pg_temp.d(0)) $$, '42501', 'forbidden', 'a coach cannot turn it on for a client');
select throws_ok($$ select public.set_nutrition_share(pg_temp.m('a', 1), true, pg_temp.d(0)) $$, '42501', 'forbidden', 'nor for themself');
select pg_temp.back();
select pg_temp.login(4);
select throws_ok($$ select public.set_nutrition_share(pg_temp.m('a', 3), true, pg_temp.d(0)) $$, '42501', 'forbidden', 'nor another client');
select pg_temp.back();
select pg_temp.login(7);
select throws_ok($$ select public.set_nutrition_share(pg_temp.m('c', 7), true, pg_temp.d(0)) $$, '42501', 'forbidden', 'a gym gets no share');
select pg_temp.back();
select pg_temp.login(9);
select throws_ok($$ select public.set_nutrition_share(pg_temp.m('a', 3), true, pg_temp.d(0)) $$, '42501', 'forbidden', 'nor a user without a person');
select pg_temp.back();

select pg_temp.login(3);
select throws_ok($$ select public.set_nutrition_share(pg_temp.m('a', 3), null, pg_temp.d(0)) $$, '22023', 'invalid_nutrition_share', 'on or off is needed');
select throws_ok($$ select public.set_nutrition_share(pg_temp.m('a', 3), true, null) $$, '22023', 'invalid_nutrition_share', 'and the phone''s day');
select throws_ok($$ select public.set_nutrition_share(null, true, pg_temp.d(0)) $$, '42501', 'forbidden', 'and a membership');
select is((public.set_nutrition_share(pg_temp.m('a', 3), true, pg_temp.d(-300)) ->> 'since')::date, pg_temp.d(-1), 'an old date is not accepted as today');
select is((public.set_nutrition_share(pg_temp.m('a', 3), true, pg_temp.d(0)) ->> 'since')::date, pg_temp.d(-1), 'on while on changes nothing');
select is(public.set_nutrition_share(pg_temp.m('a', 3), false, null) ->> 'on', 'false', 'off');
select is((select count(*)::int from public.nutrition_shares), 0, 'removes the row');
select is((public.set_nutrition_share(pg_temp.m('a', 3), true, pg_temp.d(0)) ->> 'since')::date, pg_temp.d(0), 'on again starts from today');
select throws_ok($$ insert into public.nutrition_shares values (pg_temp.m('b', 3), 'c7000000-0000-4000-8000-000000000003', now(), now()) $$, '42501', null, 'the table itself is closed');
select pg_temp.back();

create function pg_temp.sees(p_n int) returns int language plpgsql as $$
declare n int;
begin
  perform pg_temp.login(p_n);
  select count(*) into n from public.nutrition_shares;
  perform pg_temp.back();
  return n;
end;
$$;
select is(array(select pg_temp.sees(n) from generate_series(1, 9) n order by n), array[1, 0, 1, 0, 0, 0, 0, 0, 0], 'only the client and that coach know');

-- ---- a share ends ------------------------------------------------------------
update public.memberships set person_id = 'c7000000-0000-4000-8000-000000000008' where id = pg_temp.m('a', 3);
select is((select count(*)::int from public.nutrition_shares), 0, 'another account on the membership has not said yes');
update public.memberships set person_id = 'c7000000-0000-4000-8000-000000000003' where id = pg_temp.m('a', 3);
select pg_temp.login(3);
select public.set_nutrition_share(pg_temp.m('a', 3), true, pg_temp.d(0)) \gset
select pg_temp.back();
select pg_temp.login(1);
select public.close_coaching('d7000000-0000-4000-8000-00000000000a') \gset
select pg_temp.back();
select is((select count(*)::int from public.nutrition_shares), 0, 'closing the coaching ends every share');
select pg_temp.login(3);
select throws_ok($$ select public.set_nutrition_share(pg_temp.m('a', 3), true, pg_temp.d(0)) $$, '42501', 'forbidden', 'a former client cannot share');
select public.set_nutrition_share(pg_temp.m('b', 3), true, pg_temp.d(0)) \gset
select public.delete_my_backup() \gset
select is((select count(*)::int from public.nutrition_shares), 0, 'erasing the backup ends the share');
select pg_temp.back();

select * from finish();
rollback;
