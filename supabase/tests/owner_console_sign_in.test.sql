-- Owner console sign-in: the functions `owner_api` calls (pgTAP, migration
-- 0073, docs/designs/owner_console.md §4 and §13).
-- Run: supabase test db   (pgTAP; docs/security.md)
--
-- The whole file is one transaction, so now() never moves: time is travelled by
-- changing the stored timestamps.
begin;
create extension if not exists pgtap with schema extensions;

select no_plan();

-- ---------------------------------------------------------------------------
-- Fixtures: a gym with an owner, a captain and a member, a coach space and a
-- person with no gym. No owner admin yet.
-- ---------------------------------------------------------------------------
create temp table roles_under_test (who text, role text, claims text);
insert into roles_under_test values
  ('a visitor', 'anon', '{"role":"anon"}'),
  ('a gym owner', 'authenticated', '{"sub":"b1000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}'),
  ('a captain', 'authenticated', '{"sub":"b1000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}'),
  ('a member', 'authenticated', '{"sub":"b1000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}'),
  ('a coach', 'authenticated', '{"sub":"b1000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}'),
  ('a person with no gym', 'authenticated', '{"sub":"b1000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":true}');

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

-- ---------------------------------------------------------------------------
-- 1. Only the service role may call them. The list comes from the database.
-- ---------------------------------------------------------------------------
create temp table api as
  select p.oid, p.proname::text as name,
         format('select public.%I(%s)', p.proname,
           (select coalesce(string_agg('null::' || format_type(t.type, null), ', ' order by t.n), '')
              from unnest(p.proargtypes) with ordinality t(type, n))) as call
    from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'owner\_console\_%';

select is((select count(*)::int from api), 18, 'every public owner function is checked');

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

select ok(has_function_privilege('service_role', a.oid, 'execute'), 'the service role may run ' || a.name) from api a;
select ok(not has_function_privilege(r.role, a.oid, 'execute'), r.role || ' cannot run ' || a.name)
  from (select distinct role from roles_under_test) r, api a;
select is(pg_temp.attempt(r.role, r.claims, a.call), '42501', r.who || ' is refused by ' || a.name)
  from roles_under_test r, api a;
select is(pg_temp.attempt('service_role', '{"role":"service_role"}', 'select public.owner_console_mail_claim()'), 'allowed', 'the service role really gets in');

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
create function pg_temp.h(t text) returns bytea language sql as $$ select sha256(convert_to(t, 'UTF8')) $$;
create temp table secrets (kind text, value text);

-- A new one-time code, kept to check later that it was stored nowhere.
create function pg_temp.code() returns text language plpgsql as $$
declare v text;
begin
  v := replace(private.owner_new_code('admin@example.com'), '-', '');
  insert into secrets values ('code', v);
  return v;
end $$;

create function pg_temp.redeem(p_code text, p_token text, p_ip text default '192.0.2.1') returns text language sql as $$
  select public.owner_console_redeem(pg_temp.h(p_code), pg_temp.h(p_token), p_ip) ->> 'status'
$$;

-- A registration with a challenge of its own.
create function pg_temp.enrol(p_token text, p_cred text) returns jsonb language plpgsql as $$
declare v_ch bytea := pg_temp.h(gen_random_uuid()::text); v jsonb;
begin
  v := public.owner_console_enrol_challenge(pg_temp.h(p_token), v_ch, '192.0.2.1');
  if v ->> 'status' <> 'ok' then return v; end if;
  return pg_temp.register(p_token, v_ch, p_cred);
end $$;

create function pg_temp.register(p_token text, p_challenge bytea, p_cred text) returns jsonb language sql as $$
  select public.owner_console_register(pg_temp.h(p_token), p_challenge, pg_temp.h(p_cred), pg_temp.h('key of ' || p_cred),
    0, array['internal'], false, p_cred, '192.0.2.1')
$$;

create function pg_temp.sign_in(p_token text, p_cred text, p_count bigint default 0, p_ip text default '192.0.2.1')
returns text language plpgsql as $$
declare v_ch bytea := pg_temp.h(gen_random_uuid()::text); v text;
begin
  delete from private.owner_challenges where purpose = 'sign_in' and used_at is not null;
  v := public.owner_console_sign_in_challenge(v_ch, p_ip) ->> 'status';
  if v <> 'ok' then return v; end if;
  return public.owner_console_sign_in(v_ch, pg_temp.h(p_cred), p_count, false, pg_temp.h(p_token), p_ip) ->> 'status';
end $$;

-- A confirmation challenge; returns its hash.
create function pg_temp.ask(p_token text, p_action text, p_params jsonb default '{}') returns bytea language plpgsql as $$
declare v_ch bytea := pg_temp.h(gen_random_uuid()::text);
begin
  perform public.owner_console_confirm_challenge(pg_temp.h(p_token), v_ch, p_action, p_params, '192.0.2.1');
  return v_ch;
end $$;

create function pg_temp.pk(p_cred text) returns uuid language sql as $$
  select id from private.owner_passkeys where credential_id = pg_temp.h(p_cred)
$$;

-- The counter a confirmation by this passkey would carry: one more, or zero for
-- a passkey that does not count.
create function pg_temp.next(p_cred text) returns bigint language sql as $$
  select coalesce((select case when sign_count > 0 then sign_count + 1 else 0 end
    from private.owner_passkeys where credential_id = pg_temp.h(p_cred)), 0)
$$;

create function pg_temp.revoke_key(p_token text, p_id uuid, p_challenge bytea, p_cred text) returns text language sql as $$
  select public.owner_console_revoke_passkey(pg_temp.h(p_token), p_id, p_challenge, pg_temp.h(p_cred), pg_temp.next(p_cred), '192.0.2.1') ->> 'status'
$$;

create function pg_temp.out_everywhere(p_token text, p_challenge bytea, p_cred text) returns text language sql as $$
  select public.owner_console_sign_out_everywhere(pg_temp.h(p_token), p_challenge, pg_temp.h(p_cred), pg_temp.next(p_cred), '192.0.2.1') ->> 'status'
$$;

create function pg_temp.add_key(p_token text, p_challenge bytea, p_cred text, p_new bytea) returns jsonb language sql as $$
  select public.owner_console_add_passkey(pg_temp.h(p_token), p_challenge, pg_temp.h(p_cred), pg_temp.next(p_cred), p_new, '192.0.2.1')
$$;

create function pg_temp.security(p_token text) returns jsonb language sql as $$
  select public.owner_console_security(pg_temp.h(p_token), '192.0.2.1')
