-- Owner console: add a gym or a coach, resend the invite, and the acceptance
-- of the terms (pgTAP, migrations 0077 and 0078, docs/designs/owner_console.md §7 and
-- §12). Run: supabase test db   (pgTAP; docs/security.md)
--
-- The whole file is one transaction, so now() never moves: time is travelled by
-- changing the stored timestamps.
begin;
create extension if not exists pgtap with schema extensions;

select no_plan();

-- ---------------------------------------------------------------------------
-- Fixtures: an admin with two passkeys, and people who can accept.
--   1 the new gym owner, 2 a coach, 3 someone else, 4 unconfirmed, 5 anonymous,
--   6 the owner of an old gym, 7 the corrected address, 8 a captain
-- ---------------------------------------------------------------------------
insert into auth.users (id, email, email_confirmed_at, is_anonymous)
select ('f1000000-0000-4000-8000-00000000000' || v.n)::uuid, v.email, v.confirmed, v.anon
  from (values
    (1, 'new.owner@example.com', now(), false),
    (2, 'coach@example.com', now(), false),
    (3, 'other@example.com', now(), false),
    (4, 'unconfirmed@example.com', null::timestamptz, false),
    (5, null, null, true),
    (6, 'old.owner@example.com', now(), false),
    (7, 'right@example.com', now(), false),
    (8, 'cap@example.com', now(), false)) v(n, email, confirmed, anon);

insert into private.owner_admins (id, email) values ('f4000000-0000-4000-8000-000000000001', 'admin@example.com');
insert into private.owner_passkeys (id, admin_id, credential_id, public_key, label, activated_at)
select ('f5000000-0000-4000-8000-00000000000' || n)::uuid, 'f4000000-0000-4000-8000-000000000001',
       sha256(('add cred' || n)::bytea), sha256(('add key' || n)::bytea), 'Key ' || n, now()
  from generate_series(1, 2) n;
insert into private.owner_sessions (token_hash, admin_id, kind, passkey_id)
values (sha256('full'), 'f4000000-0000-4000-8000-000000000001', 'full', 'f5000000-0000-4000-8000-000000000001');

-- An old gym with an owner, and a captain's invite in it.
insert into public.gyms (id, name) values ('f2000000-0000-4000-8000-000000000001', 'Old Gym');
insert into public.people (id, auth_user_id, display_name)
values ('f3000000-0000-4000-8000-000000000006', 'f1000000-0000-4000-8000-000000000006', 'Old Owner');
insert into public.memberships (gym_id, person_id, role, status, display_name)
values ('f2000000-0000-4000-8000-000000000001', 'f3000000-0000-4000-8000-000000000006', 'owner', 'active', 'Old Owner');

-- The `form` of a confirmation, built here as owner_api builds it.
create function pg_temp.form(variadic p text[]) returns text language sql as $$
  select encode(sha256(convert_to(array_to_string(p, E'\n', ''), 'UTF8')), 'hex')
$$;
create temp sequence nonces;

-- A passkey confirmation for `p_params`; the challenge is given back.
create function pg_temp.confirm(p_action text, p_params jsonb) returns bytea language plpgsql as $$
declare v bytea := sha256(('add nonce ' || nextval('nonces'))::bytea);
begin
  update private.owner_sessions set refusals = 0, closed_at = null where token_hash = sha256('full');
  perform public.owner_console_confirm_challenge(sha256('full'), v, p_action, p_params, '192.0.2.1');
  return v;
end $$;

create function pg_temp.add_params(p_kind text, p_name text, p_email text, p_days int) returns jsonb language sql as $$
  select jsonb_build_object('kind', p_kind,
    'form', pg_temp.form(p_kind, btrim(p_name), lower(btrim(p_email)), p_days::text))
$$;

-- Adds with a confirmation of exactly these values, or of `p_signed`.
create function pg_temp.add(p_kind text, p_name text, p_email text, p_days int default 14, p_signed jsonb default null)
returns jsonb language sql as $$
  select public.owner_console_add_place(sha256('full'), p_kind, p_name, p_email, p_days,
    pg_temp.confirm('add_place', coalesce(p_signed, pg_temp.add_params(p_kind, p_name, p_email, p_days))),
    sha256('add cred1'), 0, '192.0.2.1')
$$;

create function pg_temp.resend_params(p_gym uuid, p_email text) returns jsonb language sql as $$
  select jsonb_build_object('gym_id', p_gym, 'form', pg_temp.form(p_gym::text, coalesce(lower(btrim(p_email)), '')))
$$;
create function pg_temp.resend(p_gym uuid, p_email text default null, p_signed jsonb default null)
returns jsonb language sql as $$
  select public.owner_console_resend_invite(sha256('full'), p_gym, p_email,
    pg_temp.confirm('resend_invite', coalesce(p_signed, pg_temp.resend_params(p_gym, p_email))),
    sha256('add cred1'), 0, '192.0.2.1')
