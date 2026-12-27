-- Owner console sign-in tables and audit log (pgTAP, migrations 0072 and 0073,
-- docs/designs/owner_console.md §4 and §13).
-- Run: supabase test db   (pgTAP; docs/security.md)
begin;
create extension if not exists pgtap with schema extensions;

select no_plan();

-- ---------------------------------------------------------------------------
-- Fixtures: a gym with an owner, a captain and a member, a coach space, a
-- person with no gym, and one owner admin with two passkeys.
-- ---------------------------------------------------------------------------
create temp table roles_under_test (who text, role text, claims text);
insert into roles_under_test values
  ('a visitor', 'anon', '{"role":"anon"}'),
  ('a gym owner', 'authenticated', '{"sub":"b1000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}'),
  ('a captain', 'authenticated', '{"sub":"b1000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}'),
  ('a member', 'authenticated', '{"sub":"b1000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}'),
  ('a coach', 'authenticated', '{"sub":"b1000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}'),
  ('a person with no gym', 'authenticated', '{"sub":"b1000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":true}'),
  ('the service role', 'service_role', '{"role":"service_role"}');

insert into auth.users (id, email)
select ('b1000000-0000-4000-8000-00000000000' || n)::uuid, 'console' || n || '@example.com' from generate_series(1, 5) n;
insert into public.gyms (id, name, kind) values
  ('b2000000-0000-4000-8000-000000000001', 'Console Gym', 'gym'),
  ('b2000000-0000-4000-8000-000000000002', 'Console Coach', 'coach');
insert into public.people (id, auth_user_id, display_name)
select ('b3000000-0000-4000-8000-00000000000' || n)::uuid, ('b1000000-0000-4000-8000-00000000000' || n)::uuid, 'Person ' || n
  from generate_series(1, 5) n
on conflict do nothing;
insert into public.memberships (gym_id, person_id, role, status, display_name)
select v.gym::uuid, p.id, v.role, 'active', 'Person ' || v.n
  from (values
    ('b2000000-0000-4000-8000-000000000001', 1, 'owner'),
    ('b2000000-0000-4000-8000-000000000001', 2, 'captain'),
    ('b2000000-0000-4000-8000-000000000001', 3, 'trainee'),
    ('b2000000-0000-4000-8000-000000000002', 4, 'owner')) v(gym, n, role)
  join public.people p on p.auth_user_id = ('b1000000-0000-4000-8000-00000000000' || v.n)::uuid;

insert into private.owner_admins (id, email) values ('b4000000-0000-4000-8000-000000000001', 'admin@example.com');
insert into private.owner_passkeys (id, admin_id, credential_id, public_key, label, activated_at)
select ('b5000000-0000-4000-8000-00000000000' || n)::uuid, 'b4000000-0000-4000-8000-000000000001',
       sha256(('cred' || n)::bytea), sha256(('key' || n)::bytea), 'Key ' || n, now()
  from generate_series(1, 2) n;
insert into private.owner_sessions (id, token_hash, admin_id, kind, passkey_id) values
  ('b6000000-0000-4000-8000-000000000001', sha256('full'), 'b4000000-0000-4000-8000-000000000001', 'full', 'b5000000-0000-4000-8000-000000000001'),
  ('b6000000-0000-4000-8000-000000000002', sha256('enrol'), 'b4000000-0000-4000-8000-000000000001', 'enrol', null);

-- ---------------------------------------------------------------------------
-- 1. Nobody gets in. The lists come from the database, so a new owner table or
--    function is tested by default.
-- ---------------------------------------------------------------------------
create temp table owner_tables as
  select c.oid, c.relname::text as name, c.relrowsecurity as rls
    from pg_class c where c.relnamespace = 'private'::regnamespace and c.relkind = 'r' and c.relname like 'owner\_%';
create temp table owner_functions as
  select p.oid, p.oid::regprocedure::text as name
    from pg_proc p where p.pronamespace = 'private'::regnamespace and (p.proname like '%owner\_%' or p.proname = 'purge_owner_auth');

select is((select count(*)::int from owner_tables), 8, 'eight owner tables are checked');
select cmp_ok((select count(*)::int from owner_functions), '>=', 17, 'every owner function is checked');
select ok(rls, name || ' has RLS on') from owner_tables;
select is((select count(*)::int from pg_policy where polrelid = t.oid), 0, t.name || ' has no policy') from owner_tables t;

select ok(not has_table_privilege(r.role, t.oid, p.priv), r.role || ' has no ' || p.priv || ' on ' || t.name)
  from (select distinct role from roles_under_test) r, owner_tables t,
       (values ('select'), ('insert'), ('update'), ('delete'), ('truncate'), ('references'), ('trigger')) p(priv);
