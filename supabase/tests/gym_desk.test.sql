-- Tests for Azm Desk sync, phase W1a-1 (pgTAP): tables, grants, pairing,
-- push rules R2-R8, pull, backup keys, owner RPCs and jobs.
-- Run: supabase test db   (docs/designs/gym_desk.md; docs/features/desk.md)
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: owner (01), captain (02);  gym G2: owner (03)
-- auth users a0..0NN, people c0..0NN, memberships e0..0NN.
insert into auth.users (id, email, is_anonymous) values
  ('a0000000-0000-4000-8000-000000000001', 'desk-owner@example.test', false),
  ('a0000000-0000-4000-8000-000000000002', 'desk-captain@example.test', false),
  ('a0000000-0000-4000-8000-000000000003', 'desk-other-owner@example.test', false);

insert into public.gyms (id, name, is_demo) values
  ('d0000000-0000-4000-8000-000000000001', 'Desk Gym One', false),
  ('d0000000-0000-4000-8000-000000000002', 'Desk Gym Two', false);

insert into public.people (id, auth_user_id, display_name) values
  ('c0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'Owner'),
  ('c0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002', 'Captain'),
  ('c0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003', 'Other owner');

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at) values
  ('e0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000001', 'Owner', 'owner', 'active', now()),
  ('e0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000002', 'Captain', 'captain', 'active', now()),
  ('e0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000003', 'Other owner', 'owner', 'active', now());

-- Helpers (this session only) -----------------------------------------------
-- Hash of op n is n padded with zeros; op n links to op n-1; genesis = zeros.
create function pg_temp.op(p_seq int, p_table text, p_action text, p_row jsonb)
returns jsonb language sql as $$
  select jsonb_build_object(
    'seq', p_seq,
    'prev_hash', lpad((p_seq - 1)::text, 64, '0'),
    'hash', lpad(p_seq::text, 64, '0'),
    'hash_ok', true,
    'table', p_table, 'action', p_action, 'row', p_row)
$$;

create function pg_temp.row(p_id text, p_tx text, p_extra jsonb, p_created bigint default null)
returns jsonb language sql as $$
  select jsonb_build_object(
    'id', p_id,
    'created_at', coalesce(p_created, (extract(epoch from now()) * 1000)::bigint),
    'staff_id', 'staff-1', 'tx_id', p_tx) || p_extra
$$;

create function pg_temp.tx(p_id text, p_ops jsonb, p_resend boolean default false, p_invalid text default null)
returns jsonb language sql as $$
  select jsonb_build_object(
    'tx_id', p_id, 'resend', p_resend,
    -- like the real payload hash: no seq, no chain hashes
    'payload_hash', encode(sha256(convert_to(p_id || (
      select jsonb_agg(jsonb_build_object('table', o->>'table', 'action', o->>'action', 'row', o->'row'))::text
        from jsonb_array_elements(p_ops) as o), 'utf8')), 'hex'),
    'invalid_code', p_invalid,
    'ops', p_ops)
$$;

create function pg_temp.batch(p_txs jsonb, p_restore jsonb default null)
returns jsonb language sql as $$
  select jsonb_build_object(
    'client_time', (extract(epoch from now()) * 1000)::bigint,
    'local_restore', p_restore,
    'txs', p_txs)
$$;

-- The first status of the first result, and shortcuts.
create function pg_temp.st(p_res jsonb, p_i int default 0) returns text language sql as $$
  select p_res->'results'->p_i->>'status' $$;

create temp table codes (k text primary key, v jsonb);
create temp table pairs (k text primary key, v jsonb);
create temp table res (k text primary key, v jsonb);
grant all on codes, pairs, res to authenticated, anon;

select plan(249);

-- Access: nobody but the service role ------------------------------------------------
select is(
  (select count(*)::int
     from unnest(array[
       'public.gym_desks', 'public.desk_gym_state', 'public.desk_pairings',
       'public.desk_pairing_attempts', 'public.desk_txs', 'public.desk_tx_rows',
       'public.desk_chain_events', 'public.gym_alerts', 'public.gym_licenses',
       'public.desk_push_limits', 'private.gym_backup_keys']) as t(name)
    where has_table_privilege('anon', t.name, 'select,insert,update,delete')
       or has_table_privilege('authenticated', t.name, 'select,insert,update,delete')),
  0, 'anon and authenticated have no table privileges on the desk tables');
select is(
  (select count(*)::int from private.desk_tables() m
    where has_table_privilege('anon', 'public.desk_' || m.name, 'select,insert,update,delete')
       or has_table_privilege('authenticated', 'public.desk_' || m.name, 'select,insert,update,delete')),
  0, 'anon and authenticated have no privileges on any mirror table');
select is((select count(*)::int from private.desk_tables()), 17, 'the mirror list has 17 tables');
select is(
  (select count(*)::int from private.desk_tables() m
    where not (select relrowsecurity from pg_class where oid = ('public.desk_' || m.name)::regclass)),
  0, 'RLS is enabled on every mirror table');
select is(
  (select count(*)::int from pg_class
    where oid in ('public.gym_desks'::regclass, 'public.desk_gym_state'::regclass,
                  'public.desk_pairings'::regclass, 'public.desk_pairing_attempts'::regclass,
                  'public.desk_txs'::regclass, 'public.desk_tx_rows'::regclass,
                  'public.desk_chain_events'::regclass, 'public.gym_alerts'::regclass,
                  'public.gym_licenses'::regclass, 'public.desk_push_limits'::regclass,
                  'private.gym_backup_keys'::regclass)
      and not relrowsecurity),
  0, 'RLS is enabled on every desk table');
select is(
  (select count(*)::int from pg_policy
    where polrelid in ('public.gym_desks'::regclass, 'public.desk_txs'::regclass,
                       'public.gym_alerts'::regclass, 'public.desk_customers'::regclass)),
  0, 'the desk tables have no policies');
select is(
  (select count(*)::int from storage.buckets where id in ('desk-snapshots', 'desk-photos') and not public),
  2, 'both desk buckets exist and are private');
select is(
  (select count(*)::int from pg_policy where polrelid = 'storage.objects'::regclass
     and (pg_get_expr(polqual, polrelid) ilike '%desk-%' or pg_get_expr(polwithcheck, polrelid) ilike '%desk-%')),
  0, 'the desk buckets have no storage policies');

