-- Body progress, server part (PR 1 of 5): measurements, InBody numbers and
-- progress photos of a person, shared with a gym only when the member says so.
-- Design: docs/designs/body_progress.md (§3.2, §3.3, §3.4, §3.7).
-- Docs read 2026-12-18: Supabase Storage access-control, permissions,
-- helper-functions, delete-objects; Realtime authorization.
--
--   * `members_body`: the 6th captain permission (implies `members_view`).
--     Not in any default and not backfilled: the owner turns it on per captain.
--   * body_entries, body_photos, body_shares: RLS on, select only. Every write
--     goes through the RPCs below (security definer).
--   * private.can_see_body(): the person, or staff of a gym the person shared
--     with (active trainee membership, `members_body` on that trainee).
--   * Realtime kind `body` (payload is only {kind}); daily purge of tombstones
--     older than 180 days; private `body-photos` bucket with its policies.

-- ---------------------------------------------------------------------------
-- 1. The 6th permission (0036 definitions + `members_body`)
-- ---------------------------------------------------------------------------
alter table public.memberships drop constraint memberships_staff_shape_ok;

alter table public.memberships
  add constraint memberships_staff_shape_ok check (
    coalesce(
      case when role = 'captain' then
        staff_permissions is not null
        and all_trainees is not null
        and coalesce(array_ndims(staff_permissions), 1) = 1
        and cardinality(staff_permissions) <= 6
        and staff_permissions <@ array['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports', 'members_body']::text[]
        and (not ('members_plans' = any (staff_permissions)) or 'members_view' = any (staff_permissions))
        and (not ('members_manage' = any (staff_permissions)) or 'members_view' = any (staff_permissions))
        and (not ('members_body' = any (staff_permissions)) or 'members_view' = any (staff_permissions))
      else
        staff_permissions is null and all_trainees is null
      end,
      false)
  );

-- 0028 definition + the 5th value.
create or replace function private.can(p_gym uuid, p_perm text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_perm is null or p_perm not in
     ('templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports', 'members_body') then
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

-- 0028 definition + the 5th value.
create or replace function private.can_for(p_perm text, p_target uuid)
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
     ('templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports', 'members_body') then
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

-- 0030 definition + the 5th value.
create or replace function private.clean_staff_permissions(p_permissions text[])
returns text[]
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_all constant text[] :=
    array['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports', 'members_body'];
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
  if ('members_plans' = any (v_perms) or 'members_manage' = any (v_perms) or 'members_body' = any (v_perms))
     and not ('members_view' = any (v_perms)) then
    raise exception 'invalid_permissions' using errcode = '22023';
  end if;
  return v_perms;
end;
$$;

-- 0031 definition + the 5th value.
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
    array['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports', 'members_body'];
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
  if ('members_plans' = any (v_perms) or 'members_manage' = any (v_perms) or 'members_body' = any (v_perms))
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

-- 0028 definition + `members_body` in the allowed names.
create or replace function private.visible_trainees(p_gym uuid, p_perm text)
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
     ('templates_exercises', 'members_view', 'members_plans', 'members_manage', 'members_body') then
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

-- ---------------------------------------------------------------------------
-- 2. Activity kinds for staff entries (0054 list + three body kinds)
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
  'client_phone_set', 'coaching_closed',
  'body_entry_added', 'body_entry_edited', 'body_entry_deleted'
));

-- ---------------------------------------------------------------------------
-- 3. Tables
-- ---------------------------------------------------------------------------
create sequence private.body_seq;

-- The pull cursor of the phones. Set here on every insert and update, so a
-- client can never choose it.
create function private.body_set_seq()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.server_seq := nextval('private.body_seq');
  return new;
end;
$$;
revoke all on function private.body_set_seq() from public, anon, authenticated;

create table public.body_entries (
  id               uuid primary key,
  person_id        uuid not null references public.people (id) on delete cascade,
  measured_at      timestamptz not null,
  source           text not null check (source in ('self', 'gym')),
  kind             text not null default 'manual' check (kind in ('manual', 'inbody')),
  author_person_id uuid references public.people (id) on delete set null,
  gym_id           uuid references public.gyms (id) on delete set null,
  weight_kg        numeric(6, 3) check (weight_kg between 20 and 400),
  body_fat_pct     numeric(4, 1) check (body_fat_pct between 2 and 75),
  muscle_kg        numeric(6, 3) check (muscle_kg between 5 and 200),
  waist_cm         numeric(5, 1) check (waist_cm between 10 and 300),
  chest_cm         numeric(5, 1) check (chest_cm between 10 and 300),
  hips_cm          numeric(5, 1) check (hips_cm between 10 and 300),
  arm_cm           numeric(5, 1) check (arm_cm between 10 and 300),
  thigh_cm         numeric(5, 1) check (thigh_cm between 10 and 300),
  neck_cm          numeric(5, 1) check (neck_cm between 10 and 300),
  body_water_kg    numeric(5, 2) check (body_water_kg between 5 and 150),
  visceral_fat     smallint check (visceral_fat between 1 and 30),
  bmr_kcal         smallint check (bmr_kcal between 500 and 5000),
  inbody_score     smallint check (inbody_score between 0 and 100),
  note             text check (note is null or (char_length(note) between 1 and 200 and note !~ '[[:cntrl:]]')),
  created_at       timestamptz not null,
  updated_at       timestamptz not null,
  deleted_at       timestamptz,
  server_seq       bigint not null,
  unique (id, person_id),
  -- A gym entry keeps its source if the gym is later removed (gym_id set null).
  check (source = 'gym' or gym_id is null),
  -- Live: at least one metric. Tombstone: no metrics and no note.
  check (deleted_at is not null or num_nonnulls(weight_kg, body_fat_pct, muscle_kg, waist_cm, chest_cm,
         hips_cm, arm_cm, thigh_cm, neck_cm, body_water_kg, visceral_fat, bmr_kcal, inbody_score) >= 1),
  check (deleted_at is null or num_nonnulls(weight_kg, body_fat_pct, muscle_kg, waist_cm, chest_cm,
         hips_cm, arm_cm, thigh_cm, neck_cm, body_water_kg, visceral_fat, bmr_kcal, inbody_score, note) = 0)
);