$$;

create function pg_temp.gym_id(p_name text) returns uuid language sql as $$
  select id from public.gyms where name = p_name
$$;
create function pg_temp.invite_id(p_name text) returns uuid language sql as $$
  select m.id from public.memberships m join public.gyms g on g.id = m.gym_id
   where g.name = p_name and m.role = 'owner' order by m.created_at, m.id limit 1
$$;
create function pg_temp.claims(p_n int) returns text language sql as $$
  select json_build_object('sub', 'f1000000-0000-4000-8000-00000000000' || p_n, 'role', 'authenticated',
                           'is_anonymous', p_n = 5)::text
$$;

-- Runs one statement as that person (or role): 'ok', or the state and message.
create function pg_temp.as_user(p_n int, p_sql text) returns text language plpgsql as $$
declare v text := 'ok';
begin
  perform set_config('request.jwt.claims', pg_temp.claims(p_n), true);
  set local role authenticated;
  begin
    execute p_sql;
  exception when others then v := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;
create function pg_temp.state(p_role text, p_sql text) returns text language plpgsql as $$
declare v text := 'allowed';
begin
  perform set_config('request.jwt.claims', json_build_object('role', p_role)::text, true);
  execute format('set local role %I', p_role);
  begin
    execute p_sql;
  exception when others then v := sqlstate;
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;
create function pg_temp.invites_of(p_n int) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', pg_temp.claims(p_n), true);
  set local role authenticated;
  select coalesce(jsonb_agg(to_jsonb(i) order by i.gym_name), '[]') into v from public.my_captain_invites() i;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;
create function pg_temp.accept(p_n int, p_invite uuid, p_terms text) returns text language sql as $$
  select pg_temp.as_user(p_n, format('select public.answer_owner_invite(%L, %L)', p_invite, p_terms))
$$;
create function pg_temp.answer(p_n int, p_invite uuid, p_accept boolean) returns text language sql as $$
  select pg_temp.as_user(p_n, format('select public.answer_captain_invite(%L, %L)', p_invite, p_accept))
$$;
create function pg_temp.keys(p jsonb) returns text language sql as $$
  select string_agg(k, ',' order by k) from jsonb_object_keys(p) k
$$;
create function pg_temp.places() returns int language sql as $$ select count(*)::int from public.gyms $$;

-- ---------------------------------------------------------------------------
-- 1. Tables and grants
-- ---------------------------------------------------------------------------
select ok(relrowsecurity, relname || ' has RLS on') from pg_class
 where oid in ('private.gym_terms'::regclass, 'private.gym_terms_acceptances'::regclass);
select is((select count(*)::int from pg_policy where polrelid in ('private.gym_terms'::regclass, 'private.gym_terms_acceptances'::regclass)), 0, 'and no policy');
select ok(not has_table_privilege(r.role, t.name, p.priv), r.role || ' has no ' || p.priv || ' on ' || t.name)
  from (values ('anon'), ('authenticated'), ('service_role')) r(role),
       (values ('private.gym_terms'), ('private.gym_terms_acceptances')) t(name),
       (values ('select'), ('insert'), ('update'), ('delete'), ('truncate')) p(priv);
select is((select string_agg(version, ',') from private.gym_terms), '2026-12-28', 'the pilot terms are published (0079)');
select is(private.current_gym_terms(), '2026-12-28', 'and are the ones in force');
-- Back to a database with no terms, for the gate's own tests (rolled back at the end).
alter table private.gym_terms disable trigger user;
delete from private.gym_terms;
alter table private.gym_terms enable trigger user;
select is(private.current_gym_terms(), null::text, 'without a version there is no current one');

select ok(has_function_privilege('service_role', f, 'execute'), 'the service role may run ' || f)
  from (values ('public.owner_console_add_place(bytea, text, text, text, int, bytea, bytea, bigint, text)'),
               ('public.owner_console_resend_invite(bytea, uuid, text, bytea, bytea, bigint, text)')) x(f);
select ok(not has_function_privilege(r.role, f, 'execute'), r.role || ' cannot run ' || f)
  from (values ('anon'), ('authenticated')) r(role),
       (values ('public.owner_console_add_place(bytea, text, text, text, int, bytea, bytea, bigint, text)'),
               ('public.owner_console_resend_invite(bytea, uuid, text, bytea, bytea, bigint, text)')) x(f);
select ok(not has_function_privilege(r.role, f, 'execute'), r.role || ' cannot run ' || f)
  from (values ('anon'), ('authenticated'), ('service_role')) r(role),
       (values ('private.create_place(text, text, extensions.citext, int)'),
               ('private.answer_invite(uuid, boolean, text, boolean)'),
               ('private.current_gym_terms()'), ('private.append_only()'),
               ('private.owner_trim(text)'), ('private.owner_form(text[])'),
               ('private.owner_has_coach_space(extensions.citext)')) x(f);
