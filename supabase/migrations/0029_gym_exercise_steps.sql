-- Gym-written exercise steps (docs/designs/gym_exercise_steps.md).
--
-- A gym's owner or a captain with `templates_exercises` (0028) writes the
-- how-to steps of an exercise, 1-8 of them, in Arabic, English or both; the
-- gym's active members read them and the app shows them in place of its
-- built-in steps. Captains manage them in the web dashboard.
--
-- Backward compatible: a new table, a trigger and a function. Nothing that
-- exists changes, so the published app keeps working when this deploys.
--
-- Rules (same as 0015 and 0017):
--   * RLS on; anon and authenticated lose the default grants, then get back
--     only the columns they need.
--   * Authorization is by gym_id only (private.can / private.my_role_in).
--     exercise_id is never used to decide who may read or write.
--   * The limits live here, not only in the dashboard: positions 1-8 and
--     unique per exercise (= at most 8 steps), each text at most 300
--     characters, trimmed, no control characters, at most 4000 rows per gym.
--   * A save is delete + insert (no update grant), done by one RPC.

-- ---------------------------------------------------------------------------
-- gym_exercise_steps
-- ---------------------------------------------------------------------------
create table public.gym_exercise_steps (
  gym_id uuid not null references public.gyms (id) on delete cascade,
  -- Same ids as gym_exercise_images (a library id or a plan editor id).
  exercise_id text not null
    constraint gym_exercise_steps_exercise_id_format check (
      char_length(exercise_id) <= 64
      and exercise_id ~ '^(?:[a-z][a-z0-9_]*|ex-[a-z0-9]{1,20}(?:-[0-9]{1,4})?)$'
    ),
  -- 1-based order. With the primary key this also caps an exercise at 8 steps.
  position smallint not null
    constraint gym_exercise_steps_position_range check (position between 1 and 8),
  -- A step is written in Arabic, English or both; '' = not written.
  text_ar text not null default ''
    constraint gym_exercise_steps_text_ar_rules check (
      char_length(text_ar) <= 300 and text_ar = btrim(text_ar) and text_ar !~ '[[:cntrl:]]'
    ),
  text_en text not null default ''
    constraint gym_exercise_steps_text_en_rules check (
      char_length(text_en) <= 300 and text_en = btrim(text_en) and text_en !~ '[[:cntrl:]]'
    ),
  constraint gym_exercise_steps_one_language check (text_ar <> '' or text_en <> ''),
  -- Who changed it last: set by the trigger, never by the client.
  updated_by uuid references public.people (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (gym_id, exercise_id, position)
);

-- The primary key already indexes (gym_id, …), which the policies filter on.
-- This one keeps the foreign-key action (a person deleted) from scanning the table.
create index gym_exercise_steps_updated_by_idx on public.gym_exercise_steps (updated_by)
  where updated_by is not null;

comment on table public.gym_exercise_steps is
  'Steps a gym wrote for an exercise (max 8, ordered, Arabic and/or English, max 300 characters each). Read: the gym''s active members. Write: owner/captain with templates_exercises.';

-- Stamps updated_by / updated_at and keeps a gym under 4000 rows (500
-- exercises x 8). The advisory lock makes the count exact under concurrent
-- inserts for the same gym. Security definer so the count is one index scan,
-- not a policy check per row; it only reads the row count of new.gym_id, and
-- the insert policy still decides whether the caller may add the row.
create function private.gym_exercise_steps_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    perform pg_advisory_xact_lock(hashtextextended('gym_exercise_steps:' || new.gym_id::text, 0));
    if (select count(*) from public.gym_exercise_steps g where g.gym_id = new.gym_id) >= 4000 then
      raise exception 'too_many_steps_in_gym' using errcode = '23514';
    end if;
    new.created_at := now();
  else
    new.created_at := old.created_at;
  end if;
  new.updated_at := now();
  new.updated_by := (select private.current_person_id());
  return new;
end;
$$;

create trigger gym_exercise_steps_guard
  before insert or update on public.gym_exercise_steps
  for each row execute function private.gym_exercise_steps_guard();

revoke all on function private.gym_exercise_steps_guard() from public, anon, authenticated;

alter table public.gym_exercise_steps enable row level security;
revoke all on table public.gym_exercise_steps from anon, authenticated;
grant select, delete on table public.gym_exercise_steps to authenticated;
grant insert (gym_id, exercise_id, position, text_ar, text_en)
  on table public.gym_exercise_steps to authenticated;
-- No update grant: another text = delete + insert (set_gym_exercise_steps).

-- Active members of the gym (any role; trainees may be anonymous users).
-- Ended or pending members, other gyms and anon read nothing.
create policy "members read their gym's exercise steps" on public.gym_exercise_steps
  for select to authenticated
  using ((select private.my_role_in(gym_id)) is not null);

create policy "staff add exercise steps" on public.gym_exercise_steps
  for insert to authenticated
  with check ((select private.can(gym_id, 'templates_exercises')));

create policy "staff remove exercise steps" on public.gym_exercise_steps
  for delete to authenticated
  using ((select private.can(gym_id, 'templates_exercises')));

-- ---------------------------------------------------------------------------
-- Replace an exercise's steps in one transaction (the dashboard's "save").
-- Security invoker: the policies above still decide; this only makes the
-- delete + insert atomic, so readers never see half a list. p_steps is a JSON
-- array of {"ar": text, "en": text}; the table checks refuse untrimmed, too
-- long, control-character and both-empty texts. [] removes the gym's steps.
-- ---------------------------------------------------------------------------
create function public.set_gym_exercise_steps(
  p_gym_id uuid,
  p_exercise_id text,
  p_steps jsonb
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
  if p_exercise_id is null or p_steps is null or jsonb_typeof(p_steps) <> 'array' then
    raise exception 'invalid_list' using errcode = '22023';
  end if;
  if jsonb_array_length(p_steps) > 8 then
    raise exception 'too_many_steps' using errcode = '23514';
  end if;
  if exists (
    select 1
      from jsonb_array_elements(p_steps) as e (step)
     where jsonb_typeof(e.step) <> 'object'
        or jsonb_typeof(coalesce(e.step -> 'ar', '""'::jsonb)) <> 'string'
        or jsonb_typeof(coalesce(e.step -> 'en', '""'::jsonb)) <> 'string'
  ) then
    raise exception 'invalid_list' using errcode = '22023';
  end if;

  delete from public.gym_exercise_steps
   where gym_id = p_gym_id and exercise_id = p_exercise_id;

  insert into public.gym_exercise_steps (gym_id, exercise_id, position, text_ar, text_en)
  select p_gym_id, p_exercise_id, t.ord::smallint,
         coalesce(t.step ->> 'ar', ''), coalesce(t.step ->> 'en', '')
    from jsonb_array_elements(p_steps) with ordinality as t (step, ord);
end;
$$;

revoke all on function public.set_gym_exercise_steps(uuid, text, jsonb) from public, anon;
grant execute on function public.set_gym_exercise_steps(uuid, text, jsonb) to authenticated;