create index body_entries_person_seq on public.body_entries (person_id, server_seq);
create index body_entries_person_time on public.body_entries (person_id, measured_at desc) where deleted_at is null;
create index body_entries_gym on public.body_entries (gym_id) where gym_id is not null;
create index body_entries_author on public.body_entries (author_person_id) where author_person_id is not null;
create index body_entries_tombstones on public.body_entries (deleted_at) where deleted_at is not null;

create trigger body_entries_seq
  before insert or update on public.body_entries
  for each row execute function private.body_set_seq();

create table public.body_photos (
  id          uuid primary key,
  person_id   uuid not null references public.people (id) on delete cascade,
  entry_id    uuid not null,
  pose        text not null check (pose in ('front', 'side', 'back', 'other')),
  created_at  timestamptz not null,
  deleted_at  timestamptz,
  server_seq  bigint not null,
  -- The photo belongs to an entry of the same person.
  foreign key (entry_id, person_id) references public.body_entries (id, person_id) on delete cascade
);  -- the file is body-photos/<person_id>/<id>.jpg: never stored as free text

create index body_photos_person_seq on public.body_photos (person_id, server_seq);
create index body_photos_entry on public.body_photos (entry_id);
create index body_photos_tombstones on public.body_photos (deleted_at) where deleted_at is not null;

create trigger body_photos_seq
  before insert or update on public.body_photos
  for each row execute function private.body_set_seq();

create table public.body_shares (
  id            uuid primary key default gen_random_uuid(),
  person_id     uuid not null references public.people (id) on delete cascade,
  grantee_kind  text not null check (grantee_kind in ('gym')),
  membership_id uuid references public.memberships (id) on delete cascade,
  photos        boolean not null default false,
  created_at    timestamptz not null default now(),
  check ((grantee_kind = 'gym') = (membership_id is not null)),
  unique (membership_id)
);
create index body_shares_person on public.body_shares (person_id);

alter table public.body_entries enable row level security;
alter table public.body_photos enable row level security;
alter table public.body_shares enable row level security;
revoke all on table public.body_entries from anon, authenticated;
revoke all on table public.body_photos from anon, authenticated;
revoke all on table public.body_shares from anon, authenticated;
grant select on table public.body_entries to authenticated;
grant select on table public.body_photos to authenticated;
grant select on table public.body_shares to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Who may see a person's body data
-- ---------------------------------------------------------------------------
-- The person; or staff with `members_body` on a trainee membership of that
-- person (active) that the person shared with their gym (photos: and shared
-- photos). Null-safe, never raises.
create function private.can_see_body(p_person uuid, p_photos boolean)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_person is null then
    return false;
  end if;
  if p_person = private.current_person_id() then
    return true;
  end if;
  return exists (
    select 1
      from public.body_shares s
      join public.memberships m on m.id = s.membership_id
     where s.person_id = p_person
       and s.grantee_kind = 'gym'
       and m.person_id = s.person_id
       and m.status = 'active'
       and m.role = 'trainee'
       and (not coalesce(p_photos, false) or s.photos)
       and private.can_for('members_body', m.id)
  );
exception when others then
  return false;
end;
$$;

revoke all on function private.can_see_body(uuid, boolean) from public, anon, authenticated;
grant execute on function private.can_see_body(uuid, boolean) to authenticated;

create policy "read body entries" on public.body_entries
  for select to authenticated
  using ((select private.can_see_body(person_id, false)));

create policy "read body photos" on public.body_photos
  for select to authenticated
  using ((select private.can_see_body(person_id, true)));

create policy "read body shares" on public.body_shares
  for select to authenticated
  using (
    person_id = (select private.current_person_id())
    or (select private.can_for('members_view', membership_id))
  );

