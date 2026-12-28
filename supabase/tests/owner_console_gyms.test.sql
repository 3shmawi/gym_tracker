-- Owner console: the gyms and coaches, a page for each and the private notes
-- (pgTAP, migration 0076, docs/designs/owner_console.md §6 and §7).
-- Run: supabase test db   (pgTAP; docs/security.md)
--
-- The whole file is one transaction, so now() never moves: time is travelled by
-- changing the stored timestamps.
begin;
create extension if not exists pgtap with schema extensions;

select no_plan();

-- ---------------------------------------------------------------------------
-- Fixtures: a gym with an owner, a captain and members, a coach space, a gym
-- whose owner was invited, one with no owner, a demo and a deleted one, and an
-- admin with two passkeys.
-- ---------------------------------------------------------------------------
create temp table roles_under_test (who text, role text, claims text);
insert into roles_under_test values
  ('a visitor', 'anon', '{"role":"anon"}'),
  ('a gym owner', 'authenticated', '{"sub":"d1000000-0000-4000-8000-000000000001","role":"authenticated","is_anonymous":false}'),
  ('a captain', 'authenticated', '{"sub":"d1000000-0000-4000-8000-000000000002","role":"authenticated","is_anonymous":false}'),
  ('a member', 'authenticated', '{"sub":"d1000000-0000-4000-8000-000000000003","role":"authenticated","is_anonymous":true}'),
  ('a coach', 'authenticated', '{"sub":"d1000000-0000-4000-8000-000000000004","role":"authenticated","is_anonymous":false}'),
  ('a person with no gym', 'authenticated', '{"sub":"d1000000-0000-4000-8000-000000000005","role":"authenticated","is_anonymous":true}');

insert into auth.users (id, email)
select ('d1000000-0000-4000-8000-00000000000' || n)::uuid, 'gyms' || n || '@example.com' from generate_series(1, 7) n;
insert into public.gyms (id, name, kind, is_demo, deleted_at) values
  ('d2000000-0000-4000-8000-000000000001', 'B Gym', 'gym', false, null),
  ('d2000000-0000-4000-8000-000000000002', 'C Coach', 'coach', false, null),
  ('d2000000-0000-4000-8000-000000000003', 'A Invited', 'coach', false, null),
  ('d2000000-0000-4000-8000-000000000004', 'D Empty', 'gym', false, null),
  ('d2000000-0000-4000-8000-000000000005', 'E Demo', 'gym', true, null),
  ('d2000000-0000-4000-8000-000000000006', 'F Deleted', 'gym', false, now());
insert into public.people (id, auth_user_id, display_name)
select ('d3000000-0000-4000-8000-00000000000' || n)::uuid, ('d1000000-0000-4000-8000-00000000000' || n)::uuid, 'Person ' || n
  from generate_series(1, 7) n
on conflict do nothing;
-- B Gym: an owner, a newer second owner, a captain, two active members, one
-- ended, one pending.
insert into public.memberships (id, gym_id, person_id, role, status, display_name, created_at)
select ('d7000000-0000-4000-8000-00000000000' || v.m)::uuid, 'd2000000-0000-4000-8000-000000000001',
       (select p.id from public.people p where p.auth_user_id = ('d1000000-0000-4000-8000-00000000000' || v.n)::uuid),
       v.role, v.status, v.name, now() - v.age
  from (values
    (1, 1, 'owner', 'active', 'First Owner', interval '2 days'),
    (2, 6, 'owner', 'active', 'Second Owner', interval '1 day'),
    (3, 2, 'captain', 'active', 'Cap', interval '1 day'),
    (4, 3, 'trainee', 'active', 'Secretname One', interval '1 day'),
    (5, 5, 'trainee', 'active', 'Secretname Two', interval '1 day'),
    (6, 7, 'trainee', 'ended', 'Secretname Gone', interval '1 day'),
    (7, null, 'trainee', 'pending', 'Secretname Waiting', interval '1 day')) v(m, n, role, status, name, age);
