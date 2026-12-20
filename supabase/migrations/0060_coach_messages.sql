-- Online coaching C3a: coach <-> client messages, the server
-- (docs/designs/online_coaching.md §6.3, §7, §8, §9.1, §11.3, D8, D9, D14).
--
--   * private.thread_role(membership): the one access rule. 'client' = the caller's own
--     trainee membership (active, or ended in the last 30 days: read-only, D9);
--     'coach' = the owner of the space for an active client. A side writes (send,
--     delete, mute) only while the membership is active. Both sides see only messages
--     made since the client's current stay began (joined_at).
--   * coach_threads, coach_messages, content_reports: RLS on, no grants, no policies.
--     Every read and write goes through the security definer functions below.
--   * RPCs: send_coach_message (idempotent by client_id, limits, mute), coach_messages_page
--     (keyset), mark_thread_read, delete_my_message (24 h), set_thread_muted,
--     report_message (a copy for the developer, App Store 1.2), coach_threads_summary,
--     my_thread_unread.
--   * Push to the client: private.coach_message_due + public.coach_message_claim / _result
--     (FCM, sent by notify_members; one push per thread per 5 minutes, never the text).
--     Push to the coach: a `coach_message` gym alert, grouped per client for 5 minutes
--     (push_claim from 0048 is unchanged: it sends any alert to the gym's active owner).
--   * Retention: private.purge_coach_threads() daily (30 days after a client leaves,
--     messages of an old stay, reports after 90 days).
--
-- Docs read 2026-12-20: PostgreSQL 16 row security (a table with RLS on and no policy
-- is closed to non-owners), SELECT ... FOR UPDATE SKIP LOCKED; FCM HTTP v1 message
-- format is unchanged from 0057.

-- ---------------------------------------------------------------------------
-- 1. Text rule
-- ---------------------------------------------------------------------------
-- 1..p_max characters, no control characters except a new line, no bidi controls
-- (they can reorder a screen). Like private.checkin_text_ok (0058).
create function private.plain_text_ok(p_text text, p_max int)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_text is not null
     and char_length(p_text) between 1 and p_max
     and translate(p_text, chr(10), '') !~ '[[:cntrl:]]'
     and p_text !~ '[\u200e\u200f\u202a-\u202e\u2066-\u2069]'
$$;

create function private.message_text_ok(p_text text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select private.plain_text_ok(p_text, 2000)
$$;

revoke all on function private.plain_text_ok(text, int), private.message_text_ok(text)
  from public, anon, authenticated;
grant execute on function private.plain_text_ok(text, int), private.message_text_ok(text)
  to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. The access rule
-- ---------------------------------------------------------------------------
create function private.thread_role(p_membership uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when m.person_id is not null and m.person_id = private.current_person_id()
         and m.role = 'trainee'
         and (m.status = 'active'
              or (m.status = 'ended' and m.ended_at > now() - interval '30 days'))
      then 'client'
    when private.i_own_coach(m.gym_id) and private.coach_can_read(m.id)
      then 'coach'
    else null
  end
  from public.memberships m
 where m.id = p_membership
   and private.is_coach_gym(m.gym_id)
$$;

revoke all on function private.thread_role(uuid) from public, anon;
grant execute on function private.thread_role(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Tables (functions only)
-- ---------------------------------------------------------------------------
create table public.coach_threads (
  membership_id uuid primary key,
  gym_id uuid not null,
  last_message_at timestamptz,
  client_last_read_at timestamptz,
  coach_last_read_at timestamptz,
  -- The coach muted the client: the client's sends answer `muted`.
  muted_at timestamptz,
  client_push_claimed_at timestamptz,
  foreign key (gym_id, membership_id) references public.memberships (gym_id, id) on delete cascade
);
create index coach_threads_gym_idx on public.coach_threads (gym_id);

alter table public.coach_threads enable row level security;
revoke all on table public.coach_threads from anon, authenticated;

create table public.coach_messages (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null,
  membership_id uuid not null references public.coach_threads (membership_id) on delete cascade,
  sender text not null check (sender in ('coach', 'client')),
  -- The app's idempotency key: a retry of a send answers the stored row.
  client_id uuid not null,
  body text,
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (membership_id, client_id),
  foreign key (gym_id, membership_id) references public.memberships (gym_id, id) on delete cascade,
  check ((deleted_at is null and private.message_text_ok(body))
      or (deleted_at is not null and body is null))
);
create index coach_messages_thread_idx
  on public.coach_messages (membership_id, created_at desc, id desc);
create index coach_messages_gym_idx on public.coach_messages (gym_id, created_at);

alter table public.coach_messages enable row level security;
revoke all on table public.coach_messages from anon, authenticated;

-- What a client reported (developer only: read with SQL in the Supabase dashboard).
create table public.content_reports (
  id uuid primary key default gen_random_uuid(),
  message_id uuid references public.coach_messages (id) on delete set null,
  gym_id uuid references public.gyms (id) on delete set null,
  reporter_person_id uuid references public.people (id) on delete set null,
  reason text not null check (reason in ('spam', 'abuse', 'sexual', 'danger', 'other')),
  note text check (note is null or private.plain_text_ok(note, 500)),
  body_copy text not null,
  sender text not null,
  message_created_at timestamptz not null,
  created_at timestamptz not null default now(),
  handled_at timestamptz,
  unique (message_id, reporter_person_id)
);

alter table public.content_reports enable row level security;
revoke all on table public.content_reports from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. The alert kind (0059 list + coach_message)
-- ---------------------------------------------------------------------------
alter table public.gym_alerts drop constraint gym_alerts_kind_check;
alter table public.gym_alerts add constraint gym_alerts_kind_check check (kind in (
  'void', 'refund', 'check_in_void', 'override', 'discount_over_limit',
  'extended', 'owner_pin_used', 'pin_lockout', 'cash_difference',
  'ops_gap', 'ops_break', 'ops_rollback', 'restore_from_local',
  'desk_conflict', 'late_ops', 'clock_wrong', 'desk_silent', 'desk_paired',
  'app_checkin_pending', 'app_checkin_far', 'weekly_summary', 'member_request',
  'door_code_changed', 'checkins_waiting', 'coach_message'
));

-- ---------------------------------------------------------------------------
-- 5. send_coach_message
-- ---------------------------------------------------------------------------
create function public.send_coach_message(p_membership uuid, p_client_id uuid, p_body text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_role text := private.thread_role(p_membership);
  v_m public.memberships;
  v_body text;
  v_thread public.coach_threads;
  v_msg public.coach_messages;
  v_id uuid;
  v_at timestamptz;
begin
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into v_m from public.memberships where id = p_membership;
  if v_m.status <> 'active' then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if p_client_id is null then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  v_body := regexp_replace(coalesce(p_body, ''), '^\s+|\s+$', '', 'g');
  if not private.message_text_ok(v_body) then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;

  insert into public.coach_threads (membership_id, gym_id)
  values (v_m.id, v_m.gym_id)
  on conflict do nothing;
  -- One send at a time per thread: idempotency and the limits count real rows.
  select * into v_thread from public.coach_threads where membership_id = v_m.id for update;

  select * into v_msg from public.coach_messages
   where membership_id = v_m.id and client_id = p_client_id;
  if found then
    return jsonb_build_object('ok', true, 'id', v_msg.id, 'created_at', v_msg.created_at,
                              'duplicate', true);
  end if;

  if v_role = 'client' and v_thread.muted_at is not null then
    return jsonb_build_object('ok', false, 'error', 'muted');
  end if;
  if (select count(*) from public.coach_messages c
       where c.membership_id = v_m.id and c.sender = v_role
         and c.created_at > now() - interval '1 hour') >= 60
     or (select count(*) from public.coach_messages c
          where c.gym_id = v_m.gym_id
            and c.created_at > now() - interval '24 hours') >= 500 then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;

  insert into public.coach_messages (gym_id, membership_id, sender, client_id, body)
  values (v_m.gym_id, v_m.id, v_role, p_client_id, v_body)
  returning id, created_at into v_id, v_at;

  update public.coach_threads
     set last_message_at = now(),
         client_last_read_at = case when v_role = 'client' then now() else client_last_read_at end,
         coach_last_read_at = case when v_role = 'coach' then now() else coach_last_read_at end
   where membership_id = v_m.id;

  if v_role = 'client' then
    perform public.realtime_signal('gym:' || v_m.gym_id::text, 'messages');
    -- One alert per client per 5 minutes (the coach's phone is not buzzed per line).
    if not exists (
      select 1 from public.gym_alerts a
       where a.gym_id = v_m.gym_id and a.kind = 'coach_message'
         and a.refs ->> 'membership_id' = v_m.id::text
         and a.at > now() - interval '5 minutes'
    ) then
      insert into public.gym_alerts (gym_id, kind, refs, seen_at)
      values (v_m.gym_id, 'coach_message',
              jsonb_build_object('membership_id', v_m.id), now());
    end if;
  else
    perform public.realtime_signal('person:' || v_m.person_id::text, 'messages');
  end if;
  return jsonb_build_object('ok', true, 'id', v_id, 'created_at', v_at);
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. coach_messages_page (keyset, newest first)
-- ---------------------------------------------------------------------------
create function public.coach_messages_page(
  p_membership uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit int default 50
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := private.thread_role(p_membership);
  v_m public.memberships;
  v_t public.coach_threads;
  v_limit int := greatest(1, least(coalesce(p_limit, 50), 50));
  v_rows jsonb;
  v_n int;
begin
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into v_m from public.memberships where id = p_membership;
  select * into v_t from public.coach_threads where membership_id = p_membership;

  with page as (
    select c.*
      from public.coach_messages c
     where c.membership_id = p_membership
       and c.created_at >= v_m.joined_at
       and (p_before_at is null
            or c.created_at < p_before_at
            or (p_before_id is not null and c.created_at = p_before_at and c.id < p_before_id))
     order by c.created_at desc, c.id desc
     limit v_limit + 1
  ), numbered as (
    select p.*, row_number() over (order by p.created_at desc, p.id desc) as rn from page p
  )
  select count(*),
         coalesce(jsonb_agg(
           jsonb_build_object(
             'id', n.id, 'sender', n.sender, 'body', n.body,
             'deleted', n.deleted_at is not null,
             'created_at', n.created_at, 'mine', n.sender = v_role)
           || case when n.sender = v_role
                   then jsonb_build_object('client_id', n.client_id) else '{}'::jsonb end
           order by n.rn) filter (where n.rn <= v_limit), '[]'::jsonb)
    into v_n, v_rows
    from numbered n;

  return jsonb_build_object(
    'ok', true,
    'role', v_role,
    'can_send', v_m.status = 'active'
                and not (v_role = 'client' and v_t.muted_at is not null),
    'muted', v_t.muted_at is not null,
    'other_read_at', case when v_role = 'client' then v_t.coach_last_read_at
                          else v_t.client_last_read_at end,
    'messages', v_rows,
    'more', v_n > v_limit);
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. mark_thread_read
-- ---------------------------------------------------------------------------
create function public.mark_thread_read(p_membership uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_role text := private.thread_role(p_membership);
  v_gym uuid;
begin
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  update public.coach_threads
     set client_last_read_at = case when v_role = 'client' then now() else client_last_read_at end,
         coach_last_read_at = case when v_role = 'coach' then now() else coach_last_read_at end
   where membership_id = p_membership
  returning gym_id into v_gym;
  if found and v_role = 'coach' then
    perform public.realtime_signal('gym:' || v_gym::text, 'messages');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 8. delete_my_message (the sender's side, within 24 hours)
-- ---------------------------------------------------------------------------
create function public.delete_my_message(p_message uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_c public.coach_messages;
  v_role text;
  v_m public.memberships;
begin
  select * into v_c from public.coach_messages where id = p_message for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  v_role := private.thread_role(v_c.membership_id);
  select * into v_m from public.memberships where id = v_c.membership_id;
  if v_role is null or v_role <> v_c.sender or v_m.status <> 'active' then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_c.deleted_at is not null then
    return jsonb_build_object('ok', true);
  end if;
  if v_c.created_at < now() - interval '24 hours' then
    return jsonb_build_object('ok', false, 'error', 'too_late');
  end if;
  update public.coach_messages set deleted_at = now(), body = null where id = v_c.id;
  if v_role = 'client' then
    perform public.realtime_signal('gym:' || v_m.gym_id::text, 'messages');
  else
    perform public.realtime_signal('person:' || v_m.person_id::text, 'messages');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 9. set_thread_muted (the coach only)
-- ---------------------------------------------------------------------------
create function public.set_thread_muted(p_membership uuid, p_muted boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
begin
  if private.thread_role(p_membership) is distinct from 'coach' then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if p_muted is null then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  select * into v_m from public.memberships where id = p_membership;
  insert into public.coach_threads (membership_id, gym_id, muted_at)
  values (v_m.id, v_m.gym_id, case when p_muted then now() end)
  on conflict (membership_id) do update
    set muted_at = case when p_muted then now() end;
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 10. report_message (the client, on a coach message)
-- ---------------------------------------------------------------------------
create function public.report_message(p_message uuid, p_reason text, p_note text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_c public.coach_messages;
  v_note text;
  v_id uuid;
begin
  select * into v_c from public.coach_messages where id = p_message;
  if not found
     or private.thread_role(v_c.membership_id) is distinct from 'client'
     or v_c.sender <> 'coach' or v_c.deleted_at is not null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  v_note := nullif(regexp_replace(coalesce(p_note, ''), '^\s+|\s+$', '', 'g'), '');
  if p_reason is null or p_reason not in ('spam', 'abuse', 'sexual', 'danger', 'other')
     or (v_note is not null and not private.plain_text_ok(v_note, 500)) then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  insert into public.content_reports (
    message_id, gym_id, reporter_person_id, reason, note, body_copy, sender, message_created_at)
  values (v_c.id, v_c.gym_id, private.current_person_id(), p_reason, v_note,
          v_c.body, v_c.sender, v_c.created_at)
  on conflict (message_id, reporter_person_id) do nothing
  returning id into v_id;
  if v_id is null then
    return jsonb_build_object('ok', true, 'duplicate', true);
  end if;
  -- Ids only, so the developer can find it in the Postgres logs.
  raise log 'content_report %', v_id;
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 11. Badges
-- ---------------------------------------------------------------------------
create function public.coach_threads_summary(p_gym uuid)
returns table (membership_id uuid, unread int, last_message_at timestamptz, muted boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select t.membership_id,
         (select count(*)::int from public.coach_messages c
           where c.membership_id = t.membership_id and c.sender = 'client'
             and c.deleted_at is null and c.created_at >= m.joined_at
             and c.created_at > coalesce(t.coach_last_read_at, '-infinity'::timestamptz)),
         case when t.last_message_at >= m.joined_at then t.last_message_at end,
         t.muted_at is not null
    from public.coach_threads t
    join public.memberships m on m.id = t.membership_id
   where t.gym_id = p_gym
     and private.i_own_coach(p_gym)
     and m.role = 'trainee' and m.status = 'active'
   order by t.membership_id
$$;

create function public.my_thread_unread(p_membership uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_t public.coach_threads;
  v_n int;
begin
  if private.thread_role(p_membership) is distinct from 'client' then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into v_m from public.memberships where id = p_membership;
  select * into v_t from public.coach_threads where membership_id = p_membership;
  select count(*)::int into v_n
    from public.coach_messages c
   where c.membership_id = p_membership and c.sender = 'coach'
     and c.deleted_at is null and c.created_at >= v_m.joined_at
     and c.created_at > coalesce(v_t.client_last_read_at, '-infinity'::timestamptz);
  return jsonb_build_object('ok', true, 'unread', v_n);
end;
$$;

revoke all on function
  public.send_coach_message(uuid, uuid, text),
  public.coach_messages_page(uuid, timestamptz, uuid, int),
  public.mark_thread_read(uuid), public.delete_my_message(uuid),
  public.set_thread_muted(uuid, boolean),
  public.report_message(uuid, text, text),
  public.coach_threads_summary(uuid), public.my_thread_unread(uuid)
  from public, anon, authenticated;
grant execute on function
  public.send_coach_message(uuid, uuid, text),
  public.coach_messages_page(uuid, timestamptz, uuid, int),
  public.mark_thread_read(uuid), public.delete_my_message(uuid),
  public.set_thread_muted(uuid, boolean),
  public.report_message(uuid, text, text),
  public.coach_threads_summary(uuid), public.my_thread_unread(uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- 12. The push to the client ("New message from your coach", type coach_message)
-- ---------------------------------------------------------------------------
-- The claim core, with the time as a parameter (pgTAP tests it at fixed times).
-- A thread is due when the client is an active trainee of a live coaching space with a
-- device, and the newest coach message (not deleted, this stay) is newer than both the
-- client's last read and the last claim; at most one push per thread per 5 minutes.
-- A send that fails is NOT retried.
create function private.coach_message_due(p_at timestamptz, p_limit int default 50)
returns table (membership_id uuid, gym_id uuid, coach_name text, tokens jsonb)
language sql
volatile
security definer
set search_path = ''
as $$
  with due as (
    select t.membership_id as id, t.gym_id, m.person_id
      from public.coach_threads t
      join public.memberships m on m.id = t.membership_id
       and m.role = 'trainee' and m.status = 'active'
      join public.gyms g on g.id = t.gym_id and g.deleted_at is null and g.kind = 'coach'
     where (t.client_push_claimed_at is null
            or t.client_push_claimed_at < p_at - interval '5 minutes')
       and exists (
         select 1 from public.coach_messages c
          where c.membership_id = t.membership_id and c.sender = 'coach'
            and c.deleted_at is null and c.created_at >= m.joined_at
            and c.created_at > coalesce(t.client_last_read_at, '-infinity'::timestamptz)
            and c.created_at > coalesce(t.client_push_claimed_at, '-infinity'::timestamptz))
       and exists (select 1 from public.push_tokens k where k.person_id = m.person_id)
     order by t.membership_id
     limit greatest(1, least(coalesce(p_limit, 50), 200))
       for update of t skip locked
  ), claimed as (
    update public.coach_threads t
       set client_push_claimed_at = p_at
      from due d
     where t.membership_id = d.id
    returning t.membership_id, t.gym_id, d.person_id
  )
  select c.membership_id, c.gym_id, g.name,
         coalesce((
           select jsonb_agg(jsonb_build_object('token', k.token, 'lang', k.lang)
                            order by k.updated_at desc, k.id)
             from public.push_tokens k
            where k.person_id = c.person_id), '[]'::jsonb)
    from claimed c
    join public.gyms g on g.id = c.gym_id
   order by c.membership_id
$$;

create function public.coach_message_claim(p_limit int default 50)
returns table (membership_id uuid, gym_id uuid, coach_name text, tokens jsonb)
language sql
volatile
security definer
set search_path = ''
as $$
  select * from private.coach_message_due(now(), p_limit)
$$;

-- The sender is done: the tokens FCM says are dead are removed.
create function public.coach_message_result(p_dead_tokens text[])
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  delete from public.push_tokens t
   where t.token = any (coalesce(p_dead_tokens, '{}'::text[]));
$$;

revoke all on function private.coach_message_due(timestamptz, int),
  public.coach_message_claim(int), public.coach_message_result(text[])
  from public, anon, authenticated;
grant execute on function public.coach_message_claim(int), public.coach_message_result(text[])
  to service_role;

-- ---------------------------------------------------------------------------
-- 13. Retention
-- ---------------------------------------------------------------------------
create function private.purge_coach_threads()
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_n bigint := 0;
  v_k bigint;
begin
  delete from public.coach_threads t
   using public.memberships m
   where m.id = t.membership_id and m.status <> 'active'
     and m.ended_at < now() - interval '30 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;

  delete from public.coach_messages c
   using public.memberships m
   where m.id = c.membership_id and m.status = 'active' and c.created_at < m.joined_at;
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;

  delete from public.content_reports r where r.created_at < now() - interval '90 days';
  get diagnostics v_k = row_count;
  return v_n + v_k;
end;
$$;

revoke all on function private.purge_coach_threads()
  from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 14. The jobs (0059 body + the daily purge)
-- ---------------------------------------------------------------------------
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
  return 'scheduled';
end;
$$;

revoke all on function public.schedule_maintenance() from public, anon, authenticated, service_role;
