-- Owner console audit log: `owner_console_audit` (pgTAP, migration 0074,
-- docs/designs/owner_console.md §4.5).
-- Run: supabase test db   (pgTAP; docs/security.md)
--
-- The whole file is one transaction, so now() never moves: time is travelled by
-- changing the stored timestamps.
begin;
create extension if not exists pgtap with schema extensions;

select no_plan();

-- ---------------------------------------------------------------------------
-- Fixtures: a gym with an owner, a captain and a member, a coach space, a
-- person with no gym, and an admin with two passkeys.
-- ---------------------------------------------------------------------------
create temp table roles_under_test (who text, role text, claims text);
insert into roles_under_test values
  ('a visitor', 'anon', '{"role":"anon"}'),
  ('a gym owner', 'authenticated', '{"sub":"c1000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}'),
  ('a captain', 'authenticated', '{"sub":"c1000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}'),
  ('a member', 'authenticated', '{"sub":"c1000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}'),
  ('a coach', 'authenticated', '{"sub":"c1000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}'),
  ('a person with no gym', 'authenticated', '{"sub":"c1000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":true}');

insert into auth.users (id, email)
select ('c1000000-0000-4000-8000-00000000000' || n)::uuid, 'audit' || n || '@example.com' from generate_series(1, 5) n;
insert into public.gyms (id, name, kind) values
  ('c2000000-0000-4000-8000-000000000001', 'Audit Gym', 'gym'),
  ('c2000000-0000-4000-8000-000000000002', 'Audit Coach', 'coach');
insert into public.people (id, auth_user_id, display_name)
select ('c3000000-0000-4000-8000-00000000000' || n)::uuid, ('c1000000-0000-4000-8000-00000000000' || n)::uuid, 'Person ' || n
  from generate_series(1, 5) n
on conflict do nothing;
insert into public.memberships (gym_id, person_id, role, status, display_name)
select v.gym::uuid, p.id, v.role, 'active', 'Person ' || v.n
  from (values
    ('c2000000-0000-4000-8000-000000000001', 1, 'owner'),
    ('c2000000-0000-4000-8000-000000000001', 2, 'captain'),
    ('c2000000-0000-4000-8000-000000000001', 3, 'trainee'),
    ('c2000000-0000-4000-8000-000000000002', 4, 'owner')) v(gym, n, role)
  join public.people p on p.auth_user_id = ('c1000000-0000-4000-8000-00000000000' || v.n)::uuid;

insert into private.owner_admins (id, email) values ('c4000000-0000-4000-8000-000000000001', 'admin@example.com');
insert into private.owner_passkeys (id, admin_id, credential_id, public_key, label, activated_at)
select ('c5000000-0000-4000-8000-00000000000' || n)::uuid, 'c4000000-0000-4000-8000-000000000001',
       sha256(('audit cred' || n)::bytea), sha256(('audit key' || n)::bytea), 'Key ' || n, now()
  from generate_series(1, 2) n;
insert into private.owner_sessions (token_hash, admin_id, kind, passkey_id)
select sha256(v.token::bytea), 'c4000000-0000-4000-8000-000000000001', v.kind, v.passkey::uuid
  from (values
    ('full', 'full', 'c5000000-0000-4000-8000-000000000001'),
    ('closed', 'full', 'c5000000-0000-4000-8000-000000000001'),
    ('idle', 'full', 'c5000000-0000-4000-8000-000000000001'),
    ('enrol', 'enrol', null)) v(token, kind, passkey);
update private.owner_sessions set closed_at = now() where token_hash = sha256('closed');
update private.owner_sessions set last_seen_at = now() - interval '15 minutes' where token_hash = sha256('idle');

-- ---------------------------------------------------------------------------
-- 1. Only the service role may call it
-- ---------------------------------------------------------------------------
create function pg_temp.attempt(p_role text, p_claims text, p_sql text) returns text language plpgsql as $$
declare v_state text := 'allowed';
begin
  perform set_config('request.jwt.claims', p_claims, true);
  execute format('set local role %I', p_role);
  begin
    execute p_sql;
  exception when others then v_state := sqlstate;
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v_state;
end $$;