insert into public.memberships (gym_id, person_id, role, status, display_name)
select 'd2000000-0000-4000-8000-000000000002', p.id, 'owner', 'active', 'Coach Owner'
  from public.people p where p.auth_user_id = 'd1000000-0000-4000-8000-000000000004';
insert into public.memberships (gym_id, role, status, display_name, invited_email, invite_sent_at, invite_expires_at)
values ('d2000000-0000-4000-8000-000000000003', 'owner', 'pending', 'Invited Owner', 'invited@example.com', now(), now() + interval '7 days');

insert into private.owner_admins (id, email) values ('d4000000-0000-4000-8000-000000000001', 'admin@example.com');
insert into private.owner_passkeys (id, admin_id, credential_id, public_key, label, activated_at)
select ('d5000000-0000-4000-8000-00000000000' || n)::uuid, 'd4000000-0000-4000-8000-000000000001',
       sha256(('gyms cred' || n)::bytea), sha256(('gyms key' || n)::bytea), 'Key ' || n, now()
  from generate_series(1, 2) n;
insert into private.owner_sessions (token_hash, admin_id, kind, passkey_id)
select sha256(v.token::bytea), 'd4000000-0000-4000-8000-000000000001', v.kind, v.passkey::uuid
  from (values
    ('full', 'full', 'd5000000-0000-4000-8000-000000000001'),
    ('closed', 'full', 'd5000000-0000-4000-8000-000000000001'),
    ('idle', 'full', 'd5000000-0000-4000-8000-000000000001'),
    ('enrol', 'enrol', null)) v(token, kind, passkey);
update private.owner_sessions set closed_at = now() where token_hash = sha256('closed');
update private.owner_sessions set last_seen_at = now() - interval '15 minutes' where token_hash = sha256('idle');

create function pg_temp.gym_id(p_n int) returns uuid language sql as $$
  select ('d2000000-0000-4000-8000-00000000000' || p_n)::uuid
$$;
create function pg_temp.gyms(p_token text default 'full') returns jsonb language sql as $$
  select public.owner_console_gyms(sha256(p_token::bytea), '192.0.2.1')
$$;
create function pg_temp.gym(p_n int, p_token text default 'full') returns jsonb language sql as $$
  select public.owner_console_gym(sha256(p_token::bytea), pg_temp.gym_id(p_n), '192.0.2.1')
$$;
create function pg_temp.save(p_body text, p_version int, p_n int default 1, p_token text default 'full') returns jsonb language sql as $$
  select public.owner_console_save_note(sha256(p_token::bytea), pg_temp.gym_id(p_n), p_body, p_version, '192.0.2.1')
$$;
create function pg_temp.row_of(p_n int) returns jsonb language sql as $$
  select g from jsonb_array_elements(pg_temp.gyms() -> 'gyms') g where g ->> 'id' = pg_temp.gym_id(p_n)::text
$$;
create function pg_temp.keys(p jsonb) returns text language sql as $$
  select string_agg(k, ',' order by k) from jsonb_object_keys(p) k
$$;

-- ---------------------------------------------------------------------------
-- 1. Only the service role may call them or read the table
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

create temp table calls (signature text, call text);
insert into calls values
  ('public.owner_console_gyms(bytea, text)', 'select public.owner_console_gyms(sha256(''full''), ''192.0.2.1'')'),
  ('public.owner_console_gym(bytea, uuid, text)', 'select public.owner_console_gym(sha256(''full''), null, ''192.0.2.1'')'),
  ('public.owner_console_save_note(bytea, uuid, text, int, text)', 'select public.owner_console_save_note(sha256(''full''), null, ''x'', 0, ''192.0.2.1'')');

select ok(has_function_privilege('service_role', c.signature, 'execute'), 'the service role may run ' || c.signature) from calls c;
select ok(not has_function_privilege(r.role, c.signature, 'execute'), r.role || ' cannot run ' || c.signature)
  from (select distinct role from roles_under_test) r, calls c;