select is(
  (select count(*)::int
     from unnest(array[
       'public.desk_backup_keys(uuid)', 'public.desk_pair(text,text,text,text)',
       'public.desk_auth(text)', 'public.desk_status(uuid)', 'public.desk_rate_check(uuid)',
       'public.desk_pull(uuid,bigint,boolean,integer)', 'public.desk_apply_batch(uuid,jsonb)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute')
       or has_function_privilege('authenticated', f.sig, 'execute')
       or not has_function_privilege('service_role', f.sig, 'execute')),
  0, 'the desk_api functions run for the service role only');
select is(
  (select count(*)::int
     from unnest(array[
       'public.desk_pairing_create(uuid)', 'public.desk_revoke(uuid,uuid)', 'public.gym_desk_status(uuid)',
       'public.desk_held_txs(uuid)', 'public.desk_held_decide(text,boolean)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute')
       or not has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the owner RPCs run for authenticated and not for anon');
select is(
  (select count(*)::int
     from unnest(array[
       'private.desk_apply_tx(uuid,uuid,jsonb)', 'private.desk_try_apply(uuid,uuid,jsonb)',
       'private.lock_gym(uuid)', 'private.rotate_backup_key(uuid)', 'private.desk_purge()',
       'private.desk_silent_check()']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute')
       or has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the private helpers are not callable by anon or authenticated');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select * from public.gym_desks $$, '42501', null, 'anon cannot read gym_desks');
select throws_ok($$ select * from public.desk_customers $$, '42501', null, 'anon cannot read a mirror');
select throws_ok($$ select public.desk_pairing_create('d0000000-0000-4000-8000-000000000001') $$, '42501', null, 'anon cannot start a pairing');
select throws_ok($$ select public.desk_pair('ABCDEFGH', 'PC', '1.1.1.1', repeat('a', 64)) $$, '42501', null, 'anon cannot pair');
reset role;
reset request.jwt.claims;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select * from public.gym_desks $$, '42501', null, 'the owner cannot read gym_desks directly');
select throws_ok($$ select * from public.desk_txs $$, '42501', null, 'the owner cannot read the ledger directly');
select throws_ok($$ select * from public.gym_alerts $$, '42501', null, 'the owner cannot read alerts directly');
select throws_ok($$ select * from public.desk_payments $$, '42501', null, 'the owner cannot read a mirror directly');
select throws_ok($$ select * from public.gym_licenses $$, '42501', null, 'the owner cannot read licenses');
select throws_ok($$ update public.gym_licenses set cloud_until = now() $$, '42501', null, 'the owner cannot extend Cloud');
select throws_ok($$ insert into public.desk_customers (id) values ('x') $$, '42501', null, 'the owner cannot write a mirror');
select throws_ok($$ select * from private.gym_backup_keys $$, '42501', null, 'the owner cannot read backup keys');
select throws_ok($$ select * from public.desk_backup_keys('d0000000-0000-4000-8000-000000000001') $$, '42501', null, 'the owner cannot call desk_backup_keys');
select throws_ok($$ select public.desk_apply_batch(gen_random_uuid(), '{}'::jsonb) $$, '42501', null, 'the owner cannot call desk_apply_batch');
select throws_ok($$ select public.desk_pair('ABCDEFGH', 'PC', '1.1.1.1', repeat('a', 64)) $$, '42501', null, 'the owner cannot call desk_pair');
select throws_ok($$ select public.desk_auth(repeat('a', 64)) $$, '42501', null, 'the owner cannot call desk_auth');
select throws_ok($$ select public.desk_pull(gen_random_uuid(), 0, true, 10) $$, '42501', null, 'the owner cannot call desk_pull');
reset role;
reset request.jwt.claims;

-- Pairing codes ------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
insert into codes select 'g1_first', public.desk_pairing_create('d0000000-0000-4000-8000-000000000001');
insert into codes select 'g1_second', public.desk_pairing_create('d0000000-0000-4000-8000-000000000001');
reset role;
reset request.jwt.claims;

select ok((select v->>'code' ~ '^[A-HJKMNP-Z2-9]{8}$' from codes where k = 'g1_second'), 'the code is 8 characters of the invite alphabet');
select ok((select (v->>'expires_at')::timestamptz > now() + interval '9 minutes' from codes where k = 'g1_second'), 'the code lasts about 10 minutes');
select is(
  (select count(*)::int from public.desk_pairings where gym_id = 'd0000000-0000-4000-8000-000000000001' and used_at is null),
  1, 'a new code replaces the older unused one');
select is(
  (select count(*)::int from public.desk_pairings where code_hmac = (select v->>'code' from codes where k = 'g1_second')),
  0, 'the code itself is not stored');
select is(
  (select count(*)::int from public.gym_activity where kind = 'desk_pairing_created' and gym_id = 'd0000000-0000-4000-8000-000000000001'),
  2, 'creating a pairing code is logged in the activity');

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.desk_pairing_create('d0000000-0000-4000-8000-000000000001') $$, '42501', null, 'a captain cannot start a pairing');
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.desk_pairing_create('d0000000-0000-4000-8000-000000000001') $$, '42501', null, 'another gym''s owner cannot start a pairing');
reset role;
reset request.jwt.claims;

-- The older code no longer works
select is(
  (public.desk_pair((select v->>'code' from codes where k = 'g1_first'), 'Front PC', '10.0.0.1', repeat('1', 64)))->>'result',
  'code_unknown', 'a replaced code is unknown');

-- Pairing ---------------------------------------------------------------------------------
select is((public.desk_pair('SHORT', 'PC', '10.0.0.1', repeat('1', 64)))->>'result', 'bad_request', 'a short code is a bad request');
select is((public.desk_pair('ABCDEFGH', '   ', '10.0.0.1', repeat('1', 64)))->>'result', 'bad_request', 'an empty device name is a bad request');
select is((public.desk_pair('ABCDEFGH', repeat('x', 81), '10.0.0.1', repeat('1', 64)))->>'result', 'bad_request', 'a long device name is a bad request');
select is((public.desk_pair('ABCDEFGH', 'PC', '10.0.0.1', 'not-a-hash'))->>'result', 'bad_request', 'a bad key hash is a bad request');
select is((public.desk_pair('ABCDEFGH', 'PC', '10.0.0.1', repeat('1', 64)))->>'result', 'code_unknown', 'an unknown code is refused');

insert into pairs select 'a', public.desk_pair(
  lower(substr((select v->>'code' from codes where k = 'g1_second'), 1, 4)) || '-' || substr((select v->>'code' from codes where k = 'g1_second'), 5),
  '  Front PC  ', '10.0.0.1', repeat('1', 64));
select is((select v->>'result' from pairs where k = 'a'), 'ok', 'pairing with the code (lower case, with a dash) works');
select is((select v->>'gym_name' from pairs where k = 'a'), 'Desk Gym One', 'pair returns the gym name');
select is((select jsonb_array_length(v->'keys') from pairs where k = 'a'), 1, 'the first pairing returns one backup key');
select is((select v->>'has_snapshot' from pairs where k = 'a'), 'false', 'no snapshot yet');
select is((select device_name from public.gym_desks where id = (select (v->>'desk_id')::uuid from pairs where k = 'a')), 'Front PC', 'the device name is trimmed');
select is((select status from public.gym_desks where id = (select (v->>'desk_id')::uuid from pairs where k = 'a')), 'active', 'the new desk is active');
select is((select count(*)::int from public.desk_gym_state where gym_id = 'd0000000-0000-4000-8000-000000000001'), 1, 'the gym counter row exists');
select is(
  (select count(*)::int from public.gym_alerts where kind = 'desk_paired' and gym_id = 'd0000000-0000-4000-8000-000000000001'),
  1, 'pairing raises desk_paired');
select is(
  (public.desk_pair((select v->>'code' from codes where k = 'g1_second'), 'Again', '10.0.0.1', repeat('2', 64)))->>'result',
  'code_used', 'a used code is refused');

-- expired
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
insert into codes select 'g1_third', public.desk_pairing_create('d0000000-0000-4000-8000-000000000001');
reset role;
reset request.jwt.claims;
update public.desk_pairings set expires_at = now() - interval '1 minute' where used_at is null;
select is(
  (public.desk_pair((select v->>'code' from codes where k = 'g1_third'), 'Late', '10.0.0.2', repeat('3', 64)))->>'result',
  'code_expired', 'an expired code is refused');

-- the second pairing retires the first desk and rotates the backup key
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
insert into codes select 'g1_fourth', public.desk_pairing_create('d0000000-0000-4000-8000-000000000001');
reset role;
reset request.jwt.claims;
insert into pairs select 'b', public.desk_pair((select v->>'code' from codes where k = 'g1_fourth'), 'New PC', '10.0.0.3', repeat('2', 64));
select is((select v->>'result' from pairs where k = 'b'), 'ok', 'the second pairing works');
select is((select status from public.gym_desks where key_hash = repeat('1', 64)), 'retired', 'the first desk is retired');
select ok((select retired_at is not null from public.gym_desks where key_hash = repeat('1', 64)), 'the retired desk has retired_at');
select is((select status from public.gym_desks where key_hash = repeat('2', 64)), 'active', 'the second desk is active');
select is((select jsonb_array_length(v->'keys') from pairs where k = 'b'), 2, 'the second pairing returns both backup keys');
select is(
  (select count(*)::int from private.gym_backup_keys where gym_id = 'd0000000-0000-4000-8000-000000000001'),
  2, 'the old backup key is kept');
select is(
  (select count(*)::int from private.gym_backup_keys where gym_id = 'd0000000-0000-4000-8000-000000000001' and rotated_at is null),
  1, 'one backup key is current');
select ok(
  (select (v->'keys'->0->>'key') <> (v->'keys'->1->>'key') from pairs where k = 'b'),
  'the keys differ');
select ok(
  (select length(decode(v->'keys'->1->>'key', 'base64')) = 32 from pairs where k = 'b'),
  'a backup key is 32 random bytes in base64');
select throws_ok(
  $$ insert into public.gym_desks (gym_id, device_name, key_hash) values ('d0000000-0000-4000-8000-000000000001', 'Second active', repeat('9', 64)) $$,
  '23505', null, 'only one active desk per gym');

-- Safe pairing: a key hash that already belongs to an active desk finishes the same pairing
create temp table before_retry as
select (select count(*)::int from public.gym_desks where gym_id = 'd0000000-0000-4000-8000-000000000001') as desks,
       (select count(*)::int from private.gym_backup_keys where gym_id = 'd0000000-0000-4000-8000-000000000001') as bkeys,
       (select count(*)::int from public.gym_alerts where kind = 'desk_paired' and gym_id = 'd0000000-0000-4000-8000-000000000001') as alerts;
insert into pairs select 'retry_same', public.desk_pair((select v->>'code' from codes where k = 'g1_fourth'), 'New PC', '10.0.0.3', repeat('2', 64));
insert into pairs select 'retry_other', public.desk_pair('ZZZZZZZZ', 'New PC', '10.0.0.3', repeat('2', 64));
select is((select v->>'result' from pairs where k = 'retry_same'), 'ok', 'a retry with the same key hash and the used code succeeds');
select is((select v->>'result' from pairs where k = 'retry_other'), 'ok', 'a retry with the same key hash and an unknown code succeeds');
select is((select v->>'desk_id' from pairs where k = 'retry_same'), (select v->>'desk_id' from pairs where k = 'b'), 'the retry returns the same desk');
select is((select v->>'desk_id' from pairs where k = 'retry_other'), (select v->>'desk_id' from pairs where k = 'b'), 'the retry with another code returns the same desk');
select is((select jsonb_array_length(v->'keys') from pairs where k = 'retry_same'), 2, 'the retry returns the full keyring');
select is((select count(*)::int from public.gym_desks where gym_id = 'd0000000-0000-4000-8000-000000000001'), (select desks from before_retry), 'a retry adds no desk');
select is((select count(*)::int from private.gym_backup_keys where gym_id = 'd0000000-0000-4000-8000-000000000001'), (select bkeys from before_retry), 'a retry does not rotate the backup key');
select is((select count(*)::int from public.gym_alerts where kind = 'desk_paired' and gym_id = 'd0000000-0000-4000-8000-000000000001'), (select alerts from before_retry), 'a retry raises no new alert');
select is((public.desk_pair('ZZZZZZZZ', 'Old PC', '10.0.0.4', repeat('1', 64)))->>'result', 'key_in_use', 'the key hash of a retired desk is in use');
select is((select status from public.gym_desks where key_hash = repeat('2', 64)), 'active', 'the active desk stays active');
select throws_ok($$ delete from private.gym_backup_keys where gym_id = 'd0000000-0000-4000-8000-000000000001' $$,
  '42501', null, 'backup keys cannot be deleted while the gym exists');
select is((select count(*)::int from public.desk_backup_keys('d0000000-0000-4000-8000-000000000001')), 2, 'desk_backup_keys lists the keys');

-- throttle: 10 failures per IP and hour
select lives_ok($$ select public.desk_pair('ZZZZZZZZ', 'PC', '9.9.9.9', repeat('4', 64)) from generate_series(1, 10) $$, 'ten wrong codes from one IP');
select is((public.desk_pair('ZZZZZZZZ', 'PC', '9.9.9.9', repeat('4', 64)))->>'result', 'throttled', 'the 11th try from that IP is throttled');
select is((public.desk_pair('ZZZZZZZZ', 'PC', '9.9.9.8', repeat('4', 64)))->>'result', 'code_unknown', 'another IP is not throttled');
select is((select count(*)::int from public.desk_pairing_attempts where ip_hash = private.hash_ip('9.9.9.9') and not ok), 10, 'a throttled call records nothing');

-- desk_auth, desk_status -------------------------------------------------------------------
select is((public.desk_auth(repeat('2', 64)))->>'status', 'active', 'desk_auth knows the active desk');
select is((public.desk_auth(repeat('1', 64)))->>'status', 'retired', 'desk_auth knows the retired desk');
select is(public.desk_auth(repeat('7', 64)), null::jsonb, 'desk_auth answers null for an unknown key');
select is(public.desk_auth('short'), null::jsonb, 'desk_auth answers null for a malformed key');
select ok((select last_seen_at is not null from public.gym_desks where key_hash = repeat('2', 64)), 'desk_auth sets last_seen_at');
select is((public.desk_status((select (v->>'desk_id')::uuid from pairs where k = 'b')))->>'desk_state', 'active', 'desk_status: active');
select is(jsonb_array_length((public.desk_status((select (v->>'desk_id')::uuid from pairs where k = 'b')))->'keys'), 2, 'the active desk gets the keyring');
select is((public.desk_status((select (v->>'desk_id')::uuid from pairs where k = 'a')))->>'desk_state', 'retired', 'desk_status: retired');
select is(jsonb_array_length((public.desk_status((select (v->>'desk_id')::uuid from pairs where k = 'a')))->'keys'), 0, 'a retired desk gets no keys');
select is((public.desk_status((select (v->>'desk_id')::uuid from pairs where k = 'b')))->'license', 'null'::jsonb, 'no license row: license is null (pilot)');
select is((public.desk_status((select (v->>'desk_id')::uuid from pairs where k = 'b')))->>'needs_full_upload', 'false', 'needs_full_upload defaults to false');

-- Rate limit ------------------------------------------------------------------------------
select is(
  (select bool_and(public.desk_rate_check((select (v->>'desk_id')::uuid from pairs where k = 'a'))) from generate_series(1, 30)),
  true, '30 push calls a minute are allowed');
select is(public.desk_rate_check((select (v->>'desk_id')::uuid from pairs where k = 'a')), false, 'the 31st call is limited');

-- Push: applied, duplicate, conflict ------------------------------------------------------
-- desk B (active) = pairs 'b'; desk A (retired) = pairs 'a'
insert into res select 't1', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t1', jsonb_build_array(
    pg_temp.op(1, 'customers', 'insert', pg_temp.row('c1', 't1', '{"name":"Mona","barcode":"A00000001","source":"desk","updated_at":1}')),
    pg_temp.op(2, 'packages', 'insert', pg_temp.row('p1', 't1', '{"name":"Monthly","days":30,"list_price":50000,"max_freeze_days":30,"private":0,"active":1,"updated_at":1}')),
    pg_temp.op(3, 'subscriptions', 'insert', pg_temp.row('s1', 't1', '{"customer_id":"c1","package_id":"p1","pkg_name":"Monthly","pkg_days":30,"start_date":"2026-12-01","list_price":50000,"discount":0,"agreed_price":50000,"source":"desk"}')),
    pg_temp.op(4, 'payments', 'insert', pg_temp.row('pay1', 't1', '{"customer_id":"c1","kind":"payment","amount":50000,"method":"cash","subscription_id":"s1","business_date":"2026-12-01","source":"desk"}'))
  )))));