select ok(has_function_privilege('service_role', 'public.owner_console_audit(bytea, bigint, boolean, text)', 'execute'), 'the service role may read the log');
select ok(not has_function_privilege(r.role, 'public.owner_console_audit(bytea, bigint, boolean, text)', 'execute'), r.role || ' cannot read it')
  from (select distinct role from roles_under_test) r;
select is(pg_temp.attempt(r.role, r.claims, 'select public.owner_console_audit(sha256(''full''), null, false, ''192.0.2.1'')'), '42501', r.who || ' is refused')
  from roles_under_test r;
select is(pg_temp.attempt('service_role', '{"role":"service_role"}', 'select public.owner_console_audit(sha256(''full''), null, false, ''192.0.2.1'')'), 'allowed', 'the service role really gets in');

-- ---------------------------------------------------------------------------
-- 2. Without a good session: no rows
-- ---------------------------------------------------------------------------
create function pg_temp.audit(p_before bigint default null, p_problems boolean default false, p_token text default 'full')
returns jsonb language sql as $$
  select public.owner_console_audit(sha256(p_token::bytea), p_before, p_problems, '192.0.2.1')
$$;

insert into private.owner_audit (action, result, admin_id, passkey_id, gym_id, gym_name, before_data, after_data, reason, ip_hash)
values ('passkey_added', 'ok', 'c4000000-0000-4000-8000-000000000001', 'c5000000-0000-4000-8000-000000000002',
        'c2000000-0000-4000-8000-000000000001', 'Audit Gym', '{"label":"before"}', '{"label":"Drawer key","during":"full"}',
        'a reason', sha256('address'));

select is(pg_temp.audit(null, false, t.token), '{"status":"no_session"}'::jsonb, t.name || ' reads nothing')
  from (values ('made up', 'a made-up token'), ('enrol', 'an enrolment'), ('closed', 'a closed session'), ('idle', 'an idle session')) t(token, name);
select is((select sum(count)::int from private.owner_auth_failures where kind = 'session'), 4, 'and each is counted');

update private.owner_passkeys set revoked_at = now() where id = 'c5000000-0000-4000-8000-000000000002';
select is(pg_temp.audit(), '{"status":"second_passkey"}'::jsonb, 'one passkey reads nothing');
update private.owner_passkeys set revoked_at = null where id = 'c5000000-0000-4000-8000-000000000002';

-- ---------------------------------------------------------------------------
-- 3. What a row holds
-- ---------------------------------------------------------------------------
select is((select array_agg(k order by k) from jsonb_object_keys(pg_temp.audit()) k),
  array['chain', 'more', 'rows', 'status'], 'the answer has these keys');
select is((select array_agg(k order by k) from jsonb_object_keys(pg_temp.audit() -> 'rows' -> 0) k),
  array['about', 'action', 'at', 'gym', 'id', 'passkey', 'reason', 'result'], 'a row has exactly these keys');
select is((pg_temp.audit() -> 'rows' -> 0) - 'at' - 'id',
  '{"action":"passkey_added","result":"ok","gym":"Audit Gym","reason":"a reason","passkey":"Key 2","about":"Drawer key"}'::jsonb,
  'the names, the reason and what it was about');
insert into private.owner_audit (action, result) values ('code_created', 'ok');
select is((pg_temp.audit() -> 'rows' -> 0) - 'at' - 'id',
  '{"action":"code_created","result":"ok","gym":null,"reason":null,"passkey":null,"about":null}'::jsonb,
  'empty values are null');

-- ---------------------------------------------------------------------------
-- 4. Pages of 50, newest first
-- ---------------------------------------------------------------------------
insert into private.owner_audit (action, result) select 'sign_in', 'ok' from generate_series(1, 48);
select is(jsonb_array_length(pg_temp.audit() -> 'rows'), 50, '50 rows fit one page');
select is(pg_temp.audit() -> 'more', 'false'::jsonb, 'with nothing older');
insert into private.owner_audit (action, result) values ('sign_in', 'ok');
select is(jsonb_array_length(pg_temp.audit() -> 'rows'), 50, '51 rows: still 50 on a page');
select is(pg_temp.audit() -> 'more', 'true'::jsonb, 'and one older');