$$;

create function pg_temp.alerts(p_kind text) returns int language sql as $$
  select count(*)::int from private.owner_outbox where kind = p_kind
$$;

create function pg_temp.audits(p_action text, p_result text) returns int language sql as $$
  select count(*)::int from private.owner_audit where action = p_action and result = p_result
$$;

-- ---------------------------------------------------------------------------
-- 2. Addresses
-- ---------------------------------------------------------------------------
select is(private.owner_ip_hash('2001:db8:1:2::1'), private.owner_ip_hash('2001:db8:1:2:ffff:ffff:ffff:9'), 'one IPv6 /64 is one address');
select isnt(private.owner_ip_hash('2001:db8:1:2::1'), private.owner_ip_hash('2001:db8:1:3::1'), 'the next /64 is another');
select isnt(private.owner_ip_hash('192.0.2.1'), private.owner_ip_hash('192.0.2.2'), 'IPv4 addresses stay apart');
select is(octet_length(private.owner_ip_hash(null)), 32, 'no address still hashes');
select is(octet_length(private.owner_ip_hash('not an address; drop table x')), 32, 'and so does a strange one');

-- ---------------------------------------------------------------------------
-- 3. Who may be the admin, and the one-time code
-- ---------------------------------------------------------------------------
select throws_ok($$ select private.owner_new_code('<your email>') $$, 'P0001', 'write your email between the quotes', 'the placeholder is not an email');
select throws_ok($$ select private.owner_new_code(null) $$, 'P0001', null, 'no email is refused');
select matches(private.owner_new_code('  Admin@Example.com '), '^([0-9a-f]{4}-){7}[0-9a-f]{4}$', 'a code is eight groups of four');
select is((select email from private.owner_admins), 'admin@example.com', 'the email is stored in lower case');
select throws_ok($$ select private.owner_new_code('second@example.com') $$, 'P0001', 'another email is already the admin', 'there is one admin');
select is(private.owner_lift_block(), 'nothing was blocked', 'nothing to lift yet');

select public.owner_console_mail_prepare();
select is(pg_temp.alerts('daily'), 0, 'no daily email before the first passkeys');

create temp table codes (name text primary key, code text);
insert into codes values ('old', pg_temp.code());
insert into codes values ('new', pg_temp.code());
select is(pg_temp.redeem((select code from codes where name = 'old'), 'e0'), 'refused', 'a newer code ends the older one');
update private.owner_admins set active = false;
select is(pg_temp.redeem((select code from codes where name = 'new'), 'e0'), 'refused', 'an inactive admin gets nothing');
update private.owner_admins set active = true;
update private.owner_enrol_codes set created_at = now() - interval '15 minutes' where used_at is null;
select is(pg_temp.redeem((select code from codes where name = 'new'), 'e0'), 'refused', 'a code is dead after 15 minutes');
update private.owner_enrol_codes set created_at = now() - interval '14 minutes 59 seconds' where used_at is null;
select is(pg_temp.redeem((select code from codes where name = 'new'), 'e0'), 'ok', 'just under 15 minutes is fine');
select is(pg_temp.redeem((select code from codes where name = 'new'), 'e00'), 'refused', 'a code works once');

-- An enrolment that ran out.
update private.owner_sessions set created_at = now() - interval '30 minutes';
select is(pg_temp.enrol('e0', 'k1') ->> 'status', 'no_session', 'an enrolment ends after 30 minutes');
select is(pg_temp.register('e0', pg_temp.h('none'), 'k1') ->> 'status', 'no_session', 'and can register nothing');

-- Guessing, per address only.
insert into codes values ('setup', pg_temp.code());
select pg_temp.redeem('wrong ' || n, 'w' || n, '198.51.100.1') from generate_series(1, 10) n;
select is(pg_temp.redeem((select code from codes where name = 'setup'), 'e1', '198.51.100.1'), 'throttled', 'ten wrong codes stop that address');
select public.owner_console_failure('code', '10.1.' || (n / 250) || '.' || (n % 250)) from generate_series(1, 1000) n;
select is(pg_temp.redeem((select code from codes where name = 'setup'), 'e1', '198.51.100.2'), 'ok', 'a flood from others does not lock the owner out');

-- ---------------------------------------------------------------------------
-- 4. First setup: two passkeys
-- ---------------------------------------------------------------------------
select is(pg_temp.audits('setup_started', 'ok'), 2, 'starting a setup is written down');
select is(pg_temp.alerts('setup_started'), 2, 'and mailed');
select is((select changes_blocked_at from private.owner_admins), null, 'a first setup blocks nothing');

select is(pg_temp.security('e1') ->> 'status', 'no_session', 'an enrolment reads nothing');
select is(public.owner_console_confirm_challenge(pg_temp.h('e1'), pg_temp.h('x1'), 'sign_out_everywhere', '{}', '192.0.2.1') ->> 'status', 'no_session', 'asks for no confirmation');
select is(pg_temp.out_everywhere('e1', pg_temp.h('x1'), 'k1'), 'no_session', 'signs nobody out');
select is(pg_temp.revoke_key('e1', gen_random_uuid(), pg_temp.h('x1'), 'k1'), 'no_session', 'revokes nothing');
select is(pg_temp.add_key('e1', pg_temp.h('x1'), 'k1', pg_temp.h('x2')) ->> 'status', 'no_session', 'and adds nothing the normal way');

create temp table first_challenge as
  select public.owner_console_enrol_challenge(pg_temp.h('e1'), pg_temp.h('r1'), '192.0.2.1') as answer;
select is((select answer from first_challenge), '{"status":"ok","exclude":[]}'::jsonb, 'nothing to exclude at first');
select is(pg_temp.register('e1', pg_temp.h('r1'), 'k1'), '{"status":"ok","done":false}'::jsonb, 'the first passkey waits for the second');
select is(public.owner_console_passkey(pg_temp.h('k1')), null, 'a waiting passkey is not offered');
select is(pg_temp.sign_in('t0', 'k1'), 'refused', 'and cannot sign in');
select is(pg_temp.register('e1', pg_temp.h('r1'), 'k2') ->> 'status', 'not_confirmed', 'a registration challenge works once');
select is(public.owner_console_enrol_challenge(pg_temp.h('e1'), pg_temp.h('r2'), '192.0.2.1') -> 'exclude',
  jsonb_build_array(encode(pg_temp.h('k1'), 'hex')), 'the new one is excluded');
