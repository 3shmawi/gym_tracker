-- Owner invites for gyms and acceptance of the terms (owner console PR 7;
-- docs/designs/owner_console.md §7; docs/features/owner_console.md). The
-- invitee's side: these functions are for signed-in people. The console's own
-- functions are in 0078, for the secret key only.
--
-- No terms version is published here: a later migration inserts it, and until
-- then nothing can be added.
--
-- To undo: keep it. Pending invites and the record of who accepted need it.

-- ---------------------------------------------------------------------------
-- 1. The published terms and who accepted them
-- ---------------------------------------------------------------------------
create table private.gym_terms (
  version text primary key check (version ~ '^\d{4}-\d{2}-\d{2}$'),
  published_at timestamptz not null default now()
);
alter table private.gym_terms enable row level security;
revoke all on table private.gym_terms from public, anon, authenticated, service_role;

-- No foreign key to the gym or the person: the row outlives both. No name, no
-- email.
create table private.gym_terms_acceptances (
  id bigint generated always as identity primary key,
  gym_id uuid not null,
  person_id uuid not null,
  version text not null references private.gym_terms (version),
  accepted_at timestamptz not null default now(),
  unique (gym_id, person_id, version)
);
alter table private.gym_terms_acceptances enable row level security;
revoke all on table private.gym_terms_acceptances from public, anon, authenticated, service_role;

create function private.append_only()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'append_only' using errcode = '42501';
end;
$$;
revoke all on function private.append_only() from public, anon, authenticated, service_role;

create trigger gym_terms_append_only
  before update or delete on private.gym_terms
  for each row execute function private.append_only();
create trigger gym_terms_no_truncate
  before truncate on private.gym_terms
  for each statement execute function private.append_only();
create trigger gym_terms_acceptances_append_only
  before update or delete on private.gym_terms_acceptances
  for each row execute function private.append_only();
create trigger gym_terms_acceptances_no_truncate
  before truncate on private.gym_terms_acceptances
  for each statement execute function private.append_only();

-- The newest published version; null when there is none.
create function private.current_gym_terms()
returns text
language sql
stable
set search_path = ''
as $$
  select t.version from private.gym_terms t order by t.published_at desc, t.version desc limit 1
$$;
revoke all on function private.current_gym_terms() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. A pending owner invite, now for gyms too
-- ---------------------------------------------------------------------------
-- A gym that already has an active owner never gets an owner invite. No API
-- role can write the invite columns at all (0030: they are in no grant).
create or replace function private.memberships_owner_invite_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.role = 'owner' and new.status = 'pending' and new.invited_email is not null
     and not private.is_coach_gym(new.gym_id)
     and exists (select 1 from public.memberships o
                  where o.gym_id = new.gym_id and o.role = 'owner' and o.status = 'active'
                    and o.id <> new.id) then
    raise exception 'gym_has_owner' using errcode = '23514';
  end if;
  return new;
end;
$$;

-- Same as 0054, for a pending owner of either kind.
create or replace function private.memberships_invite_shape()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not (new.status = 'pending' and new.role in ('captain', 'owner')) then
    new.invited_email := null;
    new.invite_sent_at := null;
    new.invite_expires_at := null;
  end if;
  return new;
end;
$$;

-- The owner's list of captain invites never holds an owner invite.
create or replace function public.captain_invites(p_gym uuid)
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
    where m.gym_id = p_gym and m.role = 'captain' and m.invited_email is not null
    order by m.invite_sent_at desc, m.id;
end;
$$;