select ok(not has_function_privilege(r.role, f.oid, 'execute'), r.role || ' cannot run ' || f.name)
  from (select distinct role from roles_under_test) r, owner_functions f;

-- The same for real, as each person.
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

select is(pg_temp.attempt(r.role, r.claims, format(q.sql, t.name)), '42501', r.who || ': ' || q.what || ' ' || t.name || ' is refused')
  from roles_under_test r, owner_tables t,
       (values ('reading', 'select 1 from private.%I'), ('adding to', 'insert into private.%I default values'),
               ('deleting from', 'delete from private.%I')) q(what, sql);
select is(pg_temp.attempt(r.role, r.claims, q.sql), '42501', r.who || ' cannot run: ' || q.sql)
  from roles_under_test r,
       (values ('select * from private.owner_session_check(sha256(''full''), ''full'', false)'),
               ('select * from private.owner_audit_verify()'),
               ('select private.owner_auth_failure(''code'', sha256(''x''))'),
               ('select private.purge_owner_auth()')) q(sql);

-- ---------------------------------------------------------------------------
-- 2. The audit log
-- ---------------------------------------------------------------------------
select results_eq('select broken_at, last_id from private.owner_audit_verify()', 'values (null::bigint, null::bigint)', 'an empty log is whole');

insert into private.owner_audit (id, at, action, result, reason, gym_name, before_data, prev_hash, hash)
values (900, '2001-01-01', 'gym_freeze', 'ok', 'سبب', 'Gym', '{"b":1,"a":2}', sha256('forged'), sha256('forged'));
insert into private.owner_audit (action, result) values ('sign_in', 'ok'), ('sign_in', 'refused');

select is((select array_agg(id order by id) from private.owner_audit), array[1, 2, 3]::bigint[], 'the log numbers its own rows, without gaps');
select cmp_ok((select min(at) from private.owner_audit), '>', now() - interval '1 minute', 'a made-up time is replaced');
select is((select count(*)::int from private.owner_audit where hash = sha256('forged') or prev_hash = sha256('forged')), 0, 'made-up hashes are replaced');
select is((select prev_hash from private.owner_audit where id = 3), (select hash from private.owner_audit where id = 2), 'each row holds the hash of the one before');
select is((select broken_at from private.owner_audit_verify()), null, 'the chain is whole');
set local timezone = 'Africa/Cairo';
select is((select broken_at from private.owner_audit_verify()), null, 'and whole in another time zone');
reset timezone;

select throws_ok($$ update private.owner_audit set reason = 'x' where id = 1 $$, '42501', null, 'a row cannot be changed, even by the table owner');
select throws_ok($$ delete from private.owner_audit where id = 1 $$, '42501', null, 'a row cannot be deleted');
select throws_ok($$ truncate private.owner_audit $$, '42501', null, 'the log cannot be emptied');
select throws_ok($$ insert into private.owner_audit (action, result) values ('Drop Table;--', 'ok') $$, '23514', null, 'a strange action name is refused');
select throws_ok($$ insert into private.owner_audit (action, result, reason) values ('note', 'ok', repeat('x', 501)) $$, '23514', null, 'a reason over 500 characters is refused');
select throws_ok($$ insert into private.owner_audit (action, result, after_data) values ('note', 'ok', to_jsonb(repeat('x', 9000))) $$, '23514', null, 'too much data is refused');
select is((select broken_at from private.owner_audit_verify()), null, 'refused rows leave no hole');
select ok(exists (select 1 from pg_locks where locktype = 'advisory' and pid = pg_backend_pid()), 'a writer holds the lock until it commits');

-- Someone with full database rights turns the triggers off: it shows.
create function pg_temp.broken_after(p_sql text) returns bigint language plpgsql as $$
declare v bigint;
begin
  begin
    alter table private.owner_audit disable trigger user;
    execute p_sql;
    select broken_at into v from private.owner_audit_verify();
    raise exception using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  return v;
end $$;
select is(pg_temp.broken_after('update private.owner_audit set reason = ''changed'' where id = 1'), 1::bigint, 'a changed row is found');
select is(pg_temp.broken_after('update private.owner_audit set at = at + interval ''1 day'' where id = 2'), 2::bigint, 'a changed time is found');
select is(pg_temp.broken_after('delete from private.owner_audit where id = 2'), 3::bigint, 'a removed row is found');
select is(pg_temp.broken_after('delete from private.owner_audit where id = 1'), 2::bigint, 'a removed first row is found');