update private.owner_challenges set created_at = now() - interval '5 minutes' where challenge_hash = pg_temp.h('r2');
select is(pg_temp.register('e1', pg_temp.h('r2'), 'k2') ->> 'status', 'not_confirmed', 'a registration challenge lasts 5 minutes');
select is(pg_temp.enrol('e1', 'k1') ->> 'status', 'same_passkey', 'the same passkey cannot be both');
select is(pg_temp.enrol('e1', 'k2'), '{"status":"ok","done":true}'::jsonb, 'the second passkey finishes the setup');
select is((select count(*)::int from private.owner_passkeys where activated_at is not null and revoked_at is null), 2, 'both are active');
select is((select count(*)::int from private.owner_sessions where closed_at is null), 0, 'every session is closed');
select is((select changes_blocked_at from private.owner_admins), null, 'and there is no block');
select is(pg_temp.enrol('e1', 'k9') ->> 'status', 'no_session', 'the code session is over');
select is(pg_temp.audits('passkey_added', 'ok'), 2, 'each passkey is written down');
select is(pg_temp.audits('passkey_added', 'refused'), 3, 'each refusal too');
select is(pg_temp.audits('passkeys_replaced', 'ok'), 1, 'and the swap');
select is(pg_temp.alerts('passkeys_replaced'), 1, 'which is mailed');

-- ---------------------------------------------------------------------------
-- 5. Sign-in
-- ---------------------------------------------------------------------------
delete from private.owner_auth_failures;
select is(public.owner_console_passkey(pg_temp.h('k1')), jsonb_build_object('public_key', encode(pg_temp.h('key of k1'), 'hex')), 'the public key of an active passkey');
select is(public.owner_console_passkey(pg_temp.h('nobody')), null, 'and none for an unknown one');

select is(public.owner_console_sign_in_challenge(pg_temp.h('s1'), '192.0.2.1') ->> 'status', 'ok', 'a challenge is given');
select is(public.owner_console_sign_in(pg_temp.h('s1'), pg_temp.h('k1'), 5, true, pg_temp.h('t1'), '192.0.2.1') ->> 'status', 'ok', 'a passkey signs in');
select is((select kind from private.owner_sessions where token_hash = pg_temp.h('t1')), 'full', 'with a full session');
select ok((select backed_up from private.owner_passkeys where id = pg_temp.pk('k1')), 'sync is noted');
select is(pg_temp.audits('sign_in', 'ok'), 1, 'it is written down');
select is((select data ->> 'label' from private.owner_outbox where kind = 'sign_in'), 'k1', 'and mailed with the passkey name');

select is(public.owner_console_sign_in(pg_temp.h('s1'), pg_temp.h('k1'), 6, true, pg_temp.h('t-re'), '192.0.2.1') ->> 'status', 'refused', 'a challenge works once');
select is(public.owner_console_sign_in(pg_temp.h('never made'), pg_temp.h('k1'), 6, true, pg_temp.h('t-re'), '192.0.2.1') ->> 'status', 'refused', 'a made-up challenge is refused');
select public.owner_console_sign_in_challenge(pg_temp.h('s2'), '192.0.2.1');
update private.owner_challenges set created_at = now() - interval '2 minutes' where challenge_hash = pg_temp.h('s2');
select is(public.owner_console_sign_in(pg_temp.h('s2'), pg_temp.h('k1'), 6, true, pg_temp.h('t-re'), '192.0.2.1') ->> 'status', 'refused', 'a challenge lasts 2 minutes');
select is(public.owner_console_sign_in(pg_temp.ask('t1', 'sign_out_everywhere'), pg_temp.h('k1'), 6, true, pg_temp.h('t-re'), '192.0.2.1') ->> 'status', 'refused', 'a confirmation is no sign-in challenge');
select public.owner_console_sign_in_challenge(pg_temp.h('s3'), '192.0.2.1');
select public.owner_console_failure('sign_in', '192.0.2.1', pg_temp.h('s3'));
select is(public.owner_console_sign_in(pg_temp.h('s3'), pg_temp.h('k1'), 6, true, pg_temp.h('t-re'), '192.0.2.1') ->> 'status', 'refused', 'a failed signature uses the challenge up');
select is((select count(*)::int from private.owner_sessions where token_hash = pg_temp.h('t-re')), 0, 'no refusal opened a session');

delete from private.owner_auth_failures;
select is(pg_temp.sign_in('t-c1', 'k1', 5), 'refused', 'the same counter is refused');
select is(pg_temp.sign_in('t-c2', 'k1', 4), 'refused', 'a lower one too');
select is(pg_temp.sign_in('t-c3', 'k1', 0), 'refused', 'and going back to zero');
select is(pg_temp.audits('passkey_counter', 'refused'), 3, 'a counter that does not move is written down');
select is(pg_temp.alerts('counter_refused'), 3, 'and mailed');
select is(pg_temp.sign_in('t-c4', 'k1', 6), 'ok', 'a higher counter is fine');
select is(pg_temp.sign_in('t2', 'k2', 0), 'ok', 'a passkey that does not count may stay at zero');
select is(pg_temp.sign_in('t2b', 'k2', 0), 'ok', 'every time');
select is(pg_temp.sign_in('t-u', 'nobody'), 'refused', 'an unknown passkey is refused');

delete from private.owner_auth_failures;
select public.owner_console_failure('sign_in', '198.51.100.7') from generate_series(1, 9) n;
select is(pg_temp.sign_in('t-th', 'k2', 0, '198.51.100.7'), 'ok', 'nine failures are still allowed');
select public.owner_console_failure('sign_in', '198.51.100.7');
select is(pg_temp.sign_in('t-th', 'k2', 0, '198.51.100.7'), 'throttled', 'ten stop new challenges');
select is(public.owner_console_sign_in(pg_temp.h('any'), pg_temp.h('k2'), 0, false, pg_temp.h('t-th2'), '198.51.100.7') ->> 'status', 'throttled', 'and sign-ins');
select is(pg_temp.sign_in('t-ok', 'k2', 0, '198.51.100.8'), 'ok', 'another address is not touched');
select public.owner_console_failure('sign_in', '2001:db8:5:5::' || n) from generate_series(1, 10) n;
select is(public.owner_console_sign_in_challenge(pg_temp.h('v6'), '2001:db8:5:5:9999::1') ->> 'status', 'throttled', 'a whole /64 is throttled together');
update private.owner_auth_failures set hour = hour - interval '2 hours';
select is(pg_temp.sign_in('t-later', 'k2', 0, '198.51.100.7'), 'ok', 'and the throttle ends');