select is(pg_temp.attempt(r.role, r.claims, c.call), '42501', r.who || ' is refused by ' || c.signature)
  from roles_under_test r, calls c;
select is(pg_temp.attempt('service_role', '{"role":"service_role"}', 'select public.owner_console_gyms(sha256(''full''), ''192.0.2.1'')'),
  'allowed', 'the service role really gets in');
select ok(relrowsecurity, 'the notes have RLS on') from pg_class where oid = 'private.owner_notes'::regclass;
select is((select count(*)::int from pg_policy where polrelid = 'private.owner_notes'::regclass), 0, 'and no policy');
select ok(not has_table_privilege(r.role, 'private.owner_notes', p.priv), r.role || ' has no ' || p.priv || ' on the notes')
  from (select distinct role from roles_under_test union select 'service_role') r,
       (values ('select'), ('insert'), ('update'), ('delete')) p(priv);
select is(pg_temp.attempt(r.role, r.claims, 'select 1 from private.owner_notes'), '42501', r.who || ' cannot read a note')
  from (select * from roles_under_test union all select 'the service role', 'service_role', '{"role":"service_role"}') r;

-- ---------------------------------------------------------------------------
-- 2. Without a good session
-- ---------------------------------------------------------------------------
select is(pg_temp.gyms(t.token), '{"status":"no_session"}'::jsonb, t.name || ' reads no list')
  from (values ('made up', 'a made-up token'), ('enrol', 'an enrolment'), ('closed', 'a closed session'), ('idle', 'an idle session')) t(token, name);
select is(pg_temp.gym(1, t.token), '{"status":"no_session"}'::jsonb, t.token || ' reads no gym')
  from (values ('made up'), ('enrol'), ('closed'), ('idle')) t(token);
select is(pg_temp.save('x', 0, 1, t.token), '{"status":"no_session"}'::jsonb, t.token || ' saves nothing')
  from (values ('made up'), ('enrol'), ('closed'), ('idle')) t(token);
select is((select sum(count)::int from private.owner_auth_failures where kind = 'session'), 12, 'and each is counted');
update private.owner_passkeys set revoked_at = now() where id = 'd5000000-0000-4000-8000-000000000002';
select is(pg_temp.gyms(), '{"status":"second_passkey"}'::jsonb, 'one passkey reads no list');
select is(pg_temp.gym(1), '{"status":"second_passkey"}'::jsonb, 'nor a gym');
select is(pg_temp.save('x', 0), '{"status":"second_passkey"}'::jsonb, 'nor saves a note');
update private.owner_passkeys set revoked_at = null where id = 'd5000000-0000-4000-8000-000000000002';
select is((select count(*)::int from private.owner_notes), 0, 'no note was written');
select is((select count(*)::int from private.owner_audit), 0, 'and no audit row');

-- ---------------------------------------------------------------------------
-- 3. The list
-- ---------------------------------------------------------------------------
select is(pg_temp.keys(pg_temp.gyms()), 'alerts_failing,gyms,more,status,terms', 'the list has these keys');
select is(pg_temp.keys(g), 'cloud_until,created_at,demo,id,kind,last_activity,license,members,name,owner,owner_pending,trial_until',
  (g ->> 'name') || ': a row has exactly these keys') from jsonb_array_elements(pg_temp.gyms() -> 'gyms') g;
select is((select string_agg(g ->> 'name', ',' order by n) from jsonb_array_elements(pg_temp.gyms() -> 'gyms') with ordinality t(g, n)
            where g ->> 'id' like 'd2000000-%'),
  'A Invited,B Gym,C Coach,D Empty,E Demo', 'by name, without the deleted one');
