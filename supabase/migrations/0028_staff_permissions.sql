-- Captain permissions and trainee scope (design docs/designs/gym_staff_roles.md
-- §4 "PR 1", §6; docs/features/dashboard.md "Captain permissions").
--
-- Until now every captain could do everything an owner can except gym
-- settings. Now each captain has four permissions and a trainee scope:
--   templates_exercises  plan templates, exercise pictures and videos
--   members_view         read in-scope trainees: list, plan, progress
--   members_plans        change their plans, apply templates (implies view)
--   members_manage       add trainees, make codes, edit names/flags, end
--                        memberships (implies view)
--   scope: all_trainees, or only the trainees in captain_trainees.
-- Owners can do everything; only an owner changes permissions or scopes
-- (set_staff_access). Existing captains keep what they have: all four, all
-- trainees (backfill below).
--
-- Docs read 2026-12-06: PostgreSQL 16 "CREATE TABLE" (CHECK ... NOT VALID,
-- VALIDATE CONSTRAINT takes only a SHARE UPDATE EXCLUSIVE lock), "GRANT"
-- (column privileges: SELECT on a column list; `select *` needs every
-- column), Supabase "Row Level Security" (wrap helpers in (select ...);
-- policies do not remove table grants) and "Securing your API" (revoke the
-- default grants, then grant explicitly).
--
-- Recovery codes (design §6): only for trainee rows whose auth user is
-- anonymous. A recovery code moves the whole person to the phone that
-- redeems it; for a trainee who added an email in the app that person also
-- owns personal data no gym may see.

-- ---------------------------------------------------------------------------
-- memberships: staff columns, shape check, backfill
-- ---------------------------------------------------------------------------
alter table public.memberships
  add column staff_permissions text[],
  add column all_trainees boolean;

alter table public.memberships
  add constraint memberships_staff_shape_ok check (
    coalesce(
      case when role = 'captain' then
        staff_permissions is not null
        and all_trainees is not null
        and coalesce(array_ndims(staff_permissions), 1) = 1
        and cardinality(staff_permissions) <= 4
        and staff_permissions <@ array['templates_exercises', 'members_view', 'members_plans', 'members_manage']::text[]
        and (not ('members_plans' = any (staff_permissions)) or 'members_view' = any (staff_permissions))
        and (not ('members_manage' = any (staff_permissions)) or 'members_view' = any (staff_permissions))
      else
        staff_permissions is null and all_trainees is null
      end,
      false)
  ) not valid;

-- Every captain (any status) keeps everything: all four, all trainees.
update public.memberships
   set staff_permissions = array['templates_exercises', 'members_view', 'members_plans', 'members_manage'],
       all_trainees = true
 where role = 'captain';

alter table public.memberships validate constraint memberships_staff_shape_ok;

-- Composite foreign keys of captain_trainees point here (gym must match).
alter table public.memberships
  add constraint memberships_gym_id_id_key unique (gym_id, id);

-- ---------------------------------------------------------------------------
-- captain_trainees: which trainees a scoped captain sees
-- ---------------------------------------------------------------------------
create table public.captain_trainees (
  gym_id uuid not null,
  captain_membership_id uuid not null,
  trainee_membership_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (captain_membership_id, trainee_membership_id),
  foreign key (gym_id, captain_membership_id)
    references public.memberships (gym_id, id) on delete cascade,
  foreign key (gym_id, trainee_membership_id)
    references public.memberships (gym_id, id) on delete cascade
);

create index captain_trainees_trainee_idx on public.captain_trainees (trainee_membership_id);
create index captain_trainees_gym_idx on public.captain_trainees (gym_id);

-- One side is a captain, the other a trainee (the foreign keys already keep
-- both in the same gym).
create function private.captain_trainees_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.memberships where id = new.captain_membership_id and role = 'captain'
  ) or not exists (
    select 1 from public.memberships where id = new.trainee_membership_id and role = 'trainee'
  ) then
    raise exception 'captain_trainees needs a captain and a trainee' using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function private.captain_trainees_guard() from public, anon, authenticated;

create trigger captain_trainees_guard
  before insert or update on public.captain_trainees
  for each row execute function private.captain_trainees_guard();