insert into private.owner_challenges (challenge_hash, purpose, created_at) values (pg_temp.h('stale'), 'sign_in', now() - interval '11 minutes');
select is((select count(*)::int from generate_series(1, 30) n
  where public.owner_console_sign_in_challenge(pg_temp.h('many' || n), '192.0.2.30') ->> 'status' = 'ok'), 30, '30 challenges for one address');
select is(public.owner_console_sign_in_challenge(pg_temp.h('many31'), '192.0.2.30') ->> 'status', 'throttled', 'not 31');
select is(public.owner_console_sign_in_challenge(pg_temp.h('other'), '192.0.2.31') ->> 'status', 'ok', 'others are not stopped');
select is((select count(*)::int from private.owner_challenges where challenge_hash = pg_temp.h('stale')), 0, 'old challenges are cleared on the way');
update private.owner_challenges set created_at = now() - interval '10 minutes' where purpose = 'sign_in';
select is(public.owner_console_sign_in_challenge(pg_temp.h('again'), '192.0.2.30') ->> 'status', 'ok', 'and ten minutes later it may ask again');

-- Every refusal of a sign-in counts against the address.
create function pg_temp.failures(p_kind text, p_ip text default '192.0.2.1') returns bigint language sql as $$
  select coalesce(sum(count), 0) from private.owner_auth_failures where kind = p_kind and ip_hash = private.owner_ip_hash(p_ip)
$$;
delete from private.owner_auth_failures;
select is(public.owner_console_sign_in(pg_temp.h('no such challenge'), pg_temp.h('k2'), 0, false, pg_temp.h('f1'), '192.0.2.1') ->> 'status', 'refused', 'a bad challenge');
select is(pg_temp.failures('sign_in'), 1::bigint, 'is counted');
select is(pg_temp.sign_in('f2', 'nobody'), 'refused', 'a bad passkey');
select is(pg_temp.failures('sign_in'), 2::bigint, 'is counted too');
select is(pg_temp.sign_in('f3', 'k2', null), 'refused', 'a missing counter is refused');
select is(pg_temp.sign_in('f4', 'k2', -1), 'refused', 'and a negative one');
select is((select sign_count from private.owner_passkeys where credential_id = pg_temp.h('k2')), 0::bigint, 'neither is stored');

update private.owner_admins set active = false;
select is(public.owner_console_passkey(pg_temp.h('k2')), null, 'an inactive admin''s passkey is not offered');
select is(pg_temp.sign_in('f5', 'k2'), 'refused', 'and signs nobody in');
update private.owner_admins set active = true;

-- A made-up session token is counted wherever it is used.
delete from private.owner_auth_failures;
create temp table token_calls (n int generated always as identity, name text, call text);
insert into token_calls (name, call) values
  ('the session lookup', 'select public.owner_console_session(pg_temp.h(''nope''), ''192.0.2.1'')'),
  ('the security screen', 'select public.owner_console_security(pg_temp.h(''nope''), ''192.0.2.1'')'),
  ('a confirmation challenge', 'select public.owner_console_confirm_challenge(pg_temp.h(''nope''), pg_temp.h(''nc''), ''add_passkey'', ''{}'', ''192.0.2.1'')'),
  ('a registration challenge', 'select public.owner_console_enrol_challenge(pg_temp.h(''nope''), pg_temp.h(''ne''), ''192.0.2.1'')'),
  ('a registration', 'select pg_temp.register(''nope'', pg_temp.h(''ne''), ''kn'')'),
  ('a confirmed action', 'select pg_temp.out_everywhere(''nope'', pg_temp.h(''nc''), ''k1'')');
create function pg_temp.counted(p_sql text) returns bigint language plpgsql as $$
declare v bigint := pg_temp.failures('session');
begin
  execute p_sql;
  return pg_temp.failures('session') - v;
end $$;
select is(pg_temp.counted(call), 1::bigint, name || ' counts an unknown token') from token_calls order by n;

select is(public.owner_console_session(pg_temp.h('nope'), '192.0.2.1'), '{"status":"no_session"}'::jsonb, 'an unknown token has no session');
select is(public.owner_console_session(pg_temp.h('t1'), '192.0.2.1'), '{"status":"ok"}'::jsonb, 'an open one has');

delete from private.owner_challenges where purpose = 'sign_in';
insert into private.owner_challenges (challenge_hash, purpose, created_at) values
  (pg_temp.h('old sign-in'), 'sign_in', now() - interval '11 minutes'),
  (pg_temp.h('young sign-in'), 'sign_in', now() - interval '9 minutes');
insert into private.owner_challenges (challenge_hash, purpose, session_id, created_at)
select pg_temp.h('old enrol'), 'enrol', id, now() - interval '11 minutes' from private.owner_sessions limit 1;
select public.owner_console_sign_in_challenge(pg_temp.h('cleaner'), '192.0.2.40');
select results_eq(
  $$ select count(*)::int from private.owner_challenges
      where challenge_hash in (pg_temp.h('young sign-in'), pg_temp.h('old enrol'), pg_temp.h('old sign-in')) $$,
  array[2], 'the clean-up on the way takes old sign-in challenges only');
select is((select count(*)::int from private.owner_challenges where challenge_hash = pg_temp.h('old sign-in')), 0, 'the old one is gone');

-- ---------------------------------------------------------------------------
-- 6. Confirmations
-- ---------------------------------------------------------------------------
select is(jsonb_array_length(public.owner_console_confirm_challenge(pg_temp.h('t1'), pg_temp.h('c0'), 'sign_out_everywhere', '{}', '192.0.2.1') -> 'allow'), 2, 'only the active passkeys may confirm');
select is(public.owner_console_confirm_challenge(pg_temp.h('made up'), pg_temp.h('c00'), 'sign_out_everywhere', '{}', '192.0.2.1') ->> 'status', 'no_session', 'no session, no challenge');

create temp table confirmation as select pg_temp.ask('t1', 'add_passkey') as ch;
select is(pg_temp.out_everywhere('t1', (select ch from confirmation), 'k1'), 'not_confirmed', 'tied to its action');
select is(pg_temp.add_key('t2', (select ch from confirmation), 'k2', pg_temp.h('n0')) ->> 'status', 'not_confirmed', 'tied to its session');
select is(pg_temp.add_key('t1', (select ch from confirmation), 'nobody', pg_temp.h('n0')) ->> 'status', 'not_confirmed', 'an unknown passkey does not confirm');

select is(pg_temp.revoke_key('t1', pg_temp.pk('k2'), pg_temp.ask('t1', 'revoke_passkey', jsonb_build_object('passkey_id', pg_temp.pk('k1'))), 'k1'),
  'not_confirmed', 'tied to its exact parameters');