select is(pg_temp.gyms() -> 'more', 'false'::jsonb, 'nothing was cut');
select is(pg_temp.row_of(1) - 'created_at' - 'id',
  '{"name":"B Gym","kind":"gym","demo":false,"owner":"First Owner","owner_pending":false,"license":null,"trial_until":null,"cloud_until":null,"members":2,"last_activity":null}'::jsonb,
  'the oldest active owner; ended and pending members are not counted');
select is(pg_temp.row_of(2) ->> 'kind', 'coach', 'a coach space');
select is(jsonb_build_array(pg_temp.row_of(3) -> 'owner', pg_temp.row_of(3) -> 'owner_pending'), '["Invited Owner",true]'::jsonb, 'an invited owner');
select is(jsonb_build_array(pg_temp.row_of(4) -> 'owner', pg_temp.row_of(4) -> 'owner_pending'), '[null,true]'::jsonb, 'no owner at all');
select is(pg_temp.row_of(5) -> 'demo', 'true'::jsonb, 'a demo is flagged');
insert into public.gym_licenses (gym_id, license, trial_until, cloud_until)
values (pg_temp.gym_id(1), 'trial', '2027-01-10T00:00:00Z', '2027-02-01T00:00:00Z');
select is(jsonb_build_array(pg_temp.row_of(1) ->> 'license', (pg_temp.row_of(1) ->> 'trial_until')::timestamptz = '2027-01-10T00:00:00Z',
  (pg_temp.row_of(1) ->> 'cloud_until')::timestamptz = '2027-02-01T00:00:00Z'), '["trial",true,true]'::jsonb, 'the license');

select is(pg_temp.gyms() -> 'alerts_failing', '0'::jsonb, 'no alert is failing');
insert into private.owner_outbox (admin_id, kind, created_at) values ('d4000000-0000-4000-8000-000000000001', 'sign_in', now() - interval '16 minutes');
insert into private.owner_outbox (admin_id, kind) values ('d4000000-0000-4000-8000-000000000001', 'sign_in');
select is(pg_temp.gyms() -> 'alerts_failing', '1'::jsonb, 'an alert unsent for 15 minutes is failing');
select is(pg_temp.gyms() -> 'alerts_failing',
  public.owner_console_security(sha256('full'), '192.0.2.1') -> 'alerts_failing', 'the same rule as the Security screen');

-- At most 500.
insert into public.gyms (name) select 'Z ' || lpad(n::text, 3, '0') from generate_series(1, 495) n;
select is(jsonb_build_array(jsonb_array_length(pg_temp.gyms() -> 'gyms'), pg_temp.gyms() -> 'more'), '[500,false]'::jsonb, '500 fit');
insert into public.gyms (name) values ('Z 999');
select is(jsonb_build_array(jsonb_array_length(pg_temp.gyms() -> 'gyms'), pg_temp.gyms() -> 'more'), '[500,true]'::jsonb, '501 are cut');
delete from public.gyms where name like 'Z %';

-- ---------------------------------------------------------------------------
-- 4. Last activity
-- ---------------------------------------------------------------------------
insert into public.gym_desks (id, gym_id, device_name, key_hash, last_seen_at, app_version, paired_at)
values ('d8000000-0000-4000-8000-000000000001', pg_temp.gym_id(1), 'Secretdevice', repeat('a', 64), now(), '1.2.0', now() - interval '30 days');
select is(pg_temp.row_of(1) -> 'last_activity', 'null'::jsonb, 'a Desk that is only seen is not activity');
create function pg_temp.last() returns timestamptz language sql as $$ select (pg_temp.row_of(1) ->> 'last_activity')::timestamptz $$;
insert into public.desk_txs (tx_id, gym_id, desk_id, first_seq, last_seq, last_hash, payload_hash, status, received_at)
values ('t1', pg_temp.gym_id(1), 'd8000000-0000-4000-8000-000000000001', 1, 1, 'x', repeat('0', 64), 'applied', now() - interval '3 days');
select is(pg_temp.last(), now() - interval '3 days', 'what the Desk sent');
insert into public.gym_activity (gym_id, kind, at) values (pg_temp.gym_id(1), 'member_added', now() - interval '2 days');
select is(pg_temp.last(), now() - interval '2 days', 'a staff action that is newer');
insert into public.workout_sessions (person_id, gym_id, client_id, day_id, finished_at, sets)
select p.id, pg_temp.gym_id(1), 'w1', 'full_a', now() - interval '1 day', '[]'
  from public.people p where p.auth_user_id = 'd1000000-0000-4000-8000-000000000003';
