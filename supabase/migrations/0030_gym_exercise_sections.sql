-- A gym's own exercise sections, exercises and placements
-- (docs/designs/exercise_sections.md, "Phase 2 spec").
--
-- A gym's owner or a captain with `templates_exercises` (0028) can:
--   * add sections and sub-sections (two levels) with an Arabic and/or English
--     name, rename, reorder and delete them when empty;
--   * write exercises of their own (`gx_…` ids) inside a section;
--   * move a library or plan-written (`ex-…`) exercise into one of their
--     sections, or hide a library exercise from the gym's list.
-- The gym's active members read all of it (the app can show the names); the
-- web dashboard writes it.
--
-- Backward compatible: three new tables, three trigger functions. Nothing that
-- exists changes, so the published app keeps working when this deploys. A gym
-- exercise in a member's plan is an ordinary plan exercise (same id rule, 0007).
--
-- Rules (same as 0015, 0017, 0029):
--   * RLS on; anon and authenticated lose the default grants, then get back
--     only the columns they need.
--   * Authorization is by gym_id only (private.can / private.my_role_in).
--   * The limits live here, not only in the dashboard: names 1-40 characters
--     (trimmed, no control characters, Arabic and/or English), at most 50
--     sections, 500 gym exercises (archived included) and 1000 placements per
--     gym, two section levels, targets as the plan's own limits (0025).
--   * Rows are stamped (created_at, updated_at, updated_by) by a guard trigger,
--     never by the client. gym_id, parent_id and ids never change.
--   * A section is deleted only when empty (foreign keys), a gym exercise is
--     never deleted (archived instead: its id is never reused).

