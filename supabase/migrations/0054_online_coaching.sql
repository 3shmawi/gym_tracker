-- Online coaching, server part C1a (design docs/designs/online_coaching.md:
-- D1, D2, D5, D6, D9, §6.1, §8; where the C1a build spec differs, the spec wins).
--
-- A coach works from a "coaching space": a `gyms` row with kind = 'coach'. The
-- coach is its owner, clients are trainee memberships. Everything that hangs
-- on a gym (plans, templates, can_for, real-time topics, the activity log)
-- keeps working with no new access rules. What is new:
--
--   * gyms.kind ('gym' | 'coach'), fixed for life; coach_spaces (settings,
--     the invited e-mail, the link switch); a pending OWNER invite that the
--     coach accepts like a captain invite (0030); admin_create_coach_space.
--   * Guards: a coach space never gets a desk, pay options, captains or a
--     coach who leaves.
--   * One reusable invite link per space (invites.kind = 'coach_link', 8
--     characters, HMAC only, rotatable, pausable). Opening it does NOT join: it
--     creates a join request (coach_join_requests) the coach accepts or
--     declines.
--   * Clients: contact_phone (coach-only column, in no grant), share_solo_since
--     (the client's switch), coach_clients(), set_client_phone(),
--     set_coach_sharing(), close_coaching().
--   * Workout reads: a coach reads the current stay only (restrictive
--     policy), plus solo workouts finished after the client turned sharing on.
--
-- Everything the apps call is a security definer function; the two new tables
-- have RLS enabled, no policies and no grants for anon/authenticated.
--
-- Docs read 2026-12-18: PostgreSQL 16 CREATE POLICY (AS RESTRICTIVE: all
-- restrictive policies must pass, with at least one permissive one) and
-- pg_timezone_names; Supabase Realtime "Broadcast from the database" and
-- Row Level Security (column grants hide new columns until granted).

-- ---------------------------------------------------------------------------
-- 1. gyms.kind
-- ---------------------------------------------------------------------------
alter table public.gyms
  add column kind text not null default 'gym' check (kind in ('gym', 'coach'));

-- A client who leaves keeps their own workouts: a coach space is always readable.
alter table public.gyms
  add constraint gyms_coach_history_readable
  check (kind <> 'coach' or history_after_end = 'readable');

-- `gyms` select is table-wide (0005): kind needs no grant. It is in no update grant.
create function private.gyms_kind_fixed()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.kind is distinct from old.kind then
    raise exception 'kind_fixed' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function private.gyms_kind_fixed() from public, anon, authenticated;

create trigger gyms_kind_fixed
  before update on public.gyms
  for each row execute function private.gyms_kind_fixed();

create function private.is_coach_gym(p_gym uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select g.kind = 'coach' from public.gyms g where g.id = p_gym), false)
$$;

-- The active owner (permanent session) of a coaching space.
create function private.i_own_coach(p_gym uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.i_own(p_gym) and private.is_coach_gym(p_gym)
$$;

revoke all on function private.is_coach_gym(uuid), private.i_own_coach(uuid) from public, anon;
grant execute on function private.is_coach_gym(uuid), private.i_own_coach(uuid)
  to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. coach_spaces (functions only)
-- ---------------------------------------------------------------------------
create table public.coach_spaces (
  gym_id uuid primary key references public.gyms (id) on delete cascade,
  -- Null until the coach accepts the invite.
  coach_person_id uuid references public.people (id) on delete set null,
  -- Null after the coach accepted.
  invited_email extensions.citext,
  time_zone text not null default 'Africa/Cairo',
  max_clients int not null default 30 check (max_clients between 1 and 1000),
  link_paused boolean not null default false,
  created_at timestamptz not null default now()
);

-- One coaching space per person.
create unique index coach_spaces_one_per_person
  on public.coach_spaces (coach_person_id) where coach_person_id is not null;

create function private.coach_spaces_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_coach_gym(new.gym_id) then
    raise exception 'not_a_coach_gym' using errcode = '22023';
  end if;
  if not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = new.time_zone) then
    raise exception 'invalid_time_zone' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function private.coach_spaces_guard() from public, anon, authenticated;

create trigger coach_spaces_guard
  before insert or update on public.coach_spaces
  for each row execute function private.coach_spaces_guard();

alter table public.coach_spaces enable row level security;
revoke all on table public.coach_spaces from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. A pending OWNER invite (coach space only)
-- ---------------------------------------------------------------------------
alter table public.memberships drop constraint memberships_invite_shape_ok;
alter table public.memberships
  add constraint memberships_invite_shape_ok check (
    (invited_email is null and invite_sent_at is null and invite_expires_at is null)
    or (
      role in ('captain', 'owner') and status = 'pending' and person_id is null
      and invited_email is not null
      and invite_sent_at is not null
      and invite_expires_at is not null
    )
  );

-- A check cannot look at another table: this trigger says an owner invite
-- (invite columns on a pending owner) exists only in a coach space. A pending
-- owner without an invite is not touched, so the error an API caller gets for
-- inserting an owner stays the permission error it always was.
create function private.memberships_owner_invite_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.role = 'owner' and new.status = 'pending' and new.invited_email is not null
     and not private.is_coach_gym(new.gym_id) then
    raise exception 'pending_owner_needs_coach_gym' using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function private.memberships_owner_invite_guard() from public, anon, authenticated;

create trigger memberships_owner_invite_guard
  before insert or update on public.memberships
  for each row execute function private.memberships_owner_invite_guard();

-- Same as 0030: clear the invite columns once the row is no longer a pending
-- captain, or a pending owner of a coach space.
create or replace function private.memberships_invite_shape()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not (
    new.status = 'pending'
    and (new.role = 'captain' or (new.role = 'owner' and private.is_coach_gym(new.gym_id)))
  ) then
    new.invited_email := null;
    new.invite_sent_at := null;
    new.invite_expires_at := null;
  end if;
  return new;
end;
$$;

-- create_invite (0031): a pending owner never gets a code either.
create or replace function public.create_invite(p_membership_id uuid, p_kind text default 'join')
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_person uuid := private.current_person_id();
  v_code text;
  v_id uuid;
  v_expires timestamptz := now() + interval '7 days';
  v_try int := 0;