-- 130 rows in all; every other new one is a problem.
insert into private.owner_audit (action, result)
select 'revoke_passkey', case n % 4 when 0 then 'refused' when 2 then 'failed' else 'ok' end from generate_series(1, 79) n;

create function pg_temp.walk(p_problems boolean) returns bigint[] language plpgsql as $$
declare v jsonb; v_before bigint; v_ids bigint[] := '{}';
begin
  loop
    v := pg_temp.audit(v_before, p_problems);
    v_ids := v_ids || array(select (r ->> 'id')::bigint from jsonb_array_elements(v -> 'rows') with ordinality t(r, n) order by n);
    exit when v -> 'more' <> 'true'::jsonb;
    v_before := v_ids[cardinality(v_ids)];
  end loop;
  return v_ids;
end $$;

select is(pg_temp.walk(false), array(select id from private.owner_audit order by id desc), 'the pages give every row once, newest first');
select is(cardinality(pg_temp.walk(false)), 130, 'all 130 of them');
select is(pg_temp.walk(true), array(select id from private.owner_audit where result <> 'ok' order by id desc), 'and every refused or failed row');
select is(pg_temp.audit(null, null) -> 'rows', pg_temp.audit(null, false) -> 'rows', 'no filter given means all');
select is((pg_temp.audit(1)) - 'status', '{"rows":[],"more":false,"chain":null}'::jsonb, 'nothing is older than the first row');

-- The filter pages too: 39 problems so far, then 11 more.
insert into private.owner_audit (action, result) select 'sign_in', 'refused' from generate_series(1, 11);
select is(pg_temp.audit(null, true) -> 'more', 'false'::jsonb, '50 problems fit one page');
select is(jsonb_array_length(pg_temp.audit(null, true) -> 'rows'), 50, 'all 50 of them');
insert into private.owner_audit (action, result) values ('sign_in', 'failed');
select is(pg_temp.audit(null, true) -> 'more', 'true'::jsonb, '51 do not');
select is(jsonb_array_length(pg_temp.audit(null, true) -> 'rows'), 50, '50 on the page');
select is(cardinality(pg_temp.walk(true)), 51, 'and one on the next');
select is(pg_temp.walk(true), array(select id from private.owner_audit where result <> 'ok' order by id desc), 'with no gap and no repeat');

-- ---------------------------------------------------------------------------
-- 5. The chain
-- ---------------------------------------------------------------------------
select is(pg_temp.audit() -> 'chain', (select jsonb_build_object('broken_at', null, 'last_id', a.id, 'last_hash', encode(a.hash, 'hex'))
  from private.owner_audit a order by a.id desc limit 1), 'the chain is whole, with the last number and hash');
select is(pg_temp.audit(100) -> 'chain', 'null'::jsonb, 'later pages do not check it');

create temp table before_reading as select count(*)::int as n from private.owner_audit;
select pg_temp.audit(), pg_temp.audit(50, true), pg_temp.audit(null, false, 'made up');
select is((select count(*)::int from private.owner_audit), (select n from before_reading), 'reading adds no audit row');

-- A recovery blocks changes, not reading.
update private.owner_admins set changes_blocked_at = now();
select is(pg_temp.audit() ->> 'status', 'ok', 'the log can be read during a change block');
update private.owner_admins set changes_blocked_at = null;

alter table private.owner_audit disable trigger user;
update private.owner_audit set reason = 'changed' where id = 2;
alter table private.owner_audit enable trigger user;
select is(pg_temp.audit() -> 'chain' -> 'broken_at', '2'::jsonb, 'a changed row is noticed');
select is(jsonb_array_length(pg_temp.audit() -> 'rows'), 50, 'and the log is still shown');

select * from finish();
rollback;