-- ---------------------------------------------------------------------------
-- gym_exercise_sections
-- ---------------------------------------------------------------------------
create table public.gym_exercise_sections (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  -- null = a section, not null = a sub-section of that section (two levels only).
  parent_id uuid references public.gym_exercise_sections (id) on delete restrict,
  name_ar text not null default ''
    constraint gym_exercise_sections_name_ar_rules check (
      char_length(name_ar) <= 40 and name_ar = btrim(name_ar) and name_ar !~ '[[:cntrl:]]'
    ),
  name_en text not null default ''
    constraint gym_exercise_sections_name_en_rules check (
      char_length(name_en) <= 40 and name_en = btrim(name_en) and name_en !~ '[[:cntrl:]]'
    ),
  constraint gym_exercise_sections_one_language check (name_ar <> '' or name_en <> ''),
  position integer not null
    constraint gym_exercise_sections_position_range check (position between 1 and 1000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.people (id) on delete set null
);

create index gym_exercise_sections_gym_idx on public.gym_exercise_sections (gym_id, parent_id);
create index gym_exercise_sections_parent_idx on public.gym_exercise_sections (parent_id)
  where parent_id is not null;
create index gym_exercise_sections_updated_by_idx on public.gym_exercise_sections (updated_by)
  where updated_by is not null;

comment on table public.gym_exercise_sections is
  'A gym''s own exercise sections and sub-sections (two levels, max 50 per gym). Read: the gym''s active members. Write: owner/captain with templates_exercises.';

-- ---------------------------------------------------------------------------
-- gym_exercises
-- ---------------------------------------------------------------------------
create table public.gym_exercises (
  -- `gx_` + 6-20 base36 characters. Global key, never reused (no delete grant).
  id text primary key
    constraint gym_exercises_id_format check (id ~ '^gx_[a-z0-9]{6,20}$'),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  section_id uuid not null references public.gym_exercise_sections (id) on delete restrict,
  name_ar text not null default ''
    constraint gym_exercises_name_ar_rules check (
      char_length(name_ar) <= 40 and name_ar = btrim(name_ar) and name_ar !~ '[[:cntrl:]]'
    ),
  name_en text not null default ''
    constraint gym_exercises_name_en_rules check (
      char_length(name_en) <= 40 and name_en = btrim(name_en) and name_en !~ '[[:cntrl:]]'
    ),
  constraint gym_exercises_one_language check (name_ar <> '' or name_en <> ''),
  -- The plan's own limits (private.plan_problem, 0025).
  sets integer not null constraint gym_exercises_sets_range check (sets between 1 and 10),
  reps integer not null constraint gym_exercises_reps_range check (reps between 1 and 100),
  rest_seconds integer not null
    constraint gym_exercises_rest_range check (rest_seconds between 0 and 600 and rest_seconds % 15 = 0),
  step numeric not null constraint gym_exercises_step_range check (step > 0 and step <= 50),
  unit text not null default 'kg'
    constraint gym_exercises_unit_values check (unit in ('kg', 'plate', 'reps', 'seconds')),
  position integer not null
    constraint gym_exercises_position_range check (position between 1 and 10000),
  -- Set by the trigger to now() when archived; an archived exercise never comes back.
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.people (id) on delete set null
);

create index gym_exercises_gym_idx on public.gym_exercises (gym_id, section_id);
create index gym_exercises_section_idx on public.gym_exercises (section_id);
create index gym_exercises_updated_by_idx on public.gym_exercises (updated_by)
  where updated_by is not null;

comment on table public.gym_exercises is
  'Exercises a gym wrote itself (gx_ ids, max 500 per gym, archived included). Read: the gym''s active members. Write: owner/captain with templates_exercises. Never deleted: archived.';

-- ---------------------------------------------------------------------------
-- gym_exercise_placement: a library or ex-… exercise moved to a gym section
-- (section_id) and/or hidden from the gym's list (hidden wins over a section).
-- ---------------------------------------------------------------------------
create table public.gym_exercise_placement (
  gym_id uuid not null references public.gyms (id) on delete cascade,
  -- A library id or a plan editor id (as 0015), never a gym exercise (those
  -- carry their own section_id).
  exercise_id text not null
    constraint gym_exercise_placement_exercise_id_format check (
      char_length(exercise_id) <= 64
      and exercise_id ~ '^(?:[a-z][a-z0-9_]*|ex-[a-z0-9]{1,20}(?:-[0-9]{1,4})?)$'
      and exercise_id !~ '^gx_'
    ),
  section_id uuid references public.gym_exercise_sections (id) on delete restrict,
  hidden boolean not null default false,
  constraint gym_exercise_placement_moved_or_hidden check (section_id is not null or hidden),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.people (id) on delete set null,
  primary key (gym_id, exercise_id)
);

create index gym_exercise_placement_section_idx on public.gym_exercise_placement (section_id)
  where section_id is not null;
create index gym_exercise_placement_updated_by_idx on public.gym_exercise_placement (updated_by)
  where updated_by is not null;

comment on table public.gym_exercise_placement is
  'Library or plan-written exercises a gym moved to one of its sections or hid (max 1000 per gym). Read: the gym''s active members. Write: owner/captain with templates_exercises.';

-- ---------------------------------------------------------------------------
-- Guard triggers. Security definer so the counts and the same-gym lookups are
-- index scans, not a policy check per row; they only read rows of new.gym_id /
-- the row new points to, and the policies still decide whether the caller may
-- write. The advisory lock makes the counts exact under concurrent inserts for
-- the same gym.
-- ---------------------------------------------------------------------------
create function private.gym_exercise_sections_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_parent public.gym_exercise_sections;
begin
  if tg_op = 'INSERT' then
    perform pg_advisory_xact_lock(hashtextextended('gym_exercise_sections:' || new.gym_id::text, 0));
    if (select count(*) from public.gym_exercise_sections s where s.gym_id = new.gym_id) >= 50 then
      raise exception 'too_many_sections' using errcode = '23514';
    end if;
    if new.parent_id is not null then
      select * into v_parent from public.gym_exercise_sections s where s.id = new.parent_id;
      if not found or v_parent.gym_id <> new.gym_id then
        raise exception 'section_other_gym' using errcode = '22023';
      end if;
      -- Two levels only: the parent must be a top-level section.
      if v_parent.parent_id is not null then
        raise exception 'section_too_deep' using errcode = '22023';
      end if;
    end if;
    new.created_at := now();
  else
    if new.id <> old.id or new.gym_id <> old.gym_id or new.parent_id is distinct from old.parent_id then
      raise exception 'section_immutable' using errcode = '22023';
    end if;
    new.created_at := old.created_at;
  end if;
  new.updated_at := now();
  new.updated_by := (select private.current_person_id());
  return new;
end;
$$;

create trigger gym_exercise_sections_guard
  before insert or update on public.gym_exercise_sections
  for each row execute function private.gym_exercise_sections_guard();

create function private.gym_exercises_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    perform pg_advisory_xact_lock(hashtextextended('gym_exercises:' || new.gym_id::text, 0));
    if (select count(*) from public.gym_exercises e where e.gym_id = new.gym_id) >= 500 then
      raise exception 'too_many_gym_exercises' using errcode = '23514';
    end if;
    new.created_at := now();
    new.archived_at := null;
  else
    if new.id <> old.id or new.gym_id <> old.gym_id then
      raise exception 'gym_exercise_immutable' using errcode = '22023';
    end if;
    new.created_at := old.created_at;
    -- Archiving is one way, and the time is the database's.
    if old.archived_at is not null then
      new.archived_at := old.archived_at;
    elsif new.archived_at is not null then
      new.archived_at := now();
    end if;
  end if;
  if (tg_op = 'INSERT' or new.section_id is distinct from old.section_id)
     and not exists (
       select 1 from public.gym_exercise_sections s
        where s.id = new.section_id and s.gym_id = new.gym_id
     ) then
    raise exception 'section_other_gym' using errcode = '22023';
  end if;
  new.updated_at := now();
  new.updated_by := (select private.current_person_id());
  return new;
end;
$$;

create trigger gym_exercises_guard
  before insert or update on public.gym_exercises
  for each row execute function private.gym_exercises_guard();

create function private.gym_exercise_placement_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    perform pg_advisory_xact_lock(hashtextextended('gym_exercise_placement:' || new.gym_id::text, 0));
    if (select count(*) from public.gym_exercise_placement p where p.gym_id = new.gym_id) >= 1000 then
      raise exception 'too_many_placements' using errcode = '23514';
    end if;
    new.created_at := now();
  else
    if new.gym_id <> old.gym_id or new.exercise_id <> old.exercise_id then
      raise exception 'placement_immutable' using errcode = '22023';
    end if;
    new.created_at := old.created_at;
  end if;
  if new.section_id is not null
     and (tg_op = 'INSERT' or new.section_id is distinct from old.section_id)
     and not exists (
       select 1 from public.gym_exercise_sections s
        where s.id = new.section_id and s.gym_id = new.gym_id
     ) then
    raise exception 'section_other_gym' using errcode = '22023';
  end if;
  new.updated_at := now();
  new.updated_by := (select private.current_person_id());
  return new;
end;
$$;

create trigger gym_exercise_placement_guard
  before insert or update on public.gym_exercise_placement
  for each row execute function private.gym_exercise_placement_guard();

revoke all on function private.gym_exercise_sections_guard() from public, anon, authenticated;
revoke all on function private.gym_exercises_guard() from public, anon, authenticated;
revoke all on function private.gym_exercise_placement_guard() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Grants and policies
-- ---------------------------------------------------------------------------
alter table public.gym_exercise_sections enable row level security;
alter table public.gym_exercises enable row level security;
alter table public.gym_exercise_placement enable row level security;
revoke all on table public.gym_exercise_sections from anon, authenticated;
revoke all on table public.gym_exercises from anon, authenticated;
revoke all on table public.gym_exercise_placement from anon, authenticated;

grant select, delete on table public.gym_exercise_sections to authenticated;
grant insert (gym_id, parent_id, name_ar, name_en, position)
  on table public.gym_exercise_sections to authenticated;
grant update (name_ar, name_en, position) on table public.gym_exercise_sections to authenticated;

-- No delete grant: a gym exercise is archived, its id is never reused.
grant select on table public.gym_exercises to authenticated;
grant insert (id, gym_id, section_id, name_ar, name_en, sets, reps, rest_seconds, step, unit, position)
  on table public.gym_exercises to authenticated;
grant update (section_id, name_ar, name_en, sets, reps, rest_seconds, step, unit, position, archived_at)
  on table public.gym_exercises to authenticated;

grant select, delete on table public.gym_exercise_placement to authenticated;
grant insert (gym_id, exercise_id, section_id, hidden)
  on table public.gym_exercise_placement to authenticated;
grant update (section_id, hidden) on table public.gym_exercise_placement to authenticated;

-- Reads: active members of the gym (any role; trainees may be anonymous users).
-- Ended or pending members, other gyms and anon read nothing.
create policy "members read their gym's exercise sections" on public.gym_exercise_sections
  for select to authenticated
  using ((select private.my_role_in(gym_id)) is not null);
create policy "staff add exercise sections" on public.gym_exercise_sections
  for insert to authenticated
  with check ((select private.can(gym_id, 'templates_exercises')));
create policy "staff change exercise sections" on public.gym_exercise_sections
  for update to authenticated
  using ((select private.can(gym_id, 'templates_exercises')))
  with check ((select private.can(gym_id, 'templates_exercises')));
create policy "staff remove exercise sections" on public.gym_exercise_sections
  for delete to authenticated
  using ((select private.can(gym_id, 'templates_exercises')));

create policy "members read their gym's own exercises" on public.gym_exercises
  for select to authenticated
  using ((select private.my_role_in(gym_id)) is not null);
create policy "staff add gym exercises" on public.gym_exercises
  for insert to authenticated
  with check ((select private.can(gym_id, 'templates_exercises')));
create policy "staff change gym exercises" on public.gym_exercises
  for update to authenticated
  using ((select private.can(gym_id, 'templates_exercises')))
  with check ((select private.can(gym_id, 'templates_exercises')));

create policy "members read their gym's exercise placement" on public.gym_exercise_placement
  for select to authenticated
  using ((select private.my_role_in(gym_id)) is not null);
create policy "staff add exercise placement" on public.gym_exercise_placement
  for insert to authenticated
  with check ((select private.can(gym_id, 'templates_exercises')));
create policy "staff change exercise placement" on public.gym_exercise_placement
  for update to authenticated
  using ((select private.can(gym_id, 'templates_exercises')))
  with check ((select private.can(gym_id, 'templates_exercises')));
create policy "staff remove exercise placement" on public.gym_exercise_placement
  for delete to authenticated
  using ((select private.can(gym_id, 'templates_exercises')));