-- BEFORE INSERT/UPDATE on memberships: keeps the staff columns in the shape
-- the check wants when a role changes.
--   becomes captain with nulls -> all four permissions, all trainees;
--   is not (or no longer) a captain -> both null, and its scope rows go;
--   leaves the trainee role -> it leaves every captain's list.
create function private.memberships_staff_shape()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.role = 'captain' then
    new.staff_permissions := coalesce(
      new.staff_permissions,
      array['templates_exercises', 'members_view', 'members_plans', 'members_manage']::text[]
    );
    new.all_trainees := coalesce(new.all_trainees, true);
  else
    new.staff_permissions := null;
    new.all_trainees := null;
  end if;
  if tg_op = 'UPDATE' then
    if old.role = 'captain' and new.role <> 'captain' then
      delete from public.captain_trainees where captain_membership_id = new.id;
    end if;
    if old.role = 'trainee' and new.role <> 'trainee' then
      delete from public.captain_trainees where trainee_membership_id = new.id;
    end if;
  end if;
  return new;
end;
$$;

revoke all on function private.memberships_staff_shape() from public, anon, authenticated;

create trigger memberships_staff_shape
  before insert or update on public.memberships
  for each row execute function private.memberships_staff_shape();

alter table public.captain_trainees enable row level security;
revoke all on table public.captain_trainees from anon, authenticated;
grant select, delete on table public.captain_trainees to authenticated;
grant insert (gym_id, captain_membership_id, trainee_membership_id)
  on table public.captain_trainees to authenticated;

-- ---------------------------------------------------------------------------
-- Column-level read on memberships. Every column the apps read is listed;
-- a column added later (PR 2: invited_email) stays hidden until granted.
-- The staff columns are written only by set_staff_access / the shape trigger.
-- ---------------------------------------------------------------------------
revoke select on table public.memberships from authenticated;
grant select (id, gym_id, person_id, display_name, role, status,
              can_edit_targets, can_edit_plan, can_build_own_plan,
              created_by, created_at, joined_at, ended_at, ended_by,
              staff_permissions, all_trainees)
  on table public.memberships to authenticated;

-- ---------------------------------------------------------------------------
-- Helpers (private; security definer, search_path = '')
-- ---------------------------------------------------------------------------

