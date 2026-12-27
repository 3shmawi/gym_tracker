-- Owner console, PR 2: what the Edge Function `owner_api` calls
-- (docs/designs/owner_console.md §4 and §14).
--
-- `owner_api` checks the passkey signature, the origin and the shape of a
-- request. Everything else is decided here, in one transaction with its audit
-- row. The public functions are for service_role only. Secrets arrive as
-- SHA-256. A refusal is returned, not raised, so that its audit row is kept.
-- Lock order, everywhere: the admin row first, then its sessions and passkeys,
-- then the audit log. Another order lets a flood of requests from a stolen
-- session kill the owner's recovery with a deadlock.
-- To undo: set the repository variable OWNER_API_ENABLED to anything but
-- "true" and deploy; or a new migration that drops the objects below.

-- ---------------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------------
alter table private.owner_challenges
  add column ip_hash bytea check (octet_length(ip_hash) = 32);
-- Refused actions so far: at 20 the session closes, so it can't fill the audit log.
alter table private.owner_sessions add column refusals int not null default 0;
create index owner_challenges_ip on private.owner_challenges (ip_hash, created_at);

-- Emails to the admin. `kind` picks a fixed text in `owner_api`; `data` holds
-- only what that text shows.
create table private.owner_outbox (
  id bigint generated always as identity primary key,
  admin_id uuid not null references private.owner_admins (id) on delete restrict,
  kind text not null check (kind in ('sign_in', 'passkey_added', 'passkey_revoked', 'code_created',
    'setup_started', 'recovery_started', 'passkeys_replaced', 'signed_out_everywhere', 'block_lifted',
    'counter_refused', 'many_failures', 'daily')),
  data jsonb not null default '{}' check (octet_length(data::text) <= 2048),
  created_at timestamptz not null default now(),
  attempts int not null default 0,
  next_try_at timestamptz not null default now(),
  sent_at timestamptz,
  last_error text check (last_error ~ '^[a-z0-9_]{1,40}$')
);
create index owner_outbox_waiting on private.owner_outbox (next_try_at) where sent_at is null;
alter table private.owner_outbox enable row level security;
revoke all on table private.owner_outbox from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Helpers
-- ---------------------------------------------------------------------------
-- Keyed, so the stored value can't be turned back into an address. One IPv6
-- network counts as one address.
create function private.owner_ip_hash(p_ip text)
returns bytea
language plpgsql
stable
set search_path = ''
as $$
declare
  v_ip text := left(coalesce(p_ip, 'unknown'), 64);
begin
  begin
    if family(v_ip::inet) = 6 then
      v_ip := network(set_masklen(v_ip::inet, 64))::text;
    end if;
  exception when others then null;
  end;
  return extensions.hmac(convert_to('owner-ip:' || v_ip, 'UTF8'), convert_to(private.invite_pepper(), 'UTF8'), 'sha256');
end;
$$;

create function private.owner_log(p_action text, p_result text, p_admin uuid, p_passkey uuid, p_ip_hash bytea, p_after jsonb default null)
returns void
language sql
set search_path = ''
as $$
  insert into private.owner_audit (action, result, admin_id, passkey_id, ip_hash, after_data)
  values (p_action, p_result, p_admin, p_passkey, p_ip_hash, p_after)
$$;

create function private.owner_alert(p_admin uuid, p_kind text, p_data jsonb default '{}')
returns void
language sql
set search_path = ''
as $$
  insert into private.owner_outbox (admin_id, kind, data) values (p_admin, p_kind, p_data)
$$;

-- Ten failures from one address in this hour and the one before. Never a total
-- over all addresses: a stranger must not be able to lock the owner out.
create function private.owner_throttled(p_kind text, p_ip_hash bytea)
returns boolean
language sql
stable
set search_path = ''
as $$
  select coalesce(sum(f.count), 0) >= 10 from private.owner_auth_failures f
   where f.ip_hash = p_ip_hash and f.kind = p_kind
     and f.hour >= date_trunc('hour', now(), 'UTC') - interval '1 hour'
$$;

create function private.owner_params_hash(p_params jsonb)
returns bytea
language sql
immutable
set search_path = ''
as $$ select sha256(convert_to(p_params::text, 'UTF8')) $$;