update confirmation set ch = pg_temp.ask('t1', 'add_passkey');
update private.owner_challenges set created_at = now() - interval '2 minutes' where challenge_hash = (select ch from confirmation);
select is(pg_temp.add_key('t1', (select ch from confirmation), 'k1', pg_temp.h('n0')) ->> 'status', 'not_confirmed', 'it lasts 2 minutes');

-- A passkey that belongs to somebody else in the table.
insert into private.owner_admins (id, email) values ('b4000000-0000-4000-8000-000000000002', 'other@example.com');
insert into private.owner_passkeys (admin_id, credential_id, public_key, label, activated_at)
values ('b4000000-0000-4000-8000-000000000002', pg_temp.h('stranger'), pg_temp.h('key'), 'stranger', now());
select is(pg_temp.add_key('t1', pg_temp.ask('t1', 'add_passkey'), 'stranger', pg_temp.h('n0')) ->> 'status', 'not_confirmed', 'only the admin''s own passkey confirms');
delete from private.owner_passkeys where credential_id = pg_temp.h('stranger');
delete from private.owner_admins where id = 'b4000000-0000-4000-8000-000000000002';
select is((select count(*)::int from private.owner_challenges where challenge_hash = pg_temp.h('n0')), 0, 'a refusal made no registration challenge');
select is(pg_temp.audits('add_passkey', 'refused'), 4, 'refused confirmations are written down');
select is(pg_temp.audits('sign_out_everywhere', 'refused'), 1, 'for every action');
select is(pg_temp.audits('revoke_passkey', 'refused'), 1, 'and every time');

-- ---------------------------------------------------------------------------
-- 7. Adding and revoking passkeys
-- ---------------------------------------------------------------------------
select is(pg_temp.revoke_key('t1', pg_temp.pk('k2'), pg_temp.ask('t1', 'revoke_passkey', jsonb_build_object('passkey_id', pg_temp.pk('k2'))), 'k1'),
  'last_two', 'two passkeys always stay');

select is(public.owner_console_register(pg_temp.h('t1'), pg_temp.h('none'), pg_temp.h('k3'), pg_temp.h('key of k3'), 0, null, null, 'k3', '192.0.2.1') ->> 'status',
  'not_confirmed', 'adding needs the passkey first');

update confirmation set ch = pg_temp.ask('t1', 'add_passkey');
select is(jsonb_array_length(pg_temp.add_key('t1', (select ch from confirmation), 'k1', pg_temp.h('n1')) -> 'exclude'), 2, 'the known passkeys are excluded');
select is(pg_temp.add_key('t1', (select ch from confirmation), 'k1', pg_temp.h('n2')) ->> 'status', 'not_confirmed', 'a confirmation works once');
select is(pg_temp.register('t2', pg_temp.h('n1'), 'k3') ->> 'status', 'not_confirmed', 'the challenge stays with its session');
select is(pg_temp.register('t1', pg_temp.h('n1'), 'k3'), '{"status":"ok","done":true}'::jsonb, 'a third passkey is added at once');
select ok((select activated_at is not null from private.owner_passkeys where id = pg_temp.pk('k3')), 'and is active');
select is(pg_temp.alerts('passkey_added'), 1, 'it is mailed');

insert into private.owner_passkeys (admin_id, credential_id, public_key, label, activated_at)
select a.id, pg_temp.h('fill' || n), pg_temp.h('key'), 'fill', now() from private.owner_admins a, generate_series(1, 7) n;
select pg_temp.add_key('t1', pg_temp.ask('t1', 'add_passkey'), 'k1', pg_temp.h('n3'));
select is(pg_temp.register('t1', pg_temp.h('n3'), 'k11') ->> 'status', 'too_many', 'ten passkeys at most');
delete from private.owner_passkeys where label = 'fill';

select is(pg_temp.sign_in('t3', 'k3'), 'ok', 'the new passkey signs in');
select is(pg_temp.revoke_key('t1', pg_temp.pk('k3'), pg_temp.ask('t1', 'revoke_passkey', jsonb_build_object('passkey_id', pg_temp.pk('k3'))), 'k1'),
  'ok', 'a third one can be revoked');
select is(pg_temp.security('t3') ->> 'status', 'no_session', 'its session is closed');
select is(pg_temp.security('t1') ->> 'status', 'ok', 'the others stay');
select is(pg_temp.sign_in('t-rev', 'k3'), 'refused', 'and it cannot sign in');
select is(public.owner_console_passkey(pg_temp.h('k3')), null, 'nor be looked up');
select is(pg_temp.add_key('t1', pg_temp.ask('t1', 'add_passkey'), 'k3', pg_temp.h('n4')) ->> 'status', 'not_confirmed', 'nor confirm');
select is(pg_temp.revoke_key('t1', gen_random_uuid(), pg_temp.h('x'), 'k1'), 'not_confirmed', 'an unconfirmed id learns nothing');
create temp table unknown_id as select 'b5000000-0000-4000-8000-0000000000ff'::uuid as id;
select is(pg_temp.revoke_key('t1', (select id from unknown_id), pg_temp.ask('t1', 'revoke_passkey', jsonb_build_object('passkey_id', (select id from unknown_id))), 'k1'),
  'not_found', 'an unknown passkey is not found');
insert into private.owner_admins (id, email) values ('b4000000-0000-4000-8000-000000000002', 'other@example.com');
insert into private.owner_passkeys (id, admin_id, credential_id, public_key, label, activated_at) values
  ('b5000000-0000-4000-8000-000000000002', 'b4000000-0000-4000-8000-000000000002', pg_temp.h('theirs'), pg_temp.h('key'), 'theirs', now());
-- A third of this admin's own, so that only the owner of the passkey is in the way.
insert into private.owner_passkeys (admin_id, credential_id, public_key, label, activated_at)
select a.id, pg_temp.h('spare'), pg_temp.h('key'), 'spare', now() from private.owner_admins a where a.email = 'admin@example.com';
select is(pg_temp.revoke_key('t1', 'b5000000-0000-4000-8000-000000000002',
  pg_temp.ask('t1', 'revoke_passkey', '{"passkey_id":"b5000000-0000-4000-8000-000000000002"}'), 'k1'), 'not_found', 'another admin''s passkey cannot be revoked');
select is((select revoked_at from private.owner_passkeys where credential_id = pg_temp.h('theirs')), null, 'and stays');
delete from private.owner_passkeys where label in ('theirs', 'spare');
delete from private.owner_admins where id = 'b4000000-0000-4000-8000-000000000002';

