-- Owner console, PR 5: the list of gyms and coaches, a page for each, and the
-- owner's private notes (docs/designs/owner_console.md §6 and §7,
-- docs/features/owner_console.md). Three functions for `owner_api`, secret key
-- only. The note is the only thing they change.
--
-- No answer ever holds a member's name, a phone, message text, body data,
-- workout content, a device name, customer data or an amount.

-- ---------------------------------------------------------------------------
-- 1. The notes, and an index for "last activity"
-- ---------------------------------------------------------------------------
create table private.owner_notes (
  gym_id uuid primary key references public.gyms (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 4000),
  version int not null default 1,
  updated_at timestamptz not null default now()
);
alter table private.owner_notes enable row level security;
revoke all on table private.owner_notes from public, anon, authenticated, service_role;

create index desk_txs_received_idx on public.desk_txs (gym_id, received_at desc);

-- ---------------------------------------------------------------------------
-- 2. Helpers
-- ---------------------------------------------------------------------------
-- The same rule as `alerts_failing` in owner_console_security (0073).
create function private.owner_alerts_failing()
returns bigint
language sql
stable
set search_path = ''
as $$
  select count(*) from private.owner_outbox o where o.sent_at is null
     and (o.attempts >= 2 or o.created_at < now() - interval '15 minutes')
$$;

-- A staff action, a finished workout or something the Desk sent; never the
-- Desk's last_seen_at, which moves while nobody does anything. A workout dated
-- in the future counts as now. Null when there is none (greatest skips nulls).
create function private.owner_gym_last_activity(p_gym uuid)
returns timestamptz
language sql
stable
set search_path = ''
as $$
  select greatest(
    (select a.at from public.gym_activity a where a.gym_id = p_gym order by a.at desc limit 1),
    (select least(w.finished_at, now()) from public.workout_sessions w
      where w.gym_id = p_gym order by w.finished_at desc limit 1),
    (select t.received_at from public.desk_txs t where t.gym_id = p_gym order by t.received_at desc limit 1))
$$;

-- What the list and a gym's page both show.
create function private.owner_gym_row(g public.gyms)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', g.id, 'name', g.name, 'kind', g.kind, 'demo', g.is_demo,
    -- The oldest active owner, else the oldest pending one.
    'owner', (select m.display_name from public.memberships m
               where m.gym_id = g.id and m.role = 'owner' and m.status in ('active', 'pending')
               order by (m.status = 'active') desc, m.created_at, m.id limit 1),
    'owner_pending', not exists (select 1 from public.memberships m
               where m.gym_id = g.id and m.role = 'owner' and m.status = 'active'),
    'license', l.license, 'trial_until', l.trial_until, 'cloud_until', l.cloud_until,
    'members', (select count(*) from public.memberships m
               where m.gym_id = g.id and m.role = 'trainee' and m.status = 'active'),
    'created_at', g.created_at,
    'last_activity', private.owner_gym_last_activity(g.id))
    from (select 1) one
    left join public.gym_licenses l on l.gym_id = g.id
$$;