select is(pg_temp.st((select v from res where k = 't1')), 'applied', 'customer + package + subscription + payment: applied');
select is((select v->>'chain_seq' from res where k = 't1'), '4', 'the chain moved to 4');
select is((select count(*)::int from public.desk_customers where gym_id = 'd0000000-0000-4000-8000-000000000001'), 1, 'the customer row exists');
select is(
  (select array_agg(server_seq order by server_seq) from (
     select server_seq from public.desk_customers union all select server_seq from public.desk_packages
     union all select server_seq from public.desk_subscriptions union all select server_seq from public.desk_payments) s),
  array[1, 2, 3, 4]::bigint[], 'server_seq increases per row');
select is((select server_seq from public.desk_gym_state where gym_id = 'd0000000-0000-4000-8000-000000000001'), 4::bigint, 'the gym counter is 4');
select is((select desk_id from public.desk_customers where id = 'c1'), (select (v->>'desk_id')::uuid from pairs where k = 'b'), 'the mirror row names its writer');
select is((select status from public.desk_txs where tx_id = 't1'), 'applied', 'the ledger says applied');
select ok((select payload is null from public.desk_txs where tx_id = 't1'), 'an applied tx keeps no payload');
select is((select chain_seq from public.gym_desks where key_hash = repeat('2', 64)), 4::bigint, 'the desk row holds the chain tip');