select ok(has_function_privilege('authenticated', 'public.answer_owner_invite(uuid, text)', 'execute'), 'a signed-in person may accept');
select ok(not has_function_privilege('anon', 'public.answer_owner_invite(uuid, text)', 'execute'), 'a visitor may not');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where p.proname in ('owner_console_add_place', 'owner_console_resend_invite', 'answer_owner_invite', 'answer_captain_invite',
                      'my_captain_invites', 'captain_invites', 'create_place', 'answer_invite')
    and (not p.prosecdef or p.proconfig is distinct from array['search_path=""'])), 0,
  'every one is security definer with an empty search_path');

-- ---------------------------------------------------------------------------
-- 2. Both sides hash the same text (owner_api/handler.test.ts has these too)
-- ---------------------------------------------------------------------------
select is(private.owner_form('gym', 'Sample Gym', 'owner@example.com', '14'),
  'dfd02fbfcb6bd10213f97db0bfc4133db199ac419f31612d03d8356654ade09d', 'the add form, fixed vector');
select is(private.owner_form('coach', 'مدرب تجريبي', 'coach@example.com', '30'),
  'e0f512a36e1892ae23ea83ce9ba55b6cfee7474acd7b020b36024f7864e3613f', 'the same in Arabic');
select is(private.owner_form('11111111-1111-4111-8111-111111111111', 'new@example.com'),
  '58af5e37173a5e4ce1ad6646466ac55b447e3c4a9716e858da2e6b1e1925df8f', 'the resend form, fixed vector');
select is(private.owner_form('11111111-1111-4111-8111-111111111111', ''),
  'cab35d30eee0daac4a2fa08368e9e6c6d2e6ea431a03ce3a9ccd562da18699b8', 'and with no new email');
select is(private.owner_trim(E' \t\n\u00a0\u3000\ufeffA  b\u2028 '), 'A  b', 'trimmed as JavaScript trims');

-- ---------------------------------------------------------------------------
-- 3. No published terms: nothing can be added
-- ---------------------------------------------------------------------------
select is(pg_temp.add('gym', 'New Gym', 'new.owner@example.com'), '{"status":"terms_not_ready"}'::jsonb, 'adding a gym waits for the terms');
select is(pg_temp.add('coach', 'New Coach', 'coach@example.com'), '{"status":"terms_not_ready"}'::jsonb, 'and so does a coach');
select is(pg_temp.places(), 1, 'nothing was created');
select is((select count(*)::int from private.owner_audit where action = 'add_place' and result = 'refused'
            and after_data ->> 'why' = 'terms_not_ready'), 2, 'each refusal is in the log');
select is(public.owner_console_gyms(sha256('full'), '192.0.2.1') -> 'terms', 'null'::jsonb, 'the list says there are no terms');
select is(public.owner_console_add_place(sha256('nobody'), 'gym', 'X', 'x@example.com', 14, sha256('x'), sha256('add cred1'), 0, '192.0.2.1'),
  '{"status":"no_session"}'::jsonb, 'without a session the terms are not even looked at');

-- A coach made by hand is accepted as before while there are no terms.
select lives_ok($$ select public.admin_create_coach_space('other@example.com', 'By Hand') $$, 'a coach is still made by hand');
select is(pg_temp.invites_of(3) -> 0 ->> 'kind', 'coach', 'its invite is a coach invite');
select is(pg_temp.invites_of(3) -> 0 -> 'terms', 'null'::jsonb, 'with no terms to accept');
select is(pg_temp.accept(3, pg_temp.invite_id('By Hand'), '2026-01-01'), '22023 terms_changed', 'there is no version to name');
select is(pg_temp.accept(3, pg_temp.invite_id('By Hand'), null), '22023 terms_changed', 'nor none');
select is(pg_temp.answer(3, pg_temp.invite_id('By Hand'), true), 'ok', 'and it is accepted as today');

-- A gym owner invite can't be accepted the old way, even without terms.
insert into public.gyms (id, name) values ('f2000000-0000-4000-8000-000000000002', 'Hand Gym');
insert into public.memberships (gym_id, role, status, display_name, invited_email, invite_sent_at, invite_expires_at)
values ('f2000000-0000-4000-8000-000000000002', 'owner', 'pending', 'Hand Gym', 'other@example.com', now(), now() + interval '7 days');
select is(pg_temp.answer(3, pg_temp.invite_id('Hand Gym'), true), '22023 terms_required', 'a gym is never accepted without terms');
update public.memberships set status = 'ended' where gym_id = 'f2000000-0000-4000-8000-000000000002';
update public.gyms set deleted_at = now() where id = 'f2000000-0000-4000-8000-000000000002';