-- ---------------------------------------------------------------------------
-- 5. Validation (never raises; true only for an item the tables accept)
-- ---------------------------------------------------------------------------
-- An ISO 8601 string with an offset, or null.
create function private.body_ts(p_val jsonb)
returns timestamptz
language plpgsql
stable
set search_path = ''
as $$
begin
  if p_val is null or jsonb_typeof(p_val) <> 'string'
     or (p_val #>> '{}') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]{1,6})?)?(Z|[+-][0-9]{2}(:?[0-9]{2})?)$' then
    return null;
  end if;
  return (p_val #>> '{}')::timestamptz;
exception when others then
  return null;
end;
$$;

-- p_mode 'self': the phone's item (created_at and updated_at required).
-- p_mode 'staff': a staff item (the server sets both times).
-- A `deleted: true` item needs only a valid id.
create function private.body_entry_ok(p_item jsonb, p_mode text)
returns boolean
language plpgsql
stable
set search_path = ''
as $$
declare
  v_keys constant text[] := array['id', 'measured_at', 'kind', 'weight_kg', 'body_fat_pct', 'muscle_kg',
    'waist_cm', 'chest_cm', 'hips_cm', 'arm_cm', 'thigh_cm', 'neck_cm', 'body_water_kg', 'visceral_fat',
    'bmr_kcal', 'inbody_score', 'note', 'created_at', 'updated_at', 'deleted'];
  v_measured timestamptz;
  v_created timestamptz;
  v_updated timestamptz;
  v_note text;
  v_metrics int;
  v_bad boolean;
begin
  if p_item is null or jsonb_typeof(p_item) <> 'object' or p_mode not in ('self', 'staff') then
    return false;
  end if;
  if exists (select 1 from jsonb_object_keys(p_item) k where k <> all (v_keys))
     or (p_mode = 'staff' and (p_item ? 'created_at' or p_item ? 'updated_at')) then
    return false;
  end if;
  if coalesce(jsonb_typeof(p_item -> 'id'), '') <> 'string'
     or (p_item ->> 'id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return false;
  end if;
  if p_item ? 'deleted' then
    if jsonb_typeof(p_item -> 'deleted') <> 'boolean' then
      return false;
    end if;
    if p_item -> 'deleted' = 'true'::jsonb then
      return true;
    end if;
  end if;

  v_measured := private.body_ts(p_item -> 'measured_at');
  if v_measured is null or v_measured < '2015-01-01T00:00:00Z'::timestamptz
     or v_measured > now() + interval '1 day' then
    return false;
  end if;
  if p_item ? 'kind' and (jsonb_typeof(p_item -> 'kind') <> 'string'
     or (p_item ->> 'kind') not in ('manual', 'inbody')) then
    return false;
  end if;
  if p_mode = 'self' then
    v_created := private.body_ts(p_item -> 'created_at');
    v_updated := private.body_ts(p_item -> 'updated_at');
    if v_created is null or v_updated is null
       or v_created < '2015-01-01T00:00:00Z'::timestamptz or v_created > now() + interval '1 day'
       or v_updated < v_created or v_updated > now() + interval '1 day' then
      return false;
    end if;
  end if;

  if p_item ? 'note' and jsonb_typeof(p_item -> 'note') <> 'null' then
    if jsonb_typeof(p_item -> 'note') <> 'string' then
      return false;
    end if;
    v_note := p_item ->> 'note';
    if char_length(v_note) not between 1 and 200 or v_note ~ '[[:cntrl:]]' then
      return false;
    end if;
  end if;

  -- Metrics: a JSON number in range (integers where the column is one), or
  -- null / absent. A string, boolean, array or object is refused.
  select coalesce(bool_or(
           case
             when x.v is null or jsonb_typeof(x.v) = 'null' then false
             when jsonb_typeof(x.v) <> 'number' then true
             else not ((x.v #>> '{}')::numeric between m.lo and m.hi
                       and (not m.isint or (x.v #>> '{}')::numeric = trunc((x.v #>> '{}')::numeric)))
           end), false),
         count(*) filter (where x.v is not null and jsonb_typeof(x.v) = 'number')
    into v_bad, v_metrics
    from (values
      ('weight_kg', 20, 400, false), ('body_fat_pct', 2, 75, false), ('muscle_kg', 5, 200, false),
      ('waist_cm', 10, 300, false), ('chest_cm', 10, 300, false), ('hips_cm', 10, 300, false),
      ('arm_cm', 10, 300, false), ('thigh_cm', 10, 300, false), ('neck_cm', 10, 300, false),
      ('body_water_kg', 5, 150, false), ('visceral_fat', 1, 30, true), ('bmr_kcal', 500, 5000, true),
      ('inbody_score', 0, 100, true)
    ) as m (k, lo, hi, isint)
    cross join lateral (select p_item -> m.k as v) x;
  if v_bad then
    return false;
  end if;
  return v_metrics >= 1;
exception when others then
  return false;
end;
$$;

revoke all on function private.body_ts(jsonb), private.body_entry_ok(jsonb, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6. Write helpers (internal: called by the RPCs after validation)
-- ---------------------------------------------------------------------------
create function private.body_put_entry(
  p_item jsonb,
  p_exists boolean,
  p_person uuid,
  p_source text,
  p_gym uuid,
  p_author uuid,
  p_created timestamptz,
  p_updated timestamptz
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_exists then
    update public.body_entries set
      measured_at = (p_item ->> 'measured_at')::timestamptz,
      kind = coalesce(p_item ->> 'kind', 'manual'),
      weight_kg = (p_item ->> 'weight_kg')::numeric,
      body_fat_pct = (p_item ->> 'body_fat_pct')::numeric,
      muscle_kg = (p_item ->> 'muscle_kg')::numeric,
      waist_cm = (p_item ->> 'waist_cm')::numeric,
      chest_cm = (p_item ->> 'chest_cm')::numeric,
      hips_cm = (p_item ->> 'hips_cm')::numeric,
      arm_cm = (p_item ->> 'arm_cm')::numeric,
      thigh_cm = (p_item ->> 'thigh_cm')::numeric,
      neck_cm = (p_item ->> 'neck_cm')::numeric,
      body_water_kg = (p_item ->> 'body_water_kg')::numeric,
      visceral_fat = (p_item ->> 'visceral_fat')::numeric::smallint,
      bmr_kcal = (p_item ->> 'bmr_kcal')::numeric::smallint,
      inbody_score = (p_item ->> 'inbody_score')::numeric::smallint,
      note = p_item ->> 'note',
      created_at = coalesce(p_created, created_at),
      updated_at = p_updated,
      deleted_at = null
    where id = (p_item ->> 'id')::uuid and person_id = p_person;
  else
    insert into public.body_entries (
      id, person_id, measured_at, source, kind, author_person_id, gym_id,
      weight_kg, body_fat_pct, muscle_kg, waist_cm, chest_cm, hips_cm, arm_cm, thigh_cm, neck_cm,
      body_water_kg, visceral_fat, bmr_kcal, inbody_score, note, created_at, updated_at
    ) values (
      (p_item ->> 'id')::uuid, p_person, (p_item ->> 'measured_at')::timestamptz, p_source,
      coalesce(p_item ->> 'kind', 'manual'), p_author, p_gym,
      (p_item ->> 'weight_kg')::numeric, (p_item ->> 'body_fat_pct')::numeric,
      (p_item ->> 'muscle_kg')::numeric, (p_item ->> 'waist_cm')::numeric,
      (p_item ->> 'chest_cm')::numeric, (p_item ->> 'hips_cm')::numeric,
      (p_item ->> 'arm_cm')::numeric, (p_item ->> 'thigh_cm')::numeric,
      (p_item ->> 'neck_cm')::numeric, (p_item ->> 'body_water_kg')::numeric,
      (p_item ->> 'visceral_fat')::numeric::smallint, (p_item ->> 'bmr_kcal')::numeric::smallint,
      (p_item ->> 'inbody_score')::numeric::smallint, p_item ->> 'note', p_created, p_updated
    );
  end if;
end;
$$;

-- A deleted entry keeps its id, times, source and author; the numbers and
-- the note are erased.
create function private.body_tombstone_entry(p_id uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.body_entries set
    weight_kg = null, body_fat_pct = null, muscle_kg = null, waist_cm = null, chest_cm = null,
    hips_cm = null, arm_cm = null, thigh_cm = null, neck_cm = null, body_water_kg = null,
    visceral_fat = null, bmr_kcal = null, inbody_score = null, note = null,
    deleted_at = now(), updated_at = now()
  where id = p_id and deleted_at is null
$$;

revoke all on function private.body_put_entry(jsonb, boolean, uuid, text, uuid, uuid, timestamptz, timestamptz),
  private.body_tombstone_entry(uuid) from public, anon, authenticated;

-- Everything of one person (entries, photo rows, shares). The files are the
-- caller's job (docs/designs/body_progress.md §3.4).
create function private.delete_body_data(p_person uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_photos int;
  v_entries int;
  v_shares int;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_person::text, 4));
  delete from public.body_photos where person_id = p_person;
  get diagnostics v_photos = row_count;
  delete from public.body_entries where person_id = p_person;
  get diagnostics v_entries = row_count;
  delete from public.body_shares where person_id = p_person;
  get diagnostics v_shares = row_count;
  return jsonb_build_object('entries_deleted', v_entries, 'photos_deleted', v_photos, 'shares_deleted', v_shares);
end;
$$;
revoke all on function private.delete_body_data(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 7. save_body_entries(p_items): the person's own entries
--    Up to 100 items: {id, measured_at, kind, <13 metrics>, note, created_at,
--    updated_at} or {id, deleted: true}. Each item on its own; a refused item
--    does not fail the others. Returns {stored, deleted, refused:[{id, reason}]};
--    reasons: invalid_body_entry, gym_entry, too_many_body_entries.
--    Whole call: forbidden (42501); invalid_body_items (22023) for a
--    non-array, more than 100 items or a repeated id.
--    A gym entry can only be deleted by the member, never edited.
--    Cap: 5,000 live entries per person (advisory lock key 4).
-- ---------------------------------------------------------------------------
create function public.save_body_entries(p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_item jsonb;
  v_id uuid;
  v_count int;
  v_found boolean;
  v_owner uuid;
  v_source text;
  v_was_deleted timestamptz;
  v_out text;
  v_delta int;
  v_stored jsonb := '[]'::jsonb;
  v_deleted jsonb := '[]'::jsonb;
  v_refused jsonb := '[]'::jsonb;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_items is null
     or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) > 100 then
    raise exception 'invalid_body_items' using errcode = '22023';
  end if;
  if (select count(*) from jsonb_array_elements(p_items) e
       where jsonb_typeof(e) = 'object' and e ? 'id')
     <> (select count(distinct e ->> 'id') from jsonb_array_elements(p_items) e
       where jsonb_typeof(e) = 'object' and e ? 'id') then
    raise exception 'invalid_body_items' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 4));
  select count(*) into v_count from public.body_entries where person_id = v_person and deleted_at is null;

  for v_item in select e from jsonb_array_elements(p_items) e loop
    v_id := null;
    v_out := null;
    v_delta := 0;
    if jsonb_typeof(v_item) = 'object' and (v_item ->> 'id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      v_id := (v_item ->> 'id')::uuid;
    end if;
    begin
      if v_id is null or not private.body_entry_ok(v_item, 'self') then
        raise exception 'refuse:invalid_body_entry';
      end if;
      select e.person_id, e.source, e.deleted_at into v_owner, v_source, v_was_deleted
        from public.body_entries e where e.id = v_id for update;
      v_found := found;
      if v_found and v_owner <> v_person then
        raise exception 'refuse:invalid_body_entry';
      end if;

      if v_item -> 'deleted' = 'true'::jsonb then
        if v_found and v_was_deleted is null then
          perform private.body_tombstone_entry(v_id);
          v_delta := -1;
        end if;
        v_out := 'deleted';
      else
        if v_found and v_source = 'gym' then
          raise exception 'refuse:gym_entry';
        end if;
        if (not v_found or v_was_deleted is not null) and v_count >= 5000 then
          raise exception 'refuse:too_many_body_entries';
        end if;
        perform private.body_put_entry(v_item, v_found, v_person, 'self', null, v_person,
          private.body_ts(v_item -> 'created_at'), private.body_ts(v_item -> 'updated_at'));
        if not v_found or v_was_deleted is not null then
          v_delta := 1;
        end if;
        v_out := 'stored';
      end if;
    exception when others then
      v_out := null;
      v_delta := 0;
      v_refused := v_refused || jsonb_build_object('id', v_id, 'reason',
        case when sqlerrm like 'refuse:%' then substr(sqlerrm, 8) else 'invalid_body_entry' end);
    end;
    if v_out = 'stored' then
      v_stored := v_stored || to_jsonb(v_id::text);
    elsif v_out = 'deleted' then
      v_deleted := v_deleted || to_jsonb(v_id::text);
    end if;
    v_count := v_count + v_delta;
  end loop;

  return jsonb_build_object('stored', v_stored, 'deleted', v_deleted, 'refused', v_refused);
end;
$$;

revoke all on function public.save_body_entries(jsonb) from public, anon;
grant execute on function public.save_body_entries(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 8. save_body_photos(p_items): the rows of the person's own photos
--    {id, entry_id, pose, created_at} or {id, deleted: true}. The entry must
--    be the caller's own live entry. At most 3 live photos per entry and 300
--    per person. Reasons: invalid_body_photo, too_many_body_photos. Deleting
--    tombstones the row (the app removes the file; docs/designs/body_progress.md §3.4).
-- ---------------------------------------------------------------------------
create function public.save_body_photos(p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_item jsonb;
  v_id uuid;
  v_entry uuid;
  v_created timestamptz;
  v_count int;
  v_found boolean;
  v_owner uuid;
  v_row_entry uuid;
  v_was_deleted timestamptz;
  v_out text;
  v_delta int;
  v_stored jsonb := '[]'::jsonb;
  v_deleted jsonb := '[]'::jsonb;
  v_refused jsonb := '[]'::jsonb;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_items is null
     or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) > 100 then
    raise exception 'invalid_body_items' using errcode = '22023';
  end if;
  if (select count(*) from jsonb_array_elements(p_items) e
       where jsonb_typeof(e) = 'object' and e ? 'id')
     <> (select count(distinct e ->> 'id') from jsonb_array_elements(p_items) e
       where jsonb_typeof(e) = 'object' and e ? 'id') then
    raise exception 'invalid_body_items' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 4));
  select count(*) into v_count from public.body_photos where person_id = v_person and deleted_at is null;

  for v_item in select e from jsonb_array_elements(p_items) e loop
    v_id := null;
    v_out := null;
    v_delta := 0;
    if jsonb_typeof(v_item) = 'object' and (v_item ->> 'id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      v_id := (v_item ->> 'id')::uuid;
    end if;
    begin
      if v_id is null
         or exists (select 1 from jsonb_object_keys(v_item) k
                     where k <> all (array['id', 'entry_id', 'pose', 'created_at', 'deleted'])) then
        raise exception 'refuse:invalid_body_photo';
      end if;
      if v_item ? 'deleted' and jsonb_typeof(v_item -> 'deleted') <> 'boolean' then
        raise exception 'refuse:invalid_body_photo';
      end if;

      select p.person_id, p.entry_id, p.deleted_at into v_owner, v_row_entry, v_was_deleted
        from public.body_photos p where p.id = v_id for update;
      v_found := found;
      if v_found and v_owner <> v_person then
        raise exception 'refuse:invalid_body_photo';
      end if;

      if v_item -> 'deleted' = 'true'::jsonb then
        if v_found and v_was_deleted is null then
          update public.body_photos set deleted_at = now() where id = v_id;
          v_delta := -1;
        end if;
        v_out := 'deleted';
      else
        if coalesce(jsonb_typeof(v_item -> 'entry_id'), '') <> 'string'
           or (v_item ->> 'entry_id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           or coalesce(jsonb_typeof(v_item -> 'pose'), '') <> 'string'
           or (v_item ->> 'pose') not in ('front', 'side', 'back', 'other') then
          raise exception 'refuse:invalid_body_photo';
        end if;
        v_entry := (v_item ->> 'entry_id')::uuid;
        v_created := private.body_ts(v_item -> 'created_at');
        if v_created is null or v_created < '2015-01-01T00:00:00Z'::timestamptz
           or v_created > now() + interval '1 day' then
          raise exception 'refuse:invalid_body_photo';
        end if;
        -- A deleted photo stays deleted; a photo never moves to another entry.
        if v_found and (v_was_deleted is not null or v_row_entry <> v_entry) then
          raise exception 'refuse:invalid_body_photo';
        end if;
        if not exists (select 1 from public.body_entries e
                        where e.id = v_entry and e.person_id = v_person and e.deleted_at is null) then
          raise exception 'refuse:invalid_body_photo';
        end if;
        if not v_found and (
             v_count >= 300
             or (select count(*) from public.body_photos p
                  where p.entry_id = v_entry and p.deleted_at is null) >= 3) then
          raise exception 'refuse:too_many_body_photos';
        end if;
        if v_found then
          update public.body_photos set pose = v_item ->> 'pose' where id = v_id;
        else
          insert into public.body_photos (id, person_id, entry_id, pose, created_at)
          values (v_id, v_person, v_entry, v_item ->> 'pose', v_created);
          v_delta := 1;
        end if;
        v_out := 'stored';
      end if;
    exception when others then
      v_out := null;
      v_delta := 0;
      v_refused := v_refused || jsonb_build_object('id', v_id, 'reason',
        case when sqlerrm like 'refuse:%' then substr(sqlerrm, 8) else 'invalid_body_photo' end);
    end;
    if v_out = 'stored' then
      v_stored := v_stored || to_jsonb(v_id::text);
    elsif v_out = 'deleted' then
      v_deleted := v_deleted || to_jsonb(v_id::text);
    end if;
    v_count := v_count + v_delta;
  end loop;

  return jsonb_build_object('stored', v_stored, 'deleted', v_deleted, 'refused', v_refused);
end;
$$;

revoke all on function public.save_body_photos(jsonb) from public, anon;
grant execute on function public.save_body_photos(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 9. set_body_share: the member turns sharing with their gym on or off
--    (their own active trainee membership). Off deletes the row; data that is
--    already on the server stays the member's.
-- ---------------------------------------------------------------------------
create function public.set_body_share(p_membership_id uuid, p_on boolean, p_photos boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_photos boolean := coalesce(p_photos, false);
begin
  if v_person is null or p_membership_id is null or not exists (
    select 1 from public.memberships m
     where m.id = p_membership_id and m.person_id = v_person
       and m.status = 'active' and m.role = 'trainee'
  ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_on is null then
    raise exception 'invalid_body_share' using errcode = '22023';
  end if;
  if p_on then
    insert into public.body_shares (person_id, grantee_kind, membership_id, photos)
    values (v_person, 'gym', p_membership_id, v_photos)
    on conflict (membership_id) do update set photos = excluded.photos;
    return jsonb_build_object('on', true, 'photos', v_photos);
  end if;
  delete from public.body_shares where membership_id = p_membership_id and person_id = v_person;
  return jsonb_build_object('on', false, 'photos', false);
end;
$$;

revoke all on function public.set_body_share(uuid, boolean, boolean) from public, anon;
grant execute on function public.set_body_share(uuid, boolean, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- 10. Staff: add, edit or delete a gym entry for a trainee who shared
--     save_body_entry_for(p_membership_id, p_entry) -> {id, status}
--     Errors: forbidden (42501), not_shared (42501), invalid_body_entry (22023),
--     too_many_body_entries (22023). Only rows of source 'gym' of the same gym
--     can be changed; the member's own entries are never touched. The activity
--     row has no numbers.
-- ---------------------------------------------------------------------------
create function public.save_body_entry_for(p_membership_id uuid, p_entry jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_staff uuid := private.current_person_id();
  v_m public.memberships;
  v_id uuid;
  v_found boolean;
  v_owner uuid;
  v_source text;
  v_gym uuid;
  v_was_deleted timestamptz;
begin
  if v_staff is null or p_membership_id is null
     or not private.can_for('members_body', p_membership_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into v_m from public.memberships where id = p_membership_id;
  if not found or v_m.status <> 'active' or v_m.role <> 'trainee' or v_m.person_id is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.body_shares s
     where s.membership_id = v_m.id and s.person_id = v_m.person_id and s.grantee_kind = 'gym'
  ) then
    raise exception 'not_shared' using errcode = '42501';
  end if;
  if not private.body_entry_ok(p_entry, 'staff') then
    raise exception 'invalid_body_entry' using errcode = '22023';
  end if;
  v_id := (p_entry ->> 'id')::uuid;

  perform pg_advisory_xact_lock(hashtextextended(v_m.person_id::text, 4));
  select e.person_id, e.source, e.gym_id, e.deleted_at into v_owner, v_source, v_gym, v_was_deleted
    from public.body_entries e where e.id = v_id for update;
  v_found := found;
  if v_found and (v_owner <> v_m.person_id or v_source <> 'gym' or v_gym is distinct from v_m.gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if p_entry -> 'deleted' = 'true'::jsonb then
    if v_found and v_was_deleted is null then
      perform private.body_tombstone_entry(v_id);
      perform private.log_activity(v_m.gym_id, 'body_entry_deleted', v_m.id, '{}'::jsonb);
    end if;
    return jsonb_build_object('id', v_id, 'status', 'deleted');
  end if;

  if v_found and v_was_deleted is not null then
    raise exception 'invalid_body_entry' using errcode = '22023';
  end if;
  if not v_found and (
    select count(*) from public.body_entries e
     where e.person_id = v_m.person_id and e.deleted_at is null) >= 5000 then
    raise exception 'too_many_body_entries' using errcode = '22023';
  end if;
  perform private.body_put_entry(p_entry, v_found, v_m.person_id, 'gym', v_m.gym_id, v_staff,
    case when v_found then null else now() end, now());
  perform private.log_activity(v_m.gym_id,
    case when v_found then 'body_entry_edited' else 'body_entry_added' end, v_m.id, '{}'::jsonb);
  return jsonb_build_object('id', v_id, 'status', 'stored');
end;
$$;

revoke all on function public.save_body_entry_for(uuid, jsonb) from public, anon;
grant execute on function public.save_body_entry_for(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 11. Staff read for the owner web: {shared, photos, entries:[live, by measured_at]}
-- ---------------------------------------------------------------------------
create function public.get_body_entries_for(p_membership_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_share public.body_shares;
begin
  if private.current_person_id() is null or p_membership_id is null
     or not private.can_for('members_body', p_membership_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into v_m from public.memberships where id = p_membership_id;
  if not found or v_m.status <> 'active' or v_m.role <> 'trainee' or v_m.person_id is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into v_share from public.body_shares s
   where s.membership_id = v_m.id and s.person_id = v_m.person_id and s.grantee_kind = 'gym';
  if not found then
    return jsonb_build_object('shared', false, 'photos', false, 'entries', '[]'::jsonb);
  end if;
  return jsonb_build_object(
    'shared', true,
    'photos', v_share.photos,
    'entries', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', e.id, 'measured_at', e.measured_at, 'kind', e.kind, 'source', e.source,
        'weight_kg', e.weight_kg, 'body_fat_pct', e.body_fat_pct, 'muscle_kg', e.muscle_kg,
        'waist_cm', e.waist_cm, 'chest_cm', e.chest_cm, 'hips_cm', e.hips_cm, 'arm_cm', e.arm_cm,
        'thigh_cm', e.thigh_cm, 'neck_cm', e.neck_cm, 'body_water_kg', e.body_water_kg,
        'visceral_fat', e.visceral_fat, 'bmr_kcal', e.bmr_kcal, 'inbody_score', e.inbody_score,
        'note', e.note, 'created_at', e.created_at, 'updated_at', e.updated_at
      )) order by e.measured_at, e.id)
      from public.body_entries e
      where e.person_id = v_m.person_id and e.deleted_at is null
    ), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.get_body_entries_for(uuid) from public, anon;
grant execute on function public.get_body_entries_for(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 12. Erasing: the person's body data, and "erase my backup" does it too
-- ---------------------------------------------------------------------------
create function public.delete_my_body_data()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return private.delete_body_data(v_person);
end;
$$;

revoke all on function public.delete_my_body_data() from public, anon;
grant execute on function public.delete_my_body_data() to authenticated;

-- 0026 definition + `body_deleted` (entries erased).
create or replace function public.delete_my_backup()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_sessions int;
  v_notes int;
  v_body jsonb;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 1));
  delete from public.workout_sessions where person_id = v_person and gym_id is null;
  get diagnostics v_sessions = row_count;
  delete from public.personal_plans where person_id = v_person;
  delete from public.personal_state where person_id = v_person;
  delete from public.personal_notes where person_id = v_person;
  get diagnostics v_notes = row_count;
  v_body := private.delete_body_data(v_person);
  return jsonb_build_object('sessions_deleted', v_sessions, 'notes_deleted', v_notes,
    'body_deleted', (v_body ->> 'entries_deleted')::int);
end;
$$;

revoke all on function public.delete_my_backup() from public, anon;
grant execute on function public.delete_my_backup() to authenticated;

-- ---------------------------------------------------------------------------
-- 12b. A share ends with its membership: when a membership stops being an
--      active trainee (ended, left a gym or a coaching space, role changed),
--      its share row goes, so coming back needs a new yes from the member.
-- ---------------------------------------------------------------------------
create function private.body_shares_end_with_membership()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status <> 'active' or new.role <> 'trainee' or new.person_id is distinct from old.person_id then
    delete from public.body_shares where membership_id = new.id;
  end if;
  return null;
end;
$$;

revoke all on function private.body_shares_end_with_membership() from public, anon, authenticated;

create trigger body_shares_end_with_membership
  after update of status, role, person_id on public.memberships
  for each row execute function private.body_shares_end_with_membership();

-- ---------------------------------------------------------------------------
-- 13. Real-time signals (kind `body`; payload is only {kind}; a signal never
--     breaks the write, 0052 rules)
--     entries / photos with source 'gym'        -> person:<person>
--     every entry / photo change                -> gym:<gym> of each active
--                                                  membership they shared with
--     shares                                    -> gym:<gym> and person:<person>
-- ---------------------------------------------------------------------------
create function private.rt_body_entries()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
begin
  begin
    if new.source = 'gym' then
      perform public.realtime_signal('person:' || new.person_id::text, 'body');
    end if;
    for v_gym in
      select distinct m.gym_id
        from public.body_shares s
        join public.memberships m on m.id = s.membership_id
       where s.person_id = new.person_id and m.person_id = s.person_id and m.status = 'active'
    loop
      perform public.realtime_signal('gym:' || v_gym::text, 'body');
    end loop;
  exception when others then
    null;
  end;
  return null;
end;
$$;

create function private.rt_body_photos()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_source text;
begin
  begin
    select e.source into v_source from public.body_entries e where e.id = new.entry_id;
    if v_source = 'gym' then
      perform public.realtime_signal('person:' || new.person_id::text, 'body');
    end if;
    for v_gym in
      select distinct m.gym_id
        from public.body_shares s
        join public.memberships m on m.id = s.membership_id
       where s.person_id = new.person_id and m.person_id = s.person_id and m.status = 'active'
    loop
      perform public.realtime_signal('gym:' || v_gym::text, 'body');
    end loop;
  exception when others then
    null;
  end;
  return null;
end;
$$;

create function private.rt_body_shares()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid;
  v_membership uuid;
  v_gym uuid;
begin
  begin
    if tg_op = 'DELETE' then
      v_person := old.person_id;
      v_membership := old.membership_id;
    else
      v_person := new.person_id;
      v_membership := new.membership_id;
    end if;
    select m.gym_id into v_gym from public.memberships m where m.id = v_membership;
    if v_gym is not null then
      perform public.realtime_signal('gym:' || v_gym::text, 'body');
    end if;
    perform public.realtime_signal('person:' || v_person::text, 'body');
  exception when others then
    null;
  end;
  return null;
end;
$$;

revoke all on function private.rt_body_entries(), private.rt_body_photos(), private.rt_body_shares()
  from public, anon, authenticated;

create trigger rt_body_entries after insert or update on public.body_entries
  for each row execute function private.rt_body_entries();
create trigger rt_body_photos after insert or update on public.body_photos
  for each row execute function private.rt_body_photos();
create trigger rt_body_shares after insert or update or delete on public.body_shares
  for each row execute function private.rt_body_shares();

-- ---------------------------------------------------------------------------
-- 14. Purge: tombstones older than 180 days (a phone offline longer than that
--     pulls from scratch). Nobody can call it; the daily job runs it.
-- ---------------------------------------------------------------------------
create function private.purge_body_tombstones()
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_photos int;
  v_entries int;
begin
  delete from public.body_photos where deleted_at < now() - interval '180 days';
  get diagnostics v_photos = row_count;
  delete from public.body_entries where deleted_at < now() - interval '180 days';
  get diagnostics v_entries = row_count;
  return v_photos + v_entries;
end;
$$;

revoke all on function private.purge_body_tombstones() from public, anon, authenticated, service_role;

-- 0035 jobs + the body purge. The deploy workflow runs
-- `select public.schedule_maintenance();` after `db push`.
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
  return 'scheduled';
end;
$$;

revoke all on function public.schedule_maintenance() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 15. Storage: the private `body-photos` bucket, path <person id>/<photo id>.jpg
--     (docs/designs/body_progress.md §3.4). Files are removed only through the
--     Storage API (never `delete from storage.objects`).
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('body-photos', 'body-photos', false, 2097152, array['image/jpeg'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- The person id of the first folder of an object name, or null when the name is
-- not <uuid>/<uuid>.jpg (so a bad cast can never raise).
create function private.body_object_person(p_name text)
returns uuid
language sql
immutable
set search_path = ''
as $$
  select case
    when p_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
    then split_part(p_name, '/', 1)::uuid
  end
$$;

-- A file of the caller's own folder whose photo row exists (live) with that id.
create function private.body_photo_row_ok(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(private.body_object_person(p_name) = private.current_person_id()
    and exists (
      select 1 from public.body_photos p
       where p.id = (substr(split_part(p_name, '/', 2), 1, 36))::uuid
         and p.person_id = private.body_object_person(p_name)
         and p.deleted_at is null), false)
$$;

-- May the caller (staff) see this person's shared photos?
create function private.can_see_body_object(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.can_see_body(private.body_object_person(p_name), true)
$$;

revoke all on function private.body_object_person(text), private.body_photo_row_ok(text),
  private.can_see_body_object(text) from public, anon, authenticated;
grant execute on function private.body_object_person(text), private.body_photo_row_ok(text),
  private.can_see_body_object(text) to authenticated;

create policy "members add their body photo files" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'body-photos'
    and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.jpg$'
    and (select private.body_photo_row_ok(name))
  );

-- Delete: own folder only, no live row needed, so a retry after the row was
-- tombstoned (or purged) can still remove the file.
create policy "members delete their body photo files" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'body-photos'
    and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.jpg$'
    and (storage.foldername(name))[1] = (select private.current_person_id())::text
  );

-- The person: their own folder, every operation (list, download, sign).
create policy "members read their body photo files" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'body-photos'
    and (storage.foldername(name))[1] = (select private.current_person_id())::text
  );

-- Staff: open a shared photo they were told about (signed URL or download),
-- never list a member's folder.
create policy "staff open shared body photo files" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'body-photos'
    and storage.allow_any_operation(array[
      'storage.object.sign', 'storage.object.sign_many', 'storage.object.get_authenticated'])
    and (select private.can_see_body_object(name))
  );

revoke all on function private.visible_trainees(uuid, text) from public, anon;
grant execute on function private.visible_trainees(uuid, text) to authenticated, service_role;