insert into res select 't1dup', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t1', jsonb_build_array(
    pg_temp.op(1, 'customers', 'insert', pg_temp.row('c1', 't1', '{"name":"Mona","barcode":"A00000001","source":"desk","updated_at":1}')),
    pg_temp.op(2, 'packages', 'insert', pg_temp.row('p1', 't1', '{"name":"Monthly","days":30,"list_price":50000,"max_freeze_days":30,"private":0,"active":1,"updated_at":1}')),
    pg_temp.op(3, 'subscriptions', 'insert', pg_temp.row('s1', 't1', '{"customer_id":"c1","package_id":"p1","pkg_name":"Monthly","pkg_days":30,"start_date":"2026-12-01","list_price":50000,"discount":0,"agreed_price":50000,"source":"desk"}')),
    pg_temp.op(4, 'payments', 'insert', pg_temp.row('pay1', 't1', '{"customer_id":"c1","kind":"payment","amount":50000,"method":"cash","subscription_id":"s1","business_date":"2026-12-01","source":"desk"}'))
  ), true))));
select is(pg_temp.st((select v from res where k = 't1dup')), 'duplicate', 'the same tx again: duplicate');
select is((select count(*)::int from public.desk_payments), 1, 'a duplicate writes nothing');
select is((select count(*)::int from public.desk_chain_events), 0, 'a resend is not checked against the chain');

insert into res select 't1conflict', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t1', jsonb_build_array(
    pg_temp.op(1, 'customers', 'insert', pg_temp.row('c1-other', 't1', '{"name":"Someone else","barcode":"A00000099","source":"desk","updated_at":1}'))
  ), true))));
select is(pg_temp.st((select v from res where k = 't1conflict')), 'conflict', 'the same tx_id with another payload: conflict');
select is((select count(*)::int from public.gym_alerts where kind = 'desk_conflict'), 1, 'a conflict raises desk_conflict');
select is((select count(*)::int from public.desk_customers where id = 'c1-other'), 0, 'a conflict applies nothing');

-- Chain: gap, break, rollback, local_restore --------------------------------------------
insert into res select 'gap', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t2', jsonb_build_array(
    pg_temp.op(7, 'customers', 'insert', pg_temp.row('c2', 't2', '{"name":"Gap","barcode":"A00000002","source":"desk","updated_at":1}'))
  )))));
select is(pg_temp.st((select v from res where k = 'gap')), 'applied', 'a seq gap does not refuse the tx');
select is((select count(*)::int from public.desk_chain_events where kind = 'gap' and at_seq = 7 and expected = 5), 1, 'the gap is recorded with the expected seq');
select is((select count(*)::int from public.gym_alerts where kind = 'ops_gap'), 1, 'a gap raises ops_gap');
select is((select v->>'chain_seq' from res where k = 'gap'), '7', 're-anchored to the incoming seq');

insert into res select 'break', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t3', jsonb_build_array(
    pg_temp.op(8, 'customers', 'insert', pg_temp.row('c3', 't3', '{"name":"Break","barcode":"A00000003","source":"desk","updated_at":1}')) || jsonb_build_object('prev_hash', repeat('f', 64))
  )))));
select is(pg_temp.st((select v from res where k = 'break')), 'applied', 'a wrong prev_hash does not refuse the tx');
select is((select count(*)::int from public.desk_chain_events where kind = 'break'), 1, 'the break is recorded');
select is((select count(*)::int from public.gym_alerts where kind = 'ops_break'), 1, 'a break raises ops_break');

insert into res select 'badhash', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t3b', jsonb_build_array(
    pg_temp.op(9, 'customers', 'insert', pg_temp.row('c3b', 't3b', '{"name":"Hash","barcode":"A00000004","source":"desk","updated_at":1}')) || jsonb_build_object('hash_ok', false)
  )))));
select is((select count(*)::int from public.desk_chain_events where kind = 'break'), 2, 'a hash that does not recompute is a break too');

insert into res select 'rollback', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t4', jsonb_build_array(
    pg_temp.op(3, 'customers', 'insert', pg_temp.row('c4', 't4', '{"name":"Back","barcode":"A00000005","source":"desk","updated_at":1}'))
  )))));
select is(pg_temp.st((select v from res where k = 'rollback')), 'applied', 'an old seq does not refuse the tx');
select is((select count(*)::int from public.desk_chain_events where kind = 'rollback'), 1, 'a rollback is recorded');
select is((select count(*)::int from public.gym_alerts where kind = 'ops_rollback'), 1, 'a rollback raises ops_rollback');

insert into res select 'restore', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t5', jsonb_build_array(
    pg_temp.op(2, 'customers', 'insert', pg_temp.row('c5', 't5', '{"name":"Restored","barcode":"A00000006","source":"desk","updated_at":1}'))
  ))), '{"at": 1765300000000, "copy_seq": 1}'::jsonb));
select is((select count(*)::int from public.desk_chain_events where kind = 'local_restore'), 1, 'with local_restore the old seq is a local_restore');
select is((select count(*)::int from public.gym_alerts where kind = 'restore_from_local'), 1, 'a local restore raises restore_from_local');
select is((select count(*)::int from public.desk_chain_events where kind = 'rollback'), 1, 'and not a rollback');
select is((select v->>'chain_seq' from res where k = 'restore'), '2', 're-anchored after the restore');

-- one event per tx and kind: three ops with a gap each
insert into res select 'flood', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t6', jsonb_build_array(
    pg_temp.op(10, 'customers', 'insert', pg_temp.row('c6a', 't6', '{"name":"F1","barcode":"A00000007","source":"desk","updated_at":1}')),
    pg_temp.op(20, 'customers', 'insert', pg_temp.row('c6b', 't6', '{"name":"F2","barcode":"A00000008","source":"desk","updated_at":1}')),
    pg_temp.op(30, 'customers', 'insert', pg_temp.row('c6c', 't6', '{"name":"F3","barcode":"A00000009","source":"desk","updated_at":1}'))
  )))));
select is((select count(*)::int from public.desk_chain_events where kind = 'gap'), 2, 'one gap event per tx, not per op');

-- Rejections ------------------------------------------------------------------------------------
-- the chain is at 30 now; keep numbering from 31
insert into res select 'unknown_ref', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t7', jsonb_build_array(
    pg_temp.op(31, 'subscriptions', 'insert', pg_temp.row('s-bad', 't7', '{"customer_id":"nobody","package_id":"p1","pkg_name":"Monthly","pkg_days":30,"start_date":"2026-12-01","list_price":100,"discount":0,"agreed_price":100,"source":"desk"}'))
  )))));
select is(pg_temp.st((select v from res where k = 'unknown_ref')), 'rejected', 'a reference to an unknown row is rejected');
select is((select v->'results'->0->>'code' from res where k = 'unknown_ref'), 'unknown_ref', 'with the code unknown_ref');
select is((select status || ':' || code from public.desk_txs where tx_id = 't7'), 'rejected:unknown_ref', 'the ledger records the rejection');
select ok((select payload is not null from public.desk_txs where tx_id = 't7'), 'a rejected tx keeps its payload');
select is((select count(*)::int from public.desk_subscriptions where id = 's-bad'), 0, 'a rejected tx writes no rows');

insert into res select 'cross_gym', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t7b', jsonb_build_array(
    pg_temp.op(32, 'customers', 'insert', pg_temp.row('c7b', 't7b', '{"name":"Ok","barcode":"A00000010","source":"desk","updated_at":1}')),
    pg_temp.op(33, 'customers', 'insert', pg_temp.row('c7b', 't7b', '{"name":"Dup id","barcode":"A00000011","source":"desk","updated_at":1}'))
  )))));
