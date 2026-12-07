-- Gym activity log (design docs/designs/gym_staff_roles.md, "PR 3 -
-- 0031_gym_activity.sql", §3 "Activity page", §5 Tests).
--
-- The owner sees who changed what in the gym: changes made by the owner and
-- the captains (reads are not logged; a trainee editing their own plan is
-- not logged). Newest first, kept 365 days (purge_gym_activity).
--
--   * gym_activity: one row per user action. Only ids and counts go into
--     `details`, never names, emails or codes. Read by the gym's owner only;
--     nobody writes it directly (no insert/update/delete/truncate grants).
--   * private.log_activity(): the only writer (security definer, callable by
--     nobody but other definer functions). It does nothing for the demo gym,
--     when there is no current person (service role, cron, wipe), when the
--     caller is not an active owner/captain of the gym, or while
--     `azm.activity_suppress` is 'on' (an RPC that writes several tables
--     turns it on, then logs its own single row).
--   * Written from the RPCs that make a change and from triggers on
--     memberships, captain_trainees, plan_templates, gym_exercise_images,
--     gym_exercise_videos and gyms (direct edits from the dashboard).
--
-- Honest limit: tamper-proof against dashboard users (owners and captains
-- cannot add, change or remove a row), not against the service role.
--
-- Docs read 2026-12-06: PostgreSQL 16 CREATE TRIGGER (transition tables,
-- statement-level triggers), Supabase Cron (pg_cron).

-- ---------------------------------------------------------------------------
-- gym_activity
-- ---------------------------------------------------------------------------
create table public.gym_activity (
  id bigint generated always as identity primary key,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  at timestamptz not null default now(),
  actor_membership_id uuid references public.memberships (id) on delete set null,
  actor_role text check (actor_role in ('owner', 'captain')),
  kind text not null check (kind in (
    'member_added', 'member_ended', 'member_renamed',
    'member_permissions_changed', 'member_role_changed',
    'staff_access_changed',
    'captain_invited', 'captain_invite_resent', 'captain_invite_revoked',
    'captain_invite_declined', 'captain_joined',
    'plan_saved', 'plan_template_applied',
    'template_created', 'template_updated', 'template_deleted',
    'exercise_pictures_saved', 'exercise_video_set', 'exercise_video_removed',
    'invite_created', 'invite_revoked',
    'gym_settings_changed'
  )),
  target_membership_id uuid references public.memberships (id) on delete set null,
  details jsonb not null default '{}'::jsonb
    check (jsonb_typeof(details) = 'object' and octet_length(details::text) <= 2048)
);

create index gym_activity_gym_at_idx on public.gym_activity (gym_id, at desc, id desc);
create index gym_activity_actor_idx on public.gym_activity (actor_membership_id);
create index gym_activity_target_idx on public.gym_activity (target_membership_id);

alter table public.gym_activity enable row level security;
revoke all on table public.gym_activity from anon, authenticated;
grant select on table public.gym_activity to authenticated;

create policy "owners read their gym's activity" on public.gym_activity
  for select to authenticated
  using ((select private.i_own(gym_id)));

-- ---------------------------------------------------------------------------
-- private.log_activity: the writer
--   p_actor: only for "the invitee declined" (the pending captain row is the
--   actor; the invitee is not a member of the gym yet).
-- ---------------------------------------------------------------------------
create function private.log_activity(
  p_gym uuid,
  p_kind text,
  p_target uuid default null,
  p_details jsonb default '{}'::jsonb,
  p_actor uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor public.memberships;
  v_person uuid := private.current_person_id();
begin
  if coalesce(current_setting('azm.activity_suppress', true), '') = 'on' then
    return;
  end if;
  if p_gym is null or not exists (
    select 1 from public.gyms where id = p_gym and not is_demo
  ) then
    return;
  end if;

  if p_actor is not null then
    select * into v_actor from public.memberships where id = p_actor and gym_id = p_gym;
  else
    if v_person is null then
      return;
    end if;
    select * into v_actor
      from public.memberships
     where gym_id = p_gym and person_id = v_person and status = 'active'
       and role in ('owner', 'captain');
  end if;
  if not found then
    return;
  end if;

  insert into public.gym_activity (gym_id, actor_membership_id, actor_role, kind, target_membership_id, details)
  values (p_gym, v_actor.id, v_actor.role, p_kind, p_target, coalesce(p_details, '{}'::jsonb));
end;
$$;

revoke all on function private.log_activity(uuid, text, uuid, jsonb, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Triggers (direct edits from the dashboard)
-- ---------------------------------------------------------------------------

-- memberships: one row per kind that changed. Joining (pending -> active) is
-- not a staff action; neither is a recovery (ended -> active).
create function private.gym_activity_memberships()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    perform private.log_activity(new.gym_id, 'member_added', new.id,
      jsonb_build_object('role', new.role));
    return null;
  end if;
  if new.status = 'ended' and old.status <> 'ended' then
    perform private.log_activity(new.gym_id, 'member_ended', new.id, '{}'::jsonb);
  end if;
  if new.display_name is distinct from old.display_name then
    perform private.log_activity(new.gym_id, 'member_renamed', new.id, '{}'::jsonb);
  end if;
  if new.can_edit_targets is distinct from old.can_edit_targets
     or new.can_edit_plan is distinct from old.can_edit_plan
     or new.can_build_own_plan is distinct from old.can_build_own_plan then
    perform private.log_activity(new.gym_id, 'member_permissions_changed', new.id,
      jsonb_build_object(
        'can_edit_targets', new.can_edit_targets,
        'can_edit_plan', new.can_edit_plan,
        'can_build_own_plan', new.can_build_own_plan
      ));
  end if;
  if new.role is distinct from old.role then
    perform private.log_activity(new.gym_id, 'member_role_changed', new.id,
      jsonb_build_object('from', old.role, 'to', new.role));
  end if;
  return null;
end;
$$;

revoke all on function private.gym_activity_memberships() from public, anon, authenticated;

create trigger gym_activity_memberships
  after insert or update on public.memberships
  for each row execute function private.gym_activity_memberships();

-- captain_trainees: one row per captain in the statement (the owner's
-- "on this captain's list" toggle). set_staff_access / add_trainee /
-- invite_captain suppress it and log their own row.
create function private.gym_activity_captain_trainees_ins()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in
    select n.gym_id, n.captain_membership_id as captain, count(*) as n
      from new_rows n
      join public.memberships m on m.id = n.captain_membership_id
     group by n.gym_id, n.captain_membership_id
  loop
    perform private.log_activity(r.gym_id, 'staff_access_changed', r.captain,
      jsonb_build_object('trainees_added', r.n, 'trainees_removed', 0));
  end loop;
  return null;
end;
$$;

create function private.gym_activity_captain_trainees_del()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in
    select o.gym_id, o.captain_membership_id as captain, count(*) as n
      from old_rows o
      join public.memberships m on m.id = o.captain_membership_id
     group by o.gym_id, o.captain_membership_id
  loop
    perform private.log_activity(r.gym_id, 'staff_access_changed', r.captain,
      jsonb_build_object('trainees_added', 0, 'trainees_removed', r.n));
  end loop;
  return null;
end;
$$;

revoke all on function private.gym_activity_captain_trainees_ins() from public, anon, authenticated;
revoke all on function private.gym_activity_captain_trainees_del() from public, anon, authenticated;

create trigger gym_activity_captain_trainees_ins
  after insert on public.captain_trainees
  referencing new table as new_rows
  for each statement execute function private.gym_activity_captain_trainees_ins();

create trigger gym_activity_captain_trainees_del
  after delete on public.captain_trainees
  referencing old table as old_rows
  for each statement execute function private.gym_activity_captain_trainees_del();

-- plan_templates: one row per template id in the statement.
create function private.gym_activity_templates_ins()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in select id, gym_id from new_rows loop
    perform private.log_activity(r.gym_id, 'template_created', null,
      jsonb_build_object('template_id', r.id));
  end loop;
  return null;
end;
$$;

create function private.gym_activity_templates_upd()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in select id, gym_id from new_rows loop
    perform private.log_activity(r.gym_id, 'template_updated', null,
      jsonb_build_object('template_id', r.id));
  end loop;
  return null;
end;
$$;

create function private.gym_activity_templates_del()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in select id, gym_id from old_rows loop
    perform private.log_activity(r.gym_id, 'template_deleted', null,
      jsonb_build_object('template_id', r.id));
  end loop;
  return null;
end;
$$;

revoke all on function private.gym_activity_templates_ins() from public, anon, authenticated;
revoke all on function private.gym_activity_templates_upd() from public, anon, authenticated;
revoke all on function private.gym_activity_templates_del() from public, anon, authenticated;

create trigger gym_activity_templates_ins
  after insert on public.plan_templates
  referencing new table as new_rows
  for each statement execute function private.gym_activity_templates_ins();

create trigger gym_activity_templates_upd
  after update on public.plan_templates
  referencing old table as old_rows new table as new_rows
  for each statement execute function private.gym_activity_templates_upd();

create trigger gym_activity_templates_del
  after delete on public.plan_templates
  referencing old table as old_rows
  for each statement execute function private.gym_activity_templates_del();

-- gym_exercise_images: one row per (gym, exercise) in the statement, with
-- the number of pictures it has afterwards. set_gym_exercise_images keeps
-- the delete half quiet so a replaced list is one row.
create function private.log_exercise_pictures(p_gym uuid, p_exercise text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.log_activity(p_gym, 'exercise_pictures_saved', null, jsonb_build_object(
    'exercise_id', p_exercise,
    'count', (select count(*) from public.gym_exercise_images
               where gym_id = p_gym and exercise_id = p_exercise)
  ));
end;
$$;

revoke all on function private.log_exercise_pictures(uuid, text) from public, anon, authenticated;

create function private.gym_activity_pictures_ins()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in select distinct gym_id, exercise_id from new_rows loop
    perform private.log_exercise_pictures(r.gym_id, r.exercise_id);
  end loop;
  return null;
end;
$$;

create function private.gym_activity_pictures_upd()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in select distinct gym_id, exercise_id from new_rows loop
    perform private.log_exercise_pictures(r.gym_id, r.exercise_id);
  end loop;
  return null;
end;
$$;

create function private.gym_activity_pictures_del()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in select distinct gym_id, exercise_id from old_rows loop
    perform private.log_exercise_pictures(r.gym_id, r.exercise_id);
  end loop;
  return null;
end;
$$;

revoke all on function private.gym_activity_pictures_ins() from public, anon, authenticated;
revoke all on function private.gym_activity_pictures_upd() from public, anon, authenticated;
revoke all on function private.gym_activity_pictures_del() from public, anon, authenticated;

create trigger gym_activity_pictures_ins
  after insert on public.gym_exercise_images
  referencing new table as new_rows
  for each statement execute function private.gym_activity_pictures_ins();

create trigger gym_activity_pictures_upd
  after update on public.gym_exercise_images
  referencing old table as old_rows new table as new_rows
  for each statement execute function private.gym_activity_pictures_upd();

create trigger gym_activity_pictures_del
  after delete on public.gym_exercise_images
  referencing old table as old_rows
  for each statement execute function private.gym_activity_pictures_del();

-- gym_exercise_videos: one video per exercise, one row per change.
create function private.gym_activity_videos()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    perform private.log_activity(old.gym_id, 'exercise_video_removed', null,
      jsonb_build_object('exercise_id', old.exercise_id));
  else
    perform private.log_activity(new.gym_id, 'exercise_video_set', null,
      jsonb_build_object('exercise_id', new.exercise_id));
  end if;
  return null;
end;
$$;

revoke all on function private.gym_activity_videos() from public, anon, authenticated;

create trigger gym_activity_videos
  after insert or update or delete on public.gym_exercise_videos
  for each row execute function private.gym_activity_videos();

-- gyms: the owner-facing columns only (logo_updated_at moves with logo_path).
create function private.gym_activity_gyms()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_fields text[] := '{}'::text[];
begin
  if new.name is distinct from old.name then
    v_fields := array_append(v_fields, 'name');
  end if;
  if new.logo_path is distinct from old.logo_path then
    v_fields := array_append(v_fields, 'logo_path');
  end if;
  if new.history_after_end is distinct from old.history_after_end then
    v_fields := array_append(v_fields, 'history_after_end');
  end if;
  if new.brand_color is distinct from old.brand_color then
    v_fields := array_append(v_fields, 'brand_color');
  end if;
  if cardinality(v_fields) > 0 then
    perform private.log_activity(new.id, 'gym_settings_changed', null,
      jsonb_build_object('fields', to_jsonb(v_fields)));
  end if;
  return null;
end;
$$;

revoke all on function private.gym_activity_gyms() from public, anon, authenticated;

create trigger gym_activity_gyms
  after update on public.gyms
  for each row execute function private.gym_activity_gyms();

-- ---------------------------------------------------------------------------
-- RPCs: the latest bodies (0028 / 0030) plus the activity lines only.
-- ---------------------------------------------------------------------------

-- memberships_staff_shape: the list rows of a role change are not activity.
create or replace function private.memberships_staff_shape()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_prev text;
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
    -- The list rows that go with a role change are not separate activity.
    v_prev := coalesce(current_setting('azm.activity_suppress', true), 'off');
    perform set_config('azm.activity_suppress', 'on', true);
    if old.role = 'captain' and new.role <> 'captain' then
      delete from public.captain_trainees where captain_membership_id = new.id;
    end if;
    if old.role = 'trainee' and new.role <> 'trainee' then
      delete from public.captain_trainees where trainee_membership_id = new.id;
    end if;
    perform set_config('azm.activity_suppress', v_prev, true);
  end if;
  return new;
end;
$$;

revoke all on function private.memberships_staff_shape() from public, anon, authenticated;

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

  perform private.log_activity(v_m.gym_id, 'invite_created', v_m.id, jsonb_build_object('kind', p_kind));

  return jsonb_build_object('invite_id', v_id, 'code', v_code, 'expires_at', v_expires);
end;
$$;

revoke all on function public.create_invite(uuid, text) from public, anon;
grant execute on function public.create_invite(uuid, text) to authenticated;

create or replace function public.revoke_invite(p_invite_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_membership uuid;
  v_gym uuid;
  v_kind text;
  v_revoked int;
begin
  select membership_id, gym_id, kind into v_membership, v_gym, v_kind
    from public.invites where id = p_invite_id;
  if v_membership is null or not private.can_for('members_manage', v_membership) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  update public.invites
     set revoked_at = now()
   where id = p_invite_id and revoked_at is null;
  get diagnostics v_revoked = row_count;
  if v_revoked > 0 then
    perform private.log_activity(v_gym, 'invite_revoked', v_membership, jsonb_build_object('kind', v_kind));
  end if;
end;
$$;

revoke all on function public.revoke_invite(uuid) from public, anon;
grant execute on function public.revoke_invite(uuid) to authenticated;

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

  if v_manager then
    perform private.log_activity(v_m.gym_id, 'plan_saved', v_m.id, jsonb_build_object(
      'days', case when jsonb_typeof(p_body -> 'days') = 'array' then jsonb_array_length(p_body -> 'days') else 0 end
    ));
  end if;

  return jsonb_build_object(
    'version', v_plan.version, 'updated_by', v_plan.updated_by, 'updated_at', v_plan.updated_at
  );
end;
$$;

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

  -- One activity row for the whole action, not one for the plan save too.
  perform set_config('azm.activity_suppress', 'on', true);
  v_saved := public.save_plan(v_m.id, p_base_version, v_t.body);

  update public.plans
     set template_id = v_t.id, template_version = v_t.version
   where membership_id = v_m.id;
  perform set_config('azm.activity_suppress', 'off', true);
  perform private.log_activity(v_m.gym_id, 'plan_template_applied', v_m.id, jsonb_build_object('template_id', v_t.id));

  return v_saved || jsonb_build_object('template_id', v_t.id, 'template_version', v_t.version);
end;
$$;

revoke all on function public.apply_plan_template(uuid, uuid, int) from public, anon;
grant execute on function public.apply_plan_template(uuid, uuid, int) to authenticated;
revoke all on function public.save_plan(uuid, int, jsonb) from public, anon;
grant execute on function public.save_plan(uuid, int, jsonb) to authenticated;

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

  if cardinality(p_public_ids) > 0 then
    perform set_config('azm.activity_suppress', 'on', true);
  end if;
  delete from public.gym_exercise_images
   where gym_id = p_gym_id and exercise_id = p_exercise_id;

  perform set_config('azm.activity_suppress', 'off', true);
  insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position)
  select p_gym_id, p_exercise_id, t.public_id, t.ord::smallint
    from unnest(p_public_ids) with ordinality as t (public_id, ord);
end;
$$;

revoke all on function public.set_gym_exercise_images(uuid, text, text[]) from public, anon;
grant execute on function public.set_gym_exercise_images(uuid, text, text[]) to authenticated;

create or replace function public.set_staff_access(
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
  v_added int;
  v_removed int;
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

  select count(*) into v_added from unnest(v_trainees) as t
   where not exists (
     select 1 from public.captain_trainees c
     where c.captain_membership_id = v_m.id and c.trainee_membership_id = t
   );
  select count(*) into v_removed from public.captain_trainees c
   where c.captain_membership_id = v_m.id and c.trainee_membership_id <> all (v_trainees);

  perform set_config('azm.activity_suppress', 'on', true);
  update public.memberships
     set staff_permissions = v_perms, all_trainees = p_all_trainees
   where id = v_m.id;

  delete from public.captain_trainees
   where captain_membership_id = v_m.id and trainee_membership_id <> all (v_trainees);
  insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id)
  select v_m.gym_id, v_m.id, t from unnest(v_trainees) as t
  on conflict do nothing;
  perform set_config('azm.activity_suppress', 'off', true);
  perform private.log_activity(v_m.gym_id, 'staff_access_changed', v_m.id, jsonb_build_object(
    'permissions', cardinality(v_perms), 'all_trainees', p_all_trainees,
    'trainees_added', v_added, 'trainees_removed', v_removed
  ));
end;
$$;

revoke all on function public.set_staff_access(uuid, text[], boolean, uuid[]) from public, anon;
grant execute on function public.set_staff_access(uuid, text[], boolean, uuid[]) to authenticated;

create or replace function public.add_trainee(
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
    -- The memberships trigger logged "member_added"; the scope row is part of it.
    perform set_config('azm.activity_suppress', 'on', true);
    insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id)
    values (p_gym, v_me.id, v_id);
    perform set_config('azm.activity_suppress', 'off', true);
  end if;
  return v_id;
end;
$$;

revoke all on function public.add_trainee(uuid, text, boolean, boolean, boolean) from public, anon;
grant execute on function public.add_trainee(uuid, text, boolean, boolean, boolean) to authenticated;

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

create or replace function public.resend_captain_invite(p_membership uuid)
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
  perform private.log_activity(v_m.gym_id, 'captain_invite_resent', v_m.id, '{}'::jsonb);
  return v_expires;
end;
$$;

revoke all on function public.resend_captain_invite(uuid) from public, anon;
grant execute on function public.resend_captain_invite(uuid) to authenticated;

create or replace function public.revoke_captain_invite(p_membership uuid)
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
  perform set_config('azm.activity_suppress', 'on', true);
  update public.memberships set status = 'ended' where id = v_m.id;
  -- An old code of the row stops working too.
  update public.invites
     set revoked_at = now()
   where membership_id = v_m.id and used_at is null and revoked_at is null;
  perform set_config('azm.activity_suppress', 'off', true);
  perform private.log_activity(v_m.gym_id, 'captain_invite_revoked', v_m.id, '{}'::jsonb);
end;
$$;

revoke all on function public.revoke_captain_invite(uuid) from public, anon;
grant execute on function public.revoke_captain_invite(uuid) to authenticated;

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
    perform set_config('azm.activity_suppress', 'on', true);
    update public.memberships set status = 'ended' where id = v_m.id;
    perform set_config('azm.activity_suppress', 'off', true);
    -- The invitee is not a member of the gym: the pending row is the actor.
    perform private.log_activity(v_m.gym_id, 'captain_invite_declined', v_m.id, '{}'::jsonb, v_m.id);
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
  -- The new captain is the actor, so this comes after the row is active.
  perform private.log_activity(v_m.gym_id, 'captain_joined', v_m.id, '{}'::jsonb);
end;
$$;

revoke all on function public.answer_captain_invite(uuid, boolean) from public, anon;
grant execute on function public.answer_captain_invite(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- purge: rows older than 365 days (the privacy policy says one year)
-- ---------------------------------------------------------------------------
create function public.purge_gym_activity()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_deleted bigint;
begin
  delete from public.gym_activity where at < now() - interval '365 days';
  get diagnostics v_deleted = row_count;
  return v_deleted;
end;
$$;

revoke all on function public.purge_gym_activity() from public, anon, authenticated;
grant execute on function public.purge_gym_activity() to service_role;

-- The two jobs of 0010 plus the purge. After this migration deploys, run
-- `select public.schedule_maintenance();` once more as the project owner
-- (a job with the same name is replaced).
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
  return 'scheduled';
end;
$$;

revoke all on function public.schedule_maintenance() from public, anon, authenticated, service_role;