begin
  if p_kind is null or p_kind not in ('join', 'recover') then
    raise exception 'invalid_kind' using errcode = '22023';
  end if;

  select * into v_m from public.memberships where id = p_membership_id for update;
  -- Same answer for "missing" and "not yours": no probing of ids.
  if not found or not private.can_for('members_manage', v_m.id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  -- Captains are invited by email (invite_captain), a coach owner by the
  -- developer (admin_create_coach_space); recovery codes were already
  -- trainee-only.
  if v_m.role in ('captain', 'owner') then
    raise exception 'invalid_membership' using errcode = '22023';
  end if;

  if p_kind = 'join' and not (v_m.status = 'pending' and v_m.person_id is null) then
    raise exception 'invalid_membership' using errcode = '22023';
  end if;
  if p_kind = 'recover' then
    -- Trainees only (never an owner or a captain), with a person.
    if v_m.person_id is null or v_m.role <> 'trainee' then
      raise exception 'invalid_membership' using errcode = '22023';
    end if;
    -- A recovery code moves the whole person to the phone that redeems it.
    -- A person with an email keeps personal data no gym may see: they get
    -- back in by signing in with that email instead.
    if not coalesce((
      select u.is_anonymous
      from public.people p
      join auth.users u on u.id = p.auth_user_id
      where p.id = v_m.person_id
    ), false) then
      raise exception 'has_email' using errcode = '22023';
    end if;
    -- A person in another active gym cannot be moved by this gym's captain.
    if exists (
      select 1
      from public.memberships o
      join public.gyms og on og.id = o.gym_id
      where o.person_id = v_m.person_id and o.gym_id <> v_m.gym_id
        and o.status = 'active' and og.deleted_at is null
    ) then
      raise exception 'person_in_other_gym' using errcode = '22023';
    end if;
  end if;

  update public.invites
     set revoked_at = now()
   where membership_id = v_m.id and used_at is null and revoked_at is null;

  loop
    v_try := v_try + 1;
    v_code := private.generate_invite_code();
    begin
      insert into public.invites (gym_id, membership_id, kind, code_hmac, expires_at, created_by)
      values (v_m.gym_id, v_m.id, p_kind, private.hash_invite_code(v_code), v_expires, v_person)
      returning id into v_id;
      exit;
    exception when unique_violation then
      if v_try >= 5 then raise; end if;
    end;
  end loop;

  perform private.log_activity(v_m.gym_id, 'invite_created', v_m.id, jsonb_build_object('kind', p_kind));

  return jsonb_build_object('invite_id', v_id, 'code', v_code, 'expires_at', v_expires);
end;
$$;

revoke all on function public.create_invite(uuid, text) from public, anon;
grant execute on function public.create_invite(uuid, text) to authenticated;

-- invite_captain (0031): a coach space has no captains in v1.
create or replace function public.invite_captain(
  p_gym uuid,
  p_name text,
  p_email text,
  p_permissions text[],
  p_all_trainees boolean,
  p_trainees uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_email extensions.citext;
  v_perms text[];
  v_trainees uuid[];
  v_id uuid;
begin
  if p_gym is null or not private.i_own(p_gym) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if private.is_coach_gym(p_gym) then
    raise exception 'not_supported' using errcode = '22023';
  end if;
  if char_length(v_name) < 1 or char_length(v_name) > 40 then
    raise exception 'invalid_name' using errcode = '22023';
  end if;
  v_email := private.clean_email(p_email);
  v_perms := private.clean_staff_permissions(p_permissions);
  v_trainees := private.clean_scope(p_gym, p_all_trainees, p_trainees);

  if exists (
    select 1
    from public.memberships m
    join public.people p on p.id = m.person_id
    join auth.users u on u.id = p.auth_user_id
    where m.gym_id = p_gym and m.status in ('pending', 'active')
      and u.email::extensions.citext operator(extensions.=) v_email
  ) then
    raise exception 'already_member' using errcode = '23505';
  end if;
  if exists (
    select 1 from public.memberships
    where gym_id = p_gym and invited_email operator(extensions.=) v_email
  ) then
    raise exception 'already_invited' using errcode = '23505';
  end if;
  if (select count(*) from public.memberships
       where gym_id = p_gym and invited_email is not null) >= 20 then
    raise exception 'too_many_pending_invites' using errcode = '23514';
  end if;

  perform private.note_captain_invite_send(p_gym);

  perform set_config('azm.activity_suppress', 'on', true);
  begin
    insert into public.memberships (
      gym_id, display_name, role, status, created_by,
      staff_permissions, all_trainees,
      invited_email, invite_sent_at, invite_expires_at
    ) values (
      p_gym, v_name, 'captain', 'pending', private.current_person_id(),
      v_perms, p_all_trainees,
      v_email, now(), now() + interval '7 days'
    ) returning id into v_id;
  exception when unique_violation then
    raise exception 'already_invited' using errcode = '23505';
  end;

  insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id)
  select p_gym, v_id, t from unnest(v_trainees) as t;
  perform set_config('azm.activity_suppress', 'off', true);
  perform private.log_activity(p_gym, 'captain_invited', v_id, jsonb_build_object(
    'permissions', cardinality(v_perms), 'all_trainees', p_all_trainees,
    'trainees', cardinality(v_trainees)
  ));

  return v_id;
end;
$$;

revoke all on function public.invite_captain(uuid, text, text, text[], boolean, uuid[]) from public, anon;
grant execute on function public.invite_captain(uuid, text, text, text[], boolean, uuid[]) to authenticated;

-- my_captain_invites gets a last column `kind`: 'captain' or 'coach'.
drop function public.my_captain_invites();
create function public.my_captain_invites()
returns table (
  membership_id uuid, gym_id uuid, gym_name text, inviter_name text,
  expires_at timestamptz, kind text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_email extensions.citext;
begin
  if (select auth.uid()) is null or not private.is_permanent() then
    return;
  end if;
  select u.email::extensions.citext into v_email
  from auth.users u
  where u.id = (select auth.uid())
    and u.email_confirmed_at is not null
    and u.is_anonymous = false;
  if v_email is null then
    return;
  end if;
  return query
    select m.id, m.gym_id, g.name, i.display_name, m.invite_expires_at,
           case when m.role = 'owner' then 'coach' else 'captain' end
    from public.memberships m
    join public.gyms g on g.id = m.gym_id and g.deleted_at is null
    left join public.memberships i on i.gym_id = m.gym_id and i.person_id = m.created_by
    where m.status = 'pending'
      and (m.role = 'captain' or (m.role = 'owner' and g.kind = 'coach'))
      and m.invited_email operator(extensions.=) v_email
      and m.invite_expires_at > now()
    order by m.invite_sent_at desc, m.id;
end;
$$;

revoke all on function public.my_captain_invites() from public, anon;
grant execute on function public.my_captain_invites() to authenticated;

-- answer_captain_invite (0031) also answers the pending owner row of a coach
-- space. Accepting sets coach_spaces.coach_person_id (one space per person:
-- 23505 already_coach, the row stays pending). Nothing is logged for the coach.
create or replace function public.answer_captain_invite(p_membership uuid, p_accept boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_email extensions.citext;
  v_m public.memberships;
  v_person uuid;
  v_coach boolean;
begin
  if v_user is null or not private.is_permanent() then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select u.email::extensions.citext into v_email
  from auth.users u
  where u.id = v_user and u.email_confirmed_at is not null and u.is_anonymous = false;
  if v_email is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_accept is null then
    raise exception 'invalid_answer' using errcode = '22023';
  end if;

  v_person := private.current_person_id();

  -- Idempotent accept: already accepted by this person.
  if p_accept and v_person is not null and exists (
    select 1 from public.memberships
    where id = p_membership and role in ('captain', 'owner') and status = 'active'
      and person_id = v_person
      and invited_email is null
      and (role = 'captain' or private.is_coach_gym(gym_id))
  ) then
    return;
  end if;

  select * into v_m from public.memberships where id = p_membership for update;
  v_coach := found and v_m.role = 'owner' and private.is_coach_gym(v_m.gym_id);
  -- One answer for every kind of "not yours": no probing.
  if not found
     or not (v_m.status = 'pending' and (v_m.role = 'captain' or v_coach))
     or v_m.invited_email is null
     or not (v_m.invited_email operator(extensions.=) v_email)
     or exists (select 1 from public.gyms g where g.id = v_m.gym_id and g.deleted_at is not null) then
    raise exception 'invite_not_found' using errcode = '22023';
  end if;
  if v_m.invite_expires_at <= now() then
    raise exception 'invite_expired' using errcode = '22023';
  end if;

  if not p_accept then
    perform set_config('azm.activity_suppress', 'on', true);
    update public.memberships set status = 'ended' where id = v_m.id;
    perform set_config('azm.activity_suppress', 'off', true);
    if not v_coach then
      -- The invitee is not a member of the gym: the pending row is the actor.
      perform private.log_activity(v_m.gym_id, 'captain_invite_declined', v_m.id, '{}'::jsonb, v_m.id);
    end if;
    return;
  end if;

  if v_person is null then
    insert into public.people (auth_user_id, display_name)
    values (v_user, left(v_m.display_name, 40))
    on conflict (auth_user_id) do nothing;
    v_person := private.current_person_id();
  end if;
  if exists (
    select 1 from public.memberships
    where gym_id = v_m.gym_id and person_id = v_person
  ) then
    raise exception 'already_member' using errcode = '23505';
  end if;
  if v_coach and exists (
    select 1 from public.coach_spaces cs where cs.coach_person_id = v_person
  ) then
    raise exception 'already_coach' using errcode = '23505';
  end if;
  update public.memberships
     set person_id = v_person, status = 'active', joined_at = now()
   where id = v_m.id;
  if v_coach then
    update public.coach_spaces
       set coach_person_id = v_person, invited_email = null
     where gym_id = v_m.gym_id;
  else
    -- The new captain is the actor, so this comes after the row is active.
    perform private.log_activity(v_m.gym_id, 'captain_joined', v_m.id, '{}'::jsonb);
  end if;
end;
$$;

revoke all on function public.answer_captain_invite(uuid, boolean) from public, anon;
grant execute on function public.answer_captain_invite(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. admin_create_coach_space / admin_resend_coach_invite (secret key only)
-- ---------------------------------------------------------------------------
create function public.admin_create_coach_space(p_email text, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_email extensions.citext;
  v_gym uuid;
  v_member uuid;
begin
  if char_length(v_name) < 1 or char_length(v_name) > 60 or v_name ~ '[[:cntrl:]]' then
    return jsonb_build_object('ok', false, 'error', 'invalid_name');
  end if;
  begin
    v_email := private.clean_email(p_email);
  exception when sqlstate '22023' then
    return jsonb_build_object('ok', false, 'error', 'invalid_email');
  end;

  if exists (
    select 1
    from auth.users u
    join public.people p on p.auth_user_id = u.id
    join public.coach_spaces cs on cs.coach_person_id = p.id
    where u.email_confirmed_at is not null
      and u.email::extensions.citext operator(extensions.=) v_email
  ) then
    return jsonb_build_object('ok', false, 'error', 'already_coach');
  end if;

  insert into public.gyms (name, kind) values (v_name, 'coach') returning id into v_gym;
  insert into public.coach_spaces (gym_id, invited_email) values (v_gym, v_email);
  insert into public.memberships (
    gym_id, display_name, role, status,
    invited_email, invite_sent_at, invite_expires_at
  ) values (
    v_gym, btrim(left(v_name, 40)), 'owner', 'pending',
    v_email, now(), now() + interval '7 days'
  ) returning id into v_member;

  return jsonb_build_object('ok', true, 'gym_id', v_gym, 'membership_id', v_member);
end;
$$;

revoke all on function public.admin_create_coach_space(text, text) from public, anon, authenticated;
grant execute on function public.admin_create_coach_space(text, text) to service_role;

create function public.admin_resend_coach_invite(p_gym uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  update public.memberships m
     set invite_sent_at = now(), invite_expires_at = now() + interval '7 days'
   where m.gym_id = p_gym and m.role = 'owner' and m.status = 'pending'
     and m.invited_email is not null and private.is_coach_gym(m.gym_id)
  returning m.id into v_id;
  if v_id is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object('ok', true, 'membership_id', v_id);
end;
$$;

revoke all on function public.admin_resend_coach_invite(uuid) from public, anon, authenticated;
grant execute on function public.admin_resend_coach_invite(uuid) to service_role;

-- ---------------------------------------------------------------------------
-- 5. Gym-only features refuse a coach space (D2)
--    Desk, member requests, the gym card and the door code all need a row of
--    gym_desks or gym_pay_options, so these two guards close them.
-- ---------------------------------------------------------------------------
create function private.reject_coach_gym()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.is_coach_gym(new.gym_id) then
    raise exception 'not_a_gym' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function private.reject_coach_gym() from public, anon, authenticated;

create trigger gym_desks_not_coach
  before insert on public.gym_desks
  for each row execute function private.reject_coach_gym();
create trigger gym_pay_options_not_coach
  before insert on public.gym_pay_options
  for each row execute function private.reject_coach_gym();

-- ---------------------------------------------------------------------------
-- 6. leave_gym (0005): the coach cannot leave their own space
-- ---------------------------------------------------------------------------
create or replace function public.leave_gym(p_membership_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_updated int;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if exists (
    select 1 from public.memberships m
    where m.id = p_membership_id and m.person_id = v_person
      and m.role = 'owner' and m.status = 'active'
      and private.is_coach_gym(m.gym_id)
  ) then
    raise exception 'owner_cannot_leave' using errcode = '22023';
  end if;
  update public.memberships
     set status = 'ended'
   where id = p_membership_id
     and person_id = v_person
     and status = 'active';
  get diagnostics v_updated = row_count;
  if v_updated = 0 then
    raise exception 'forbidden' using errcode = '42501';
  end if;
end;
$$;

revoke all on function public.leave_gym(uuid) from public, anon;
grant execute on function public.leave_gym(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 14. Activity kinds (0035 list + six)
-- ---------------------------------------------------------------------------
alter table public.gym_activity drop constraint gym_activity_kind_check;
alter table public.gym_activity add constraint gym_activity_kind_check check (kind in (
  'member_added', 'member_ended', 'member_renamed',
  'member_permissions_changed', 'member_role_changed',
  'staff_access_changed',
  'captain_invited', 'captain_invite_resent', 'captain_invite_revoked',
  'captain_invite_declined', 'captain_joined',
  'plan_saved', 'plan_template_applied',
  'template_created', 'template_updated', 'template_deleted',
  'exercise_pictures_saved', 'exercise_video_set', 'exercise_video_removed',
  'invite_created', 'invite_revoked',
  'gym_settings_changed',
  'desk_pairing_created', 'desk_revoked',
  'coach_link_created', 'coach_link_paused',
  'client_request_accepted', 'client_request_declined',
  'client_phone_set', 'coaching_closed'
));

-- ---------------------------------------------------------------------------
-- 7. The coach link (a reusable invite)
-- ---------------------------------------------------------------------------
alter table public.invites drop constraint invites_kind_check;
alter table public.invites add constraint invites_kind_check
  check (kind in ('join', 'recover', 'demo', 'coach_link'));

alter table public.invites drop constraint invites_expiry_window;
alter table public.invites add constraint invites_expiry_window check (
  (kind in ('demo', 'coach_link') and expires_at is null)
  or (kind not in ('demo', 'coach_link') and expires_at is not null
      and expires_at > created_at and expires_at <= created_at + interval '7 days')
);

alter table public.invites drop constraint invites_demo_shape;
alter table public.invites add constraint invites_demo_shape check (
  ((kind in ('demo', 'coach_link')) = (membership_id is null))
  and (kind not in ('demo', 'coach_link') or used_at is null)
);

create or replace function private.invites_demo_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.kind = 'demo'
     and not exists (select 1 from public.gyms g where g.id = new.gym_id and g.is_demo) then
    raise exception 'a demo invite needs a demo gym' using errcode = '23514';
  end if;
  if new.kind = 'coach_link'
     and not exists (select 1 from public.gyms g where g.id = new.gym_id and g.kind = 'coach') then
    raise exception 'a coach link needs a coaching space' using errcode = '23514';
  end if;
  return new;
end;
$$;

-- 8 characters of the same 31-letter alphabet and randomness as the 6-character
-- code (private.generate_code, 0035); about 39.6 bits, because the link is reusable.
create function private.generate_coach_code()
returns text
language sql
volatile
security definer
set search_path = ''
as $$
  select private.generate_code(8)
$$;

revoke all on function private.generate_coach_code() from public, anon, authenticated;

-- Owner only; the code is shown once. A new link revokes the old one.
-- Errors in the answer: forbidden, rate_limited (10 a day per space).
create function public.create_coach_link(p_gym uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text;
  v_id uuid;
  v_try int := 0;
begin
  if p_gym is null or not private.i_own_coach(p_gym) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  perform private.lock_gym(p_gym);
  if (select count(*) from public.invites
       where gym_id = p_gym and kind = 'coach_link'
         and created_at > now() - interval '24 hours') >= 10 then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;

  update public.invites
     set revoked_at = now()
   where gym_id = p_gym and kind = 'coach_link' and revoked_at is null;

  loop
    v_try := v_try + 1;
    v_code := private.generate_coach_code();
    begin
      insert into public.invites (gym_id, kind, code_hmac, created_by)
      values (p_gym, 'coach_link', private.hash_invite_code(v_code), private.current_person_id())
      returning id into v_id;
      exit;
    exception when unique_violation then
      if v_try >= 5 then raise; end if;
    end;
  end loop;

  update public.coach_spaces set link_paused = false where gym_id = p_gym;
  perform private.log_activity(p_gym, 'coach_link_created', null, '{}'::jsonb);
  return jsonb_build_object('ok', true, 'code', v_code, 'invite_id', v_id);
end;
$$;

create function public.pause_coach_link(p_gym uuid, p_paused boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_gym is null or not private.i_own_coach(p_gym) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_paused is null then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  update public.coach_spaces set link_paused = p_paused where gym_id = p_gym;
  perform private.log_activity(p_gym, 'coach_link_paused', null,
    jsonb_build_object('paused', p_paused));
  return jsonb_build_object('ok', true);
end;
$$;

-- Never the code.
create function public.coach_link_status(p_gym uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_created timestamptz;
  v_paused boolean;
begin
  if p_gym is null or not private.i_own_coach(p_gym) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select i.created_at into v_created
    from public.invites i
   where i.gym_id = p_gym and i.kind = 'coach_link' and i.revoked_at is null
   order by i.created_at desc limit 1;
  select cs.link_paused into v_paused from public.coach_spaces cs where cs.gym_id = p_gym;
  return jsonb_build_object(
    'ok', true,
    'has_link', v_created is not null,
    'paused', coalesce(v_paused, false),
    'created_at', v_created
  );
end;
$$;

revoke all on function public.create_coach_link(uuid), public.pause_coach_link(uuid, boolean),
  public.coach_link_status(uuid) from public, anon;
grant execute on function public.create_coach_link(uuid), public.pause_coach_link(uuid, boolean),
  public.coach_link_status(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 7b. realtime_signal (0052) fix: its once-per-transaction key was
--     'azm.rt.' || md5(...), and a custom setting name must not start a part
--     with a digit, so for about 10 in 16 topics set_config raised, the
--     handler swallowed it and NO signal was ever sent. A letter in front of
--     the hash makes every key valid; nothing else changes.
-- ---------------------------------------------------------------------------
create or replace function public.realtime_signal(p_topic text, p_kind text)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_key text := 'azm.rt.k' || md5(coalesce(p_topic, '') || ':' || coalesce(p_kind, ''));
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

-- ---------------------------------------------------------------------------
-- 8. coach_join_requests (functions only)
-- ---------------------------------------------------------------------------
create table public.coach_join_requests (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  person_id uuid not null references public.people (id) on delete cascade,
  display_name text not null
    check (char_length(display_name) between 1 and 40 and display_name = btrim(display_name)),
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'declined', 'cancelled', 'expired')),
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  membership_id uuid references public.memberships (id) on delete set null
);

create unique index coach_join_requests_one_open
  on public.coach_join_requests (gym_id, person_id) where status = 'pending';
create index coach_join_requests_gym_idx
  on public.coach_join_requests (gym_id, status, created_at);
create index coach_join_requests_person_idx
  on public.coach_join_requests (person_id, created_at);
create index coach_join_requests_membership_idx
  on public.coach_join_requests (membership_id) where membership_id is not null;

create function private.coach_join_requests_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_coach_gym(new.gym_id) then
    raise exception 'not_a_coach_gym' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function private.coach_join_requests_guard() from public, anon, authenticated;

create trigger coach_join_requests_guard
  before insert on public.coach_join_requests
  for each row execute function private.coach_join_requests_guard();

alter table public.coach_join_requests enable row level security;
revoke all on table public.coach_join_requests from anon, authenticated;

-- Real-time (0052 style): the coach's gym topic and the requester's person topic.
create function private.rt_coach_requests()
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

revoke all on function private.rt_coach_requests() from public, anon, authenticated;

create trigger rt_coach_join_requests
  after insert or update on public.coach_join_requests
  for each row execute function private.rt_coach_requests();

-- Expiry is lazy: a pending request older than 14 days becomes 'expired' the
-- next time anything looks at the space (null = every space, for the purge).
create function private.expire_coach_requests(p_gym uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.coach_join_requests
     set status = 'expired', decided_at = now()
   where status = 'pending'
     and created_at < now() - interval '14 days'
     and (p_gym is null or gym_id = p_gym)
$$;

revoke all on function private.expire_coach_requests(uuid) from public, anon, authenticated;

create function public.purge_coach_requests()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_expired bigint;
  v_deleted bigint;
begin
  with e as (
    update public.coach_join_requests
       set status = 'expired', decided_at = now()
     where status = 'pending' and created_at < now() - interval '14 days'
    returning 1
  )
  select count(*) into v_expired from e;
  delete from public.coach_join_requests
   where status <> 'pending'
     and coalesce(decided_at, created_at) < now() - interval '90 days';
  get diagnostics v_deleted = row_count;
  return jsonb_build_object('expired', v_expired, 'deleted', v_deleted);
end;
$$;

revoke all on function public.purge_coach_requests() from public, anon, authenticated;
grant execute on function public.purge_coach_requests() to service_role;

-- 0035's list plus the daily request purge.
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
  return 'scheduled';
end;
$$;

revoke all on function public.schedule_maintenance() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 9. redeem_invite_core (0010 body) + the coach_link kind
--    Code: 6 characters (one-time codes) or 8 (a coach link). A coach link
--    never joins: it creates (or returns) a join request.
-- ---------------------------------------------------------------------------
create function private.coach_request_payload(p_gym public.gyms, p_request uuid)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'ok', true,
    'requested', true,
    'request_id', p_request,
    'coach', jsonb_build_object(
      'id', p_gym.id,
      'name', p_gym.name,
      'logo_path', p_gym.logo_path,
      'logo_updated_at', p_gym.logo_updated_at,
      'brand_color', p_gym.brand_color
    )
  )
$$;

revoke all on function private.coach_request_payload(public.gyms, uuid)
  from public, anon, authenticated;
grant execute on function private.coach_request_payload(public.gyms, uuid) to service_role;

create or replace function public.redeem_invite_core(
  p_auth_user_id uuid,
  p_code text,
  p_install_id uuid,
  p_ip text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip_hash text;
  v_inv public.invites;
  v_m public.memberships;
  v_gym public.gyms;
  v_person uuid;
  v_target uuid;
  v_reason text;
  v_person_name text;
  v_request uuid;
begin
  if p_auth_user_id is null or p_code is null or p_install_id is null then
    return jsonb_build_object('ok', false, 'reason', 'invalid');
  end if;
  v_ip_hash := private.hash_ip(coalesce(nullif(left(p_ip, 64), ''), 'unknown'));

  -- One redeem at a time per auth user: the counters below stay exact.
  perform pg_advisory_xact_lock(hashtextextended(p_auth_user_id::text, 0));

  -- Throttle (not recorded: a locked-out person must not stay locked out).
  if (select count(*) from public.invite_attempts
       where auth_user_id = p_auth_user_id and not ok
         and at > now() - interval '1 hour') >= 10
     or (select count(*) from public.invite_attempts
          where ip_hash = v_ip_hash and not ok
            and at > now() - interval '1 hour') >= 30
     or (select count(*) from public.invite_attempts
          where not ok and at > now() - interval '10 minutes') > 200 then
    return jsonb_build_object('ok', false, 'reason', 'throttled');
  end if;

  if p_code !~ '^[A-HJKMNP-Z2-9]{6}([A-HJKMNP-Z2-9]{2})?$' then
    v_reason := 'not_found';
  else
    select * into v_inv
      from public.invites
     where code_hmac = private.hash_invite_code(p_code)
     for update;
    if not found then
      v_reason := 'not_found';
    end if;
  end if;

  if v_reason is null then
    if v_inv.kind not in ('demo', 'coach_link') then
      select * into v_m from public.memberships where id = v_inv.membership_id for update;
    end if;
    select * into v_gym from public.gyms where id = v_inv.gym_id;
    select id into v_person from public.people where auth_user_id = p_auth_user_id;

    if v_gym.id is null or v_gym.deleted_at is not null then
      v_reason := 'not_found';
    elsif v_inv.revoked_at is not null then
      v_reason := 'revoked';
    elsif v_inv.kind = 'coach_link' then
      -- Reusable: no single-use, no expiry. Only valid for a coaching space,
      -- and only while the coach has not paused the link.
      if v_gym.kind <> 'coach' then
        v_reason := 'not_found';
      elsif coalesce(
        (select cs.link_paused from public.coach_spaces cs where cs.gym_id = v_gym.id), true) then
        v_reason := 'revoked';
      end if;
    elsif v_inv.kind = 'demo' then
      -- Reusable: no single-use, no expiry. Only valid for a demo gym.
      if not v_gym.is_demo then v_reason := 'not_found'; end if;
    elsif v_inv.used_at is not null then
      -- The same phone retrying after a lost answer is a success, nothing else is.
      if v_inv.bound_install_id = p_install_id
         and v_person is not null and v_m.person_id = v_person and v_m.status = 'active' then
        insert into public.invite_attempts (auth_user_id, ip_hash, ok)
        values (p_auth_user_id, v_ip_hash, true);
        return private.redeem_payload(v_gym, v_m);
      end if;
      v_reason := 'used';
    elsif v_inv.expires_at <= now() then
      v_reason := 'expired';
    elsif v_inv.kind = 'join' and not (v_m.status = 'pending' and v_m.person_id is null) then
      v_reason := 'not_found';
    elsif v_inv.kind = 'recover' and v_m.person_id is null then
      v_reason := 'not_found';
    end if;
  end if;

  if v_reason is null and v_inv.kind = 'coach_link' then
    -- A join request, not a membership. The client limit is checked when the
    -- coach accepts, not here.
    perform private.lock_gym(v_gym.id);
    perform private.expire_coach_requests(v_gym.id);
    if v_person is null then
      insert into public.people (auth_user_id, display_name)
      values (p_auth_user_id, null)
      returning id into v_person;
    end if;
    select p.display_name into v_person_name from public.people p where p.id = v_person;

    if exists (
      select 1 from public.memberships m
       where m.gym_id = v_gym.id and m.person_id = v_person and m.status = 'active'
    ) then
      v_reason := 'conflict';
    else
      select r.id into v_request
        from public.coach_join_requests r
       where r.gym_id = v_gym.id and r.person_id = v_person and r.status = 'pending';
      if v_request is null then
        if (select count(*) from public.coach_join_requests r
             where r.gym_id = v_gym.id and r.status = 'pending') >= 50 then
          v_reason := 'requests_full';
        elsif (select count(*) from public.coach_join_requests r
                where r.person_id = v_person
                  and r.created_at > now() - interval '24 hours') >= 3 then
          v_reason := 'too_many_requests';
        else
          insert into public.coach_join_requests (gym_id, person_id, display_name)
          values (v_gym.id, v_person, coalesce(v_person_name, 'Client'))
          returning id into v_request;
        end if;
      end if;
    end if;

    if v_reason is null then
      insert into public.invite_attempts (auth_user_id, ip_hash, ok)
      values (p_auth_user_id, v_ip_hash, true);
      return private.coach_request_payload(v_gym, v_request);
    end if;
  end if;

  if v_reason is null and v_inv.kind = 'demo' then
    -- App Review: every use gives (or re-activates) a trainee membership with
    -- all permissions in the demo gym. The code is not consumed.
    if v_person is null then
      insert into public.people (auth_user_id, display_name)
      values (p_auth_user_id, 'App Review')
      returning id into v_person;
    end if;
    select * into v_m from public.memberships
     where gym_id = v_inv.gym_id and person_id = v_person for update;
    if not found then
      insert into public.memberships (
        gym_id, person_id, display_name, role, status,
        can_edit_targets, can_edit_plan, can_build_own_plan, joined_at
      ) values (
        v_inv.gym_id, v_person, 'App Review', 'trainee', 'active', true, true, true, now()
      ) returning * into v_m;
    elsif v_m.status <> 'active' then
      update public.memberships
         set status = 'active', joined_at = now(), ended_at = null, ended_by = null
       where id = v_m.id
      returning * into v_m;
    end if;
    insert into public.invite_attempts (auth_user_id, ip_hash, ok)
    values (p_auth_user_id, v_ip_hash, true);
    return private.redeem_payload(v_gym, v_m);
  end if;

  if v_reason is null then
    if v_inv.kind = 'join' then
      if v_person is null then
        insert into public.people (auth_user_id, display_name)
        values (p_auth_user_id, left(v_m.display_name, 40))
        returning id into v_person;
      end if;
      if exists (select 1 from public.memberships
                  where gym_id = v_m.gym_id and person_id = v_person) then
        v_reason := 'conflict';
      else
        update public.memberships
           set person_id = v_person, status = 'active', joined_at = now()
         where id = v_m.id
        returning * into v_m;
      end if;
    else
      -- recover: the person moves to this phone's auth user.
      v_target := v_m.person_id;
      if v_person is not null and v_person <> v_target then
        v_reason := 'conflict';
      elsif v_person is null and exists (
        select 1
        from public.memberships o
        join public.gyms og on og.id = o.gym_id
        where o.person_id = v_target and o.gym_id <> v_m.gym_id
          and o.status = 'active' and og.deleted_at is null
      ) then
        v_reason := 'conflict';
      else
        if v_person is null then
          -- RLS keys on people.auth_user_id: the old session is cut off here.
          update public.people set auth_user_id = p_auth_user_id where id = v_target;
        end if;
        if v_m.status <> 'active' then
          update public.memberships
             set status = 'active', joined_at = now(), ended_at = null, ended_by = null
           where id = v_m.id
          returning * into v_m;
        end if;
      end if;
    end if;
  end if;

  if v_reason is not null then
    insert into public.invite_attempts (auth_user_id, ip_hash, ok)
    values (p_auth_user_id, v_ip_hash, false);
    return jsonb_build_object('ok', false, 'reason', v_reason);
  end if;

  update public.invites
     set used_at = now(), bound_install_id = p_install_id
   where id = v_inv.id;
  insert into public.invite_attempts (auth_user_id, ip_hash, ok)
  values (p_auth_user_id, v_ip_hash, true);
  return private.redeem_payload(v_gym, v_m);
end;
$$;

-- ---------------------------------------------------------------------------
-- 11. Clients: contact_phone, share_solo_since
--     contact_phone is in NO grant (select, insert or update): only
--     set_client_phone (owner) writes it and coach_clients() reads it.
--     share_solo_since is readable; only set_coach_sharing (the member) writes it.
-- ---------------------------------------------------------------------------
alter table public.memberships
  add column contact_phone text check (contact_phone is null or contact_phone ~ '^\+?[0-9]{6,19}$'),
  add column share_solo_since timestamptz;

grant select (share_solo_since) on table public.memberships to authenticated;

comment on column public.memberships.contact_phone is
  'A client phone the coach typed. Not granted to any API role; the coach reads it through coach_clients().';

-- Both only on a trainee row of a coaching space.
create function private.memberships_coach_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (new.contact_phone is not null or new.share_solo_since is not null)
     and not (new.role = 'trainee' and private.is_coach_gym(new.gym_id)) then
    raise exception 'coach_client_only' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function private.memberships_coach_only() from public, anon, authenticated;

create trigger memberships_coach_only
  before insert or update on public.memberships
  for each row execute function private.memberships_coach_only();

-- The coach may read a client's data: can_for is not enough (it never looks at
-- the target's status), so also: active, trainee, coaching space.
create function private.coach_can_read(p_membership uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.can_for('members_view', p_membership)
     and coalesce((
       select m.status = 'active' and m.role = 'trainee' and private.is_coach_gym(m.gym_id)
       from public.memberships m where m.id = p_membership
     ), false)
$$;

revoke all on function private.coach_can_read(uuid) from public, anon;
grant execute on function private.coach_can_read(uuid) to authenticated, service_role;

-- set_client_phone: owner of the coaching space. Spaces, dashes and
-- parentheses are dropped, Arabic-Indic digits become ASCII; empty clears.
create function public.set_client_phone(p_membership uuid, p_phone text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_phone text;
begin
  select * into v_m from public.memberships where id = p_membership for update;
  if not found or not private.i_own_coach(v_m.gym_id)
     or v_m.role <> 'trainee' or v_m.status not in ('active', 'pending') then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if p_phone is not null and char_length(p_phone) > 64 then
    return jsonb_build_object('ok', false, 'error', 'bad_phone');
  end if;
  v_phone := regexp_replace(
    translate(coalesce(p_phone, ''),
      '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'),
    '[\s\-()]', '', 'g');
  if v_phone = '' then
    v_phone := null;
  elsif v_phone !~ '^\+?[0-9]{6,19}$' then
    return jsonb_build_object('ok', false, 'error', 'bad_phone');
  end if;
  update public.memberships set contact_phone = v_phone where id = v_m.id;
  perform private.log_activity(v_m.gym_id, 'client_phone_set', v_m.id, '{}'::jsonb);
  return jsonb_build_object('ok', true);
end;
$$;

-- set_coach_sharing: the member themself, an active trainee of a coaching space.
create function public.set_coach_sharing(p_membership uuid, p_on boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
begin
  if p_on is null then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  select * into v_m from public.memberships where id = p_membership for update;
  if not found or v_m.person_id is distinct from private.current_person_id()
     or v_m.status <> 'active' or v_m.role <> 'trainee' then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if not private.is_coach_gym(v_m.gym_id) then
    return jsonb_build_object('ok', false, 'error', 'not_coach');
  end if;
  update public.memberships
     set share_solo_since = case when p_on then coalesce(v_m.share_solo_since, now()) else null end
   where id = v_m.id;
  return jsonb_build_object('ok', true);
end;
$$;

-- coach_clients: active and pending trainees of the space (owner only).
create function public.coach_clients(p_gym uuid)
returns table (
  membership_id uuid, display_name text, status text, joined_at timestamptz,
  contact_phone text, shares_solo boolean, last_workout_at timestamptz, has_plan boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym is null or not private.i_own_coach(p_gym) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query
    select m.id, m.display_name, m.status, m.joined_at, m.contact_phone,
           m.share_solo_since is not null,
           greatest(
             (select max(ws.finished_at) from public.workout_sessions ws
               where ws.gym_id = p_gym and ws.membership_id = m.id
                 and ws.finished_at >= m.joined_at),
             (select max(ws.finished_at) from public.workout_sessions ws
               where ws.gym_id is null and ws.person_id = m.person_id
                 and m.share_solo_since is not null
                 and ws.finished_at >= m.share_solo_since)
           ),
           exists (select 1 from public.plans p where p.membership_id = m.id)
      from public.memberships m
     where m.gym_id = p_gym and m.role = 'trainee' and m.status in ('active', 'pending')
     order by m.status, m.display_name, m.id;
end;
$$;

revoke all on function public.set_client_phone(uuid, text), public.set_coach_sharing(uuid, boolean),
  public.coach_clients(uuid) from public, anon;
grant execute on function public.set_client_phone(uuid, text), public.set_coach_sharing(uuid, boolean),
  public.coach_clients(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 10. Request RPCs
-- ---------------------------------------------------------------------------
create function public.coach_join_requests_list(p_gym uuid)
returns table (id uuid, display_name text, created_at timestamptz)
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if p_gym is null or not private.i_own_coach(p_gym) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  perform private.expire_coach_requests(p_gym);
  return query
    select r.id, r.display_name, r.created_at
      from public.coach_join_requests r
     where r.gym_id = p_gym and r.status = 'pending'
     order by r.created_at, r.id
     limit 100;
end;
$$;

-- Accept or decline (owner). Answers: not_found (not yours / missing),
-- already_decided, client_limit (stays pending), already_member (the request is
-- closed as cancelled).
create function public.coach_join_request_decide(p_request uuid, p_accept boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_r public.coach_join_requests;
  v_coach uuid := private.current_person_id();
  v_max int;
  v_m public.memberships;
  v_id uuid;
  v_has_row boolean;
begin
  if p_accept is null then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  select r.gym_id into v_gym from public.coach_join_requests r where r.id = p_request;
  if v_gym is null or not private.i_own_coach(v_gym) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  perform private.lock_gym(v_gym);
  perform private.expire_coach_requests(v_gym);
  select * into v_r from public.coach_join_requests where id = p_request for update;
  if v_r.status <> 'pending' then
    return jsonb_build_object('ok', false, 'error', 'already_decided');
  end if;

  if not p_accept then
    update public.coach_join_requests
       set status = 'declined', decided_at = now()
     where id = v_r.id;
    perform private.log_activity(v_gym, 'client_request_declined', null, '{}'::jsonb);
    return jsonb_build_object('ok', true);
  end if;

  select cs.max_clients into v_max from public.coach_spaces cs where cs.gym_id = v_gym;
  if (select count(*) from public.memberships m
       where m.gym_id = v_gym and m.role = 'trainee' and m.status = 'active')
     >= coalesce(v_max, 30) then
    return jsonb_build_object('ok', false, 'error', 'client_limit');
  end if;

  select * into v_m from public.memberships
   where gym_id = v_gym and person_id = v_r.person_id for update;
  v_has_row := found;
  if v_has_row and v_m.status = 'active' then
    update public.coach_join_requests
       set status = 'cancelled', decided_at = now()
     where id = v_r.id;
    return jsonb_build_object('ok', false, 'error', 'already_member');
  end if;
  if v_has_row and v_m.role <> 'trainee' then
    return jsonb_build_object('ok', false, 'error', 'already_member');
  end if;

  perform set_config('azm.activity_suppress', 'on', true);
  if v_has_row then
    -- Came back: the same row, a new stay, everything back to the defaults.
    update public.memberships
       set status = 'active', joined_at = now(), ended_at = null, ended_by = null,
           display_name = v_r.display_name, share_solo_since = null, contact_phone = null,
           can_edit_targets = true, can_edit_plan = false, can_build_own_plan = false
     where id = v_m.id;
    v_id := v_m.id;
  else
    insert into public.memberships (
      gym_id, person_id, display_name, role, status,
      can_edit_targets, can_edit_plan, can_build_own_plan, created_by, joined_at
    ) values (
      v_gym, v_r.person_id, v_r.display_name, 'trainee', 'active',
      true, false, false, v_coach, now()
    ) returning id into v_id;
  end if;
  update public.coach_join_requests
     set status = 'accepted', decided_at = now(), membership_id = v_id
   where id = v_r.id;
  perform set_config('azm.activity_suppress', 'off', true);
  perform private.log_activity(v_gym, 'client_request_accepted', v_id, '{}'::jsonb);
  return jsonb_build_object('ok', true, 'membership_id', v_id);
end;
$$;

-- The caller's own last 20 requests (any signed-in person).
create function public.my_coach_join_requests()
returns table (
  id uuid, gym_id uuid, coach_name text, logo_path text, status text, created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
begin
  if v_person is null then
    return;
  end if;
  return query
    select r.id, r.gym_id, g.name, g.logo_path,
           case when r.status = 'pending' and r.created_at < now() - interval '14 days'
                then 'expired' else r.status end,
           r.created_at
      from public.coach_join_requests r
      join public.gyms g on g.id = r.gym_id and g.deleted_at is null
     where r.person_id = v_person
     order by r.created_at desc, r.id
     limit 20;
end;
$$;

create function public.cancel_coach_join_request(p_request uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r public.coach_join_requests;
begin
  select * into v_r from public.coach_join_requests
   where id = p_request and person_id = private.current_person_id() for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  perform private.expire_coach_requests(v_r.gym_id);
  select * into v_r from public.coach_join_requests where id = v_r.id;
  if v_r.status <> 'pending' then
    return jsonb_build_object('ok', false, 'error', 'already_decided');
  end if;
  update public.coach_join_requests
     set status = 'cancelled', decided_at = now()
   where id = v_r.id;
  return jsonb_build_object('ok', true);
end;
$$;

create function public.set_coach_request_name(p_request uuid, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r public.coach_join_requests;
  v_name text := btrim(coalesce(p_name, ''));
begin
  select * into v_r from public.coach_join_requests
   where id = p_request and person_id = private.current_person_id() for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if char_length(v_name) < 1 or char_length(v_name) > 40 or v_name ~ '[[:cntrl:]]' then
    return jsonb_build_object('ok', false, 'error', 'bad_name');
  end if;
  perform private.expire_coach_requests(v_r.gym_id);
  select * into v_r from public.coach_join_requests where id = v_r.id;
  if v_r.status <> 'pending' then
    return jsonb_build_object('ok', false, 'error', 'already_decided');
  end if;
  update public.coach_join_requests set display_name = v_name where id = v_r.id;
  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.coach_join_requests_list(uuid),
  public.coach_join_request_decide(uuid, boolean), public.my_coach_join_requests(),
  public.cancel_coach_join_request(uuid), public.set_coach_request_name(uuid, text)
  from public, anon;
grant execute on function public.coach_join_requests_list(uuid),
  public.coach_join_request_decide(uuid, boolean), public.my_coach_join_requests(),
  public.cancel_coach_join_request(uuid), public.set_coach_request_name(uuid, text)
  to authenticated;

-- ---------------------------------------------------------------------------
-- 12. Workout reads (D6, D9)
-- ---------------------------------------------------------------------------

-- Solo workouts a client chose to share, finished after the switch was turned on.
create policy "coach reads shared solo sessions" on public.workout_sessions
  for select to authenticated
  using (
    gym_id is null
    and exists (
      select 1 from public.memberships m
       where m.person_id = workout_sessions.person_id
         and m.share_solo_since is not null
         and workout_sessions.finished_at >= m.share_solo_since
         and m.status = 'active'
         and (select private.coach_can_read(m.id))
    )
  );

-- A coach sees the current stay only. Sessions outside a coaching space, and
-- the caller's own sessions, always pass; every permissive policy still has to
-- allow the row as before.
create function private.coach_session_in_stay(
  p_gym uuid, p_membership uuid, p_person uuid, p_finished_at timestamptz
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_gym is null then true
    when not private.is_coach_gym(p_gym) then true
    when p_person is not distinct from private.current_person_id() then true
    else coalesce(
      (select p_finished_at >= m.joined_at from public.memberships m where m.id = p_membership),
      false)
  end
$$;

revoke all on function private.coach_session_in_stay(uuid, uuid, uuid, timestamptz) from public, anon;
grant execute on function private.coach_session_in_stay(uuid, uuid, uuid, timestamptz)
  to authenticated, service_role;

create policy "coach sees the current stay only" on public.workout_sessions
  as restrictive
  for select to authenticated
  using ((select private.coach_session_in_stay(gym_id, membership_id, person_id, finished_at)));

-- ---------------------------------------------------------------------------
-- 13. close_coaching (owner): the end of a coaching business
-- ---------------------------------------------------------------------------
create function public.close_coaching(p_gym uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_coach uuid := private.current_person_id();
  v_ended uuid[];
begin
  if p_gym is null or not private.i_own_coach(p_gym) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  perform private.lock_gym(p_gym);
  perform set_config('azm.activity_suppress', 'on', true);

  update public.invites
     set revoked_at = now()
   where gym_id = p_gym and kind = 'coach_link' and revoked_at is null;
  update public.coach_spaces set link_paused = true where gym_id = p_gym;
  update public.coach_join_requests
     set status = 'cancelled', decided_at = now()
   where gym_id = p_gym and status = 'pending';

  with e as (
    update public.memberships
       set status = 'ended', ended_at = now(), ended_by = v_coach
     where gym_id = p_gym and role <> 'owner' and status in ('pending', 'active')
    returning id
  )
  select coalesce(array_agg(id), '{}'::uuid[]) into v_ended from e;

  -- Codes of pending clients stop working too.
  update public.invites
     set revoked_at = now()
   where membership_id = any (v_ended) and used_at is null and revoked_at is null;

  -- A client with no personal plan keeps the coach's plan as their own.
  insert into public.personal_plans (person_id, body)
  select m.person_id, p.body
    from public.memberships m
    join public.plans p on p.membership_id = m.id
   where m.id = any (v_ended) and m.person_id is not null
  on conflict (person_id) do nothing;

  perform set_config('azm.activity_suppress', 'off', true);
  perform private.log_activity(p_gym, 'coaching_closed', null,
    jsonb_build_object('ended', cardinality(v_ended)));
  return jsonb_build_object('ok', true, 'ended', cardinality(v_ended));
end;
$$;

revoke all on function public.close_coaching(uuid) from public, anon;
grant execute on function public.close_coaching(uuid) to authenticated;

-- Schedule the new daily job now (pg_cron when enabled; otherwise a no-op).
select public.schedule_maintenance();