-- ---------------------------------------------------------------------------
-- 4. The terms
-- ---------------------------------------------------------------------------
select throws_ok($$ insert into private.gym_terms (version) values ('v1') $$, '23514', null, 'a version is a date');
insert into private.gym_terms (version, published_at) values ('2030-01-01', now() - interval '2 days');
insert into private.gym_terms (version, published_at) values ('2030-02-01', now() - interval '1 day');
select is(private.current_gym_terms(), '2030-02-01', 'the newest published is current');
select throws_ok($$ update private.gym_terms set published_at = now() $$, '42501', 'append_only', 'a version is never changed');
select throws_ok($$ delete from private.gym_terms $$, '42501', 'append_only', 'nor removed');
select throws_ok($$ truncate private.gym_terms cascade $$, '42501', 'append_only', 'nor emptied');
select is(public.owner_console_gyms(sha256('full'), '192.0.2.1') ->> 'terms', '2030-02-01', 'the list names them');

-- ---------------------------------------------------------------------------
-- 5. The passkey confirms exactly what is added
-- ---------------------------------------------------------------------------
select is(pg_temp.add('gym', 'New Gym', 'new.owner@example.com', 14, pg_temp.add_params(t.kind, t.name, t.email, t.days)),
  '{"status":"not_confirmed"}'::jsonb, 'a passkey for ' || t.what || ' adds nothing')
  from (values ('another kind', 'coach', 'New Gym', 'new.owner@example.com', 14),
               ('another name', 'gym', 'New Gym 2', 'new.owner@example.com', 14),
               ('another email', 'gym', 'New Gym', 'other@example.com', 14),
               ('other days', 'gym', 'New Gym', 'new.owner@example.com', 30)) t(what, kind, name, email, days);
select is(public.owner_console_add_place(sha256('full'), 'gym', 'New Gym', 'new.owner@example.com', 14, sha256('never made'),
  sha256('add cred1'), 0, '192.0.2.1'), '{"status":"not_confirmed"}'::jsonb, 'nor a made-up confirmation');

-- ---------------------------------------------------------------------------
-- 6. Every limit, on both sides
-- ---------------------------------------------------------------------------
select is(pg_temp.add(t.kind, t.name, t.email, t.days), '{"status":"invalid_place"}'::jsonb, t.what || ' is refused')
  from (values
    ('no kind', null, 'A', 'a@example.com', 14),
    ('another kind', 'desk', 'A', 'a@example.com', 14),
    ('no name', 'gym', '', 'a@example.com', 14),
    ('a blank name', 'gym', '   ', 'a@example.com', 14),
    ('61 characters', 'gym', repeat('x', 61), 'a@example.com', 14),
    ('a newline in a name', 'gym', E'A\nB', 'a@example.com', 14),
    ('a control in a name', 'gym', E'A\u0085B', 'a@example.com', 14),
    ('no email', 'gym', 'A', '', 14),
    ('not an email', 'gym', 'A', 'nobody', 14),
    ('two addresses', 'gym', 'A', 'a@example.com, b@example.com', 14),
    ('255 characters', 'gym', 'A', repeat('a', 243) || '@example.com', 14),
    ('6 days', 'gym', 'A', 'a@example.com', 6),
    ('15 days', 'gym', 'A', 'a@example.com', 15),
    ('31 days', 'gym', 'A', 'a@example.com', 31),
    ('no days', 'gym', 'A', 'a@example.com', null::int)) t(what, kind, name, email, days);
select is(pg_temp.places(), 3, 'nothing was created');