-- ---------------------------------------------------------------------------
-- 3. The session check
-- ---------------------------------------------------------------------------
create function pg_temp.check_after(p_sql text, p_token text, p_kind text, p_change boolean) returns text language plpgsql as $$
declare v text;
begin
  begin
    execute p_sql;
    select status into v from private.owner_session_check(sha256(p_token::bytea), p_kind, p_change);
    raise exception using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  return v;
end $$;

select is(pg_temp.check_after(t.sql, t.token, t.kind, t.change), t.want, t.name)
from (values
  ('select 1', 'full', 'full', true, 'ok', 'an open session may change things'),
  ('select 1', 'enrol', 'enrol', true, 'ok', 'an enrolment session may enrol'),
  ('select 1', 'made up', 'full', false, 'no_session', 'a made-up token is refused'),
  ('select 1', '', 'full', false, 'no_session', 'an empty token is refused'),
  ('select 1', 'enrol', 'full', false, 'no_session', 'an enrolment session opens nothing else'),
  ('select 1', 'full', 'enrol', false, 'no_session', 'a normal session is not an enrolment'),
  ('update private.owner_sessions set closed_at = now()', 'full', 'full', false, 'no_session', 'a closed session is refused'),
  ('update private.owner_sessions set last_seen_at = now() - interval ''14 minutes''', 'full', 'full', false, 'ok', '14 idle minutes are fine'),
  ('update private.owner_sessions set last_seen_at = now() - interval ''15 minutes''', 'full', 'full', false, 'no_session', '15 idle minutes end it'),
  ('update private.owner_sessions set created_at = now() - interval ''7 hours 59 minutes''', 'full', 'full', false, 'ok', 'just under 8 hours is fine'),
  ('update private.owner_sessions set created_at = now() - interval ''8 hours''', 'full', 'full', false, 'no_session', '8 hours end it, busy or not'),
  ('update private.owner_sessions set created_at = now() - interval ''30 minutes''', 'enrol', 'enrol', false, 'no_session', '30 minutes end an enrolment'),
  ('update private.owner_admins set active = false', 'full', 'full', false, 'no_session', 'an inactive admin is refused'),
  ('update private.owner_passkeys set revoked_at = now() where label = ''Key 1''', 'full', 'full', false, 'no_session', 'a revoked passkey ends its session'),
  ('update private.owner_passkeys set activated_at = null where label = ''Key 1''', 'full', 'full', false, 'no_session', 'a passkey that is not active yet is refused'),
  ('update private.owner_passkeys set revoked_at = now() where label = ''Key 2''', 'full', 'full', false, 'second_passkey', 'one passkey is not enough'),
  ('update private.owner_admins set changes_blocked_at = now()', 'full', 'full', true, 'blocked', 'a recovery blocks changes'),
  ('update private.owner_admins set changes_blocked_at = now()', 'full', 'full', null, 'blocked', 'an unclear request counts as a change'),
  ('update private.owner_admins set changes_blocked_at = now()', 'full', 'full', false, 'ok', 'reading goes on during a recovery'),
  ('update private.owner_admins set changes_blocked_at = now() - interval ''2 days'', changes_blocked_until = now() + interval ''1 second''', 'full', 'full', true, 'blocked', 'the block lasts until its end'),
  ('update private.owner_admins set changes_blocked_at = now() - interval ''2 days'', changes_blocked_until = now()', 'full', 'full', true, 'ok', 'and then it is over')
) t(sql, token, kind, change, want, name);

select is((select count(*)::int from private.owner_session_check(sha256('made up'), 'full', false) c where c.admin_id is null and c.session_id is null), 1, 'a refusal names nobody');
update private.owner_sessions set last_seen_at = now() - interval '10 minutes';
select private.owner_session_check(sha256('full'), 'full', false);
select is((select last_seen_at from private.owner_sessions where token_hash = sha256('full')), now(), 'use keeps a session awake');