-- Active owner or captain of the gym on a permanent session (any permission).
create function private.is_staff(p_gym_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_permanent()
    and coalesce(private.my_role_in(p_gym_id) in ('owner', 'captain'), false)
$$;

-- May the caller do p_perm in this gym at all (any trainee)? Owner: yes.
-- Captain: only with the permission. Unknown permission: 22023.
create function private.can(p_gym uuid, p_perm text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_perm is null or p_perm not in
     ('templates_exercises', 'members_view', 'members_plans', 'members_manage') then
    raise exception 'invalid_permission' using errcode = '22023';
  end if;
  if p_gym is null or not private.is_permanent() then
    return false;
  end if;
  return coalesce((
    select case m.role
             when 'owner' then true
             when 'captain' then p_perm = any (m.staff_permissions)
             else false
           end
    from public.memberships m
    join public.gyms g on g.id = m.gym_id
    where m.gym_id = p_gym
      and m.person_id = private.current_person_id()
      and m.status = 'active'
      and g.deleted_at is null
  ), false);
end;
$$;

-- May the caller do p_perm about this membership? The gym and the role come
-- from the target row, never from the caller. Owner of that gym: yes (any
-- role). Captain: only a trainee, with the permission, inside the scope.
create function private.can_for(p_perm text, p_target uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_role text;
  v_me public.memberships;
begin
  if p_perm is null or p_perm not in
     ('templates_exercises', 'members_view', 'members_plans', 'members_manage') then
    raise exception 'invalid_permission' using errcode = '22023';
  end if;
  if p_target is null or not private.is_permanent() then
    return false;
  end if;
  select m.gym_id, m.role into v_gym, v_role from public.memberships m where m.id = p_target;
  if not found then
    return false;
  end if;
  select m.* into v_me
    from public.memberships m
    join public.gyms g on g.id = m.gym_id
   where m.gym_id = v_gym
     and m.person_id = private.current_person_id()
     and m.status = 'active'
     and g.deleted_at is null;
  if not found then
    return false;
  end if;
  if v_me.role = 'owner' then
    return true;
  end if;
  if v_me.role <> 'captain' or v_role <> 'trainee' or not (p_perm = any (v_me.staff_permissions)) then
    return false;
  end if;
  return v_me.all_trainees
    or exists (
      select 1 from public.captain_trainees ct
      where ct.captain_membership_id = v_me.id and ct.trainee_membership_id = p_target
    );
end;
$$;

-- The memberships the caller may do p_perm about, in one gym. Owner: every
-- membership of the gym. Captain with the permission: all trainees, or the
-- ones on the captain's list. Used as `membership_id in (select ...)`.
create function private.visible_trainees(p_gym uuid, p_perm text)
returns setof uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me public.memberships;
begin
  if p_perm is null or p_perm not in
     ('templates_exercises', 'members_view', 'members_plans', 'members_manage') then
    raise exception 'invalid_permission' using errcode = '22023';
  end if;
  if p_gym is null or not private.is_permanent() then
    return;
  end if;
  select m.* into v_me
    from public.memberships m
    join public.gyms g on g.id = m.gym_id
   where m.gym_id = p_gym
     and m.person_id = private.current_person_id()
     and m.status = 'active'
     and g.deleted_at is null;
  if not found then
    return;
  end if;
  if v_me.role = 'owner' then
    return query select m.id from public.memberships m where m.gym_id = p_gym;
  elsif v_me.role = 'captain' and p_perm = any (v_me.staff_permissions) then
    if v_me.all_trainees then
      return query select m.id from public.memberships m where m.gym_id = p_gym and m.role = 'trainee';
    else
      return query
        select ct.trainee_membership_id from public.captain_trainees ct
         where ct.gym_id = p_gym and ct.captain_membership_id = v_me.id;
    end if;
  end if;
end;
$$;

revoke all on function private.is_staff(uuid), private.can(uuid, text),
  private.can_for(text, uuid), private.visible_trainees(uuid, text) from public, anon;
grant execute on function private.is_staff(uuid), private.can(uuid, text),
  private.can_for(text, uuid), private.visible_trainees(uuid, text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- captain_trainees policies: the owner reads and writes the gym's lists; a
-- captain reads their own rows.
-- ---------------------------------------------------------------------------
create policy "owners read captain trainees" on public.captain_trainees
  for select to authenticated
  using (
    (select private.i_own(gym_id))
    or (
      (select private.is_permanent())
      and exists (
        select 1 from public.memberships m
        where m.id = captain_trainees.captain_membership_id
          and m.person_id = (select private.current_person_id())
          and m.status = 'active'
      )
    )
  );

create policy "owners add captain trainees" on public.captain_trainees
  for insert to authenticated
  with check ((select private.i_own(gym_id)));

create policy "owners remove captain trainees" on public.captain_trainees
  for delete to authenticated
  using ((select private.i_own(gym_id)));

-- ---------------------------------------------------------------------------
-- Re-pointing (design §4): memberships
-- ---------------------------------------------------------------------------
-- Owner: every row. Captain: the staff rows (owner, captains: name, role and
-- status are needed for "Last saved by ...") and the trainees they may view.
drop policy "managers read gym memberships" on public.memberships;
create policy "staff read gym memberships" on public.memberships
  for select to authenticated
  using (
    (select private.i_own(gym_id))
    or (role in ('owner', 'captain') and (select private.is_staff(gym_id)))
    or (select private.can_for('members_view', id))
  );

-- "Add trainee" by an owner (a pending row without a person). Captains add
-- trainees through add_trainee(). Owners still add captains by a direct
-- insert until invite_captain exists (PR 2 narrows this to trainees).
drop policy "managers add pending members" on public.memberships;
create policy "owners add pending members" on public.memberships
  for insert to authenticated
  with check (
    status = 'pending'
    and person_id is null
    and role in ('trainee', 'captain')
    and created_by = (select private.current_person_id())
    and (select private.i_own(gym_id))
  );

-- Owner: any row. Captain: a trainee they may manage; the new row must still
-- be a trainee (a captain never changes a role).
drop policy "managers update members" on public.memberships;
create policy "staff update members" on public.memberships
  for update to authenticated
  using (
    (select private.i_own(gym_id))
    or (select private.can_for('members_manage', id))
  )
  with check (
    (select private.i_own(gym_id))
    or role = 'trainee'
  );

-- ---------------------------------------------------------------------------
-- invites (0006:146, 0010:52), create_invite, revoke_invite
-- ---------------------------------------------------------------------------
drop policy "managers read invites" on public.invites;
create policy "staff read invites" on public.invites
  for select to authenticated
  using (
    (membership_id is not null and (select private.can_for('members_view', membership_id)))
    or (kind = 'demo' and (select private.i_own(gym_id)))
  );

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

create or replace function public.revoke_invite(p_invite_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_membership uuid;
begin
  select membership_id into v_membership from public.invites where id = p_invite_id;
  if v_membership is null or not private.can_for('members_manage', v_membership) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  update public.invites
     set revoked_at = now()
   where id = p_invite_id and revoked_at is null;
end;
$$;

revoke all on function public.create_invite(uuid, text), public.revoke_invite(uuid)
  from public, anon;
grant execute on function public.create_invite(uuid, text), public.revoke_invite(uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- plans: read, save_plan, apply_plan_template; sessions
-- ---------------------------------------------------------------------------
create or replace function private.can_read_plan(p_membership_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select (m.person_id = private.current_person_id() and m.status = 'active')
            or private.can_for('members_view', m.id)
     from public.memberships m
     where m.id = p_membership_id),
    false
  )
$$;

create or replace function public.save_plan(p_membership_id uuid, p_base_version int, p_body jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_actor public.memberships;
  v_person uuid := private.current_person_id();
  v_problem text;
  v_plan public.plans;
  v_manager boolean;
  v_new_version int;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_m from public.memberships where id = p_membership_id for update;
  if not found then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  v_manager := private.can_for('members_plans', v_m.id);
  if not v_manager
     and not (v_m.person_id = v_person and v_m.status = 'active' and v_m.role = 'trainee') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  -- A gym that was deleted accepts no more plan changes from anyone.
  if not exists (select 1 from public.gyms where id = v_m.gym_id and deleted_at is null) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  v_problem := private.plan_problem(p_body);
  if v_problem is not null then
    raise exception 'invalid_plan: %', v_problem using errcode = '22023';
  end if;

  select * into v_plan from public.plans where membership_id = v_m.id for update;

  if not v_manager then
    if not found then
      if not v_m.can_build_own_plan or coalesce(p_base_version, 0) <> 0 then
        raise exception 'forbidden' using errcode = '42501';
      end if;
    else
      if p_base_version is distinct from v_plan.version then
        raise exception 'plan_changed' using errcode = 'P0001';
      end if;
      if v_plan.body = p_body then
        return jsonb_build_object(
          'version', v_plan.version, 'updated_by', v_plan.updated_by, 'updated_at', v_plan.updated_at
        );
      end if;
      if private.plan_structure(v_plan.body) is distinct from private.plan_structure(p_body) then
        if not v_m.can_edit_plan then
          raise exception 'forbidden' using errcode = '42501';
        end if;
      elsif not v_m.can_edit_targets then
        raise exception 'forbidden' using errcode = '42501';
      end if;
    end if;
    v_actor := v_m;
  else
    -- The manager's own membership in this gym stamps updated_by.
    select * into v_actor
      from public.memberships
     where gym_id = v_m.gym_id and person_id = v_person and status = 'active';
  end if;

  if v_plan.id is null then
    insert into public.plans (membership_id, body, version, updated_by)
    values (v_m.id, p_body, 1, v_actor.id)
    on conflict (membership_id) do nothing
    returning * into v_plan;
    if v_plan.id is null then
      raise exception 'plan_changed' using errcode = 'P0001';
    end if;
  else
    v_new_version := v_plan.version + 1;
    update public.plans
       set body = p_body, version = v_new_version,
           updated_by = v_actor.id, updated_at = now()
     where id = v_plan.id
    returning * into v_plan;
  end if;

  return jsonb_build_object(
    'version', v_plan.version, 'updated_by', v_plan.updated_by, 'updated_at', v_plan.updated_at
  );
end;
$$;



-- Sessions: staff read a member's gym sessions while that membership is
-- active, as far as the permission and scope reach (owner: every member).
create or replace function private.can_read_member_sessions(p_gym_id uuid, p_membership_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select m.status = 'active'
            and m.gym_id = p_gym_id
            and (
              m.person_id = private.current_person_id()
              or m.id in (select private.visible_trainees(p_gym_id, 'members_view'))
            )
     from public.memberships m
     where m.id = p_membership_id),
    false
  )
$$;

-- Apply a template: members_plans on the target, template in the same gym.
create or replace function public.apply_plan_template(p_membership_id uuid, p_template_id uuid, p_base_version int)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_t public.plan_templates;
  v_m public.memberships;
  v_current int;
  v_saved jsonb;
begin
  if private.current_person_id() is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_t from public.plan_templates where id = p_template_id for share;
  select * into v_m from public.memberships where id = p_membership_id for update;
  if v_t.id is null or v_m.id is null or v_m.gym_id <> v_t.gym_id
     or not private.can_for('members_plans', v_m.id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select p.version into v_current from public.plans p where p.membership_id = v_m.id for update;
  if coalesce(v_current, 0) is distinct from p_base_version then
    raise exception 'plan_changed' using errcode = 'P0001';
  end if;

  v_saved := public.save_plan(v_m.id, p_base_version, v_t.body);

  update public.plans
     set template_id = v_t.id, template_version = v_t.version
   where membership_id = v_m.id;

  return v_saved || jsonb_build_object('template_id', v_t.id, 'template_version', v_t.version);
end;
$$;


revoke all on function public.apply_plan_template(uuid, uuid, int) from public, anon;
grant execute on function public.apply_plan_template(uuid, uuid, int) to authenticated;
revoke all on function public.save_plan(uuid, int, jsonb) from public, anon;
grant execute on function public.save_plan(uuid, int, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- plan_templates (0019:95): read by templates_exercises or members_plans,
-- written by templates_exercises
-- ---------------------------------------------------------------------------
drop policy "managers read their gym's templates" on public.plan_templates;
drop policy "managers add templates" on public.plan_templates;
drop policy "managers change templates" on public.plan_templates;
drop policy "managers remove templates" on public.plan_templates;

create policy "staff read their gym's templates" on public.plan_templates
  for select to authenticated
  using (
    (select private.can(gym_id, 'templates_exercises'))
    or (select private.can(gym_id, 'members_plans'))
  );

create policy "staff add templates" on public.plan_templates
  for insert to authenticated
  with check ((select private.can(gym_id, 'templates_exercises')));

create policy "staff change templates" on public.plan_templates
  for update to authenticated
  using ((select private.can(gym_id, 'templates_exercises')))
  with check ((select private.can(gym_id, 'templates_exercises')));

create policy "staff remove templates" on public.plan_templates
  for delete to authenticated
  using ((select private.can(gym_id, 'templates_exercises')));

-- ---------------------------------------------------------------------------
-- gym_exercise_images (0015:137) and gym_exercise_videos (0017): templates_exercises
-- ---------------------------------------------------------------------------
drop policy "managers add exercise pictures" on public.gym_exercise_images;
drop policy "managers reorder exercise pictures" on public.gym_exercise_images;
drop policy "managers remove exercise pictures" on public.gym_exercise_images;

create policy "staff add exercise pictures" on public.gym_exercise_images
  for insert to authenticated
  with check ((select private.can(gym_id, 'templates_exercises')));

create policy "staff reorder exercise pictures" on public.gym_exercise_images
  for update to authenticated
  using ((select private.can(gym_id, 'templates_exercises')))
  with check ((select private.can(gym_id, 'templates_exercises')));

create policy "staff remove exercise pictures" on public.gym_exercise_images
  for delete to authenticated
  using ((select private.can(gym_id, 'templates_exercises')));

create or replace function public.set_gym_exercise_images(
  p_gym_id uuid,
  p_exercise_id text,
  p_public_ids text[]
)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if p_gym_id is null or not private.can(p_gym_id, 'templates_exercises') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_exercise_id is null or p_public_ids is null
     or coalesce(array_ndims(p_public_ids), 1) <> 1
     or array_position(p_public_ids, null) is not null then
    raise exception 'invalid_list' using errcode = '22023';
  end if;
  if cardinality(p_public_ids) > 6 then
    raise exception 'too_many_pictures' using errcode = '23514';
  end if;
  if (select count(distinct x) from unnest(p_public_ids) as x) <> cardinality(p_public_ids) then
    raise exception 'duplicate_picture' using errcode = '22023';
  end if;

  delete from public.gym_exercise_images
   where gym_id = p_gym_id and exercise_id = p_exercise_id;

  insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position)
  select p_gym_id, p_exercise_id, t.public_id, t.ord::smallint
    from unnest(p_public_ids) with ordinality as t (public_id, ord);
end;
$$;

revoke all on function public.set_gym_exercise_images(uuid, text, text[]) from public, anon;
grant execute on function public.set_gym_exercise_images(uuid, text, text[]) to authenticated;

drop policy "managers add exercise videos" on public.gym_exercise_videos;
drop policy "managers change exercise videos" on public.gym_exercise_videos;
drop policy "managers remove exercise videos" on public.gym_exercise_videos;

create policy "staff add exercise videos" on public.gym_exercise_videos
  for insert to authenticated
  with check ((select private.can(gym_id, 'templates_exercises')));

create policy "staff change exercise videos" on public.gym_exercise_videos
  for update to authenticated
  using ((select private.can(gym_id, 'templates_exercises')))
  with check ((select private.can(gym_id, 'templates_exercises')));

create policy "staff remove exercise videos" on public.gym_exercise_videos
  for delete to authenticated
  using ((select private.can(gym_id, 'templates_exercises')));

-- ---------------------------------------------------------------------------
-- set_staff_access: the owner sets a captain's permissions and scope.
--   p_permissions   a subset of the four, with the implications
--                   (members_plans / members_manage need members_view)
--   p_all_trainees  true: every trainee; false: only p_trainees
--   p_trainees      trainee membership ids of the same gym (ignored, and the
--                   list cleared, when p_all_trainees is true)
-- Errors: forbidden (42501), invalid_membership (22023: not a captain row),
-- invalid_permissions (22023), invalid_trainees (22023).
-- ---------------------------------------------------------------------------
create function public.set_staff_access(
  p_membership uuid,
  p_permissions text[],
  p_all_trainees boolean,
  p_trainees uuid[]
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_all constant text[] :=
    array['templates_exercises', 'members_view', 'members_plans', 'members_manage'];
  v_perms text[];
  v_trainees uuid[];
begin
  select * into v_m from public.memberships where id = p_membership for update;
  if not found or not private.i_own(v_m.gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if v_m.role <> 'captain' then
    raise exception 'invalid_membership' using errcode = '22023';
  end if;

  if p_permissions is null or p_all_trainees is null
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

  if p_all_trainees then
    v_trainees := '{}'::uuid[];
  else
    if p_trainees is null or coalesce(array_ndims(p_trainees), 1) <> 1
       or array_position(p_trainees, null) is not null then
      raise exception 'invalid_trainees' using errcode = '22023';
    end if;
    select coalesce(array_agg(distinct x), '{}'::uuid[]) into v_trainees from unnest(p_trainees) as x;
    if cardinality(v_trainees) > 500 or exists (
      select 1 from unnest(v_trainees) as t(id)
      where not exists (
        select 1 from public.memberships m
        where m.id = t.id and m.gym_id = v_m.gym_id and m.role = 'trainee'
      )
    ) then
      raise exception 'invalid_trainees' using errcode = '22023';
    end if;
  end if;

  update public.memberships
     set staff_permissions = v_perms, all_trainees = p_all_trainees
   where id = v_m.id;

  delete from public.captain_trainees
   where captain_membership_id = v_m.id and trainee_membership_id <> all (v_trainees);
  insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id)
  select v_m.gym_id, v_m.id, t from unnest(v_trainees) as t
  on conflict do nothing;
end;
$$;

revoke all on function public.set_staff_access(uuid, text[], boolean, uuid[]) from public, anon;
grant execute on function public.set_staff_access(uuid, text[], boolean, uuid[]) to authenticated;

-- ---------------------------------------------------------------------------
-- add_trainee: members_manage. The pending trainee and, for a scoped captain,
-- the captain_trainees row are written in one transaction (a direct insert
-- with RETURNING would be refused by the select policy: the new row is not
-- in the captain's scope yet). Returns the new membership id.
-- Errors: forbidden (42501); a bad name or flags fail the table's checks (23514).
-- ---------------------------------------------------------------------------
create function public.add_trainee(
  p_gym uuid,
  p_name text,
  p_can_edit_targets boolean default false,
  p_can_edit_plan boolean default false,
  p_can_build_own_plan boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.memberships;
  v_id uuid;
begin
  if p_gym is null or not private.can(p_gym, 'members_manage') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select m.* into v_me from public.memberships m
   where m.gym_id = p_gym and m.person_id = private.current_person_id() and m.status = 'active';

  insert into public.memberships
    (gym_id, display_name, role, status, can_edit_targets, can_edit_plan, can_build_own_plan, created_by)
  values
    (p_gym, p_name, 'trainee', 'pending',
     coalesce(p_can_edit_targets, false), coalesce(p_can_edit_plan, false),
     coalesce(p_can_build_own_plan, false), v_me.person_id)
  returning id into v_id;

  if v_me.role = 'captain' and not v_me.all_trainees then
    insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id)
    values (p_gym, v_me.id, v_id);
  end if;
  return v_id;
end;
$$;

revoke all on function public.add_trainee(uuid, text, boolean, boolean, boolean) from public, anon;
grant execute on function public.add_trainee(uuid, text, boolean, boolean, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- gym_custom_exercises: the exercises members wrote into their plans that
-- are not the app's library ("ex-..." ids), one row per id. A templates-only
-- captain cannot read plans, so this replaces the dashboard reading every
-- plan body. Names are the first seen, raw (the dashboard cleans them).
-- ---------------------------------------------------------------------------
create function public.gym_custom_exercises(p_gym uuid)
returns table (id text, name_ar text, name_en text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym is null or not private.can(p_gym, 'templates_exercises') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query
  select r.eid, r.n_ar, r.n_en
  from (
    select distinct on (e.value ->> 'id')
           e.value ->> 'id' as eid,
           coalesce(btrim(e.value #>> '{name,ar}'), '') as n_ar,
           coalesce(btrim(e.value #>> '{name,en}'), '') as n_en
    from public.memberships m
    join public.plans p on p.membership_id = m.id
    cross join lateral jsonb_array_elements(
      case when jsonb_typeof(p.body -> 'days') = 'array' then p.body -> 'days' else '[]'::jsonb end
    ) d
    cross join lateral jsonb_array_elements(
      case when jsonb_typeof(d.value -> 'exercises') = 'array' then d.value -> 'exercises' else '[]'::jsonb end
    ) e
    where m.gym_id = p_gym
      and jsonb_typeof(e.value) = 'object'
      and jsonb_typeof(e.value -> 'id') = 'string'
      and (e.value ->> 'id') ~ '^ex-[a-z0-9]{1,20}(-[0-9]{1,4})?$'
      and jsonb_typeof(e.value -> 'name') = 'object'
    order by e.value ->> 'id', p.updated_at
  ) r
  where r.n_ar <> '' or r.n_en <> ''
  order by r.eid
  limit 200;
end;
$$;

revoke all on function public.gym_custom_exercises(uuid) from public, anon;
grant execute on function public.gym_custom_exercises(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Nothing may depend on the old helpers any more.
-- ---------------------------------------------------------------------------
drop function private.i_manage_membership(uuid);
drop function private.i_manage_role(uuid, text);
drop function private.i_manage(uuid);