select is(pg_temp.audits('revoke_passkey', 'ok'), 1, 'a revocation is written down');
select is(pg_temp.alerts('passkey_revoked'), 1, 'and mailed');

-- ---------------------------------------------------------------------------
-- 8. Signing out, and the Security screen
-- ---------------------------------------------------------------------------
update private.owner_passkeys set revoked_at = now() where credential_id = pg_temp.h('k2');
select is(pg_temp.security('t1'), '{"status":"second_passkey"}'::jsonb, 'one passkey shows nothing');
update private.owner_passkeys set revoked_at = null where credential_id = pg_temp.h('k2');

create temp table screen as select pg_temp.security('t1') as s;
select is((select jsonb_array_length(s -> 'passkeys') from screen), 2, 'the screen lists the active passkeys');
select is((select count(*)::int from screen, jsonb_array_elements(s -> 'passkeys') k where (k ->> 'current')::boolean), 1, 'and marks this one');
select is((select count(*)::int from screen, jsonb_array_elements(s -> 'sessions') k where (k ->> 'current')::boolean), 1, 'and this session');
select cmp_ok((select jsonb_array_length(s -> 'log') from screen), '=', 20, 'and the last 20 log lines');
select is((select s -> 'blocked' from screen), 'false'::jsonb, 'with no block');
select ok((select s::text not like '%' || encode(pg_temp.h('t1'), 'hex') || '%' and s::text not like '%public_key%' from screen), 'and no key or token hash');

select is(public.owner_console_sign_out(pg_temp.h('t2b'), '192.0.2.1'), '{"status":"ok"}'::jsonb, 'signing out');
select is(pg_temp.security('t2b') ->> 'status', 'no_session', 'closes this session');
select is(pg_temp.security('t2') ->> 'status', 'ok', 'only this one');
select is(public.owner_console_sign_out(pg_temp.h('made up'), '192.0.2.1'), '{"status":"ok"}'::jsonb, 'an unknown token is answered the same');
select is(pg_temp.audits('sign_out', 'ok'), 1, 'and writes nothing');

select is(pg_temp.out_everywhere('t1', pg_temp.ask('t1', 'sign_out_everywhere'), 'k2'), 'ok', 'sign out everywhere');
select is((select count(*)::int from private.owner_sessions where closed_at is null), 0, 'closes every session');
select is(pg_temp.security('t2') ->> 'status', 'no_session', 'at once');
select is(pg_temp.audits('sign_out_everywhere', 'ok'), 1, 'it is written down');
select is(pg_temp.alerts('signed_out_everywhere'), 1, 'and mailed');

-- ---------------------------------------------------------------------------
-- 9. Recovery
-- ---------------------------------------------------------------------------
delete from private.owner_auth_failures;
select is(pg_temp.sign_in('old1', 'k1', 100), 'ok', 'a session before the recovery');
insert into codes values ('recovery', pg_temp.code());
select is(public.owner_console_redeem(pg_temp.h((select code from codes where name = 'recovery')), pg_temp.h('e2'), '192.0.2.1'),
  '{"status":"ok","recovery":true}'::jsonb, 'a code with passkeys present is a recovery');
select is(pg_temp.security('old1') ->> 'status', 'no_session', 'open sessions are closed');
select ok((select changes_blocked_at is not null and changes_blocked_until is null from private.owner_admins), 'changes are blocked');
select is(pg_temp.alerts('recovery_started'), 1, 'and it is mailed at once');

select is(pg_temp.sign_in('old2', 'k1', 101), 'ok', 'an old passkey still signs in');
select is(pg_temp.security('old2') ->> 'status', 'ok', 'and reads');
select is(pg_temp.security('old2') -> 'blocked', 'true'::jsonb, 'and sees the block');
create temp table before_block as select pg_temp.audits('sign_out_everywhere', 'refused') as n;
select is(public.owner_console_confirm_challenge(pg_temp.h('old2'), pg_temp.h('b1'), 'sign_out_everywhere', '{}', '192.0.2.1') ->> 'status', 'blocked', 'it cannot ask for a confirmation');
select is(pg_temp.audits('sign_out_everywhere', 'refused'), (select n + 1 from before_block), 'and asking is written down');
select is(public.owner_console_session(pg_temp.h('old2'), '192.0.2.1'), '{"status":"ok"}'::jsonb, 'a blocked session is still a session');
select is(public.owner_console_session(pg_temp.h('e2'), '192.0.2.1'), '{"status":"ok"}'::jsonb, 'and so is an enrolment');
select is(pg_temp.out_everywhere('old2', pg_temp.h('b1'), 'k1'), 'blocked', 'so it cannot close the enrolment');
select is(pg_temp.revoke_key('old2', pg_temp.pk('k2'), pg_temp.h('b1'), 'k1'), 'blocked', 'nor revoke');
select is(pg_temp.add_key('old2', pg_temp.h('b1'), 'k1', pg_temp.h('b2')) ->> 'status', 'blocked', 'nor add');
select is(pg_temp.register('old2', pg_temp.h('b2'), 'evil') ->> 'status', 'blocked', 'nor register');
select is((select count(*)::int from private.owner_sessions where kind = 'enrol' and closed_at is null), 1, 'the enrolment stays open');

-- Stops after one new passkey.
select is(pg_temp.enrol('e2', 'n-a'), '{"status":"ok","done":false}'::jsonb, 'one new passkey');
select is(pg_temp.sign_in('old3', 'k2'), 'ok', 'the old ones still work');
select is(pg_temp.sign_in('t-half', 'n-a'), 'refused', 'the half-made one does not');
update private.owner_sessions set created_at = now() - interval '31 minutes' where token_hash = pg_temp.h('e2');
select is(pg_temp.enrol('e2', 'n-b') ->> 'status', 'no_session', 'the enrolment runs out');
select is(pg_temp.out_everywhere('old3', pg_temp.h('b3'), 'k2'), 'blocked', 'an abandoned recovery stays blocked');

insert into codes values ('retry', pg_temp.code());
select is(pg_temp.redeem((select code from codes where name = 'retry'), 'e3'), 'ok', 'a new code tries again');
select ok((select revoked_at is not null from private.owner_passkeys where id = pg_temp.pk('n-a')), 'and drops the half-made passkey');
select is(pg_temp.enrol('e3', 'n-b'), '{"status":"ok","done":false}'::jsonb, 'first new passkey');
select is(pg_temp.enrol('e3', 'n-c'), '{"status":"ok","done":true}'::jsonb, 'second new passkey');
select results_eq(
  $$ select label from private.owner_passkeys where activated_at is not null and revoked_at is null order by label $$,
  $$ values ('n-b'), ('n-c') $$, 'the old passkeys are replaced together');