-- kind: 'captain', 'coach' (owner of a coach space) or 'owner' (owner of a
-- gym). terms: the version to accept with an owner or coach invite, else null.
drop function public.my_captain_invites();
create function public.my_captain_invites()
returns table (
  membership_id uuid, gym_id uuid, gym_name text, inviter_name text,
  expires_at timestamptz, kind text, terms text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_email extensions.citext;
  v_terms text := private.current_gym_terms();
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
           case when m.role = 'captain' then 'captain' when g.kind = 'coach' then 'coach' else 'owner' end,
           case when m.role = 'owner' then v_terms end
    from public.memberships m
    join public.gyms g on g.id = m.gym_id and g.deleted_at is null
    left join public.memberships i on i.gym_id = m.gym_id and i.person_id = m.created_by
    where m.status = 'pending'
      and (m.role = 'captain' or (m.role = 'owner' and (g.kind = 'coach' or not exists (
            select 1 from public.memberships o
             where o.gym_id = m.gym_id and o.role = 'owner' and o.status = 'active'))))
      and m.invited_email operator(extensions.=) v_email
      and m.invite_expires_at > now()
    order by m.invite_sent_at desc, m.id;
end;
$$;
revoke all on function public.my_captain_invites() from public, anon;
grant execute on function public.my_captain_invites() to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Answering an invite
-- ---------------------------------------------------------------------------
-- The one implementation behind answer_captain_invite (p_owner_route false)
-- and answer_owner_invite (true: accept only, with the terms version).
create function private.answer_invite(p_membership uuid, p_accept boolean, p_terms text, p_owner_route boolean)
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
  v_owner boolean;
  v_coach boolean;
  v_terms text := private.current_gym_terms();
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
    where id = p_membership and status = 'active' and person_id = v_person
      and invited_email is null
      and case when p_owner_route then role = 'owner'
               else role = 'captain' or (role = 'owner' and private.is_coach_gym(gym_id)) end
  ) then
    return;
  end if;

  select * into v_m from public.memberships where id = p_membership for update;
  v_owner := found and v_m.role = 'owner';
  v_coach := v_owner and private.is_coach_gym(v_m.gym_id);
  -- One answer for every kind of "not yours": no probing.
  if v_m.id is null
     or v_m.status <> 'pending'
     or not (v_owner or (v_m.role = 'captain' and not p_owner_route))
     or v_m.invited_email is null
     or not (v_m.invited_email operator(extensions.=) v_email)
     or exists (select 1 from public.gyms g where g.id = v_m.gym_id and g.deleted_at is not null)
     -- A gym that got an owner another way can't get a second one by invite.
     or (v_owner and not v_coach and exists (
           select 1 from public.memberships o
            where o.gym_id = v_m.gym_id and o.role = 'owner' and o.status = 'active')) then
    raise exception 'invite_not_found' using errcode = '22023';
  end if;
  if v_m.invite_expires_at <= now() then
    raise exception 'invite_expired' using errcode = '22023';
  end if;

  if not p_accept then
    perform set_config('azm.activity_suppress', 'on', true);
    update public.memberships set status = 'ended' where id = v_m.id;
    perform set_config('azm.activity_suppress', 'off', true);
    if not v_owner then
      -- The invitee is not a member of the gym: the pending row is the actor.
      perform private.log_activity(v_m.gym_id, 'captain_invite_declined', v_m.id, '{}'::jsonb, v_m.id);
    end if;
    return;
  end if;

  if p_owner_route then
    if v_terms is null or p_terms is distinct from v_terms then
      raise exception 'terms_changed' using errcode = '22023';
    end if;
  elsif v_owner and (v_terms is not null or not v_coach) then
    raise exception 'terms_required' using errcode = '22023';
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
  elsif not v_owner then
    -- The new captain is the actor, so this comes after the row is active.
    perform private.log_activity(v_m.gym_id, 'captain_joined', v_m.id, '{}'::jsonb);
  end if;
  if p_owner_route then
    insert into private.gym_terms_acceptances (gym_id, person_id, version)
    values (v_m.gym_id, v_person, v_terms)
    on conflict (gym_id, person_id, version) do nothing;
  end if;
end;
$$;
revoke all on function private.answer_invite(uuid, boolean, text, boolean) from public, anon, authenticated, service_role;

create or replace function public.answer_captain_invite(p_membership uuid, p_accept boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.answer_invite(p_membership, p_accept, null, false);
end;
$$;

create function public.answer_owner_invite(p_membership uuid, p_terms text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.answer_invite(p_membership, true, p_terms, true);
end;
$$;
revoke all on function public.answer_owner_invite(uuid, text) from public, anon;
grant execute on function public.answer_owner_invite(uuid, text) to authenticated;
