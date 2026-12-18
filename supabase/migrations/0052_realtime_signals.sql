-- Real-time signals, server part (docs/designs/realtime.md, "Server (0052)").
--
-- A trigger tells the clients "something changed" over Supabase Realtime
-- Broadcast from the database (realtime.send, private channels). The signal is
-- ONLY {kind}: no ids, names or amounts. The client then reloads through the
-- same RPC it uses today, so nothing new is exposed on the data side.
--
-- Topics (exact strings):
--   gym:<gym id>      active, signed-in (not anonymous) owner or captain of the gym
--   members:<gym id>  any active membership of the gym
--   person:<person id> only the auth user that person belongs to
-- Listening is allowed by an RLS policy on realtime.messages that calls
-- public.realtime_can_listen. There is no insert policy: clients never send.
--
-- Checked in the Supabase Realtime docs on 2026-12-18 (Broadcast from the
-- database, Authorization): realtime.messages already has RLS enabled by
-- Supabase, so this file never runs `alter table realtime.messages enable
-- row level security` (it fails with 42501).

-- ---------------------------------------------------------------------------
-- 1. Who may listen
-- ---------------------------------------------------------------------------

create function public.realtime_can_listen(p_topic text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid;
  v_prefix text;
  v_id uuid;
begin
  if p_topic is null or char_length(p_topic) > 80
     or p_topic !~ '^(gym|members|person):[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return false;
  end if;
  v_uid := auth.uid();
  if v_uid is null then
    return false;
  end if;
  v_prefix := split_part(p_topic, ':', 1);
  v_id := split_part(p_topic, ':', 2)::uuid;

  if v_prefix = 'person' then
    return exists (
      select 1 from public.people p where p.id = v_id and p.auth_user_id = v_uid);
  end if;

  if v_prefix = 'gym' then
    -- The same rule as private.i_manage: a permanent session, active owner or captain.
    return coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) = false
      and exists (
        select 1
          from public.memberships m
          join public.people p on p.id = m.person_id
          join public.gyms g on g.id = m.gym_id
         where m.gym_id = v_id and p.auth_user_id = v_uid
           and m.status = 'active' and m.role in ('owner', 'captain')
           and g.deleted_at is null);
  end if;

  -- members: any active membership (the rule of my_announcements, any role).
  return exists (
    select 1
      from public.memberships m
      join public.people p on p.id = m.person_id
      join public.gyms g on g.id = m.gym_id
     where m.gym_id = v_id and p.auth_user_id = v_uid
       and m.status = 'active' and g.deleted_at is null);
exception when others then
  return false;
end;
$$;

revoke all on function public.realtime_can_listen(text) from public, anon;
grant execute on function public.realtime_can_listen(text) to authenticated;
comment on function public.realtime_can_listen(text) is
  'Realtime private channels: may the caller listen to this topic (gym:, members:, person:)? Never raises.';

create policy "azm members listen to their own signals" on realtime.messages
  for select to authenticated
  using (
    realtime.messages.extension in ('broadcast')
    and public.realtime_can_listen((select realtime.topic()))
  );

-- ---------------------------------------------------------------------------
-- 2. The sender (internal)
-- ---------------------------------------------------------------------------

-- One signal per (topic, kind) per transaction. A signal must NEVER break the
-- write that caused it: any error (no partition today, realtime missing) is
-- swallowed. The payload is only {kind}.
create function public.realtime_signal(p_topic text, p_kind text)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_key text := 'azm.rt.' || md5(coalesce(p_topic, '') || ':' || coalesce(p_kind, ''));
begin
  begin
    if p_topic is null or p_kind is null then
      return;
    end if;
    if coalesce(current_setting(v_key, true), '') = '1' then
      return;
    end if;
    perform set_config(v_key, '1', true);
    perform realtime.send(jsonb_build_object('kind', p_kind), 'changed', p_topic, true);
  exception when others then
    null;
  end;
end;
$$;

revoke all on function public.realtime_signal(text, text) from public, anon, authenticated;
comment on function public.realtime_signal(text, text) is
  'Internal: broadcast {kind} on a private Realtime topic, once per transaction. Called by triggers only; never raises.';

-- ---------------------------------------------------------------------------
-- 3. Trigger functions (small, one per shape)
-- ---------------------------------------------------------------------------

-- Statement triggers: one signal per gym touched by a bulk write.
create function private.rt_stmt_gym()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
begin
  -- TG_ARGV[0] = kind. The transition table is `new_rows`.
  for v_gym in select distinct n.gym_id from new_rows n loop
    perform public.realtime_signal('gym:' || v_gym::text, tg_argv[0]);
  end loop;
  return null;
end;
$$;