select is(pg_temp.add('gym', repeat('ن', 60), 'sixty@example.com', 7) ->> 'status', 'ok', '60 characters and 7 days fit');
select is(pg_temp.add('gym', 'A', repeat('a', 242) || '@example.com', 30) ->> 'status', 'ok', 'one character, a 254 character email and 30 days fit');
select is(pg_temp.add('gym', $x$'; drop table gyms; -- <b>&$x$, 'hostile+tag@example.com') ->> 'status', 'ok', 'a hostile name is only a name');
select is((select name from public.gyms where name like '''; drop%'), $x$'; drop table gyms; -- <b>&$x$, 'kept as typed');

create temp table made (answer jsonb);
insert into made select pg_temp.add('gym', '  New Gym  ', '  New.Owner@Example.com ');
select is(pg_temp.keys((select answer from made)), 'expires_at,gym_id,status,terms', 'the answer has these keys');
select is((select answer ->> 'terms' from made), '2030-02-01', 'with the current terms');
select is((select (answer ->> 'expires_at')::timestamptz from made), now() + interval '7 days', 'and a 7 day invite');
select is((select (g.name, g.kind, g.is_demo)::text from public.gyms g where g.id = (select (answer ->> 'gym_id')::uuid from made)),
  '("New Gym",gym,f)', 'a gym, trimmed');
select is((select (m.display_name, m.role, m.status, m.invited_email, m.person_id is null, m.invite_expires_at = now() + interval '7 days')::text
  from public.memberships m where m.gym_id = pg_temp.gym_id('New Gym')),
  '("New Gym",owner,pending,new.owner@example.com,t,t)', 'with its pending owner');
select is((select (l.license, l.trial_until = now() + interval '14 days', l.cloud_until = l.trial_until)::text
  from public.gym_licenses l where l.gym_id = pg_temp.gym_id('New Gym')), '(trial,t,t)', 'and a 14 day trial');
select is((select count(*)::int from public.coach_spaces where gym_id = pg_temp.gym_id('New Gym')), 0, 'a gym has no coach space');
select is((select (a.gym_id = pg_temp.gym_id('New Gym'), a.gym_name, a.after_data::text)::text
  from private.owner_audit a where a.action = 'add_place' and a.result = 'ok' order by a.id desc limit 1),
  '(t,"New Gym","{""kind"": ""gym"", ""trial_days"": 14}")', 'the log names the gym, the kind and the days');

-- A double tap, however it is typed.
select is(pg_temp.add('gym', 'new   gym', 'NEW.OWNER@example.com'), '{"status":"place_exists"}'::jsonb, 'the same place is not added twice');
select is(pg_temp.add('gym', 'Old Gym', 'old.owner@example.com'), '{"status":"place_exists"}'::jsonb, 'nor one its owner already runs');
select is(pg_temp.add('gym', 'Second Gym', 'new.owner@example.com') ->> 'status', 'ok', 'the same owner may have another');

-- Coaches.
select is(pg_temp.add('coach', 'Coach Two', 'other@example.com'), '{"status":"already_coach"}'::jsonb, 'a coach with a space gets no second one');
select is(pg_temp.add('coach', 'Coach One', 'coach@example.com') ->> 'status', 'ok', 'a coach is added');
select is((select (g.kind, cs.invited_email, m.status, l.license)::text
  from public.gyms g join public.coach_spaces cs on cs.gym_id = g.id
  join public.memberships m on m.gym_id = g.id join public.gym_licenses l on l.gym_id = g.id
 where g.name = 'Coach One'), '(coach,coach@example.com,pending,trial)', 'with the space, the invite and the trial');

-- ---------------------------------------------------------------------------
-- 7. Nobody else makes or sees an owner invite
-- ---------------------------------------------------------------------------
select matches(pg_temp.as_user(6, $$ insert into public.memberships (gym_id, display_name, role, status, invited_email, invite_sent_at, invite_expires_at)
  values ('f2000000-0000-4000-8000-000000000001', 'X', 'owner', 'pending', 'x@example.com', now(), now()) $$),
  '^42501 ', 'an owner cannot insert an owner invite');
select matches(pg_temp.as_user(6, $$ insert into public.memberships (gym_id, display_name, role, status, created_by)
  values ('f2000000-0000-4000-8000-000000000001', 'X', 'owner', 'pending', 'f3000000-0000-4000-8000-000000000006') $$),
  '^42501 ', 'nor a pending owner at all');
select matches(pg_temp.as_user(6, 'update public.memberships set invited_email = ''x@example.com'''), '^42501 ', 'nor write the email');
select matches(pg_temp.as_user(6, 'update public.memberships set role = ''owner'', status = ''pending'''), '^42501 ', 'nor turn a row into one');
select is(pg_temp.state('anon', 'insert into public.memberships (gym_id, display_name, role, status, invited_email) values (null, ''X'', ''owner'', ''pending'', ''x@example.com'')'),
  '42501', 'a visitor cannot either');
select throws_ok($$ insert into public.memberships (gym_id, role, status, display_name, invited_email, invite_sent_at, invite_expires_at)
  values ('f2000000-0000-4000-8000-000000000001', 'owner', 'pending', 'X', 'x@example.com', now(), now()) $$,
  '23514', 'gym_has_owner', 'a gym with an owner never gets an owner invite, even from the database side');

select is((select jsonb_agg(i ->> 'kind' order by i ->> 'gym_name') from jsonb_array_elements(pg_temp.invites_of(1)) i),
  '["owner","owner"]'::jsonb, 'the invitee sees both gyms as owner invites');
select is(pg_temp.invites_of(1) -> 0 ->> 'terms', '2030-02-01', 'with the terms to accept');
select is(pg_temp.invites_of(2) -> 0 ->> 'kind', 'coach', 'the coach sees a coach invite');
select is(pg_temp.invites_of(2) -> 0 ->> 'terms', '2030-02-01', 'with the terms too');
select is(pg_temp.invites_of(3), '[]'::jsonb, 'another person sees none');
select is(pg_temp.invites_of(4), '[]'::jsonb, 'an unconfirmed email sees none');
select is(pg_temp.invites_of(5), '[]'::jsonb, 'an anonymous session sees none');

-- The captain functions don't reach it.
select is(pg_temp.as_user(6, format('select public.%s(%L)', f, pg_temp.invite_id('New Gym'))), '42501 forbidden', 'another gym''s owner cannot ' || f)
  from (values ('resend_captain_invite'), ('revoke_captain_invite')) x(f);
select is(pg_temp.as_user(6, format('select public.captain_invites(%L)', pg_temp.gym_id('New Gym'))), '42501 forbidden', 'nor list its invites');
select is(pg_temp.as_user(1, format('select public.%s(%L)', f, pg_temp.invite_id('New Gym'))), '42501 forbidden', 'the invitee cannot ' || f || ' either')
  from (values ('resend_captain_invite'), ('revoke_captain_invite')) x(f);
select is(pg_temp.as_user(1, format('select public.captain_invites(%L)', pg_temp.gym_id('New Gym'))), '42501 forbidden', 'nor list');

-- ---------------------------------------------------------------------------
-- 8. Accepting
-- ---------------------------------------------------------------------------
select is(pg_temp.answer(1, pg_temp.invite_id('New Gym'), true), '22023 terms_required', 'the old way cannot accept a gym');
select is(pg_temp.answer(2, pg_temp.invite_id('Coach One'), true), '22023 terms_required', 'nor a coaching space');
select is(pg_temp.accept(1, pg_temp.invite_id('New Gym'), t.v), '22023 terms_changed', t.what || ' terms are refused')
  from (values ('old', '2030-01-01'), ('future', '2030-03-01'), ('no', null), ('empty', ''), ('made up', $$x'; --$$)) t(what, v);
select is(pg_temp.accept(3, pg_temp.invite_id('New Gym'), '2030-02-01'), '22023 invite_not_found', 'another person gets invite_not_found');
select is(pg_temp.accept(3, pg_temp.invite_id('New Gym'), 'old'), '22023 invite_not_found', 'whatever version they name');
select is(pg_temp.accept(3, gen_random_uuid(), '2030-02-01'), '22023 invite_not_found', 'as for an unknown one');
select is(pg_temp.answer(3, pg_temp.invite_id('New Gym'), true), '22023 invite_not_found', 'the old way says the same');
select is(pg_temp.accept(4, pg_temp.invite_id('New Gym'), '2030-02-01'), '42501 forbidden', 'an unconfirmed email is forbidden');
select is(pg_temp.accept(5, pg_temp.invite_id('New Gym'), '2030-02-01'), '42501 forbidden', 'an anonymous session is forbidden');
select is((select count(*)::int from private.gym_terms_acceptances), 0, 'no refusal records an acceptance');

select is(pg_temp.accept(1, pg_temp.invite_id('New Gym'), '2030-02-01'), 'ok', 'the owner accepts with the current terms');
select is(pg_temp.accept(1, pg_temp.invite_id('New Gym'), '2030-02-01'), 'ok', 'again changes nothing');
select is(pg_temp.answer(1, pg_temp.invite_id('New Gym'), true), '22023 invite_not_found', 'the old way still answers a gym owner as before');
select is((select (m.status, m.person_id is not null, m.invited_email is null, m.invite_expires_at is null)::text
  from public.memberships m where m.gym_id = pg_temp.gym_id('New Gym')), '(active,t,t,t)', 'the owner is active and the email is gone');
select is((select count(*)::int from private.gym_terms_acceptances a
  join public.people p on p.id = a.person_id
 where a.gym_id = pg_temp.gym_id('New Gym') and a.version = '2030-02-01' and p.auth_user_id = 'f1000000-0000-4000-8000-000000000001'),
  1, 'one acceptance row: gym, person, version');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gym_id('New Gym')), 0, 'no captain activity');
select is(pg_temp.accept(1, pg_temp.invite_id('Second Gym'), '2030-02-01'), 'ok', 'one person owns two gyms');
select is((select count(*)::int from private.gym_terms_acceptances), 2, 'with a row for each');
select throws_ok($$ update private.gym_terms_acceptances set version = '2030-01-01' $$, '42501', 'append_only', 'an acceptance is never changed');
select throws_ok($$ delete from private.gym_terms_acceptances $$, '42501', 'append_only', 'nor removed');
select throws_ok($$ truncate private.gym_terms_acceptances $$, '42501', 'append_only', 'nor emptied');

select is(pg_temp.accept(2, pg_temp.invite_id('Coach One'), '2030-02-01'), 'ok', 'the coach accepts');
select is((select (cs.coach_person_id is not null, cs.invited_email is null)::text from public.coach_spaces cs
  where cs.gym_id = pg_temp.gym_id('Coach One')), '(t,t)', 'and has the space');
select is((select count(*)::int from private.gym_terms_acceptances where gym_id = pg_temp.gym_id('Coach One')), 1, 'recorded');
select is(pg_temp.add('coach', 'Coach Again', 'coach@example.com'), '{"status":"already_coach"}'::jsonb, 'never a second coaching space');
select lives_ok($$ insert into public.gyms (id, name, kind) values ('f2000000-0000-4000-8000-000000000003', 'Coach Late', 'coach');
  insert into public.coach_spaces (gym_id, invited_email) values ('f2000000-0000-4000-8000-000000000003', 'coach@example.com');
  insert into public.memberships (gym_id, role, status, display_name, invited_email, invite_sent_at, invite_expires_at)
  values ('f2000000-0000-4000-8000-000000000003', 'owner', 'pending', 'Coach Late', 'coach@example.com', now(), now() + interval '7 days') $$,
  'a second coach invite for the same person, made by hand');
select is(pg_temp.accept(2, pg_temp.invite_id('Coach Late'), '2030-02-01'), '23505 already_coach', 'cannot be accepted');

-- The record outlives the gym.
select is((select count(*)::int from pg_constraint where conrelid = 'private.gym_terms_acceptances'::regclass and contype = 'f'
  and confrelid <> 'private.gym_terms'::regclass), 0, 'no foreign key to a gym or a person');
select is((select string_agg(attname, ',' order by attnum) from pg_attribute where attrelid = 'private.gym_terms_acceptances'::regclass and attnum > 0 and not attisdropped),
  'id,gym_id,person_id,version,accepted_at', 'and no name or email');

-- ---------------------------------------------------------------------------
-- 9. Resend, expiry and a corrected email
-- ---------------------------------------------------------------------------
select is(pg_temp.add('gym', 'Typo Gym', 'wrong@example.com') ->> 'status', 'ok', 'a gym with a typo in the email');
update public.memberships set invite_expires_at = now() where gym_id = pg_temp.gym_id('Typo Gym');
select is((public.owner_console_gym(sha256('full'), pg_temp.gym_id('Typo Gym'), '192.0.2.1') -> 'invite' ->> 'expired')::boolean, true, 'its page says expired');
select is(pg_temp.keys(public.owner_console_gym(sha256('full'), pg_temp.gym_id('Typo Gym'), '192.0.2.1') -> 'invite'),
  'expired,expires_at,sent_at', 'the invite has these keys');
select is(public.owner_console_gym(sha256('full'), pg_temp.gym_id('New Gym'), '192.0.2.1') -> 'invite', 'null'::jsonb, 'a gym with an owner has none');
insert into auth.users (id, email, email_confirmed_at) values ('f1000000-0000-4000-8000-000000000009', 'wrong@example.com', now());
create function pg_temp.accept_wrong(p_invite uuid) returns text language sql as $$
  select pg_temp.accept(9, p_invite, '2030-02-01')
$$;
select is(pg_temp.accept_wrong(pg_temp.invite_id('Typo Gym')), '22023 invite_expired', 'an expired invite is not accepted');

select is(pg_temp.resend(pg_temp.gym_id('Typo Gym')) ->> 'status', 'ok', 'resent to the same address');
select is((public.owner_console_gym(sha256('full'), pg_temp.gym_id('Typo Gym'), '192.0.2.1') -> 'invite' ->> 'expired')::boolean, false, 'for 7 more days');
select is((select after_data::text from private.owner_audit where action = 'resend_invite' and result = 'ok' order by id desc limit 1),
  '{"email_changed": false}', 'the log says the email stayed');

select is(pg_temp.resend(pg_temp.gym_id('Typo Gym'), 'right@example.com', pg_temp.resend_params(pg_temp.gym_id('Typo Gym'), t.email)),
  '{"status":"not_confirmed"}'::jsonb, 'a passkey for ' || t.what || ' resends nothing')
  from (values ('another email', 'other@example.com'), ('no new email', null)) t(what, email);
select is(pg_temp.resend(pg_temp.gym_id('Typo Gym'), 'right@example.com', pg_temp.resend_params(pg_temp.gym_id('Second Gym'), 'right@example.com')),
  '{"status":"not_confirmed"}'::jsonb, 'nor one for another gym');
select is(pg_temp.resend(pg_temp.gym_id('Typo Gym'), e), '{"status":"invalid_place"}'::jsonb, 'a bad email is refused')
  from (values (''), ('nobody'), (E'a@example.com\nb')) x(e);

select is(pg_temp.resend(pg_temp.gym_id('Typo Gym'), ' Right@Example.com ') ->> 'status', 'ok', 'corrected');
select is(pg_temp.invites_of(9), '[]'::jsonb, 'the old address sees nothing');
select is(pg_temp.accept_wrong(pg_temp.invite_id('Typo Gym')), '22023 invite_not_found', 'and cannot accept');
select is(pg_temp.invites_of(7) -> 0 ->> 'gym_name', 'Typo Gym', 'the new one sees it');
select is((select after_data::text from private.owner_audit where action = 'resend_invite' and result = 'ok' order by id desc limit 1),
  '{"email_changed": true}', 'the log says it changed');

select is(pg_temp.add('coach', 'Typo Coach', 'typo.coach@example.com') ->> 'status', 'ok', 'a coach with a typo');
select is(pg_temp.resend(pg_temp.gym_id('Typo Coach'), 'coach@example.com'), '{"status":"already_coach"}'::jsonb, 'not corrected to someone with a space');
select is(pg_temp.resend(pg_temp.gym_id('Typo Coach'), 'better.coach@example.com') ->> 'status', 'ok', 'corrected');
select is((select (cs.invited_email, m.invited_email)::text from public.coach_spaces cs join public.memberships m on m.gym_id = cs.gym_id
  where cs.gym_id = pg_temp.gym_id('Typo Coach')), '(better.coach@example.com,better.coach@example.com)', 'in both places');

select is(pg_temp.resend(gen_random_uuid()), '{"status":"gym_not_found"}'::jsonb, 'an unknown gym');
select is(pg_temp.resend(pg_temp.gym_id('Hand Gym')), '{"status":"gym_not_found"}'::jsonb, 'a deleted one');
select is(pg_temp.resend(pg_temp.gym_id('New Gym')), '{"status":"no_invite"}'::jsonb, 'one with an owner');

-- Decline.
select is(pg_temp.answer(7, pg_temp.invite_id('Typo Gym'), false), 'ok', 'an owner invite can be declined');
select is((select (status, invited_email is null)::text from public.memberships where gym_id = pg_temp.gym_id('Typo Gym')), '(ended,t)', 'it ends');
select is((select count(*)::int from public.gym_activity where gym_id = pg_temp.gym_id('Typo Gym')), 0, 'with no captain activity');
select is(pg_temp.resend(pg_temp.gym_id('Typo Gym')), '{"status":"no_invite"}'::jsonb, 'and there is nothing to resend');

-- A gym that got an owner by hand: its old invite can't make a second one.
select is(pg_temp.add('gym', 'Twice Gym', 'right@example.com') ->> 'status', 'ok', 'a gym is added');
insert into public.memberships (gym_id, person_id, role, status, display_name)
values (pg_temp.gym_id('Twice Gym'), 'f3000000-0000-4000-8000-000000000006', 'owner', 'active', 'Old Owner');
select is(pg_temp.invites_of(7), '[]'::jsonb, 'the invite is no longer offered');
select is(pg_temp.accept(7, (select id from public.memberships where gym_id = pg_temp.gym_id('Twice Gym') and status = 'pending'), '2030-02-01'),
  '22023 invite_not_found', 'nor accepted');
select is(pg_temp.resend(pg_temp.gym_id('Twice Gym')), '{"status":"no_invite"}'::jsonb, 'nor resent');

-- ---------------------------------------------------------------------------
-- 10. Captain invites work as before
-- ---------------------------------------------------------------------------
select is(pg_temp.as_user(6, $$ select public.invite_captain('f2000000-0000-4000-8000-000000000001', 'Cap', 'cap@example.com', array['members_view'], true, '{}'::uuid[]) $$),
  'ok', 'an owner invites a captain');
select is((pg_temp.invites_of(8) -> 0 ->> 'kind', pg_temp.invites_of(8) -> 0 -> 'terms')::text, '(captain,null)', 'a captain has no terms to accept');
create temp table cap as select id from public.memberships where invited_email = 'cap@example.com';
select is(pg_temp.accept(8, (select id from cap), '2030-02-01'), '22023 invite_not_found', 'the owner path does not take captains');
select is(pg_temp.answer(8, (select id from cap), true), 'ok', 'the captain accepts as before');
select is(pg_temp.accept(8, (select id from cap), '2030-02-01'), '22023 invite_not_found', 'and an active captain is no owner');

-- ---------------------------------------------------------------------------
-- 11. The email is never in the log
-- ---------------------------------------------------------------------------
select is((select count(*)::int from private.owner_audit a where to_jsonb(a)::text like '%@%'), 0, 'no row of the log holds an email');
select ok((select count(*) from private.owner_audit where action in ('add_place', 'resend_invite') and result = 'refused') > 20,
  'after many refusals of both');
select is((select broken_at from private.owner_audit_verify()), null::bigint, 'and the chain holds');

-- ---------------------------------------------------------------------------
-- 12. Twenty a day
-- ---------------------------------------------------------------------------
do $$ begin
  for i in (select count(*) from private.owner_audit where action = 'add_place' and result = 'ok') + 1 .. 19 loop
    perform private.owner_log('add_place', 'ok', 'f4000000-0000-4000-8000-000000000001', null, null);
  end loop;
end $$;
select is(pg_temp.add('gym', 'Twentieth', 'twenty@example.com') ->> 'status', 'ok', 'the twentieth of the day is added');
select is(pg_temp.add('gym', 'Twenty first', 'twentyone@example.com'), '{"status":"throttled"}'::jsonb, 'the next one waits');
select is(pg_temp.gym_id('Twenty first'), null::uuid, 'and was not created');

select * from finish();
rollback;