-- 0072 + the admin row is locked first (see "Lock order").
create or replace function private.owner_session_check(p_token_hash bytea, p_kind text, p_change boolean)
returns table (status text, session_id uuid, admin_id uuid, passkey_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_s private.owner_sessions;
  v_a private.owner_admins;
begin
  perform 1 from private.owner_admins a
   where a.id = (select s.admin_id from private.owner_sessions s where s.token_hash = p_token_hash)
     for no key update;
  select * into v_s from private.owner_sessions s
   where s.token_hash = p_token_hash and s.kind = p_kind and s.closed_at is null
     and case s.kind
           when 'full' then s.last_seen_at > now() - interval '15 minutes'
                        and s.created_at > now() - interval '8 hours'
           else s.created_at > now() - interval '30 minutes'
         end
     for update;
  if found then
    select * into v_a from private.owner_admins a where a.id = v_s.admin_id and a.active;
  end if;
  if v_a.id is null or (v_s.kind = 'full' and not exists (
      select 1 from private.owner_passkeys k
       where k.id = v_s.passkey_id and k.admin_id = v_a.id
         and k.activated_at is not null and k.revoked_at is null)) then
    return query select 'no_session'::text, null::uuid, null::uuid, null::uuid;
    return;
  end if;

  update private.owner_sessions s set last_seen_at = now() where s.id = v_s.id;

  return query select
    case
      when v_s.kind = 'enrol' then 'ok'
      when (select count(*) from private.owner_passkeys k
             where k.admin_id = v_a.id and k.activated_at is not null and k.revoked_at is null) < 2
        then 'second_passkey'
      -- Anything but a clear "read only" counts as a change.
      when p_change is distinct from false and v_a.changes_blocked_at is not null
           and (v_a.changes_blocked_until is null or v_a.changes_blocked_until > now())
        then 'blocked'
      else 'ok'
    end,
    v_s.id, v_a.id, v_s.passkey_id;
end;
$$;

-- 0072 capped the whole table, so a flood stopped all counting for a month.
-- Now 2,000 rows an hour. Past that, new addresses share one row of zeros: it
-- feeds the warning email and never throttles, as no address hashes to zeros.
create or replace function private.owner_auth_failure(p_kind text, p_ip_hash bytea)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_hour timestamptz := date_trunc('hour', now(), 'UTC');
  v_ip bytea := p_ip_hash;
begin
  update private.owner_auth_failures f set count = least(f.count, 999999) + 1
   where f.hour = v_hour and f.ip_hash = v_ip and f.kind = p_kind;
  if found then return; end if;
  if (select count(*) from private.owner_auth_failures f where f.hour = v_hour) >= 2000 then
    v_ip := decode(repeat('00', 32), 'hex');
  end if;
  insert into private.owner_auth_failures (hour, ip_hash, kind) values (v_hour, v_ip, p_kind)
  on conflict (hour, ip_hash, kind) do update set count = least(owner_auth_failures.count, 999999) + 1;
end;
$$;

-- A refused action inside a session: an audit row, and the session closes at 20.
create function private.owner_refused(p_session uuid, p_action text, p_admin uuid, p_passkey uuid, p_ip_hash bytea, p_after jsonb)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_n int;
begin
  update private.owner_sessions s set refusals = s.refusals + 1,
         closed_at = case when s.refusals >= 19 then coalesce(s.closed_at, now()) else s.closed_at end
   where s.id = p_session returning s.refusals into v_n;
  perform private.owner_log(p_action, 'refused', p_admin, p_passkey, p_ip_hash, p_after);
  if v_n = 20 then
    perform private.owner_log('session_closed', 'ok', p_admin, p_passkey, p_ip_hash, jsonb_build_object('why', 'refusals'));
  end if;
end;
$$;

-- Uses up a challenge. False when it is unknown, used, too old, or was made
-- for another purpose, session, action or parameters.
create function private.owner_use_challenge(p_hash bytea, p_purpose text, p_session uuid,
  p_action text default null, p_params jsonb default null)
returns boolean
language plpgsql
set search_path = ''
as $$
begin
  update private.owner_challenges c set used_at = now()
   where c.challenge_hash = p_hash and c.used_at is null and c.purpose = p_purpose
     and c.session_id is not distinct from p_session
     and c.action is not distinct from p_action
     and c.params_hash is not distinct from private.owner_params_hash(p_params)
     and c.created_at > now() - case p_purpose when 'enrol' then interval '5 minutes' else interval '2 minutes' end;
  return found;
end;
$$;

-- Records that a passkey was used. False when it is not an active passkey of
-- an active admin, or its counter did not move forward (a possible copy).
create function private.owner_use_passkey(p_credential bytea, p_count bigint, p_ip_hash bytea, out ok boolean, out passkey_id uuid, out admin_id uuid)
language plpgsql
set search_path = ''
as $$
declare
  v_k private.owner_passkeys;
begin
  ok := false;
  perform 1 from private.owner_admins a
   where a.id = (select k.admin_id from private.owner_passkeys k where k.credential_id = p_credential)
     for no key update;
  select k.* into v_k from private.owner_passkeys k
    join private.owner_admins a on a.id = k.admin_id and a.active
   where k.credential_id = p_credential and k.activated_at is not null and k.revoked_at is null
     for update of k;
  if not found then return; end if;
  passkey_id := v_k.id;
  admin_id := v_k.admin_id;
  if p_count is null or p_count < 0 or ((p_count > 0 or v_k.sign_count > 0) and p_count <= v_k.sign_count) then
    perform private.owner_log('passkey_counter', 'refused', admin_id, passkey_id, p_ip_hash);
    perform private.owner_alert(admin_id, 'counter_refused', jsonb_build_object('label', v_k.label));
    return;
  end if;
  update private.owner_passkeys k set sign_count = p_count, last_used_at = now() where k.id = v_k.id;
  ok := true;
end;
$$;

-- The start of every action that asks for the passkey again: an open session
-- that may change things, and a fresh confirmation of exactly this action.
-- A refusal inside a session is written to the audit log.
create function private.owner_confirmed(p_token_hash bytea, p_action text, p_params jsonb, p_challenge_hash bytea,
  p_credential bytea, p_count bigint, p_ip_hash bytea, out status text, out session_id uuid, out admin_id uuid, out passkey_id uuid)
language plpgsql
set search_path = ''
as $$
declare
  v_k record;
begin
  select c.status, c.session_id, c.admin_id, c.passkey_id into status, session_id, admin_id, passkey_id
    from private.owner_session_check(p_token_hash, 'full', true) c;
  if status = 'no_session' then
    perform private.owner_auth_failure('session', p_ip_hash);
    return;
  end if;
  if status = 'ok' then
    if not private.owner_use_challenge(p_challenge_hash, 'confirm', session_id, p_action, p_params) then
      status := 'not_confirmed';
    else
      select * into v_k from private.owner_use_passkey(p_credential, p_count, p_ip_hash);
      if v_k.ok is not true or v_k.admin_id is distinct from admin_id then
        status := 'not_confirmed';
      else
        passkey_id := v_k.passkey_id;
      end if;
    end if;
  end if;
  if status <> 'ok' then
    perform private.owner_refused(session_id, p_action, admin_id, passkey_id, p_ip_hash, p_params || jsonb_build_object('why', status));
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Run by hand in the Supabase SQL editor, by nobody else
-- ---------------------------------------------------------------------------
-- First setup and recovery: select private.owner_new_code('<your email>');
-- The code works once, for 15 minutes. Making a new one ends the old one.
create function private.owner_new_code(p_email text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email text := lower(btrim(p_email));
  v_admin uuid;
  v_code text := encode(extensions.gen_random_bytes(16), 'hex');
begin
  if v_email is null or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'write your email between the quotes';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('owner_new_code', 0));
  select a.id into v_admin from private.owner_admins a where a.email = v_email and a.active for no key update;
  if v_admin is null then
    -- One admin for now (spec: more than one is left for later).
    if exists (select 1 from private.owner_admins) then
      raise exception 'another email is already the admin';
    end if;
    insert into private.owner_admins (email) values (v_email) returning id into v_admin;
  end if;
  update private.owner_enrol_codes c set used_at = now() where c.admin_id = v_admin and c.used_at is null;
  insert into private.owner_enrol_codes (admin_id, code_hash) values (v_admin, sha256(convert_to(v_code, 'UTF8')));
  perform private.owner_log('code_created', 'ok', v_admin, null, null);
  perform private.owner_alert(v_admin, 'code_created');
  return regexp_replace(v_code, '(.{4})(?=.)', '\1-', 'g');
end;
$$;

-- Ends the change block of an abandoned recovery: select private.owner_lift_block();
create function private.owner_lift_block()
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid;
begin
  update private.owner_admins a set changes_blocked_at = null, changes_blocked_until = null
   where a.changes_blocked_at is not null returning a.id into v_admin;
  if v_admin is null then return 'nothing was blocked'; end if;
  perform private.owner_log('block_lifted', 'ok', v_admin, null, null);
  perform private.owner_alert(v_admin, 'block_lifted');
  return 'lifted';
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Sign-in
-- ---------------------------------------------------------------------------
create function public.owner_console_sign_in_challenge(p_challenge_hash bytea, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
begin
  -- Old ones go first, so a flood can't pile up.
  delete from private.owner_challenges c where c.id in (
    select o.id from private.owner_challenges o
     where o.purpose = 'sign_in' and o.created_at < now() - interval '10 minutes' limit 500);
  if private.owner_throttled('sign_in', v_ip)
     or (select count(*) from private.owner_challenges c
          where c.ip_hash = v_ip and c.purpose = 'sign_in' and c.created_at > now() - interval '10 minutes') >= 30 then
    return jsonb_build_object('status', 'throttled');
  end if;
  insert into private.owner_challenges (challenge_hash, purpose, ip_hash) values (p_challenge_hash, 'sign_in', v_ip);
  return jsonb_build_object('status', 'ok');
end;
$$;

-- The public key that `owner_api` checks a signature with. Active ones only.
create function public.owner_console_passkey(p_credential_id bytea)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object('public_key', encode(k.public_key, 'hex'))
    from private.owner_passkeys k join private.owner_admins a on a.id = k.admin_id and a.active
   where k.credential_id = p_credential_id and k.activated_at is not null and k.revoked_at is null
$$;

-- A signature or a code that `owner_api` itself refused. With the token of an
-- open session it is also a refused action of that session.
create function public.owner_console_failure(p_kind text, p_ip text, p_challenge_hash bytea default null, p_token_hash bytea default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
  v_c record;
begin
  if p_token_hash is not null then
    select * into v_c from private.owner_session_check(p_token_hash, 'full', false);
    if v_c.session_id is not null then
      perform private.owner_refused(v_c.session_id, 'confirmation', v_c.admin_id, v_c.passkey_id, v_ip, jsonb_build_object('why', 'signature'));
    end if;
  end if;
  if p_challenge_hash is not null then
    update private.owner_challenges c set used_at = now() where c.challenge_hash = p_challenge_hash and c.used_at is null;
  end if;
  perform private.owner_auth_failure(p_kind, v_ip);
end;
$$;

-- Asked before `owner_api` spends time on a signature inside a session: 'ok'
-- or 'no_session'. What the session may do, the action itself decides.
create function public.owner_console_session(p_token_hash bytea, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
begin
  select * into v_c from private.owner_session_check(p_token_hash,
    coalesce((select s.kind from private.owner_sessions s where s.token_hash = p_token_hash), 'full'), false);
  if v_c.status = 'no_session' then
    perform private.owner_auth_failure('session', private.owner_ip_hash(p_ip));
    return jsonb_build_object('status', 'no_session');
  end if;
  return jsonb_build_object('status', 'ok');
end;
$$;

-- Called only after `owner_api` checked the signature over this challenge.
create function public.owner_console_sign_in(p_challenge_hash bytea, p_credential_id bytea, p_sign_count bigint,
  p_backed_up boolean, p_token_hash bytea, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
  v_k record;
  v_label text;
begin
  if private.owner_throttled('sign_in', v_ip) then
    return jsonb_build_object('status', 'throttled');
  end if;
  if not private.owner_use_challenge(p_challenge_hash, 'sign_in', null) then
    perform private.owner_auth_failure('sign_in', v_ip);
    return jsonb_build_object('status', 'refused');
  end if;
  select * into v_k from private.owner_use_passkey(p_credential_id, p_sign_count, v_ip);
  if v_k.ok is not true then
    perform private.owner_auth_failure('sign_in', v_ip);
    return jsonb_build_object('status', 'refused');
  end if;
  update private.owner_passkeys k set backed_up = coalesce(p_backed_up, k.backed_up)
   where k.id = v_k.passkey_id returning k.label into v_label;
  insert into private.owner_sessions (token_hash, admin_id, kind, passkey_id, ip_hash)
  values (p_token_hash, v_k.admin_id, 'full', v_k.passkey_id, v_ip);
  perform private.owner_log('sign_in', 'ok', v_k.admin_id, v_k.passkey_id, v_ip);
  perform private.owner_alert(v_k.admin_id, 'sign_in', jsonb_build_object('label', v_label));
  return jsonb_build_object('status', 'ok');
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. First setup and recovery: a one-time code, then two new passkeys
-- ---------------------------------------------------------------------------
create function public.owner_console_redeem(p_code_hash bytea, p_token_hash bytea, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
  v_admin uuid;
  v_recovery boolean;
begin
  if private.owner_throttled('code', v_ip) then
    return jsonb_build_object('status', 'throttled');
  end if;
  perform 1 from private.owner_admins a
   where a.id = (select c.admin_id from private.owner_enrol_codes c where c.code_hash = p_code_hash)
     for no key update;
  update private.owner_enrol_codes c set used_at = now()
    from private.owner_admins a
   where c.code_hash = p_code_hash and c.used_at is null and c.created_at > now() - interval '15 minutes'
     and a.id = c.admin_id and a.active
  returning c.admin_id into v_admin;
  if v_admin is null then
    perform private.owner_auth_failure('code', v_ip);
    return jsonb_build_object('status', 'refused');
  end if;

  v_recovery := exists (select 1 from private.owner_passkeys k where k.admin_id = v_admin and k.activated_at is not null);
  -- Whatever an earlier, unfinished try left behind.
  update private.owner_passkeys k set revoked_at = now()
   where k.admin_id = v_admin and k.activated_at is null and k.revoked_at is null;
  update private.owner_sessions s set closed_at = now() where s.admin_id = v_admin and s.closed_at is null;
  -- A thief may hold an old passkey: nothing can be changed from here on.
  -- (The deletion PRs also cancel approved deletions and turn the switch off here.)
  if v_recovery then
    update private.owner_admins a set changes_blocked_at = now(), changes_blocked_until = null where a.id = v_admin;
  end if;
  insert into private.owner_sessions (token_hash, admin_id, kind, ip_hash) values (p_token_hash, v_admin, 'enrol', v_ip);
  perform private.owner_log(case when v_recovery then 'recovery_started' else 'setup_started' end, 'ok', v_admin, null, v_ip);
  perform private.owner_alert(v_admin, case when v_recovery then 'recovery_started' else 'setup_started' end);
  return jsonb_build_object('status', 'ok', 'recovery', v_recovery);
end;
$$;

-- A challenge for registering a passkey, from an enrolment session. `exclude`:
-- the ones just made, so the same device or account can't be used twice.
create function public.owner_console_enrol_challenge(p_token_hash bytea, p_challenge_hash bytea, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
begin
  select * into v_c from private.owner_session_check(p_token_hash, 'enrol', true);
  if v_c.status <> 'ok' then
    perform private.owner_auth_failure('session', private.owner_ip_hash(p_ip));
    return jsonb_build_object('status', v_c.status);
  end if;
  insert into private.owner_challenges (challenge_hash, purpose, session_id) values (p_challenge_hash, 'enrol', v_c.session_id);
  return jsonb_build_object('status', 'ok', 'exclude', (
    select coalesce(jsonb_agg(encode(k.credential_id, 'hex')), '[]') from private.owner_passkeys k
     where k.admin_id = v_c.admin_id and k.activated_at is null and k.revoked_at is null));
end;
$$;

-- The same from a normal session, for one more passkey: asks for a passkey first.
create function public.owner_console_add_passkey(p_token_hash bytea, p_confirm_hash bytea, p_credential_id bytea,
  p_sign_count bigint, p_challenge_hash bytea, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
begin
  select * into v_c from private.owner_confirmed(p_token_hash, 'add_passkey', '{}', p_confirm_hash,
    p_credential_id, p_sign_count, private.owner_ip_hash(p_ip));
  if v_c.status <> 'ok' then return jsonb_build_object('status', v_c.status); end if;
  insert into private.owner_challenges (challenge_hash, purpose, session_id) values (p_challenge_hash, 'enrol', v_c.session_id);
  return jsonb_build_object('status', 'ok', 'exclude', (
    select coalesce(jsonb_agg(encode(k.credential_id, 'hex')), '[]') from private.owner_passkeys k
     where k.admin_id = v_c.admin_id and k.revoked_at is null));
end;
$$;

-- Stores a new passkey, after `owner_api` checked the registration.
-- During an enrolment nothing changes until the second one: then, together,
-- the new ones start, the old ones end and every session closes.
create function public.owner_console_register(p_token_hash bytea, p_challenge_hash bytea, p_credential_id bytea,
  p_public_key bytea, p_sign_count bigint, p_transports text[], p_backed_up boolean, p_label text, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
  v_kind text;
  v_c record;
  v_id uuid;
  v_new int;
  v_recovery boolean;
begin
  select s.kind into v_kind from private.owner_sessions s where s.token_hash = p_token_hash;
  select * into v_c from private.owner_session_check(p_token_hash, coalesce(v_kind, 'full'), true);
  if v_c.status = 'no_session' then
    perform private.owner_auth_failure('session', v_ip);
    return jsonb_build_object('status', 'no_session');
  end if;
  -- The check holds the admin row, so two registrations can't both be "the second".
  if v_c.status = 'ok' and not private.owner_use_challenge(p_challenge_hash, 'enrol', v_c.session_id) then
    v_c.status := 'not_confirmed';
  end if;
  if v_c.status = 'ok' and exists (select 1 from private.owner_passkeys k where k.credential_id = p_credential_id) then
    v_c.status := 'same_passkey';
  end if;
  if v_c.status = 'ok' and (select count(*) from private.owner_passkeys k
      where k.admin_id = v_c.admin_id and k.activated_at is not null and k.revoked_at is null) >= 10 and v_kind = 'full' then
    v_c.status := 'too_many';
  end if;
  if v_c.status <> 'ok' then
    perform private.owner_refused(v_c.session_id, 'passkey_added', v_c.admin_id, v_c.passkey_id, v_ip, jsonb_build_object('why', v_c.status));
    return jsonb_build_object('status', v_c.status);
  end if;

  insert into private.owner_passkeys (admin_id, credential_id, public_key, sign_count, transports, backed_up, label, activated_at)
  values (v_c.admin_id, p_credential_id, p_public_key, p_sign_count, coalesce(p_transports, '{}'), coalesce(p_backed_up, false),
    btrim(p_label), case when v_kind = 'full' then now() end)
  returning id into v_id;
  perform private.owner_log('passkey_added', 'ok', v_c.admin_id, v_id, v_ip, jsonb_build_object('label', btrim(p_label), 'during', v_kind));

  if v_kind = 'full' then
    perform private.owner_alert(v_c.admin_id, 'passkey_added', jsonb_build_object('label', btrim(p_label)));
    return jsonb_build_object('status', 'ok', 'done', true);
  end if;

  select count(*) into v_new from private.owner_passkeys k
   where k.admin_id = v_c.admin_id and k.activated_at is null and k.revoked_at is null;
  if v_new < 2 then
    return jsonb_build_object('status', 'ok', 'done', false);
  end if;

  v_recovery := exists (select 1 from private.owner_passkeys k where k.admin_id = v_c.admin_id and k.activated_at is not null);
  update private.owner_passkeys k set revoked_at = now()
   where k.admin_id = v_c.admin_id and k.activated_at is not null and k.revoked_at is null;
  update private.owner_passkeys k set activated_at = now()
   where k.admin_id = v_c.admin_id and k.activated_at is null and k.revoked_at is null;
  update private.owner_sessions s set closed_at = now() where s.admin_id = v_c.admin_id and s.closed_at is null;
  if v_recovery then
    update private.owner_admins a set changes_blocked_at = coalesce(a.changes_blocked_at, now()),
           changes_blocked_until = now() + interval '24 hours' where a.id = v_c.admin_id;
  end if;
  perform private.owner_log('passkeys_replaced', 'ok', v_c.admin_id, null, v_ip, jsonb_build_object('recovery', v_recovery));
  perform private.owner_alert(v_c.admin_id, 'passkeys_replaced', jsonb_build_object('recovery', v_recovery));
  return jsonb_build_object('status', 'ok', 'done', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. Inside a session
-- ---------------------------------------------------------------------------
-- A confirmation for one action with exactly these parameters.
create function public.owner_console_confirm_challenge(p_token_hash bytea, p_challenge_hash bytea, p_action text, p_params jsonb, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
  v_c record;
begin
  select * into v_c from private.owner_session_check(p_token_hash, 'full', true);
  if v_c.status = 'no_session' then
    perform private.owner_auth_failure('session', v_ip);
  elsif v_c.status <> 'ok' then
    perform private.owner_refused(v_c.session_id, p_action, v_c.admin_id, v_c.passkey_id, v_ip, p_params || jsonb_build_object('why', v_c.status));
  end if;
  if v_c.status <> 'ok' then return jsonb_build_object('status', v_c.status); end if;
  insert into private.owner_challenges (challenge_hash, purpose, session_id, action, params_hash)
  values (p_challenge_hash, 'confirm', v_c.session_id, p_action, private.owner_params_hash(p_params));
  return jsonb_build_object('status', 'ok', 'allow', (
    select jsonb_agg(jsonb_build_object('id', encode(k.credential_id, 'hex'), 'transports', to_jsonb(k.transports)))
      from private.owner_passkeys k
     where k.admin_id = v_c.admin_id and k.activated_at is not null and k.revoked_at is null));
end;
$$;

create function public.owner_console_revoke_passkey(p_token_hash bytea, p_passkey_id uuid, p_confirm_hash bytea,
  p_credential_id bytea, p_sign_count bigint, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
  v_params jsonb := jsonb_build_object('passkey_id', p_passkey_id);
  v_c record;
  v_label text;
  v_why text;
begin
  select * into v_c from private.owner_confirmed(p_token_hash, 'revoke_passkey', v_params, p_confirm_hash,
    p_credential_id, p_sign_count, v_ip);
  if v_c.status <> 'ok' then return jsonb_build_object('status', v_c.status); end if;
  select k.label into v_label from private.owner_passkeys k
   where k.id = p_passkey_id and k.admin_id = v_c.admin_id and k.activated_at is not null and k.revoked_at is null;
  if v_label is null then
    v_why := 'not_found';
  elsif (select count(*) from private.owner_passkeys k
          where k.admin_id = v_c.admin_id and k.activated_at is not null and k.revoked_at is null) <= 2 then
    v_why := 'last_two';
  end if;
  if v_why is not null then
    perform private.owner_refused(v_c.session_id, 'revoke_passkey', v_c.admin_id, v_c.passkey_id, v_ip, v_params || jsonb_build_object('why', v_why));
    return jsonb_build_object('status', v_why);
  end if;
  update private.owner_passkeys k set revoked_at = now() where k.id = p_passkey_id;
  update private.owner_sessions s set closed_at = now() where s.passkey_id = p_passkey_id and s.closed_at is null;
  perform private.owner_log('revoke_passkey', 'ok', v_c.admin_id, v_c.passkey_id, v_ip, v_params || jsonb_build_object('label', v_label));
  perform private.owner_alert(v_c.admin_id, 'passkey_revoked', jsonb_build_object('label', v_label));
  return jsonb_build_object('status', 'ok');
end;
$$;

create function public.owner_console_sign_out_everywhere(p_token_hash bytea, p_confirm_hash bytea, p_credential_id bytea,
  p_sign_count bigint, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
  v_c record;
  v_n int;
begin
  select * into v_c from private.owner_confirmed(p_token_hash, 'sign_out_everywhere', '{}', p_confirm_hash,
    p_credential_id, p_sign_count, v_ip);
  if v_c.status <> 'ok' then return jsonb_build_object('status', v_c.status); end if;
  update private.owner_sessions s set closed_at = now() where s.admin_id = v_c.admin_id and s.closed_at is null;
  get diagnostics v_n = row_count;
  perform private.owner_log('sign_out_everywhere', 'ok', v_c.admin_id, v_c.passkey_id, v_ip, jsonb_build_object('sessions', v_n));
  perform private.owner_alert(v_c.admin_id, 'signed_out_everywhere');
  return jsonb_build_object('status', 'ok');
end;
$$;

-- This session only; works for both kinds and during a recovery.
create function public.owner_console_sign_out(p_token_hash bytea, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_s private.owner_sessions;
begin
  perform 1 from private.owner_admins a
   where a.id = (select s.admin_id from private.owner_sessions s where s.token_hash = p_token_hash)
     for no key update;
  update private.owner_sessions s set closed_at = now()
   where s.token_hash = p_token_hash and s.closed_at is null returning s.* into v_s;
  if v_s.id is not null then
    perform private.owner_log('sign_out', 'ok', v_s.admin_id, v_s.passkey_id, private.owner_ip_hash(p_ip));
  end if;
  return jsonb_build_object('status', 'ok');
end;
$$;

-- The Security screen. Reading only: it also works during a recovery.
create function public.owner_console_security(p_token_hash bytea, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
begin
  select * into v_c from private.owner_session_check(p_token_hash, 'full', false);
  if v_c.status <> 'ok' then
    if v_c.status = 'no_session' then
      perform private.owner_auth_failure('session', private.owner_ip_hash(p_ip));
    end if;
    return jsonb_build_object('status', v_c.status);
  end if;
  return jsonb_build_object(
    'status', 'ok',
    'passkeys', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'label', k.label, 'synced', k.backed_up,
        'created_at', k.created_at, 'last_used_at', k.last_used_at, 'current', k.id = v_c.passkey_id) order by k.created_at, k.id), '[]')
      from private.owner_passkeys k where k.admin_id = v_c.admin_id and k.activated_at is not null and k.revoked_at is null),
    'sessions', (select coalesce(jsonb_agg(jsonb_build_object('passkey', k.label, 'created_at', s.created_at,
        'last_seen_at', s.last_seen_at, 'current', s.id = v_c.session_id) order by s.created_at desc), '[]')
      from private.owner_sessions s join private.owner_passkeys k on k.id = s.passkey_id
     where s.admin_id = v_c.admin_id and s.closed_at is null
       and s.last_seen_at > now() - interval '15 minutes' and s.created_at > now() - interval '8 hours'),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'at', l.at, 'action', l.action, 'result', l.result) order by l.id desc), '[]')
      from (select * from private.owner_audit order by id desc limit 20) l),
    'blocked', (select a.changes_blocked_at is not null and (a.changes_blocked_until is null or a.changes_blocked_until > now())
      from private.owner_admins a where a.id = v_c.admin_id),
    'blocked_until', (select a.changes_blocked_until from private.owner_admins a where a.id = v_c.admin_id),
    'alerts_failing', (select count(*) from private.owner_outbox o where o.sent_at is null
      -- Also when no key is set: then nothing is ever tried.
      and (o.attempts >= 2 or o.created_at < now() - interval '15 minutes')));
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. The emails
-- ---------------------------------------------------------------------------
-- Once a day: the audit hash, so a copy lives outside the database (§4.5).
-- Once a day at most: a warning when very many sign-ins fail.
create function public.owner_console_mail_prepare()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid;
  v_v record;
  v_failures bigint;
begin
  perform pg_advisory_xact_lock(hashtextextended('owner_mail_prepare', 0));
  -- Nothing to say before the first passkeys exist.
  select a.id into v_admin from private.owner_admins a where a.active
     and exists (select 1 from private.owner_passkeys k where k.admin_id = a.id and k.activated_at is not null) limit 1;
  if v_admin is null then return; end if;
  select coalesce(sum(f.count), 0) into v_failures from private.owner_auth_failures f
   where f.kind <> 'session' and f.hour > now() - interval '25 hours';
  if not exists (select 1 from private.owner_outbox o where o.kind = 'daily'
      and o.created_at >= date_trunc('day', now(), 'UTC')) then
    select * into v_v from private.owner_audit_verify();
    perform private.owner_alert(v_admin, 'daily', jsonb_build_object('last_id', v_v.last_id,
      'last_hash', encode(v_v.last_hash, 'hex'), 'broken_at', v_v.broken_at, 'failures', v_failures));
  end if;
  if v_failures >= 200 and not exists (select 1 from private.owner_outbox o where o.kind = 'many_failures'
      and o.created_at > now() - interval '24 hours') then
    perform private.owner_alert(v_admin, 'many_failures', jsonb_build_object('failures', v_failures));
  end if;
end;
$$;

-- Takes the emails that are due. The next try is set before sending (5, 10,
-- 20 minutes ... at most a day), so a crash can't send the same one in a loop.
create function public.owner_console_mail_claim()
returns table (id bigint, email text, kind text, data jsonb, created_at timestamptz)
language sql
security definer
set search_path = ''
as $$
  with due as materialized (
    select o.id from private.owner_outbox o
     where o.sent_at is null and o.next_try_at <= now() and o.attempts < 12
     order by o.id limit 10 for update skip locked
  ), taken as (
    update private.owner_outbox o set attempts = o.attempts + 1,
           next_try_at = now() + least(interval '5 minutes' * power(2, o.attempts), interval '1 day')
      from due where o.id = due.id
    returning o.id, o.admin_id, o.kind, o.data, o.created_at
  )
  select t.id, a.email, t.kind, t.data, t.created_at from taken t join private.owner_admins a on a.id = t.admin_id order by t.id
$$;

create function public.owner_console_mail_done(p_id bigint, p_error text)
returns void
language sql
security definer
set search_path = ''
as $$
  update private.owner_outbox o set sent_at = case when p_error is null then now() end, last_error = p_error
   where o.id = p_id and o.sent_at is null
$$;

-- ---------------------------------------------------------------------------
-- 8. Clean-up and grants
-- ---------------------------------------------------------------------------
-- 0072 + emails after 90 days; failures now go after 2 days (up to 2,000 rows an hour).
create or replace function private.purge_owner_auth()
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_total int := 0;
  v_n int;
begin
  delete from private.owner_challenges where created_at < now() - interval '1 day';
  get diagnostics v_n = row_count; v_total := v_total + v_n;
  delete from private.owner_sessions where created_at < now() - interval '30 days';
  get diagnostics v_n = row_count; v_total := v_total + v_n;
  delete from private.owner_enrol_codes where created_at < now() - interval '30 days';
  get diagnostics v_n = row_count; v_total := v_total + v_n;
  delete from private.owner_auth_failures where hour < now() - interval '2 days';
  get diagnostics v_n = row_count; v_total := v_total + v_n;
  delete from private.owner_outbox where created_at < now() - interval '90 days';
  get diagnostics v_n = row_count; v_total := v_total + v_n;
  return v_total;
end;
$$;

revoke all on function private.owner_ip_hash(text) from public, anon, authenticated, service_role;
revoke all on function private.owner_session_check(bytea, text, boolean) from public, anon, authenticated, service_role;
revoke all on function private.owner_auth_failure(text, bytea) from public, anon, authenticated, service_role;
revoke all on function private.owner_refused(uuid, text, uuid, uuid, bytea, jsonb) from public, anon, authenticated, service_role;
revoke all on function private.owner_log(text, text, uuid, uuid, bytea, jsonb) from public, anon, authenticated, service_role;
revoke all on function private.owner_alert(uuid, text, jsonb) from public, anon, authenticated, service_role;
revoke all on function private.owner_throttled(text, bytea) from public, anon, authenticated, service_role;
revoke all on function private.owner_params_hash(jsonb) from public, anon, authenticated, service_role;
revoke all on function private.owner_use_challenge(bytea, text, uuid, text, jsonb) from public, anon, authenticated, service_role;
revoke all on function private.owner_use_passkey(bytea, bigint, bytea) from public, anon, authenticated, service_role;
revoke all on function private.owner_confirmed(bytea, text, jsonb, bytea, bytea, bigint, bytea) from public, anon, authenticated, service_role;
revoke all on function private.owner_new_code(text) from public, anon, authenticated, service_role;
revoke all on function private.owner_lift_block() from public, anon, authenticated, service_role;
revoke all on function private.purge_owner_auth() from public, anon, authenticated, service_role;

revoke all on function public.owner_console_sign_in_challenge(bytea, text) from public, anon, authenticated;
revoke all on function public.owner_console_passkey(bytea) from public, anon, authenticated;
revoke all on function public.owner_console_failure(text, text, bytea, bytea) from public, anon, authenticated;
revoke all on function public.owner_console_session(bytea, text) from public, anon, authenticated;
revoke all on function public.owner_console_sign_in(bytea, bytea, bigint, boolean, bytea, text) from public, anon, authenticated;
revoke all on function public.owner_console_redeem(bytea, bytea, text) from public, anon, authenticated;
revoke all on function public.owner_console_enrol_challenge(bytea, bytea, text) from public, anon, authenticated;
revoke all on function public.owner_console_add_passkey(bytea, bytea, bytea, bigint, bytea, text) from public, anon, authenticated;
revoke all on function public.owner_console_register(bytea, bytea, bytea, bytea, bigint, text[], boolean, text, text) from public, anon, authenticated;
revoke all on function public.owner_console_confirm_challenge(bytea, bytea, text, jsonb, text) from public, anon, authenticated;
revoke all on function public.owner_console_revoke_passkey(bytea, uuid, bytea, bytea, bigint, text) from public, anon, authenticated;
revoke all on function public.owner_console_sign_out_everywhere(bytea, bytea, bytea, bigint, text) from public, anon, authenticated;
revoke all on function public.owner_console_sign_out(bytea, text) from public, anon, authenticated;
revoke all on function public.owner_console_security(bytea, text) from public, anon, authenticated;
revoke all on function public.owner_console_mail_prepare() from public, anon, authenticated;
revoke all on function public.owner_console_mail_claim() from public, anon, authenticated;
revoke all on function public.owner_console_mail_done(bigint, text) from public, anon, authenticated;

grant execute on function public.owner_console_sign_in_challenge(bytea, text) to service_role;
grant execute on function public.owner_console_passkey(bytea) to service_role;
grant execute on function public.owner_console_failure(text, text, bytea, bytea) to service_role;
grant execute on function public.owner_console_session(bytea, text) to service_role;
grant execute on function public.owner_console_sign_in(bytea, bytea, bigint, boolean, bytea, text) to service_role;
grant execute on function public.owner_console_redeem(bytea, bytea, text) to service_role;
grant execute on function public.owner_console_enrol_challenge(bytea, bytea, text) to service_role;
grant execute on function public.owner_console_add_passkey(bytea, bytea, bytea, bigint, bytea, text) to service_role;
grant execute on function public.owner_console_register(bytea, bytea, bytea, bytea, bigint, text[], boolean, text, text) to service_role;
grant execute on function public.owner_console_confirm_challenge(bytea, bytea, text, jsonb, text) to service_role;
grant execute on function public.owner_console_revoke_passkey(bytea, uuid, bytea, bytea, bigint, text) to service_role;
grant execute on function public.owner_console_sign_out_everywhere(bytea, bytea, bytea, bigint, text) to service_role;
grant execute on function public.owner_console_sign_out(bytea, text) to service_role;
grant execute on function public.owner_console_security(bytea, text) to service_role;
grant execute on function public.owner_console_mail_prepare() to service_role;
grant execute on function public.owner_console_mail_claim() to service_role;
grant execute on function public.owner_console_mail_done(bigint, text) to service_role;
