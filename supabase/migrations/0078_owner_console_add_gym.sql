-- Owner console, PR 7: add a gym or a coach with an owner invite, and resend it
-- (docs/designs/owner_console.md §3, §7, §8.1, §12;
-- docs/features/owner_console.md). Refused until a terms version is published
-- (0077's private.gym_terms).
--
-- To undo: a new migration that drops the two console functions and puts back
-- owner_console_gyms and owner_console_gym from 0076.

-- ---------------------------------------------------------------------------
-- 1. A new gym or coach
-- ---------------------------------------------------------------------------
-- The gym, its coach space, the pending owner (7 days) and a trial license, in
-- the caller's transaction. The caller has checked every value.
create function private.create_place(p_kind text, p_name text, p_email extensions.citext, p_trial_days int,
  out gym_id uuid, out expires_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_until timestamptz := now() + make_interval(days => p_trial_days);
begin
  expires_at := now() + interval '7 days';
  insert into public.gyms (name, kind) values (p_name, p_kind) returning id into gym_id;
  if p_kind = 'coach' then
    insert into public.coach_spaces (gym_id, invited_email) values (gym_id, p_email);
  end if;
  insert into public.memberships (
    gym_id, display_name, role, status, invited_email, invite_sent_at, invite_expires_at
  ) values (
    gym_id, btrim(left(p_name, 40)), 'owner', 'pending', p_email, now(), expires_at
  );
  insert into public.gym_licenses (gym_id, license, trial_until, cloud_until)
  values (gym_id, 'trial', v_until, v_until);
end;
$$;
revoke all on function private.create_place(text, text, extensions.citext, int) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. The console's two changes
-- ---------------------------------------------------------------------------
-- What JavaScript's trim() removes, so that both sides hash the same text.
create function private.owner_trim(p_text text)
returns text
language sql
immutable
set search_path = ''
as $$
  select regexp_replace(coalesce(p_text, ''),
    '^[\u0009-\u000D\u0020\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]+|[\u0009-\u000D\u0020\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]+$',
    '', 'g')
$$;

-- The `form` of a confirmation: SHA-256 of the fields joined by newlines, so
-- that the audit log never holds the email. `owner_api` computes the same.
create function private.owner_form(variadic p_fields text[])
returns text
language sql
immutable
set search_path = ''
as $$
  select encode(sha256(convert_to(array_to_string(p_fields, E'\n', ''), 'UTF8')), 'hex')
$$;

revoke all on function private.owner_trim(text) from public, anon, authenticated, service_role;
revoke all on function private.owner_form(text[]) from public, anon, authenticated, service_role;

-- Whether a confirmed account with this email already has a coaching space.
create function private.owner_has_coach_space(p_email extensions.citext)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1
    from auth.users u
    join public.people p on p.auth_user_id = u.id
    join public.coach_spaces cs on cs.coach_person_id = p.id
    join public.gyms g on g.id = cs.gym_id and g.deleted_at is null
    where u.email_confirmed_at is not null
      and u.email::extensions.citext operator(extensions.=) p_email)
$$;
revoke all on function private.owner_has_coach_space(extensions.citext) from public, anon, authenticated, service_role;

create function public.owner_console_add_place(p_token_hash bytea, p_kind text, p_name text, p_email text,
  p_trial_days int, p_confirm_hash bytea, p_credential_id bytea, p_sign_count bigint, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
  v_name text := private.owner_trim(p_name);
  v_address text := lower(private.owner_trim(p_email));
  v_params jsonb;
  v_c record;
  v_new record;
  v_email extensions.citext;
  v_why text;
begin
  v_params := jsonb_build_object('kind', p_kind, 'form',
    private.owner_form(coalesce(p_kind, ''), v_name, v_address, coalesce(p_trial_days::text, '')));
  select * into v_c from private.owner_confirmed(p_token_hash, 'add_place', v_params, p_confirm_hash,
    p_credential_id, p_sign_count, v_ip);
  if v_c.status <> 'ok' then return jsonb_build_object('status', v_c.status); end if;

  if private.current_gym_terms() is null then
    v_why := 'terms_not_ready';
  elsif p_kind is null or p_kind not in ('gym', 'coach')
     or char_length(v_name) not between 1 and 60 or v_name ~ '[\u0001-\u001F\u007F-\u009F]'
     or p_trial_days is null or p_trial_days not in (7, 14, 30) then
    v_why := 'invalid_place';
  else
    begin
      v_email := private.clean_email(v_address);
    exception when sqlstate '22023' then
      v_why := 'invalid_place';
    end;
  end if;

  if v_why is null then
    if p_kind = 'coach' and private.owner_has_coach_space(v_email) then
      v_why := 'already_coach';
    -- A double tap, or the same place typed again: resend its invite instead.
    elsif exists (
      select 1 from public.gyms g
        join public.memberships m on m.gym_id = g.id and m.role = 'owner' and m.status in ('pending', 'active')
        left join public.people p on p.id = m.person_id
        left join auth.users u on u.id = p.auth_user_id
       where g.kind = p_kind and g.deleted_at is null
         and lower(regexp_replace(g.name, '\s+', ' ', 'g')) = lower(regexp_replace(v_name, '\s+', ' ', 'g'))
         and coalesce(m.invited_email, u.email::extensions.citext) operator(extensions.=) v_email
    ) then
      v_why := 'place_exists';
    elsif (select count(*) from private.owner_audit a
            where a.action = 'add_place' and a.result = 'ok' and a.admin_id = v_c.admin_id
              and a.at > now() - interval '24 hours') >= 20 then
      v_why := 'throttled';
    end if;
  end if;

  if v_why is not null then
    perform private.owner_refused(v_c.session_id, 'add_place', v_c.admin_id, v_c.passkey_id, v_ip,
      v_params || jsonb_build_object('why', v_why));
    return jsonb_build_object('status', v_why);
  end if;

  select * into v_new from private.create_place(p_kind, v_name, v_email, p_trial_days);
  insert into private.owner_audit (action, result, admin_id, passkey_id, gym_id, gym_name, after_data, ip_hash)
  values ('add_place', 'ok', v_c.admin_id, v_c.passkey_id, v_new.gym_id, v_name,
          jsonb_build_object('kind', p_kind, 'trial_days', p_trial_days), v_ip);

  return jsonb_build_object('status', 'ok', 'gym_id', v_new.gym_id, 'expires_at', v_new.expires_at,
                            'terms', private.current_gym_terms());
end;
$$;

-- `p_email` null: the same address. A new one replaces the old, which then
-- sees nothing.
create function public.owner_console_resend_invite(p_token_hash bytea, p_gym uuid, p_email text,
  p_confirm_hash bytea, p_credential_id bytea, p_sign_count bigint, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip bytea := private.owner_ip_hash(p_ip);
  v_address text := case when p_email is not null then lower(private.owner_trim(p_email)) end;
  v_expires timestamptz := now() + interval '7 days';
  v_params jsonb;
  v_c record;
  v_g public.gyms;
  v_m public.memberships;
  v_email extensions.citext;
  v_changed boolean := false;
  v_why text;
begin
  v_params := jsonb_build_object('gym_id', p_gym, 'form',
    private.owner_form(coalesce(p_gym::text, ''), coalesce(v_address, '')));
  select * into v_c from private.owner_confirmed(p_token_hash, 'resend_invite', v_params, p_confirm_hash,
    p_credential_id, p_sign_count, v_ip);
  if v_c.status <> 'ok' then return jsonb_build_object('status', v_c.status); end if;

  select * into v_g from public.gyms g where g.id = p_gym and g.deleted_at is null for share;
  if not found then
    v_why := 'gym_not_found';
  else
    select * into v_m from public.memberships m
     where m.gym_id = p_gym and m.role = 'owner' and m.status = 'pending' and m.invited_email is not null
     order by m.created_at, m.id limit 1
       for update;
    if not found or exists (select 1 from public.memberships o
          where o.gym_id = p_gym and o.role = 'owner' and o.status = 'active') then
      v_why := 'no_invite';
    else
      v_email := v_m.invited_email;
      if v_address is not null then
        begin
          v_email := private.clean_email(v_address);
          v_changed := v_email operator(extensions.<>) v_m.invited_email;
        exception when sqlstate '22023' then
          v_why := 'invalid_place';
        end;
      end if;
      if v_why is null and v_g.kind = 'coach' and private.owner_has_coach_space(v_email) then
        v_why := 'already_coach';
      end if;
    end if;
  end if;

  if v_why is not null then
    perform private.owner_refused(v_c.session_id, 'resend_invite', v_c.admin_id, v_c.passkey_id, v_ip,
      v_params || jsonb_build_object('why', v_why));
    return jsonb_build_object('status', v_why);
  end if;

  update public.memberships
     set invited_email = v_email, invite_sent_at = now(), invite_expires_at = v_expires
   where id = v_m.id;
  if v_g.kind = 'coach' then
    update public.coach_spaces set invited_email = v_email where gym_id = p_gym;
  end if;
  insert into private.owner_audit (action, result, admin_id, passkey_id, gym_id, gym_name, after_data, ip_hash)
  values ('resend_invite', 'ok', v_c.admin_id, v_c.passkey_id, p_gym, v_g.name,
          jsonb_build_object('email_changed', v_changed), v_ip);

  return jsonb_build_object('status', 'ok', 'expires_at', v_expires);
end;
$$;

revoke all on function public.owner_console_add_place(bytea, text, text, text, int, bytea, bytea, bigint, text) from public, anon, authenticated;
revoke all on function public.owner_console_resend_invite(bytea, uuid, text, bytea, bytea, bigint, text) from public, anon, authenticated;
grant execute on function public.owner_console_add_place(bytea, text, text, text, int, bytea, bytea, bigint, text) to service_role;
grant execute on function public.owner_console_resend_invite(bytea, uuid, text, bytea, bytea, bigint, text) to service_role;

-- ---------------------------------------------------------------------------
-- 3. The list and a gym's page (0076) gain the terms and the pending invite
-- ---------------------------------------------------------------------------
create or replace function public.owner_console_gyms(p_token_hash bytea, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
  v_gyms jsonb;
  v_more boolean;
begin
  select * into v_c from private.owner_session_check(p_token_hash, 'full', false);
  if v_c.status <> 'ok' then
    if v_c.status = 'no_session' then
      perform private.owner_auth_failure('session', private.owner_ip_hash(p_ip));
    end if;
    return jsonb_build_object('status', v_c.status);
  end if;

  -- One more than the page, to know whether it was cut.
  with page as (
    select g.id, row_number() over (order by g.name, g.id) as n
      from public.gyms g
     where g.deleted_at is null
     order by g.name, g.id
     limit 501
  )
  select coalesce(jsonb_agg(private.owner_gym_row(g) order by p.n) filter (where p.n <= 500), '[]'),
         count(*) > 500
    into v_gyms, v_more
    from page p
    join public.gyms g on g.id = p.id;

  return jsonb_build_object('status', 'ok', 'gyms', v_gyms, 'more', v_more,
                            'alerts_failing', private.owner_alerts_failing(), 'terms', private.current_gym_terms());
end;
$$;

create or replace function public.owner_console_gym(p_token_hash bytea, p_gym uuid, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
  v_g public.gyms;
begin
  select * into v_c from private.owner_session_check(p_token_hash, 'full', false);
  if v_c.status <> 'ok' then
    if v_c.status = 'no_session' then
      perform private.owner_auth_failure('session', private.owner_ip_hash(p_ip));
    end if;
    return jsonb_build_object('status', v_c.status);
  end if;

  select * into v_g from public.gyms g where g.id = p_gym and g.deleted_at is null;
  if not found then
    return jsonb_build_object('status', 'gym_not_found');
  end if;

  return private.owner_gym_row(v_g) || jsonb_build_object(
    'status', 'ok',
    -- The active owner's account; with none, the address that was invited.
    'owner_email', case
      when exists (select 1 from public.memberships m
                    where m.gym_id = p_gym and m.role = 'owner' and m.status = 'active')
      then (select u.email from public.memberships m
              join public.people p on p.id = m.person_id
              join auth.users u on u.id = p.auth_user_id
             where m.gym_id = p_gym and m.role = 'owner' and m.status = 'active'
             order by m.created_at, m.id limit 1)
      else (select m.invited_email::text from public.memberships m
             where m.gym_id = p_gym and m.role = 'owner' and m.status = 'pending'
             order by m.created_at, m.id limit 1)
    end,
    'staff', (select count(*) from public.memberships m
               where m.gym_id = p_gym and m.role = 'captain' and m.status = 'active'),
    'desk', (select jsonb_build_object('app_version', d.app_version,
                -- What the update feed offers (0041): the highest release not blocked.
                'latest_version', (select r.version from public.desk_releases r where not r.blocked
                    order by string_to_array(r.version, '.')::numeric[] desc limit 1),
                'last_seen_at', d.last_seen_at, 'paired_at', d.paired_at)
               from public.gym_desks d where d.gym_id = p_gym and d.status = 'active'),
    'activity', (select coalesce(jsonb_agg(jsonb_build_object('at', x.at, 'what', x.what) order by x.at desc, x.id desc), '[]')
                   from (select a.id, a.at, private.owner_activity_word(a.kind) as what
                           from public.gym_activity a
                          where a.gym_id = p_gym and private.owner_activity_word(a.kind) is not null
                          order by a.at desc, a.id desc
                          limit 20) x),
    'invite', (select jsonb_build_object('sent_at', m.invite_sent_at, 'expires_at', m.invite_expires_at,
                  'expired', m.invite_expires_at <= now())
                 from public.memberships m
                where m.gym_id = p_gym and m.role = 'owner' and m.status = 'pending' and m.invited_email is not null
                  and not exists (select 1 from public.memberships o
                                   where o.gym_id = p_gym and o.role = 'owner' and o.status = 'active')
                order by m.created_at, m.id limit 1),
    'note', (select jsonb_build_object('body', n.body, 'version', n.version, 'updated_at', n.updated_at)
               from private.owner_notes n where n.gym_id = p_gym));
end;
$$;