select is((select v->'results'->0->>'code' from res where k = 'cross_gym'), 'bad_shape', 'a duplicate id is bad_shape');
select is((select count(*)::int from public.desk_customers where id = 'c7b'), 0, 'all or nothing: the first op of a rejected tx is rolled back too');
select is((select server_seq from public.desk_gym_state where gym_id = 'd0000000-0000-4000-8000-000000000001'),
  (select max(server_seq) from public.desk_customers), 'a rejected tx does not use up server_seq values');

insert into res select 'bad_type', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t7c', jsonb_build_array(
    pg_temp.op(34, 'customers', 'insert', pg_temp.row('c7c', 't7c', '{"name":"Bad","barcode":"A00000012","source":"desk","updated_at":1,"gender":"x"}'))
  )))));
select is((select v->'results'->0->>'code' from res where k = 'bad_type'), 'bad_type', 'an enum violation is bad_type');

insert into res select 'unknown_row', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t8', jsonb_build_array(
    pg_temp.op(35, 'customers', 'update', pg_temp.row('ghost', 't8', '{"name":"Ghost","barcode":"A00000013","source":"desk","updated_at":5}'))
  )))));
select is((select v->'results'->0->>'code' from res where k = 'unknown_row'), 'unknown_row', 'an update of an unknown row: unknown_row');

insert into res select 'not_allowed', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t8b', jsonb_build_array(
    pg_temp.op(36, 'payments', 'update', pg_temp.row('pay1', 't8b', '{"kind":"payment","amount":1,"method":"cash","business_date":"2026-12-01","source":"desk"}'))
  )))));
select is((select v->'results'->0->>'code' from res where k = 'not_allowed'), 'action_not_allowed', 'an update of an append-only table: action_not_allowed');
select is((select amount from public.desk_payments where id = 'pay1'), 50000::bigint, 'and the payment is unchanged');

insert into res select 'unknown_table', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t8c', jsonb_build_array(
    pg_temp.op(37, 'pg_authid', 'insert', pg_temp.row('x', 't8c', '{}'))
  )))));
select is((select v->'results'->0->>'code' from res where k = 'unknown_table'), 'action_not_allowed', 'a table outside the list is refused');

insert into res select 'invalid_code', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t8d', jsonb_build_array(
    pg_temp.op(38, 'customers', 'insert', pg_temp.row('c8d', 't8d', '{"name":"Rules","barcode":"A00000014","source":"desk","updated_at":1}'))
  ), false, 'rule_failed:subscription_price'))));
select is((select v->'results'->0->>'code' from res where k = 'invalid_code'), 'rule_failed:subscription_price', 'a code found by the Edge Function is recorded');
select is((select count(*)::int from public.desk_customers where id = 'c8d'), 0, 'and nothing is applied');

insert into res select 'update_ok', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('t9', jsonb_build_array(
    pg_temp.op(39, 'customers', 'update', pg_temp.row('c1', 't9', '{"name":"Mona Renamed","barcode":"A00000001","source":"desk","updated_at":9}'))
  )))));
select is(pg_temp.st((select v from res where k = 'update_ok')), 'applied', 'an update of a mutable row is applied');
select is((select name from public.desk_customers where id = 'c1'), 'Mona Renamed', 'the row has the new values');
select ok((select server_seq > 4 from public.desk_customers where id = 'c1'), 'and a new server_seq');

-- Blocked and released (R6) -----------------------------------------------------------------
insert into res select 'r1', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(
    pg_temp.tx('r1', jsonb_build_array(
      pg_temp.op(40, 'subscriptions', 'insert', pg_temp.row('s-r1', 'r1', '{"customer_id":"c1","package_id":"p-late","pkg_name":"Late","pkg_days":30,"start_date":"2026-12-01","list_price":1000,"discount":0,"agreed_price":1000,"source":"desk"}'))
    )),
    pg_temp.tx('b1', jsonb_build_array(
      pg_temp.op(41, 'payments', 'insert', pg_temp.row('pay-b1', 'b1', '{"customer_id":"c1","kind":"payment","amount":1000,"method":"cash","subscription_id":"s-r1","business_date":"2026-12-01","source":"desk"}'))
    )))));
select is(pg_temp.st((select v from res where k = 'r1'), 0), 'rejected', 'r1 is rejected (its package is not there yet)');
select is(pg_temp.st((select v from res where k = 'r1'), 1), 'blocked', 'b1 depends on a row of r1: blocked');
select is((select v->'results'->1->>'blocked_by' from res where k = 'r1'), 'r1', 'blocked_by names the tx');
select is((select count(*)::int from public.desk_txs where tx_id = 'b1' and status = 'blocked' and payload is not null), 1, 'a blocked tx is stored with its payload');
select is((select count(*)::int from public.desk_chain_events where kind = 'gap'), 2, 'blocked txs count in the chain: no gap');

insert into res select 'pl', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('pl', jsonb_build_array(
    pg_temp.op(42, 'packages', 'insert', pg_temp.row('p-late', 'pl', '{"name":"Late","days":30,"list_price":1000,"max_freeze_days":30,"private":0,"active":1,"updated_at":1}'))
  )))));
select is(pg_temp.st((select v from res where k = 'pl')), 'applied', 'the missing package arrives');
select is((select count(*)::int from public.desk_payments where id = 'pay-b1'), 0, 'b1 still waits for r1');

insert into res select 'r1again', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('r1', jsonb_build_array(
    pg_temp.op(40, 'subscriptions', 'insert', pg_temp.row('s-r1', 'r1', '{"customer_id":"c1","package_id":"p-late","pkg_name":"Late","pkg_days":30,"start_date":"2026-12-01","list_price":1000,"discount":0,"agreed_price":1000,"source":"desk"}'))
  ), true))));
select is(pg_temp.st((select v from res where k = 'r1again')), 'applied', 'the resend of r1 is applied');
select is((select v->'extra' from res where k = 'r1again'), '["b1"]'::jsonb, 'and releases b1 (reported in extra)');
select is((select status from public.desk_txs where tx_id = 'b1'), 'applied', 'b1 is applied in the ledger');
select is((select count(*)::int from public.desk_payments where id = 'pay-b1'), 1, 'and its payment exists');
select is((select count(*)::int from public.desk_tx_rows where tx_id in ('r1', 'b1', 'pl')), 0, 'no row ids are left waiting for the released txs');
select is((select count(*)::int from public.desk_tx_rows where tx_id in ('t8', 't8b')), 0, 'an update does not make later txs wait');
select ok((select payload is null from public.desk_txs where tx_id = 'r1'), 'an applied tx drops its payload');