-- ---------------------------------------------------------------------------
-- 4. What the tables refuse to hold
-- ---------------------------------------------------------------------------
select throws_ok($$ insert into private.owner_sessions (token_hash, admin_id, kind, passkey_id) values ('plain token', 'b4000000-0000-4000-8000-000000000001', 'full', 'b5000000-0000-4000-8000-000000000001') $$, '23514', null, 'a token that is not a hash is refused');
select throws_ok($$ insert into private.owner_sessions (token_hash, admin_id, kind) values (sha256('n'), 'b4000000-0000-4000-8000-000000000001', 'full') $$, '23514', null, 'a full session needs a passkey');
select throws_ok($$ insert into private.owner_challenges (challenge_hash, purpose, session_id, action) values (sha256('c'), 'confirm', 'b6000000-0000-4000-8000-000000000001', 'gym_freeze') $$, '23514', null, 'a confirmation needs its parameters');
select throws_ok($$ insert into private.owner_challenges (challenge_hash, purpose) values (sha256('c'), 'confirm') $$, '23514', null, 'a confirmation needs a session');
select throws_ok($$ insert into private.owner_challenges (challenge_hash, purpose, session_id) values (sha256('c'), 'sign_in', 'b6000000-0000-4000-8000-000000000001') $$, '23514', null, 'a sign-in has no session yet');
select throws_ok($$ insert into private.owner_admins (email) values ('ADMIN@example.com') $$, '23514', null, 'an email is stored in lower case');
select throws_ok($$ insert into private.owner_admins (email, changes_blocked_until) values ('b@example.com', now()) $$, '23514', null, 'a block has a start');

-- ---------------------------------------------------------------------------
-- 5. Failures are counted and capped; the clean-up keeps the audit log
-- ---------------------------------------------------------------------------
select private.owner_auth_failure('code', sha256('a')) from generate_series(1, 3);
select is((select count from private.owner_auth_failures), 3, 'one row counts the failures of one address');
insert into private.owner_auth_failures (hour, ip_hash, kind)
select date_trunc('hour', now(), 'UTC'), sha256(n::text::bytea), 'code' from generate_series(1, 1999) n;
select private.owner_auth_failure('code', sha256(('new' || n)::bytea)) from generate_series(1, 12) n;
select is((select count(*)::int from private.owner_auth_failures), 2001, 'past 2,000 rows an hour, new addresses share one more');
select is((select count from private.owner_auth_failures where ip_hash = decode(repeat('00', 32), 'hex')), 12, 'which counts them all');
select ok(not private.owner_throttled('code', sha256('new1'::bytea)), 'and throttles none of them');
select ok(not private.owner_throttled('code', sha256('a fresh one')), 'nor anybody else');
select private.owner_auth_failure('code', sha256('a'));
select is((select count from private.owner_auth_failures where ip_hash = sha256('a')), 4, 'a known address still counts');

update private.owner_auth_failures set hour = hour - interval '1 hour';
select private.owner_auth_failure('code', sha256('next hour'));
select is((select count from private.owner_auth_failures where ip_hash = sha256('next hour')), 1, 'a full earlier hour does not stop the next one');
select private.owner_auth_failure('code', sha256('a'));
select is((select count(*)::int from private.owner_auth_failures where ip_hash = sha256('a')), 2, 'a new hour counts an address again');
delete from private.owner_auth_failures;

insert into private.owner_auth_failures (hour, ip_hash, kind) values (now() - interval '3 days', sha256('older'), 'code'),
  (now() - interval '1 day', sha256('recent'), 'code');
insert into private.owner_auth_failures (hour, ip_hash, kind) values (now() - interval '31 days', sha256('old'), 'code');
insert into private.owner_enrol_codes (admin_id, code_hash, created_at) values
  ('b4000000-0000-4000-8000-000000000001', sha256('old'), now() - interval '31 days'),
  ('b4000000-0000-4000-8000-000000000001', sha256('new'), now());
insert into private.owner_challenges (challenge_hash, purpose, created_at) values
  (sha256('old'), 'sign_in', now() - interval '2 days'), (sha256('new'), 'sign_in', now());
insert into private.owner_sessions (token_hash, admin_id, kind, created_at) values
  (sha256('old'), 'b4000000-0000-4000-8000-000000000001', 'enrol', now() - interval '31 days');
insert into private.owner_outbox (admin_id, kind, created_at) values
  ('b4000000-0000-4000-8000-000000000001', 'daily', now() - interval '91 days'),
  ('b4000000-0000-4000-8000-000000000001', 'daily', now() - interval '89 days');
select is(private.purge_owner_auth(), 6, 'the clean-up removes what is old');
select results_eq('select ip_hash from private.owner_auth_failures', array[sha256('recent')], 'failures are kept for 2 days');
select is((select count(*)::int from private.owner_sessions), 2, 'and keeps recent sessions');
select is((select count(*)::int from private.owner_audit), 3, 'and never touches the audit log');
select ok(pg_get_functiondef('public.schedule_maintenance()'::regprocedure) like '%purge-owner-auth%purge_owner_auth%', 'the clean-up runs every day');
select is((select count(*)::int from regexp_matches(pg_get_functiondef('public.schedule_maintenance()'::regprocedure), 'cron\.schedule', 'g')), 12, 'and the eleven older jobs are still there');

select * from finish();
rollback;
