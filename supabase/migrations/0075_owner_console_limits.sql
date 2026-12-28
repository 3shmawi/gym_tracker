-- Owner console: three limits from the security review of 2026-12-28
-- (docs/features/owner_console.md "Security review"). None of them was a way in.
--   1. A flood of sign-in challenges made each one scan the whole table.
--   2. A passkey could fill the audit log and the mailbox by signing in again
--      and again: the cap of 20 refusals counted one session only.
--   3. Audit rows cut from the end were seen only by comparing emails by hand.
-- The functions are those of 0072 and 0073 with only the marked parts changed;
-- `create or replace` keeps their grants.

-- 1. ------------------------------------------------------------------------
create index owner_challenges_sign_in_age on private.owner_challenges (created_at) where purpose = 'sign_in';

create or replace function public.owner_console_sign_in_challenge(p_challenge_hash bytea, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
begin
  -- Old ones go first, so a flood can't pile up.
  with old as materialized (
    select o.id from private.owner_challenges o
     where o.purpose = 'sign_in' and o.created_at < now() - interval '10 minutes' limit 500
       for update skip locked)
  delete from private.owner_challenges c using old where c.id = old.id;
  if private.owner_throttled('sign_in', v_ip)
     or (select count(*) from private.owner_challenges c
          where c.ip_hash = v_ip and c.purpose = 'sign_in' and c.created_at > now() - interval '10 minutes') >= 30 then
    return jsonb_build_object('status', 'throttled');
  end if;
  insert into private.owner_challenges (challenge_hash, purpose, ip_hash) values (p_challenge_hash, 'sign_in', v_ip);
  return jsonb_build_object('status', 'ok');
end;
$$;

-- 2. ------------------------------------------------------------------------
create or replace function private.owner_refused(p_session uuid, p_action text, p_admin uuid, p_passkey uuid, p_ip_hash bytea, p_after jsonb)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_n int;
begin
  -- 60 refusals of this passkey in an hour, over all its sessions: from now on
  -- its sessions close at their first refusal, and only the closing is written.
  if (select coalesce(sum(s.refusals), 0) from private.owner_sessions s
       where s.passkey_id = p_passkey and s.last_seen_at > now() - interval '1 hour') >= 60 then
    update private.owner_sessions s set refusals = s.refusals + 1, closed_at = now()
     where s.id = p_session and s.closed_at is null;
    if found then
      perform private.owner_log('session_closed', 'ok', p_admin, p_passkey, p_ip_hash, jsonb_build_object('why', 'refusals'));
    end if;
    return;
  end if;
  update private.owner_sessions s set refusals = s.refusals + 1,
         closed_at = case when s.refusals >= 19 then coalesce(s.closed_at, now()) else s.closed_at end
   where s.id = p_session returning s.refusals into v_n;
  perform private.owner_log(p_action, 'refused', p_admin, p_passkey, p_ip_hash, p_after);
  if v_n = 20 then
    perform private.owner_log('session_closed', 'ok', p_admin, p_passkey, p_ip_hash, jsonb_build_object('why', 'refusals'));
  end if;
end;
$$;

create or replace function public.owner_console_sign_in(p_challenge_hash bytea, p_credential_id bytea, p_sign_count bigint,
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
  -- Ten emails an hour are warning enough; the log still has every sign-in.
  if (select count(*) from private.owner_outbox o where o.admin_id = v_k.admin_id and o.kind = 'sign_in'
        and o.created_at > now() - interval '1 hour') < 10 then
    perform private.owner_alert(v_k.admin_id, 'sign_in', jsonb_build_object('label', v_label));
  end if;
  return jsonb_build_object('status', 'ok');
end;
$$;

-- 3. ------------------------------------------------------------------------
-- 0072 + every daily email still kept (90 days) names a row and its hash: when
-- that row is gone or differs, the log was changed. Someone with full database
-- rights could change the outbox too, so the emails themselves stay the proof.
create or replace function private.owner_audit_verify()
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
  ), mailed as (
    select (o.data ->> 'last_id')::bigint as id, o.data ->> 'last_hash' as hash
      from private.owner_outbox o where o.kind = 'daily' and o.data ->> 'last_id' is not null
  )
  select
    least(
      (select min(r.id) from rows r
        where r.hash <> r.expected or r.prev_hash <> r.before_hash or r.id <> r.before_id + 1),
      (select min(m.id) from mailed m
        where not exists (select 1 from private.owner_audit a
          where a.id = m.id and encode(a.hash, 'hex') = m.hash))),
    (select max(r.id) from rows r),
    (select r.hash from rows r order by r.id desc limit 1)
$$;