-- Alerts that come from rows ------------------------------------------------------------------------
insert into res select 'alerts', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('al', jsonb_build_array(
    pg_temp.op(43, 'desk_staff', 'insert', pg_temp.row('staff-1', 'al', '{"name":"Hoda","role":"staff","permissions":"[\"sell\"]","active":1,"updated_at":1}')),
    pg_temp.op(44, 'settings', 'insert', pg_temp.row('gym', 'al', '{"time_zone":"Africa/Cairo","discount_limit_pct":10,"cash_diff_alert":100,"receipt_header":"","wa_templates":"{}","updated_at":1}')),
    pg_temp.op(45, 'subscriptions', 'insert', pg_temp.row('s-disc', 'al', '{"customer_id":"c1","package_id":"p1","pkg_name":"Monthly","pkg_days":30,"start_date":"2026-12-01","list_price":1000,"discount":500,"agreed_price":500,"source":"desk"}')),
    pg_temp.op(46, 'subscriptions', 'insert', pg_temp.row('s-small', 'al', '{"customer_id":"c1","package_id":"p1","pkg_name":"Monthly","pkg_days":30,"start_date":"2026-12-01","list_price":1000,"discount":50,"agreed_price":950,"source":"desk"}')),
    pg_temp.op(47, 'payments', 'insert', pg_temp.row('pay-ref', 'al', '{"customer_id":"c1","kind":"refund","amount":300,"method":"cash","refund_of":"pay1","business_date":"2026-12-01","source":"desk"}')),
    pg_temp.op(48, 'subscription_events', 'insert', pg_temp.row('ev-ext', 'al', '{"subscription_id":"s1","kind":"extended","on_date":"2026-12-02","days":5,"reason":"gift"}')),
    pg_temp.op(49, 'subscription_events', 'insert', pg_temp.row('ev-void', 'al', '{"subscription_id":"s-small","kind":"voided","on_date":"2026-12-02","reason":"mistake"}')),
    pg_temp.op(50, 'check_ins', 'insert', pg_temp.row('ci1', 'al', '{"customer_id":"c1","subscription_id":"s1","at":1,"result":"override","override_reason":"vip","business_date":"2026-12-02"}')),
    pg_temp.op(51, 'check_in_voids', 'insert', pg_temp.row('civ1', 'al', '{"check_in_id":"ci1","reason":"wrong person"}')),
    pg_temp.op(52, 'staff_events', 'insert', pg_temp.row('se1', 'al', '{"kind":"owner_pin_used","details":"{\"unlocked\":\"void\"}"}')),
    pg_temp.op(53, 'staff_events', 'insert', pg_temp.row('se2', 'al', '{"kind":"pin_lockout","details":"{}"}')),
    pg_temp.op(54, 'cash_session_events', 'insert', pg_temp.row('cse1', 'al', '{"session_id":"cs1","kind":"closed","float":1000,"counted":900,"expected":1200}')),
    pg_temp.op(55, 'cash_session_events', 'insert', pg_temp.row('cse2', 'al', '{"session_id":"cs2","kind":"closed","float":1000,"counted":1150,"expected":1200}'))
  )))));
select is(pg_temp.st((select v from res where k = 'alerts')), 'applied', 'a tx with the alerting rows is applied');
select is((select jsonb_typeof(permissions) from public.desk_desk_staff where id = 'staff-1'), 'array', 'JSON text columns are stored as jsonb');
select is((select count(*)::int from public.gym_alerts where kind = 'discount_over_limit'), 1, 'only the discount above the limit raises discount_over_limit');
select is((select amount from public.gym_alerts where kind = 'discount_over_limit'), 500::bigint, 'with the discount as amount');
select is((select staff_name from public.gym_alerts where kind = 'refund'), 'Hoda', 'the alert names the staff member');
select is((select amount from public.gym_alerts where kind = 'refund'), 300::bigint, 'refund alert amount');
select is((select count(*)::int from public.gym_alerts where kind in ('void', 'extended', 'check_in_void', 'override', 'owner_pin_used', 'pin_lockout')), 6, 'void, extended, check_in_void, override, owner_pin_used and pin_lockout alerts');
select is((select reason from public.gym_alerts where kind = 'owner_pin_used'), 'void', 'owner_pin_used says what it unlocked');
select is((select count(*)::int from public.gym_alerts where kind = 'cash_difference'), 1, 'a cash difference above the setting raises cash_difference');
select is((select amount from public.gym_alerts where kind = 'cash_difference'), -300::bigint, 'with counted minus expected');
select is((select count(*)::int from public.gym_alerts where refs::text ilike '%Mona%'), 0, 'alert refs hold ids only');

-- Clock (R5) ---------------------------------------------------------------------------------------
insert into res select 'clock', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('ck', jsonb_build_array(
    pg_temp.op(56, 'customers', 'insert', pg_temp.row('c-future', 'ck', '{"name":"Future","barcode":"A00000015","source":"desk","updated_at":1}',
      ((extract(epoch from now()) + 3 * 86400) * 1000)::bigint))
  )))));
select is(pg_temp.st((select v from res where k = 'clock')), 'applied', 'a row from the future is still applied');
select is((select count(*)::int from public.gym_alerts where kind = 'clock_wrong'), 1, 'and raises clock_wrong');
insert into res select 'clock2', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('ck2', jsonb_build_array(
    pg_temp.op(57, 'customers', 'insert', pg_temp.row('c-future2', 'ck2', '{"name":"Future 2","barcode":"A00000016","source":"desk","updated_at":1}',
      ((extract(epoch from now()) + 3 * 86400) * 1000)::bigint))
  )))));
select is((select count(*)::int from public.gym_alerts where kind = 'clock_wrong'), 1, 'once a day per desk');

-- A retired desk: held (R8), then the owner decides ------------------------------------------------
insert into res select 'held', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'a'),
  pg_temp.batch(jsonb_build_array(
    pg_temp.tx('h1', jsonb_build_array(
      pg_temp.op(1, 'customers', 'insert', pg_temp.row('c-h1', 'h1', '{"name":"Held one","barcode":"A00000020","source":"desk","updated_at":1}'))
    )),
    pg_temp.tx('h2', jsonb_build_array(
      pg_temp.op(2, 'customers', 'insert', pg_temp.row('c-h2', 'h2', '{"name":"Held two","barcode":"A00000021","source":"desk","updated_at":1}')),
      pg_temp.op(3, 'payments', 'insert', pg_temp.row('pay-h2', 'h2', '{"customer_id":"c-h2","kind":"payment","amount":700,"method":"cash","business_date":"2026-12-01","source":"desk"}'))
    )),
    pg_temp.tx('h3', jsonb_build_array(
      pg_temp.op(4, 'customers', 'insert', pg_temp.row('c-h3', 'h3', '{"name":"Held three","barcode":"A00000022","source":"desk","updated_at":1}'))
    )),
    pg_temp.tx('h4', jsonb_build_array(
      pg_temp.op(5, 'payments', 'insert', pg_temp.row('pay-h4', 'h4', '{"customer_id":"c-h1","kind":"payment","amount":10,"method":"cash","business_date":"2026-12-01","source":"desk"}'))
    )))));
select is(pg_temp.st((select v from res where k = 'held'), 0), 'held', 'a retired desk''s tx is held');
select is((select count(*)::int from public.desk_customers where id in ('c-h1', 'c-h2', 'c-h3')), 0, 'held rows are not applied');
select is((select count(*)::int from public.desk_txs where status = 'held'), 4, 'four txs are held (h4 too: held comes before the dependency check)');
select is((select amount from public.gym_alerts where kind = 'late_ops'), 4::bigint, 'one late_ops alert per batch, with the count');
select ok((select count(*) from public.desk_tx_rows where tx_id = 'h1') = 1, 'the held rows are tracked for R6');
select is((select chain_seq from public.gym_desks where key_hash = repeat('1', 64)), 5::bigint, 'the retired desk''s chain still advances');

-- the owner sees a summary and decides
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
insert into res select 'held_list', public.desk_held_txs('d0000000-0000-4000-8000-000000000001');
insert into res select 'status_list', public.gym_desk_status('d0000000-0000-4000-8000-000000000001');
insert into res select 'd_h2', to_jsonb(public.desk_held_decide('h2', true));
insert into res select 'd_h1', to_jsonb(public.desk_held_decide('h1', false));
insert into res select 'd_h4', to_jsonb(public.desk_held_decide('h4', true));
insert into res select 'd_h1again', to_jsonb(public.desk_held_decide('h1', true));
reset role;
reset request.jwt.claims;