select is(pg_temp.last(), now() - interval '1 day', 'a workout that is newer');
insert into public.workout_sessions (person_id, gym_id, client_id, day_id, finished_at, sets)
select p.id, pg_temp.gym_id(1), 'w2', 'full_a', now() + interval '1 year', '[]'
  from public.people p where p.auth_user_id = 'd1000000-0000-4000-8000-000000000003';
select is(pg_temp.last(), now(), 'a workout dated in the future counts as now');

-- ---------------------------------------------------------------------------
-- 5. One gym
-- ---------------------------------------------------------------------------
select is(pg_temp.gym(6), '{"status":"gym_not_found"}'::jsonb, 'a deleted gym is not there');
select is(public.owner_console_gym(sha256('full'), gen_random_uuid(), '192.0.2.1'), '{"status":"gym_not_found"}'::jsonb, 'nor an unknown one');
select is(public.owner_console_gym(sha256('full'), null, '192.0.2.1'), '{"status":"gym_not_found"}'::jsonb, 'nor none');
select is(pg_temp.keys(pg_temp.gym(n)),
  'activity,cloud_until,created_at,demo,desk,id,invite,kind,last_activity,license,members,name,note,owner,owner_email,owner_pending,staff,status,trial_until',
  'gym ' || n || ' has exactly these keys') from generate_series(1, 5) n;
select is(jsonb_build_array(pg_temp.gym(1) -> 'owner_email', pg_temp.gym(1) -> 'staff', pg_temp.gym(1) -> 'members'),
  '["gyms1@example.com",1,2]'::jsonb, 'the owner''s address, the captains and the members');
select is(pg_temp.gym(3) -> 'owner_email', '"invited@example.com"'::jsonb, 'the invited address while nobody joined');
select is(pg_temp.gym(4) -> 'owner_email', 'null'::jsonb, 'none without an owner');
select is(jsonb_build_array(pg_temp.gym(4) -> 'desk', pg_temp.gym(4) -> 'note', pg_temp.gym(4) -> 'activity'),
  '[null,null,[]]'::jsonb, 'no desk, note or activity');

select is(pg_temp.keys(pg_temp.gym(1) -> 'desk'), 'app_version,last_seen_at,latest_version,paired_at', 'the desk has exactly these keys');
delete from public.desk_releases;
select is(pg_temp.gym(1) -> 'desk' -> 'latest_version', 'null'::jsonb, 'no release yet');
insert into public.desk_releases (version, url, signature, sha256, min_binary, blocked)
select v.version, 'https://github.com/3shmawi/gym_tracker/releases/download/desk-v' || v.version || '/azm-desk_' || v.version || '_x64-setup.exe',
       repeat('s', 100), repeat('0', 64), '1.0.0', v.blocked
  from (values ('1.9.0', false), ('1.10.0', false), ('2.0.0', true)) v(version, blocked);
select is(pg_temp.gym(1) -> 'desk' ->> 'latest_version', '1.10.0', 'the highest release that is not blocked');
select is(pg_temp.gym(1) -> 'desk' ->> 'app_version', '1.2.0', 'the version the desk reported');
update public.gym_desks set status = 'revoked' where gym_id = pg_temp.gym_id(1);
select is(pg_temp.gym(1) -> 'desk', 'null'::jsonb, 'a revoked desk is not shown');

