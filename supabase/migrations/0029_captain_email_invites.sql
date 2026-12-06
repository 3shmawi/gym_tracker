-- Captain email invites (design docs/designs/gym_staff_roles.md, "PR 2 -
-- 0029_captain_email_invites.sql", §3 "Adding a captain", §5 Tests).
--
-- Until now an owner added a captain as a pending row with a printed code.
-- Now the owner gives the captain's name + email (+ permissions + trainee
-- scope). The captain signs in to the dashboard with that email (a one-time
-- code) and sees "{gym} added you as a captain: Accept / Decline". Captains
-- can no longer join with a code.
--
--   * memberships.invited_email / invite_sent_at / invite_expires_at: only on
--     a pending captain row; cleared the moment the row is accepted, declined
--     or revoked. Hidden from clients (column grants, see below).
--   * invite_captain, captain_invites, resend_captain_invite,
--     revoke_captain_invite (owner); my_captain_invites, answer_captain_invite
--     (the invitee, proven by auth.users.email_confirmed_at, never by a claim).
--   * Limits: 20 pending invites per gym, 30 sends (new + resends) per gym
--     per 24 hours, invites expire after 7 days.
--
-- Docs read 2026-12-06: PostgreSQL 16 citext (case-insensitive text; unique
-- indexes and = compare case-insensitively), Supabase auth.users /
-- signInWithOtp (email_confirmed_at is set when the code is verified).

create extension if not exists citext with schema extensions;

-- ---------------------------------------------------------------------------
-- memberships: invite columns
-- ---------------------------------------------------------------------------
alter table public.memberships
  add column invited_email extensions.citext,
  add column invite_sent_at timestamptz,
  add column invite_expires_at timestamptz;

alter table public.memberships
  add constraint memberships_invite_shape_ok check (
    (invited_email is null and invite_sent_at is null and invite_expires_at is null)
    or (
      role = 'captain' and status = 'pending' and person_id is null
      and invited_email is not null
      and invite_sent_at is not null
      and invite_expires_at is not null
    )
  );

create unique index memberships_pending_invite_email
  on public.memberships (gym_id, invited_email)
  where invited_email is not null;
-- The invitee looks their invites up by email alone, across gyms.
create index memberships_invited_email_idx
  on public.memberships (invited_email)
  where invited_email is not null;

-- These three columns are NOT added to any grant. The select grant on
-- memberships (0028) is column-level, so authenticated cannot read them (not
-- even `select *`); only the owner reads them, through captain_invites().
comment on column public.memberships.invited_email is
  'Email of a pending captain invite. Not granted to any API role; owners read it through captain_invites().';

-- Ending or accepting a row (it is no longer a pending captain) clears the
-- email and the dates.
create function private.memberships_invite_shape()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not (new.role = 'captain' and new.status = 'pending') then
    new.invited_email := null;
    new.invite_sent_at := null;
    new.invite_expires_at := null;
  end if;
  return new;
end;
$$;

revoke all on function private.memberships_invite_shape() from public, anon, authenticated;

create trigger memberships_invite_shape
  before update on public.memberships
  for each row execute function private.memberships_invite_shape();

-- ---------------------------------------------------------------------------
-- Send counter (rate limit): private, no API access at all
-- ---------------------------------------------------------------------------
create table private.captain_invite_sends (
  id bigint generated always as identity primary key,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  at timestamptz not null default now()
);
create index captain_invite_sends_gym_at_idx on private.captain_invite_sends (gym_id, at);
revoke all on table private.captain_invite_sends from public, anon, authenticated;