select is((select jsonb_array_length(v) from res where k = 'held_list'), 4, 'the owner lists four held txs');
select is((select v->0->>'device_name' from res where k = 'held_list'), 'Front PC', 'with the old PC''s name');
select is((select (e->>'payment_total')::int from res r, jsonb_array_elements(r.v) e where r.k = 'held_list' and e->>'tx_id' = 'h2'), 700, 'the summary has the payment total');
select is((select e->'tables' from res r, jsonb_array_elements(r.v) e where r.k = 'held_list' and e->>'tx_id' = 'h2'), '{"customers": 1, "payments": 1}'::jsonb, 'and the rows per table');
select is((select count(*)::int from res r, jsonb_array_elements(r.v) e where r.k = 'status_list' and e ? 'key_hash'), 0, 'the status never shows a key hash');
select is((select count(*)::int from res r, jsonb_array_elements(r.v) e where r.k = 'status_list'), 2, 'the status lists both desks');
select is((select v #>> '{}' from res where k = 'd_h2'), 'applied', 'accepting a held tx applies it');
select is((select count(*)::int from public.desk_customers where id = 'c-h2'), 1, 'the accepted rows exist');
select is((select desk_id from public.desk_customers where id = 'c-h2'), (select (v->>'desk_id')::uuid from pairs where k = 'a'), 'written as the original desk, so the active desk pulls them');
select is((select count(*)::int from public.gym_alerts where kind = 'refund'), 1, 'accepting does not duplicate unrelated alerts');
select is((select v #>> '{}' from res where k = 'd_h1'), 'dropped', 'rejecting a held tx drops it');
select is((select count(*)::int from public.desk_customers where id = 'c-h1'), 0, 'dropped rows are never applied');
select is((select status from public.desk_txs where tx_id = 'h1'), 'dropped', 'the ledger says dropped');
select ok((select payload is not null from public.desk_txs where tx_id = 'h1'), 'the payload stays until the purge');
select is((select v #>> '{}' from res where k = 'd_h4'), 'rejected', 'a held tx that depends on a dropped one is rejected when accepted');
select is((select code from public.desk_txs where tx_id = 'h4'), 'unknown_ref', 'with unknown_ref');
select is((select v #>> '{}' from res where k = 'd_h1again'), 'dropped', 'deciding twice answers the current status');

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.desk_held_decide('h3', true) $$, '42501', null, 'another gym''s owner cannot decide');
select throws_ok($$ select public.desk_held_txs('d0000000-0000-4000-8000-000000000001') $$, '42501', null, 'another gym''s owner cannot list held txs');
select throws_ok($$ select public.gym_desk_status('d0000000-0000-4000-8000-000000000001') $$, '42501', null, 'another gym''s owner cannot read the desk status');
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}';
select throws_ok($$ select public.desk_held_decide('h3', false) $$, '42501', null, 'a captain cannot decide');
select throws_ok($$ select public.desk_revoke('d0000000-0000-4000-8000-000000000001', gen_random_uuid()) $$, '42501', null, 'a captain cannot revoke');
reset role;
reset request.jwt.claims;
select is((select status from public.desk_txs where tx_id = 'h3'), 'held', 'h3 is still held');

-- R3: a held tx that the active desk sends too is applied now
insert into res select 'h3_active', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('h3', jsonb_build_array(
    pg_temp.op(58, 'customers', 'insert', pg_temp.row('c-h3', 'h3', '{"name":"Held three","barcode":"A00000022","source":"desk","updated_at":1}'))
  )))));
select is(pg_temp.st((select v from res where k = 'h3_active')), 'applied', 'a held tx that the active desk sends too (same payload, new seq) is applied now');
select is((select status from public.desk_txs where tx_id = 'h3'), 'applied', 'and the ledger row is applied');
select is((select count(*)::int from public.desk_customers where id = 'c-h3'), 1, 'with its rows written once');
select is((select count(*)::int from public.desk_tx_rows where tx_id = 'h3'), 0, 'and no row ids left waiting');
insert into res select 'h3_same', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'a'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('h3', jsonb_build_array(
    pg_temp.op(4, 'customers', 'insert', pg_temp.row('c-h3', 'h3', '{"name":"Held three","barcode":"A00000022","source":"desk","updated_at":1}'))
  ), true))));
select is(pg_temp.st((select v from res where k = 'h3_same')), 'duplicate', 'the retired desk sending a held tx again: duplicate');

-- Revoked desk ------------------------------------------------------------------------------------
select is(
  (select count(*)::int from public.gym_desks where gym_id = 'd0000000-0000-4000-8000-000000000001' and status = 'active'),
  1, 'one active desk in gym one');

-- Pull ----------------------------------------------------------------------------------------------
-- Gym two: its own desk and a customer
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
insert into codes select 'g2', public.desk_pairing_create('d0000000-0000-4000-8000-000000000002');
reset role;
reset request.jwt.claims;
insert into pairs select 'd', public.desk_pair((select v->>'code' from codes where k = 'g2'), 'Gym two PC', '10.0.1.1', repeat('5', 64));
select is((select v->>'result' from pairs where k = 'd'), 'ok', 'gym two pairs its own desk');
insert into res select 'g2tx', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'd'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('g2t1', jsonb_build_array(
    pg_temp.op(1, 'customers', 'insert', pg_temp.row('g2-cust', 'g2t1', '{"name":"Other gym","barcode":"A00000001","source":"desk","updated_at":1}'))
  )))));
select is(pg_temp.st((select v from res where k = 'g2tx')), 'applied', 'gym two applies its tx');
select is((select server_seq from public.desk_customers where id = 'g2-cust'), 1::bigint, 'each gym has its own server_seq counter');
select is((select count(*)::int from public.desk_customers where barcode = 'A00000001'), 2, 'the same barcode in two gyms is fine');

insert into res select 'pull_all', public.desk_pull((select (v->>'desk_id')::uuid from pairs where k = 'b'), 0, true, 1000);
select is(
  (select count(*)::int from jsonb_array_elements((select v->'rows' from res where k = 'pull_all')) e
    where e->'row'->>'id' = 'g2-cust'),
  0, 'another gym''s rows are never returned');
select ok(
  (select bool_and(e->'row' ? 'server_seq' and not (e->'row' ? 'gym_id') and not (e->'row' ? 'desk_id') and not (e->'row' ? 'received_at'))
     from jsonb_array_elements((select v->'rows' from res where k = 'pull_all')) e),
  'rows keep server_seq and drop gym_id, desk_id and received_at');
select is(
  (select array_agg((e->'row'->>'server_seq')::bigint order by ord) = array_agg((e->'row'->>'server_seq')::bigint order by (e->'row'->>'server_seq')::bigint)
     from jsonb_array_elements((select v->'rows' from res where k = 'pull_all')) with ordinality as x(e, ord)),
  true, 'rows come in server_seq order');
select is(
  (select jsonb_array_length(v->'rows') from res where k = 'pull_all'),
  (select count(*)::int from (
     select 1 from public.desk_customers where gym_id = 'd0000000-0000-4000-8000-000000000001'
     union all select 1 from public.desk_packages where gym_id = 'd0000000-0000-4000-8000-000000000001'
     union all select 1 from public.desk_subscriptions where gym_id = 'd0000000-0000-4000-8000-000000000001'
     union all select 1 from public.desk_payments where gym_id = 'd0000000-0000-4000-8000-000000000001'
     union all select 1 from public.desk_desk_staff where gym_id = 'd0000000-0000-4000-8000-000000000001'
     union all select 1 from public.desk_settings where gym_id = 'd0000000-0000-4000-8000-000000000001'
     union all select 1 from public.desk_subscription_events where gym_id = 'd0000000-0000-4000-8000-000000000001'
     union all select 1 from public.desk_check_ins where gym_id = 'd0000000-0000-4000-8000-000000000001'
     union all select 1 from public.desk_check_in_voids where gym_id = 'd0000000-0000-4000-8000-000000000001'
     union all select 1 from public.desk_staff_events where gym_id = 'd0000000-0000-4000-8000-000000000001'
     union all select 1 from public.desk_cash_session_events where gym_id = 'd0000000-0000-4000-8000-000000000001') s),
  'include_own returns every row of the gym');
select is((select (v->>'through')::bigint from res where k = 'pull_all'),
  (select server_seq from public.desk_gym_state where gym_id = 'd0000000-0000-4000-8000-000000000001'), 'through is the highest server_seq examined');

insert into res select 'pull_foreign', public.desk_pull((select (v->>'desk_id')::uuid from pairs where k = 'b'), 0, false, 1000);
select is(
  (select jsonb_array_length(v->'rows') from res where k = 'pull_foreign'),
  2, 'include_own = false skips the desk''s own rows (only the two accepted old-PC rows remain)');
select is((select v->'through' from res where k = 'pull_foreign'), (select v->'through' from res where k = 'pull_all'), 'and the cursor still advances to the end');

