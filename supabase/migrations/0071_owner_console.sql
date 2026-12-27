-- Owner console, PR 1: sign-in tables and the audit log
-- (docs/designs/owner_console.md §4 and §14).
--
-- Nothing calls these yet: there is no route, no screen and no admin row.
-- Everything is in `private`, with RLS on, no policy and no grant to any API
-- role, service_role included. PR 2 adds the functions that `owner_api` calls.
-- To undo: a new migration that drops the objects below and puts back
-- `schedule_maintenance()` from 0064.

-- ---------------------------------------------------------------------------
-- 1. Who may enter
-- ---------------------------------------------------------------------------
-- Not linked to auth.users: no Azm account can become an admin.
create table private.owner_admins (
  id uuid primary key default gen_random_uuid(),
  email text not null check (char_length(email) between 3 and 254 and email = lower(email)),
  active boolean not null default true,
  -- Set when a recovery code is redeemed: no session may change anything.
  -- `until` stays empty until two new passkeys replaced the old ones.
  changes_blocked_at timestamptz,
  changes_blocked_until timestamptz,
  created_at timestamptz not null default now(),
  check (changes_blocked_until is null or changes_blocked_at is not null)
);
create unique index owner_admins_email on private.owner_admins (email);

create table private.owner_passkeys (
  id uuid primary key default gen_random_uuid(),
  admin_id uuid not null references private.owner_admins (id) on delete restrict,
  credential_id bytea not null unique check (octet_length(credential_id) between 16 and 1023),
  public_key bytea not null check (octet_length(public_key) between 32 and 2048),
  sign_count bigint not null default 0 check (sign_count >= 0),
  transports text[] not null default '{}' check (cardinality(transports) <= 10),
  -- True for a passkey that syncs between devices of one account.
  backed_up boolean not null default false,
  label text not null check (char_length(btrim(label)) between 1 and 60),
  created_at timestamptz not null default now(),
  -- Empty while a recovery waits for the second new passkey.
  activated_at timestamptz,
  last_used_at timestamptz,
  revoked_at timestamptz
);
create index owner_passkeys_admin on private.owner_passkeys (admin_id);

-- ---------------------------------------------------------------------------
-- 2. Sessions, challenges, one-time codes: only hashes of the secrets
-- ---------------------------------------------------------------------------
create table private.owner_sessions (
  id uuid primary key default gen_random_uuid(),
  token_hash bytea not null unique check (octet_length(token_hash) = 32),
  admin_id uuid not null references private.owner_admins (id) on delete restrict,
  -- 'enrol' comes from a one-time code and may only register passkeys.
  kind text not null check (kind in ('full', 'enrol')),
  passkey_id uuid references private.owner_passkeys (id) on delete restrict,
  ip_hash bytea check (octet_length(ip_hash) = 32),
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  closed_at timestamptz,
  check ((kind = 'full') = (passkey_id is not null))
);
create index owner_sessions_admin on private.owner_sessions (admin_id);

create table private.owner_challenges (
  id uuid primary key default gen_random_uuid(),
  challenge_hash bytea not null unique check (octet_length(challenge_hash) = 32),
  purpose text not null check (purpose in ('sign_in', 'enrol', 'confirm')),
  session_id uuid references private.owner_sessions (id) on delete cascade,
  -- A confirmation is good for one action with exactly these parameters.
  action text check (action ~ '^[a-z][a-z0-9_]{0,59}$'),
  params_hash bytea check (octet_length(params_hash) = 32),
  created_at timestamptz not null default now(),
  used_at timestamptz,
  check ((purpose = 'sign_in') = (session_id is null)),
  check ((purpose = 'confirm') = (action is not null and params_hash is not null)),
  check ((action is null) = (params_hash is null))
);

create table private.owner_enrol_codes (
  id uuid primary key default gen_random_uuid(),
  admin_id uuid not null references private.owner_admins (id) on delete restrict,
  code_hash bytea not null unique check (octet_length(code_hash) = 32),
  created_at timestamptz not null default now(),
  used_at timestamptz
);

-- Failures without a session. One row per address, kind and hour, and a cap,
-- so a stranger can't fill the database.
create table private.owner_auth_failures (
  hour timestamptz not null,
  ip_hash bytea not null check (octet_length(ip_hash) = 32),
  kind text not null check (kind in ('sign_in', 'code', 'session')),
  count int not null default 1 check (count > 0),
  primary key (hour, ip_hash, kind)
);