-- The activity: coarse words, newest 20, no body entries.
delete from public.gym_activity where gym_id = pg_temp.gym_id(1);
insert into public.gym_activity (gym_id, kind, at, details)
select pg_temp.gym_id(1), v.kind, now() - make_interval(mins => v.m), '{"secret":"Secretdetail"}'
  from (values ('body_entry_added', 1), ('body_entry_edited', 2), ('body_entry_deleted', 3), ('plan_saved', 4), ('desk_revoked', 5)) v(kind, m);
select is((select jsonb_agg(a -> 'what') from jsonb_array_elements(pg_temp.gym(1) -> 'activity') a), '["plans","desk"]'::jsonb,
  'newest first, body entries left out');
select is(pg_temp.keys(pg_temp.gym(1) -> 'activity' -> 0), 'at,what', 'an entry has only a date and a word');
insert into public.gym_activity (gym_id, kind, at) select pg_temp.gym_id(1), 'member_added', now() - interval '1 day' from generate_series(1, 30);
select is(jsonb_array_length(pg_temp.gym(1) -> 'activity'), 20, 'at most 20');

-- Every kind the table allows has its own decision.
create temp table kinds as
  select m[1] as kind from pg_constraint c,
    regexp_matches(pg_get_constraintdef(c.oid), '''([a-z_]+)''', 'g') m
   where c.conrelid = 'public.gym_activity'::regclass and c.conname = 'gym_activity_kind_check';
select cmp_ok((select count(*)::int from kinds), '>=', 33, 'the kinds are read from the constraint');
select isnt(private.owner_activity_word(kind), 'other', kind || ' has a decision in owner_activity_word') from kinds;
select is((select string_agg(kind, ',' order by kind) from kinds where private.owner_activity_word(kind) is null),
  'body_entry_added,body_entry_deleted,body_entry_edited', 'only body entries are left out');
select is((select count(*)::int from kinds where private.owner_activity_word(kind) not in
  ('members', 'staff', 'plans', 'exercises', 'invites', 'settings', 'desk', 'coaching')), 0, 'and the words are the known ones');
select is(private.owner_activity_word('something_new'), 'other', 'an unknown kind is "other"');

-- Nothing personal in any answer.
select ok(a.answer::text !~ 'Secret|d7000000|d8000000|Cap"', a.name || ' holds no member, device or detail')
  from (select 'the list' as name, pg_temp.gyms() as answer union all select 'a gym', pg_temp.gym(1)) a;

-- ---------------------------------------------------------------------------
-- 6. The note
-- ---------------------------------------------------------------------------
select is(pg_temp.save('x', 1), '{"status":"note_changed"}'::jsonb, 'a version when there is no note');
select is(pg_temp.save(null, 0), '{"status":"invalid_note"}'::jsonb, 'no body');
select is(pg_temp.save('x', null), '{"status":"invalid_note"}'::jsonb, 'no version');
select is(pg_temp.save(repeat('ن', 4001), 0), '{"status":"invalid_note"}'::jsonb, '4001 characters');
select is(pg_temp.save('a' || chr(c) || 'b', 0), '{"status":"invalid_note"}'::jsonb, 'control character ' || c)
  from unnest(array[1, 8, 11, 12, 13, 31, 127, 159]) c;
select is((select count(*)::int from private.owner_notes), 0, 'none of them saved anything');
select is((select count(*)::int from private.owner_audit), 0, 'or wrote an audit row');

select is(pg_temp.save('x', 0, 6), '{"status":"gym_not_found"}'::jsonb, 'a deleted gym takes no note');
select is(public.owner_console_save_note(sha256('full'), gen_random_uuid(), 'x', 0, '192.0.2.1'), '{"status":"gym_not_found"}'::jsonb, 'nor an unknown one');
select is((select count(*)::int from private.owner_audit where action = 'note_saved' and result = 'refused'), 2, 'those are refusals in the log');
select is((select refusals from private.owner_sessions where token_hash = sha256('full')), 2, 'and count against the session');