-- The coarse word for a kind of activity. Null: never shown (body entries).
-- A new kind needs its own line here; a pgTAP test fails until it has one.
create function private.owner_activity_word(p_kind text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_kind in ('body_entry_added', 'body_entry_edited', 'body_entry_deleted') then null
    when p_kind in ('member_added', 'member_ended', 'member_renamed', 'member_permissions_changed') then 'members'
    when p_kind in ('member_role_changed', 'staff_access_changed', 'captain_joined') then 'staff'
    when p_kind in ('plan_saved', 'plan_template_applied', 'template_created', 'template_updated', 'template_deleted') then 'plans'
    when p_kind in ('exercise_pictures_saved', 'exercise_video_set', 'exercise_video_removed') then 'exercises'
    when p_kind in ('captain_invited', 'captain_invite_resent', 'captain_invite_revoked', 'captain_invite_declined',
                    'invite_created', 'invite_revoked') then 'invites'
    when p_kind = 'gym_settings_changed' then 'settings'
    when p_kind in ('desk_pairing_created', 'desk_revoked') then 'desk'
    when p_kind in ('coach_link_created', 'coach_link_paused', 'client_request_accepted', 'client_request_declined',
                    'client_phone_set', 'coaching_closed') then 'coaching'
    else 'other'
  end
$$;

revoke all on function private.owner_alerts_failing() from public, anon, authenticated, service_role;
revoke all on function private.owner_gym_last_activity(uuid) from public, anon, authenticated, service_role;
revoke all on function private.owner_gym_row(public.gyms) from public, anon, authenticated, service_role;
revoke all on function private.owner_activity_word(text) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. The list
-- ---------------------------------------------------------------------------
create function public.owner_console_gyms(p_token_hash bytea, p_ip text)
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
                            'alerts_failing', private.owner_alerts_failing());
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. One gym or coach
-- ---------------------------------------------------------------------------
create function public.owner_console_gym(p_token_hash bytea, p_gym uuid, p_ip text)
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
    'note', (select jsonb_build_object('body', n.body, 'version', n.version, 'updated_at', n.updated_at)
               from private.owner_notes n where n.gym_id = p_gym));
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Saving a note
-- ---------------------------------------------------------------------------
-- `p_version`: the version the page read, 0 when there was none. An empty note
-- is deleted. The audit row says which gym, never the text. The session check
-- holds the admin row, so saves can't race each other.
create function public.owner_console_save_note(p_token_hash bytea, p_gym uuid, p_body text, p_version int, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
  v_name text;
  v_body text;
  v_note jsonb;
begin
  select * into v_c from private.owner_session_check(p_token_hash, 'full', true);
  if v_c.status <> 'ok' then
    if v_c.status = 'no_session' then
      perform private.owner_auth_failure('session', private.owner_ip_hash(p_ip));
    end if;
    return jsonb_build_object('status', v_c.status);
  end if;

  select g.name into v_name from public.gyms g where g.id = p_gym and g.deleted_at is null for share;
  if not found then
    perform private.owner_refused(v_c.session_id, 'note_saved', v_c.admin_id, v_c.passkey_id,
                                  private.owner_ip_hash(p_ip), null);
    return jsonb_build_object('status', 'gym_not_found');
  end if;

  if (select count(*) from private.owner_audit a
       where a.action = 'note_saved' and a.result = 'ok' and a.admin_id = v_c.admin_id
         and a.at > now() - interval '1 hour') >= 60 then
    return jsonb_build_object('status', 'throttled');
  end if;

  v_body := regexp_replace(p_body, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  -- Controls other than tab and newline.
  if v_body is null or p_version is null or char_length(v_body) > 4000
     or v_body ~ '[\u0001-\u0008\u000B-\u001F\u007F-\u009F]' then
    return jsonb_build_object('status', 'invalid_note');
  end if;

  if p_version <> coalesce((select n.version from private.owner_notes n where n.gym_id = p_gym), 0) then
    return jsonb_build_object('status', 'note_changed');
  end if;

  if v_body = '' then
    delete from private.owner_notes n where n.gym_id = p_gym;
  else
    insert into private.owner_notes as n (gym_id, body) values (p_gym, v_body)
    on conflict (gym_id) do update set body = excluded.body, version = n.version + 1, updated_at = now()
    returning jsonb_build_object('body', n.body, 'version', n.version, 'updated_at', n.updated_at) into v_note;
  end if;

  insert into private.owner_audit (action, result, admin_id, passkey_id, gym_id, gym_name, ip_hash)
  values ('note_saved', 'ok', v_c.admin_id, v_c.passkey_id, p_gym, v_name, private.owner_ip_hash(p_ip));

  return jsonb_build_object('status', 'ok', 'note', v_note);
end;
$$;

revoke all on function public.owner_console_gyms(bytea, text) from public, anon, authenticated;
revoke all on function public.owner_console_gym(bytea, uuid, text) from public, anon, authenticated;
revoke all on function public.owner_console_save_note(bytea, uuid, text, int, text) from public, anon, authenticated;
grant execute on function public.owner_console_gyms(bytea, text) to service_role;
grant execute on function public.owner_console_gym(bytea, uuid, text) to service_role;
grant execute on function public.owner_console_save_note(bytea, uuid, text, int, text) to service_role;