create function private.note_captain_invite_send(p_gym uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from private.captain_invite_sends
   where gym_id = p_gym and at < now() - interval '2 days';
  if (select count(*) from private.captain_invite_sends
       where gym_id = p_gym and at > now() - interval '24 hours') >= 30 then
    raise exception 'invite_rate_limited' using errcode = '23514';
  end if;
  insert into private.captain_invite_sends (gym_id) values (p_gym);
end;
$$;

revoke all on function private.note_captain_invite_send(uuid) from public, anon, authenticated;

-- Note: these functions run with search_path = '', where a bare `=` between
-- citext values would resolve to the text operator (case-sensitive). Every
-- citext comparison below spells out operator(extensions.=) (IS DISTINCT FROM too).

-- ---------------------------------------------------------------------------
-- Validation helpers (private; called only inside the functions below)
-- ---------------------------------------------------------------------------
create function private.clean_email(p_email text)
returns extensions.citext
language plpgsql
immutable
set search_path = ''
as $$
declare
  v text := lower(btrim(coalesce(p_email, '')));
begin
  if char_length(v) < 3 or char_length(v) > 254
     or v !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'
     or v ~ '[[:cntrl:]]' then
    raise exception 'invalid_email' using errcode = '22023';
  end if;
  return v::extensions.citext;
end;
$$;

revoke all on function private.clean_email(text) from public, anon, authenticated;

create function private.clean_staff_permissions(p_permissions text[])
returns text[]
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_all constant text[] :=
    array['templates_exercises', 'members_view', 'members_plans', 'members_manage'];
  v_perms text[];
begin
  if p_permissions is null
     or coalesce(array_ndims(p_permissions), 1) <> 1
     or array_position(p_permissions, null) is not null
     or not (p_permissions <@ v_all) then
    raise exception 'invalid_permissions' using errcode = '22023';
  end if;
  -- Canonical order, no duplicates.
  select coalesce(array_agg(x order by array_position(v_all, x)), '{}'::text[])
    into v_perms from unnest(v_all) as x where x = any (p_permissions);
  if ('members_plans' = any (v_perms) or 'members_manage' = any (v_perms))
     and not ('members_view' = any (v_perms)) then
    raise exception 'invalid_permissions' using errcode = '22023';
  end if;
  return v_perms;
end;
$$;

revoke all on function private.clean_staff_permissions(text[]) from public, anon, authenticated;

create function private.clean_scope(p_gym uuid, p_all boolean, p_trainees uuid[])
returns uuid[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_trainees uuid[];
begin
  if p_all is null then
    raise exception 'invalid_permissions' using errcode = '22023';
  end if;
  if p_all then
    return '{}'::uuid[];
  end if;
  if p_trainees is null or coalesce(array_ndims(p_trainees), 1) <> 1
     or array_position(p_trainees, null) is not null then
    raise exception 'invalid_trainees' using errcode = '22023';
  end if;
  select coalesce(array_agg(distinct x), '{}'::uuid[]) into v_trainees from unnest(p_trainees) as x;
  if cardinality(v_trainees) > 500 or exists (
    select 1 from unnest(v_trainees) as t(id)
    where not exists (
      select 1 from public.memberships m
      where m.id = t.id and m.gym_id = p_gym and m.role = 'trainee'
    )
  ) then
    raise exception 'invalid_trainees' using errcode = '22023';
  end if;
  return v_trainees;
end;
$$;

revoke all on function private.clean_scope(uuid, boolean, uuid[]) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Owners add trainees only; captains arrive through invite_captain().
-- ---------------------------------------------------------------------------
drop policy "owners add pending members" on public.memberships;
create policy "owners add pending members" on public.memberships
  for insert to authenticated
  with check (
    status = 'pending'
    and person_id is null
    and role = 'trainee'
    and created_by = (select private.current_person_id())
    and (select private.i_own(gym_id))
  );

-- ---------------------------------------------------------------------------
-- create_invite: unchanged from 0028, plus: a captain row never gets a code.
-- ---------------------------------------------------------------------------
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
  -- Captains are invited by email (invite_captain); recovery codes were
  -- already trainee-only.
  if v_m.role = 'captain' then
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

  return jsonb_build_object('invite_id', v_id, 'code', v_code, 'expires_at', v_expires);
end;
$$;

revoke all on function public.create_invite(uuid, text) from public, anon;
grant execute on function public.create_invite(uuid, text) to authenticated;

-- Data step: codes of pending captains stop working.
update public.invites
   set revoked_at = now()
 where used_at is null and revoked_at is null
   and membership_id in (
     select id from public.memberships where role = 'captain' and status = 'pending'
   );

-- ---------------------------------------------------------------------------
-- invite_captain (owner). Errors: forbidden (42501); invalid_name,
-- invalid_email, invalid_permissions, invalid_trainees (22023); already_member,
-- already_invited (23505); too_many_pending_invites, invite_rate_limited (23514).
-- ---------------------------------------------------------------------------
create function public.invite_captain(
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

  return v_id;
end;
$$;

revoke all on function public.invite_captain(uuid, text, text, text[], boolean, uuid[]) from public, anon;
grant execute on function public.invite_captain(uuid, text, text, text[], boolean, uuid[]) to authenticated;

-- ---------------------------------------------------------------------------
-- captain_invites (owner): the gym's pending email invites, newest first.
-- ---------------------------------------------------------------------------
create function public.captain_invites(p_gym uuid)
returns table (membership_id uuid, email text, sent_at timestamptz, expires_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym is null or not private.i_own(p_gym) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query
    select m.id, m.invited_email::text, m.invite_sent_at, m.invite_expires_at
    from public.memberships m
    where m.gym_id = p_gym and m.invited_email is not null
    order by m.invite_sent_at desc, m.id;
end;
$$;

revoke all on function public.captain_invites(uuid) from public, anon;
grant execute on function public.captain_invites(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- resend_captain_invite (owner): a new 7 days; counts toward the daily limit.
-- ---------------------------------------------------------------------------
create function public.resend_captain_invite(p_membership uuid)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_expires timestamptz := now() + interval '7 days';
begin
  select * into v_m from public.memberships where id = p_membership for update;
  if not found or not private.i_own(v_m.gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if not (v_m.role = 'captain' and v_m.status = 'pending' and v_m.invited_email is not null) then
    raise exception 'invalid_membership' using errcode = '22023';
  end if;
  perform private.note_captain_invite_send(v_m.gym_id);
  update public.memberships
     set invite_sent_at = now(), invite_expires_at = v_expires
   where id = v_m.id;
  return v_expires;
end;
$$;

revoke all on function public.resend_captain_invite(uuid) from public, anon;
grant execute on function public.resend_captain_invite(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- revoke_captain_invite (owner): ends a pending captain row (the trigger
-- clears the email). Also works for old pending captains that have no email.
-- ---------------------------------------------------------------------------
create function public.revoke_captain_invite(p_membership uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
begin
  select * into v_m from public.memberships where id = p_membership for update;
  if not found or not private.i_own(v_m.gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if v_m.role = 'captain' and v_m.status = 'ended' then
    return;
  end if;
  if not (v_m.role = 'captain' and v_m.status = 'pending') then
    raise exception 'invalid_membership' using errcode = '22023';
  end if;
  update public.memberships set status = 'ended' where id = v_m.id;
  -- An old code of the row stops working too.
  update public.invites
     set revoked_at = now()
   where membership_id = v_m.id and used_at is null and revoked_at is null;
end;
$$;

revoke all on function public.revoke_captain_invite(uuid) from public, anon;
grant execute on function public.revoke_captain_invite(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- my_captain_invites (the invitee). The identity is auth.users for auth.uid():
-- a confirmed, non-anonymous email on a permanent session. Never a parameter
-- or a JWT claim. Anyone else gets no rows (no error).
-- ---------------------------------------------------------------------------
create function public.my_captain_invites()
returns table (membership_id uuid, gym_id uuid, gym_name text, inviter_name text, expires_at timestamptz)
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
    select m.id, m.gym_id, g.name, i.display_name, m.invite_expires_at
    from public.memberships m
    join public.gyms g on g.id = m.gym_id and g.deleted_at is null
    left join public.memberships i on i.gym_id = m.gym_id and i.person_id = m.created_by
    where m.role = 'captain' and m.status = 'pending'
      and m.invited_email operator(extensions.=) v_email
      and m.invite_expires_at > now()
    order by m.invite_sent_at desc, m.id;
end;
$$;

revoke all on function public.my_captain_invites() from public, anon;
grant execute on function public.my_captain_invites() to authenticated;

-- ---------------------------------------------------------------------------
-- answer_captain_invite (the invitee): accept or decline.
-- Errors: forbidden (42501); invalid_answer, invite_not_found, invite_expired
-- (22023); already_member (23505).
-- ---------------------------------------------------------------------------
create function public.answer_captain_invite(p_membership uuid, p_accept boolean)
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
    where id = p_membership and role = 'captain' and status = 'active' and person_id = v_person
  ) then
    return;
  end if;

  select * into v_m from public.memberships where id = p_membership for update;
  -- One answer for every kind of "not yours": no probing.
  if not found
     or not (v_m.role = 'captain' and v_m.status = 'pending')
     or v_m.invited_email is null
     or not (v_m.invited_email operator(extensions.=) v_email)
     or exists (select 1 from public.gyms g where g.id = v_m.gym_id and g.deleted_at is not null) then
    raise exception 'invite_not_found' using errcode = '22023';
  end if;
  if v_m.invite_expires_at <= now() then
    raise exception 'invite_expired' using errcode = '22023';
  end if;

  if not p_accept then
    update public.memberships set status = 'ended' where id = v_m.id;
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
  update public.memberships
     set person_id = v_person, status = 'active', joined_at = now()
   where id = v_m.id;
end;
$$;

revoke all on function public.answer_captain_invite(uuid, boolean) from public, anon;
grant execute on function public.answer_captain_invite(uuid, boolean) to authenticated;

-- Captains who joined with a code before this migration stay as they are.
-- Owners may revoke a pending one (revoke_captain_invite) and invite by email.