-- ---------------------------------------------------------------------------
-- 3. The audit log: rows are added, never changed
-- ---------------------------------------------------------------------------
-- No foreign keys on purpose: a row outlives the gym, admin or passkey it names.
create table private.owner_audit (
  id bigint primary key,
  at timestamptz not null,
  admin_id uuid,
  passkey_id uuid,
  action text not null check (action ~ '^[a-z][a-z0-9_]{0,59}$'),
  result text not null check (result in ('ok', 'refused', 'failed')),
  gym_id uuid,
  gym_name text check (char_length(gym_name) <= 200),
  before_data jsonb check (octet_length(before_data::text) <= 8192),
  after_data jsonb check (octet_length(after_data::text) <= 8192),
  reason text check (char_length(reason) <= 500),
  ip_hash bytea check (octet_length(ip_hash) = 32),
  -- Unique: two rows can never follow the same one.
  prev_hash bytea not null unique check (octet_length(prev_hash) = 32),
  hash bytea not null unique check (octet_length(hash) = 32)
);
create index owner_audit_gym on private.owner_audit (gym_id, id desc);

-- The time is written in UTC, so the hash doesn't depend on the session's zone.
create function private.owner_audit_hash(r private.owner_audit)
returns bytea
language sql
stable
set search_path = ''
as $$
  select sha256(r.prev_hash || convert_to(jsonb_build_object(
    'id', r.id,
    'at', to_char(r.at at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US'),
    'admin_id', r.admin_id, 'passkey_id', r.passkey_id,
    'action', r.action, 'result', r.result,
    'gym_id', r.gym_id, 'gym_name', r.gym_name,
    'before', r.before_data, 'after', r.after_data,
    'reason', r.reason, 'ip_hash', encode(r.ip_hash, 'hex')
  )::text, 'UTF8'))
$$;

-- Number, time and hashes are always set here, whatever the insert says. The
-- lock makes writers wait for each other; the number has no gaps.
create function private.owner_audit_chain()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_id bigint;
  v_hash bytea;
begin
  perform pg_advisory_xact_lock(hashtextextended('owner_audit', 0));
  select a.id, a.hash into v_id, v_hash
    from private.owner_audit a order by a.id desc limit 1;
  new.id := coalesce(v_id, 0) + 1;
  new.at := clock_timestamp();
  new.prev_hash := coalesce(v_hash, decode(repeat('00', 32), 'hex'));
  new.hash := private.owner_audit_hash(new);
  return new;
end;
$$;

create function private.owner_audit_refuse()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'owner_audit is append only' using errcode = '42501';
end;
$$;

create trigger owner_audit_chain before insert on private.owner_audit
  for each row execute function private.owner_audit_chain();
create trigger owner_audit_no_change before update or delete on private.owner_audit
  for each row execute function private.owner_audit_refuse();
create trigger owner_audit_no_truncate before truncate on private.owner_audit
  for each statement execute function private.owner_audit_refuse();

-- `broken_at` is the first row that doesn't fit (empty = the chain is whole).
-- Rows cut from the end leave a whole chain: compare `last_id` and `last_hash`
-- with the daily email (PR 2).
create function private.owner_audit_verify()
returns table (broken_at bigint, last_id bigint, last_hash bytea)
language sql
stable
set search_path = ''
as $$
  with rows as (
    select a.id, a.hash, a.prev_hash, private.owner_audit_hash(a) as expected,
           lag(a.id, 1, 0::bigint) over w as before_id,
           lag(a.hash, 1, decode(repeat('00', 32), 'hex')) over w as before_hash
      from private.owner_audit a
    window w as (order by a.id)
  )
  select
    (select min(r.id) from rows r
      where r.hash <> r.expected or r.prev_hash <> r.before_hash or r.id <> r.before_id + 1),
    (select max(r.id) from rows r),
    (select r.hash from rows r order by r.id desc limit 1)
$$;

-- ---------------------------------------------------------------------------
-- 4. The session check every owner function starts with
-- ---------------------------------------------------------------------------
-- status: 'ok'
--         'no_session'      unknown, closed, idle or too old; inactive admin;
--                           revoked passkey; wrong kind
--         'second_passkey'  fewer than two active passkeys
--         'blocked'         a change during a recovery
-- Limits: idle 15 minutes and 8 hours in all; an enrolment 30 minutes.
create function private.owner_session_check(p_token_hash bytea, p_kind text, p_change boolean)
returns table (status text, session_id uuid, admin_id uuid, passkey_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_s private.owner_sessions;
  v_a private.owner_admins;
begin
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

-- ---------------------------------------------------------------------------
-- 5. Failures without a session, and the clean-up
-- ---------------------------------------------------------------------------
-- At the cap, known addresses still count and new ones are not stored.
create function private.owner_auth_failure(p_kind text, p_ip_hash bytea)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_hour timestamptz := date_trunc('hour', now(), 'UTC');
begin
  update private.owner_auth_failures f set count = f.count + 1
   where f.hour = v_hour and f.ip_hash = p_ip_hash and f.kind = p_kind and f.count < 1000000;
  if found or (select count(*) from private.owner_auth_failures) >= 20000 then
    return;
  end if;
  insert into private.owner_auth_failures (hour, ip_hash, kind) values (v_hour, p_ip_hash, p_kind)
  on conflict (hour, ip_hash, kind) do update set count = owner_auth_failures.count + 1;
end;
$$;

-- The audit log is not here: it is kept.
create function private.purge_owner_auth()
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
  delete from private.owner_auth_failures where hour < now() - interval '30 days';
  get diagnostics v_n = row_count; v_total := v_total + v_n;
  return v_total;
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. Closed to every API role
-- ---------------------------------------------------------------------------
alter table private.owner_admins enable row level security;
alter table private.owner_passkeys enable row level security;
alter table private.owner_sessions enable row level security;
alter table private.owner_challenges enable row level security;
alter table private.owner_enrol_codes enable row level security;
alter table private.owner_auth_failures enable row level security;
alter table private.owner_audit enable row level security;

revoke all on table private.owner_admins, private.owner_passkeys, private.owner_sessions,
  private.owner_challenges, private.owner_enrol_codes, private.owner_auth_failures,
  private.owner_audit from public, anon, authenticated, service_role;

revoke all on function private.owner_audit_hash(private.owner_audit) from public, anon, authenticated, service_role;
revoke all on function private.owner_audit_chain() from public, anon, authenticated, service_role;
revoke all on function private.owner_audit_refuse() from public, anon, authenticated, service_role;
revoke all on function private.owner_audit_verify() from public, anon, authenticated, service_role;
revoke all on function private.owner_session_check(bytea, text, boolean) from public, anon, authenticated, service_role;
revoke all on function private.owner_auth_failure(text, bytea) from public, anon, authenticated, service_role;
revoke all on function private.purge_owner_auth() from public, anon, authenticated, service_role;

-- 0064 jobs + the owner sign-in clean-up. The deploy workflow runs
-- `select public.schedule_maintenance();` after `db push`.
create or replace function public.schedule_maintenance()
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    return 'pg_cron is not enabled: nothing scheduled';
  end if;
  perform cron.schedule('purge-invite-attempts', '17 3 * * *', 'select public.purge_invite_attempts()');
  perform cron.schedule('wipe-demo-data', '43 2 * * *', 'select public.wipe_demo_data()');
  perform cron.schedule('purge-gym-activity', '29 3 * * *', 'select public.purge_gym_activity()');
  perform cron.schedule('desk-silent-check', '17 * * * *', 'select private.desk_silent_check()');
  perform cron.schedule('desk-purge', '41 3 * * *', 'select private.desk_purge()');
  perform cron.schedule('purge-coach-requests', '53 3 * * *', 'select public.purge_coach_requests()');
  perform cron.schedule('purge-body-tombstones', '59 3 * * *', 'select private.purge_body_tombstones()');
  perform cron.schedule('coach-checkins-alert', '23 * * * *', 'select private.coach_checkins_alert_run()');
  perform cron.schedule('purge-coach-threads', '7 4 * * *', 'select private.purge_coach_threads()');
  perform cron.schedule('purge-guide-usage', '13 4 * * *', 'select private.purge_guide_usage()');
  perform cron.schedule('purge-gym-picture-uploads', '31 4 * * *', 'select private.purge_gym_picture_uploads()');
  perform cron.schedule('purge-owner-auth', '37 4 * * *', 'select private.purge_owner_auth()');
  return 'scheduled';
end;
$$;

revoke all on function public.schedule_maintenance() from public, anon, authenticated, service_role;