select is((select count(*)::int from private.owner_sessions where closed_at is null), 0, 'every session is closed');
select is((select changes_blocked_until from private.owner_admins), now() + interval '24 hours', 'and the block lasts 24 hours more');
select is((select data -> 'recovery' from private.owner_outbox where kind = 'passkeys_replaced' order by id desc limit 1), 'true'::jsonb, 'the mail says it was a recovery');
select is(pg_temp.sign_in('t-old', 'k1', 200), 'refused', 'an old passkey is dead');
select is(pg_temp.sign_in('new1', 'n-b'), 'ok', 'a new one signs in');
select is(pg_temp.security('new1') -> 'blocked', 'true'::jsonb, 'still blocked');
select isnt(pg_temp.security('new1') -> 'blocked_until', 'null'::jsonb, 'with a time');
select is(public.owner_console_confirm_challenge(pg_temp.h('new1'), pg_temp.h('b4'), 'add_passkey', '{}', '192.0.2.1') ->> 'status', 'blocked', 'even a new passkey changes nothing yet');
update private.owner_admins set changes_blocked_until = now();
select is(public.owner_console_confirm_challenge(pg_temp.h('new1'), pg_temp.h('b4'), 'add_passkey', '{}', '192.0.2.1') ->> 'status', 'ok', 'after 24 hours the block is over');
select is(pg_temp.security('new1') -> 'blocked', 'false'::jsonb, 'and the screen says so');

-- An abandoned recovery, ended by hand.
insert into codes values ('abandoned', pg_temp.code());
select is(pg_temp.redeem((select code from codes where name = 'abandoned'), 'e4'), 'ok', 'another recovery');
select ok((select changes_blocked_until is null and changes_blocked_at is not null from private.owner_admins), 'blocked again');
select is(private.owner_lift_block(), 'lifted', 'the owner lifts it in the SQL editor');
select is((select changes_blocked_at from private.owner_admins), null, 'it is gone');
select is(private.owner_lift_block(), 'nothing was blocked', 'only once');
select is(pg_temp.audits('block_lifted', 'ok'), 1, 'it is written down');
select is(pg_temp.alerts('block_lifted'), 1, 'and mailed');

-- ---------------------------------------------------------------------------
-- Refused signatures in a session: written down, and it closes at 20
-- ---------------------------------------------------------------------------
delete from private.owner_auth_failures;
select is(pg_temp.sign_in('r1', 'n-b'), 'ok', 'a session to guess from');
select public.owner_console_failure('session', '192.0.2.1', null, pg_temp.h('unknown'));
select is(pg_temp.audits('confirmation', 'refused'), 0, 'an unknown token writes no audit row');
select public.owner_console_failure('session', '192.0.2.1', null, pg_temp.h('r1'));
select is(pg_temp.audits('confirmation', 'refused'), 1, 'a bad signature in an open session does');
select public.owner_console_failure('session', '192.0.2.1', null, pg_temp.h('r1')) from generate_series(1, 18) n;
select is(pg_temp.security('r1') ->> 'status', 'ok', '19 refusals leave it open');
select is(pg_temp.audits('session_closed', 'ok'), 0, 'with nothing closed');
select public.owner_console_failure('session', '192.0.2.1', null, pg_temp.h('r1'));
select is((select closed_at from private.owner_sessions where token_hash = pg_temp.h('r1')), now(), 'the 20th closes it');
select is(pg_temp.audits('session_closed', 'ok'), 1, 'and says so');
select public.owner_console_failure('session', '192.0.2.1', null, pg_temp.h('r1'));
select is(pg_temp.security('r1') ->> 'status', 'no_session', 'a 21st finds no session');
select is(pg_temp.audits('confirmation', 'refused'), 20, 'and writes no more');
select is(pg_temp.audits('session_closed', 'ok'), 1, 'closed once');

-- ---------------------------------------------------------------------------
-- Every function locks the admin row before any session, passkey or code
-- ---------------------------------------------------------------------------
select ok(admin_lock > 0 and other_lock > 0 and admin_lock < other_lock, name || ' locks the admin first')
  from (
    select f::text as name,
           regexp_instr(pg_get_functiondef(f), 'from private\.owner_admins a[^;]*for no key update') as admin_lock,
           regexp_instr(pg_get_functiondef(f), '(for update|update private\.owner_(sessions|passkeys|enrol_codes))') as other_lock
      from unnest(array['private.owner_session_check(bytea,text,boolean)', 'private.owner_use_passkey(bytea,bigint,bytea)',
        'public.owner_console_redeem(bytea,bytea,text)', 'public.owner_console_sign_out(bytea,text)']::regprocedure[]) f
  ) x;

-- ---------------------------------------------------------------------------
-- 10. The audit log saw it all
-- ---------------------------------------------------------------------------
select ok(pg_temp.audits(a.action, a.result) > 0, a.action || ' ' || a.result || ' is in the log')
from (values ('code_created', 'ok'), ('setup_started', 'ok'), ('recovery_started', 'ok'), ('passkey_added', 'ok'),
  ('passkey_added', 'refused'), ('passkeys_replaced', 'ok'), ('sign_in', 'ok'), ('passkey_counter', 'refused'),
  ('add_passkey', 'refused'), ('revoke_passkey', 'ok'), ('revoke_passkey', 'refused'), ('sign_out', 'ok'),
  ('sign_out_everywhere', 'ok'), ('sign_out_everywhere', 'refused'), ('block_lifted', 'ok')) a(action, result);
select is((select broken_at from private.owner_audit_verify()), null, 'and its chain is whole');

-- ---------------------------------------------------------------------------
-- 11. No secret is stored as it is
-- ---------------------------------------------------------------------------
insert into secrets values ('ip', '192.0.2.1'), ('ip', '198.51.100.7'), ('ip', '2001:db8:5:5'),
  ('token', 'a-raw-session-token-0000000000000000000000');
select is(pg_temp.sign_in('a-raw-session-token-0000000000000000000000', 'n-b', 0, '203.0.113.77'), 'ok', 'a sign-in from an address of its own');
insert into secrets values ('ip', '203.0.113.77');