-- desk_subscriptions: the member's gym card reads its subscription from here,
-- and a desk sync is bulk, so members of the gym re-read their own card.
create function private.rt_stmt_card_members()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
begin
  for v_gym in select distinct n.gym_id from new_rows n loop
    perform public.realtime_signal('members:' || v_gym::text, 'card');
  end loop;
  return null;
end;
$$;

-- Row trigger on a table with gym_id: signal the gym (TG_ARGV[0] = kind).
create function private.rt_row_gym()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    perform public.realtime_signal('gym:' || old.gym_id::text, tg_argv[0]);
    return old;
  end if;
  perform public.realtime_signal('gym:' || new.gym_id::text, tg_argv[0]);
  return new;
end;
$$;

-- member_requests: the gym and the requester.
create function private.rt_member_requests()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.realtime_signal('gym:' || new.gym_id::text, 'requests');
  perform public.realtime_signal('person:' || new.person_id::text, 'requests');
  return new;
end;
$$;

-- memberships: the gym and the person of the membership (null until joined).
create function private.rt_memberships()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_person uuid;
begin
  if tg_op = 'DELETE' then
    v_gym := old.gym_id;
    v_person := old.person_id;
  else
    v_gym := new.gym_id;
    v_person := new.person_id;
  end if;
  perform public.realtime_signal('gym:' || v_gym::text, 'members');
  if v_person is not null then
    perform public.realtime_signal('person:' || v_person::text, 'members');
  end if;
  return null;
end;
$$;

-- plans: the gym and the person the plan belongs to.
create function private.rt_plans()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_person uuid;
begin
  select m.gym_id, m.person_id into v_gym, v_person
    from public.memberships m where m.id = new.membership_id;
  if v_gym is not null then
    perform public.realtime_signal('gym:' || v_gym::text, 'plan');
  end if;
  if v_person is not null then
    perform public.realtime_signal('person:' || v_person::text, 'plan');
  end if;
  return null;
end;
$$;

-- gym_announcements: the gym's managers and its members.
create function private.rt_announcements()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
begin
  v_gym := case when tg_op = 'DELETE' then old.gym_id else new.gym_id end;
  perform public.realtime_signal('gym:' || v_gym::text, 'news');
  perform public.realtime_signal('members:' || v_gym::text, 'news');
  return null;
end;
$$;

-- desk_customer_links: the linked (or unlinked) member's card.
create function private.rt_card_link()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid;
begin
  select m.person_id into v_person from public.memberships m where m.id = new.membership_id;
  if v_person is not null then
    perform public.realtime_signal('person:' || v_person::text, 'card');
  end if;
  return null;
end;
$$;

revoke all on function private.rt_stmt_gym(), private.rt_stmt_card_members(), private.rt_row_gym(),
  private.rt_member_requests(), private.rt_memberships(), private.rt_plans(),
  private.rt_announcements(), private.rt_card_link()
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. Triggers (AFTER, so a failed write sends nothing)
-- ---------------------------------------------------------------------------

-- desk_txs: one row per desk sync batch entry; one signal per statement.
create trigger rt_desk_txs_ins after insert on public.desk_txs
  referencing new table as new_rows
  for each statement execute function private.rt_stmt_gym('desk');
create trigger rt_desk_txs_upd after update on public.desk_txs
  referencing new table as new_rows
  for each statement execute function private.rt_stmt_gym('desk');

-- desk_subscriptions: the member's card (renewal, freeze synced from the desk).
create trigger rt_desk_subscriptions_ins after insert on public.desk_subscriptions
  referencing new table as new_rows
  for each statement execute function private.rt_stmt_card_members();
create trigger rt_desk_subscriptions_upd after update on public.desk_subscriptions
  referencing new table as new_rows
  for each statement execute function private.rt_stmt_card_members();

create trigger rt_gym_alerts after insert on public.gym_alerts
  for each row execute function private.rt_row_gym('alerts');

create trigger rt_member_requests after insert or update on public.member_requests
  for each row execute function private.rt_member_requests();

create trigger rt_memberships after insert or update or delete on public.memberships
  for each row execute function private.rt_memberships();

create trigger rt_plans after insert or update on public.plans
  for each row execute function private.rt_plans();

create trigger rt_gym_announcements after insert or update or delete on public.gym_announcements
  for each row execute function private.rt_announcements();

create trigger rt_desk_customer_links after insert or update on public.desk_customer_links
  for each row execute function private.rt_card_link();

-- workout_sessions of a gym (gym_id is null for solo workouts: never signalled).
create trigger rt_workout_sessions after insert on public.workout_sessions
  for each row when (new.gym_id is not null) execute function private.rt_row_gym('workouts');