insert into res select 'pull_after', public.desk_pull((select (v->>'desk_id')::uuid from pairs where k = 'b'), 2, true, 2);
select is((select jsonb_array_length(v->'rows') from res where k = 'pull_after'), 2, 'the limit is respected');
select is((select (v->'rows'->0->'row'->>'server_seq')::int from res where k = 'pull_after'), 3, 'after = 2 starts at server_seq 3');
select is((select (v->>'through')::int from res where k = 'pull_after'), 4, 'through is the last row of the window');
select is((select v->>'through' from public.desk_pull((select (v->>'desk_id')::uuid from pairs where k = 'b'), 99999, true, 10) v), '99999', 'with nothing new, through stays at the cursor');
select throws_ok(format($$ select public.desk_pull(%L, 0, true, 10) $$, (select v->>'desk_id' from pairs where k = 'a')), '28000', null, 'a retired desk cannot pull');

-- Reminders (N2a, docs/designs/renewals_followup.md 6.2) ------------------------------------------------
-- the chain of desk B is at 58; keep numbering from 59
insert into res select 'rem_ok', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('rm1', jsonb_build_array(
    pg_temp.op(59, 'reminders', 'insert', pg_temp.row('rem1', 'rm1', '{"customer_id":"c1","list":"expiring","subscription_id":"s1","channel":"whatsapp","business_date":"2026-12-14"}'))
  )))));
select is(pg_temp.st((select v from res where k = 'rem_ok')), 'applied', 'a reminders tx is applied');
select is((select list || ':' || channel || ':' || business_date::text from public.desk_reminders where id = 'rem1'), 'expiring:whatsapp:2026-12-14', 'with its list, channel and business date');
insert into res select 'rem_debt', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('rm2', jsonb_build_array(
    pg_temp.op(60, 'reminders', 'insert', pg_temp.row('rem2', 'rm2', '{"customer_id":"c1","list":"debt","subscription_id":null,"channel":"other","business_date":"2026-12-14"}'))
  )))));
select is(pg_temp.st((select v from res where k = 'rem_debt')), 'applied', 'a debt mark has no subscription');
-- the server has no ownership check (F12): the subscription s1 is c1's, the mark is for c-h2
insert into res select 'rem_other', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('rm3', jsonb_build_array(
    pg_temp.op(61, 'reminders', 'insert', pg_temp.row('rem3', 'rm3', '{"customer_id":"c-h2","list":"expired","subscription_id":"s1","channel":"whatsapp","business_date":"2026-12-14"}'))
  )))));
select is(pg_temp.st((select v from res where k = 'rem_other')), 'applied', 'a mark with a subscription of another customer still applies (no server ownership check)');
-- a customer of another gym is refused by the composite foreign key
insert into res select 'rem_gym', public.desk_apply_batch(
  (select (v->>'desk_id')::uuid from pairs where k = 'b'),
  pg_temp.batch(jsonb_build_array(pg_temp.tx('rm4', jsonb_build_array(
    pg_temp.op(62, 'reminders', 'insert', pg_temp.row('rem4', 'rm4', '{"customer_id":"g2-cust","list":"debt","subscription_id":null,"channel":"other","business_date":"2026-12-14"}'))
  )))));
select is((select v->'results'->0->>'code' from res where k = 'rem_gym'), 'unknown_ref', 'a mark for a customer of another gym is rejected (the foreign key is per gym)');
select is((select count(*)::int from public.desk_reminders where id = 'rem4'), 0, 'and writes nothing');
select is(
  (select count(*)::int from jsonb_array_elements((public.desk_pull((select (v->>'desk_id')::uuid from pairs where k = 'b'), 0, true, 1000))->'rows') e
    where e->>'table' = 'reminders'),
  3, 'pull returns the reminders rows of the gym');

-- Jobs ------------------------------------------------------------------------------------------------
update public.gym_desks set last_seen_at = now() - interval '25 hours' where key_hash = repeat('5', 64);
select is(private.desk_silent_check(), 1::bigint, 'a silent active desk raises one alert');
select is(private.desk_silent_check(), 0::bigint, 'and not again within 24 hours');
select is((select count(*)::int from public.gym_alerts where kind = 'desk_silent' and gym_id = 'd0000000-0000-4000-8000-000000000002'), 1, 'desk_silent is in gym two');
update public.desk_txs set received_at = now() - interval '91 days' where tx_id in ('h1', 't7');
update public.desk_pairing_attempts set at = now() - interval '8 days' where ip_hash = private.hash_ip('9.9.9.8');
select ok(private.desk_purge() >= 3, 'the purge reports its work');
select ok((select payload is null from public.desk_txs where tx_id = 't7'), 'old rejected payloads are purged');
select ok((select payload is null from public.desk_txs where tx_id = 'h1'), 'old dropped payloads are purged');
select ok((select payload is not null from public.desk_txs where tx_id = 'h4'), 'recent rejected payloads stay');
select is((select count(*)::int from public.desk_pairing_attempts where ip_hash = private.hash_ip('9.9.9.8')), 0, 'old pairing attempts are purged');

-- Revoke (gym two) ------------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}';
select throws_ok(format($$ select public.desk_revoke('d0000000-0000-4000-8000-000000000002', %L) $$, (select v->>'desk_id' from pairs where k = 'd')), '42501', null, 'only the gym''s owner can revoke its desk');
select throws_ok(format($$ select public.desk_revoke('d0000000-0000-4000-8000-000000000001', %L) $$, (select v->>'desk_id' from pairs where k = 'd')), 'P0002', null, 'a desk of another gym is not found');
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":false}';
select lives_ok(format($$ select public.desk_revoke('d0000000-0000-4000-8000-000000000002', %L) $$, (select v->>'desk_id' from pairs where k = 'd')), 'the owner revokes the desk');
reset role;
reset request.jwt.claims;
select is((select status from public.gym_desks where key_hash = repeat('5', 64)), 'revoked', 'the desk is revoked');
select ok((select revoked_at is not null from public.gym_desks where key_hash = repeat('5', 64)), 'with revoked_at');
select is((select count(*)::int from private.gym_backup_keys where gym_id = 'd0000000-0000-4000-8000-000000000002'), 2, 'revoking rotates the backup key and keeps the old one');
select is((select count(*)::int from private.gym_backup_keys where gym_id = 'd0000000-0000-4000-8000-000000000002' and rotated_at is null), 1, 'one current key');
select is((select count(*)::int from public.gym_activity where kind = 'desk_revoked' and gym_id = 'd0000000-0000-4000-8000-000000000002'), 1, 'revoking is logged in the activity');
select is((public.desk_auth(repeat('5', 64)))->>'status', 'revoked', 'desk_auth reports the revoked desk');
select throws_ok(format($$ select public.desk_apply_batch(%L, '{"txs":[]}'::jsonb) $$, (select v->>'desk_id' from pairs where k = 'd')), '28000', null, 'a revoked desk cannot push');
select throws_ok(format($$ select public.desk_pull(%L, 0, true, 10) $$, (select v->>'desk_id' from pairs where k = 'd')), '28000', null, 'a revoked desk cannot pull');
select is(jsonb_array_length((public.desk_status((select (v->>'desk_id')::uuid from pairs where k = 'd')))->'keys'), 0, 'a revoked desk gets no keys');
select throws_ok(format($$ select public.desk_revoke('d0000000-0000-4000-8000-000000000002', %L) $$, (select v->>'desk_id' from pairs where k = 'd')), '42501', null, 'revoking again by a signed-out caller is refused');

-- Deleting a gym removes everything, keys included ---------------------------------------------------------
select lives_ok($$ delete from public.gyms where id = 'd0000000-0000-4000-8000-000000000002' $$, 'a gym with desk data can be deleted');
select is((select count(*)::int from private.gym_backup_keys where gym_id = 'd0000000-0000-4000-8000-000000000002'), 0, 'its backup keys went with it');
select is((select count(*)::int from public.desk_customers where gym_id = 'd0000000-0000-4000-8000-000000000002'), 0, 'and its mirror rows');

select * from finish();
rollback;