select is(pg_temp.save(repeat('ن', 4000), 0) ->> 'status', 'ok', '4000 Arabic characters fit');
select is((pg_temp.save(E' \n\t Secretnote\nline\ttwo \r\n ', 1) -> 'note') - 'updated_at',
  '{"body":"Secretnote\nline\ttwo","version":2}'::jsonb, 'trimmed; newline and tab stay');
select is(pg_temp.keys(pg_temp.gym(1) -> 'note'), 'body,updated_at,version', 'the page gets the note');
select is(pg_temp.save('other', 1), '{"status":"note_changed"}'::jsonb, 'an old version is refused');
select is(pg_temp.save('other', 0), '{"status":"note_changed"}'::jsonb, 'and a page that saw none');
select is((select body from private.owner_notes), E'Secretnote\nline\ttwo', 'and nothing changed');
select is((select count(*)::int from private.owner_audit where action = 'note_saved' and result = 'ok'), 2, 'one audit row a save');
select is((select jsonb_build_array(gym_id, gym_name, before_data, after_data, reason) from private.owner_audit where result = 'ok' order by id desc limit 1),
  jsonb_build_array(pg_temp.gym_id(1), 'B Gym', null, null, null), 'with the gym and no text');
select ok(not exists (select 1 from private.owner_audit a where to_jsonb(a)::text like '%Secretnote%'), 'the text is nowhere in the log');
select is(public.owner_console_audit(sha256('full'), null, false, '192.0.2.1') -> 'rows' -> 0 ->> 'gym', 'B Gym', 'the audit screen names the gym');

-- No grant of the gym's own people reaches it.
select ok(pg_temp.attempt(r.role, r.claims, 'select 1 from private.owner_notes') = '42501'
  and pg_temp.attempt(r.role, r.claims, format('select public.owner_console_gym(sha256(''full''), %L, ''192.0.2.1'')', pg_temp.gym_id(1))) = '42501',
  'the gym''s owner can''t see the note') from roles_under_test r where r.who = 'a gym owner';

select is(pg_temp.save('   ', 2), '{"status":"ok","note":null}'::jsonb, 'an empty note is deleted');
select is((select count(*)::int from private.owner_notes), 0, 'it is gone');
select is(pg_temp.save('', 0), '{"status":"ok","note":null}'::jsonb, 'and saving nothing over nothing is fine');

-- A recovery blocks saving, not reading.
update private.owner_admins set changes_blocked_at = now();
select is(pg_temp.save('x', 0), '{"status":"blocked"}'::jsonb, 'nothing is saved during a change block');
select is(pg_temp.gyms() ->> 'status', 'ok', 'the list can be read');
select is(pg_temp.gym(1) ->> 'status', 'ok', 'and a gym');
update private.owner_admins set changes_blocked_at = null;

-- 60 saves an hour. Four were made above.
create function pg_temp.saves(p_n int) returns int language plpgsql as $$
declare v_ok int := 0;
begin
  for i in 1..p_n loop
    if pg_temp.save('', 0) ->> 'status' = 'ok' then v_ok := v_ok + 1; end if;
  end loop;
  return v_ok;
end $$;
select is(pg_temp.saves(56), 56, 'saves up to the sixtieth go through');
select is(pg_temp.save('x', 0), '{"status":"throttled"}'::jsonb, 'the next is throttled');
select is((select count(*)::int from private.owner_notes), 0, 'and saves nothing');
select is((select count(*)::int from private.owner_audit where action = 'note_saved' and result = 'ok'), 60, 'nor writes a row');
alter table private.owner_audit disable trigger user;
update private.owner_audit set at = now() - interval '1 hour' where action = 'note_saved';
alter table private.owner_audit enable trigger user;
select is(pg_temp.save('x', 0) ->> 'status', 'ok', 'an hour later saving works again');

-- A note goes with its gym.
delete from public.gyms where id = pg_temp.gym_id(1);
select is((select count(*)::int from private.owner_notes), 0, 'deleting a gym deletes its note');

select * from finish();
rollback;