create temp table stored as
  select x::text as line from private.owner_admins x union all
  select x::text from private.owner_passkeys x union all
  select x::text from private.owner_sessions x union all
  select x::text from private.owner_challenges x union all
  select x::text from private.owner_enrol_codes x union all
  select x::text from private.owner_auth_failures x union all
  select x::text from private.owner_audit x union all
  select x::text from private.owner_outbox x;
select is((select count(*)::int from stored s join secrets v
    on s.line like '%' || v.value || '%' or s.line like '%' || encode(convert_to(v.value, 'UTF8'), 'hex') || '%'),
  0, 'no code, token or address is stored as it is');
select cmp_ok((select count(*)::int from secrets where kind = 'code'), '>=', 5, 'codes were really checked');

-- ---------------------------------------------------------------------------
-- 12. The emails
-- ---------------------------------------------------------------------------
delete from private.owner_outbox;
delete from private.owner_auth_failures;
select public.owner_console_mail_prepare();
select public.owner_console_mail_prepare();
select is(pg_temp.alerts('daily'), 1, 'one daily email a day');
select is((select data ->> 'last_hash' from private.owner_outbox where kind = 'daily'),
  (select encode(last_hash, 'hex') from private.owner_audit_verify()), 'with the hash of the log');
select is((select (data ->> 'last_id')::bigint from private.owner_outbox where kind = 'daily'),
  (select last_id from private.owner_audit_verify()), 'and its last number');
select is((select data -> 'broken_at' from private.owner_outbox where kind = 'daily'), 'null'::jsonb, 'which is whole');
-- A broken log reaches the next daily email. Rolled back afterwards.
create function pg_temp.daily_when_broken() returns jsonb language plpgsql as $$
declare v jsonb;
begin
  begin
    alter table private.owner_audit disable trigger user;
    update private.owner_audit set reason = 'changed' where id = 2;
    delete from private.owner_outbox;
    perform public.owner_console_mail_prepare();
    select data into v from private.owner_outbox where kind = 'daily';
    raise exception using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  return v;
end $$;
select is(pg_temp.daily_when_broken() -> 'broken_at', '2'::jsonb, 'the daily email says where the log was changed');

update private.owner_outbox set created_at = date_trunc('day', now(), 'UTC') - interval '1 second';
select public.owner_console_mail_prepare();
select is(pg_temp.alerts('daily'), 2, 'and another one the next day');

insert into private.owner_auth_failures (hour, ip_hash, kind, count) values
  (date_trunc('hour', now(), 'UTC'), pg_temp.h('a'), 'sign_in', 150),
  (date_trunc('hour', now(), 'UTC'), pg_temp.h('b'), 'code', 49),
  (date_trunc('hour', now(), 'UTC'), pg_temp.h('c'), 'session', 500);
select public.owner_console_mail_prepare();
select is(pg_temp.alerts('many_failures'), 0, '199 failures are not many, and sessions do not count');
update private.owner_auth_failures set count = 50 where kind = 'code';
select public.owner_console_mail_prepare();
select public.owner_console_mail_prepare();
select is(pg_temp.alerts('many_failures'), 1, '200 are, once');
update private.owner_outbox set created_at = now() - interval '24 hours' where kind = 'many_failures';
select public.owner_console_mail_prepare();
select is(pg_temp.alerts('many_failures'), 2, 'and again a day later');

delete from private.owner_outbox;
select is(pg_temp.sign_in('mail', 'n-c'), 'ok', 'a session to watch the emails from');
delete from private.owner_outbox;
insert into private.owner_outbox (admin_id, kind, created_at)
select a.id, 'daily', now() - interval '14 minutes' from private.owner_admins a;
select is((pg_temp.security('mail') ->> 'alerts_failing')::int, 0, 'an email 14 minutes old may still go out');
update private.owner_outbox set created_at = now() - interval '16 minutes';
select is((pg_temp.security('mail') ->> 'alerts_failing')::int, 1, 'one unsent for 16 minutes is failing, tried or not');
update private.owner_outbox set sent_at = now();
select is((pg_temp.security('mail') ->> 'alerts_failing')::int, 0, 'a sent one is not');

delete from private.owner_outbox;
insert into private.owner_outbox (admin_id, kind) select a.id, 'daily' from private.owner_admins a, generate_series(1, 11);
create temp table claimed as select * from public.owner_console_mail_claim();
select is((select count(*)::int from claimed), 10, 'ten emails at a time');
select is((select distinct email from claimed), 'admin@example.com', 'to the admin');
select is((select count(*)::int from public.owner_console_mail_claim()), 1, 'the next call takes the rest');
select is((select count(*)::int from public.owner_console_mail_claim()), 0, 'and none twice');
select is((select distinct next_try_at from private.owner_outbox), now() + interval '5 minutes', 'the next try is in 5 minutes');

create temp table ids as select id, row_number() over (order by id) as n from private.owner_outbox;
select public.owner_console_mail_done((select id from ids where n = 1), null);
select public.owner_console_mail_done((select id from ids where n = 2), 'http_500');
select is((select sent_at from private.owner_outbox where id = (select id from ids where n = 1)), now(), 'a sent email is marked');
select is((select sent_at is null and last_error = 'http_500' from private.owner_outbox where id = (select id from ids where n = 2)), true, 'a failed one waits');
select public.owner_console_mail_done((select id from ids where n = 1), 'network');
select is((select last_error from private.owner_outbox where id = (select id from ids where n = 1)), null, 'a sent one is not changed');
select throws_ok(format('select public.owner_console_mail_done(%s, %L)', (select id from ids where n = 2), 'Bad <word>'), '23514', null, 'only a short error word is kept');

update private.owner_outbox set next_try_at = now();
select is((select count(*)::int from public.owner_console_mail_claim()), 10, 'what was not sent comes back');
select is((select next_try_at from private.owner_outbox where id = (select id from ids where n = 2)), now() + interval '10 minutes', 'and waits twice as long');
update private.owner_outbox set attempts = 11, next_try_at = now() where sent_at is null;
select is((select count(*)::int from public.owner_console_mail_claim()), 10, 'the twelfth try');
select is((select next_try_at from private.owner_outbox where id = (select id from ids where n = 2)), now() + interval '1 day', 'the wait is a day at most');
update private.owner_outbox set next_try_at = now();
select is((select count(*)::int from public.owner_console_mail_claim()), 0, 'after twelve it is given up');
select is(pg_temp.sign_in('new2', 'n-c'), 'ok', 'a last sign-in');
select is((pg_temp.security('new2') ->> 'alerts_failing')::int, 10, 'the screen shows that mail is failing');

select * from finish();
rollback;
