-- 0067: cardio, a plan exercise measured by time and distance
-- (spec: docs/designs/cardio_logging.md).
--
-- Plan JSON gains the unit "cardio" and three optional exercise keys that only
-- a cardio exercise may have (missing = none, null refused):
--   "secs":   whole number, 1-36000 (target time)
--   "meters": whole number, 1-300000 (target distance)
--   "dist":   "m", distances are written in metres (missing = km)
-- A cardio exercise has secs, meters or both, reps 1, no top, no target
-- weight. A logged set may carry "secs" and "meters" (same limits); with either
-- its weight is 0 and its reps 1. An app that doesn't know cardio drops the
-- unit and the keys on a save, so both save functions put them back.
--
-- Backward compatible: every plan and set valid before stays valid, and the
-- functions and the view keep their signatures (the view gains three columns at
-- the end). No table, grant or policy changes. Tests: cardio.test.sql.

create or replace function private.plan_problem(p_body jsonb)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_day jsonb;
  v_ex jsonb;
  v_day_ids text[] := '{}';
  v_ex_ids text[];
  v_id text;
  v_note text;
  v_unit text;
  v_weight numeric;
  c_id_re constant text := '^[A-Za-z0-9_-]{1,64}$';
begin
  if p_body is null or jsonb_typeof(p_body) <> 'object' then return 'not an object'; end if;
  if octet_length(p_body::text) > 65536 then return 'too large'; end if;
  if (select count(*) from jsonb_object_keys(p_body)) <> 1
     or jsonb_typeof(p_body -> 'days') <> 'array' then
    return 'bad shape';
  end if;
  if jsonb_array_length(p_body -> 'days') not between 1 and 14 then return 'bad day count'; end if;

  for v_day in select value from jsonb_array_elements(p_body -> 'days') loop
    if jsonb_typeof(v_day) <> 'object'
       or (select array_agg(k order by k collate "C") from jsonb_object_keys(v_day) k)
          is distinct from array['exercises', 'id', 'name'] then
      return 'bad day';
    end if;
    if jsonb_typeof(v_day -> 'id') <> 'string' then return 'bad day id'; end if;
    v_id := v_day ->> 'id';
    if v_id !~ c_id_re or v_id = any (v_day_ids) then return 'bad day id'; end if;
    v_day_ids := v_day_ids || v_id;
    if not private.plan_name_ok(v_day -> 'name') then return 'bad day name'; end if;
    if jsonb_typeof(v_day -> 'exercises') <> 'array' then return 'bad day'; end if;
    if jsonb_array_length(v_day -> 'exercises') > 30 then return 'too many exercises'; end if;

    v_ex_ids := '{}';
    for v_ex in select value from jsonb_array_elements(v_day -> 'exercises') loop
      -- 'unit' (0016), 'top' (0024), 'coach_note' and 'target_weight' (0066),
      -- 'secs', 'meters' and 'dist' (0067) are optional; every other key is
      -- required, nothing else.
      if jsonb_typeof(v_ex) <> 'object'
         or (select array_agg(k order by k collate "C") from jsonb_object_keys(v_ex) k
             where k not in ('unit', 'top', 'coach_note', 'target_weight', 'secs', 'meters', 'dist'))
            is distinct from array['id', 'name', 'reps', 'rest', 'sets', 'step', 'superset'] then
        return 'bad exercise';
      end if;
      if v_ex ? 'unit'
         and (jsonb_typeof(v_ex -> 'unit') <> 'string'
              or v_ex ->> 'unit' not in ('kg', 'plate', 'reps', 'seconds', 'cardio')) then
        return 'bad unit';
      end if;
      -- The coach's note (0066): plain text, trimmed.
      if v_ex ? 'coach_note' then
        if jsonb_typeof(v_ex -> 'coach_note') <> 'string' then return 'bad coach note'; end if;
        v_note := v_ex ->> 'coach_note';
        -- U+2028 and U+2029 are named: whether [[:cntrl:]] has them depends on
        -- the database's locale.
        if not private.plain_text_ok(v_note, 200)
           or v_note ~ '[\u2028\u2029]'
           or v_note ~ '^[\s\u00a0\ufeff]|[\s\u00a0\ufeff]$' then
          return 'bad coach note';
        end if;
      end if;
      -- The coach's target weight (0066), in the exercise's own unit. The type
      -- is checked first, so the cast never runs on anything else.
      if v_ex ? 'target_weight' then
        if jsonb_typeof(v_ex -> 'target_weight') <> 'number' then return 'target weight out of range'; end if;
        v_weight := (v_ex ->> 'target_weight')::numeric;
        v_unit := coalesce(v_ex ->> 'unit', 'kg');
        if not ((v_unit = 'kg' and v_weight > 0 and v_weight <= 1000 and v_weight = round(v_weight, 2))
                or (v_unit = 'plate' and v_weight between 1 and 1000 and v_weight = trunc(v_weight))) then
          return 'target weight out of range';
        end if;
      end if;
      if jsonb_typeof(v_ex -> 'id') <> 'string' then return 'bad exercise id'; end if;
      v_id := v_ex ->> 'id';
      if v_id !~ c_id_re or v_id = any (v_ex_ids) then return 'bad exercise id'; end if;
      v_ex_ids := v_ex_ids || v_id;
      if not private.plan_name_ok(v_ex -> 'name') then return 'bad exercise name'; end if;
      if not private.plan_int_ok(v_ex -> 'sets', 1, 10) then return 'sets out of range'; end if;
      if not private.plan_int_ok(v_ex -> 'reps', 1, 100) then return 'reps out of range'; end if;
      -- Cardio (0067): a time, a distance or both, and always 1 rep. The keys
      -- belong to it alone. Checked before 'top', which it never has.
      if coalesce(v_ex ->> 'unit', 'kg') = 'cardio' then
        if v_ex ? 'top'
           or (v_ex ->> 'reps')::numeric <> 1
           or not (v_ex ? 'secs' or v_ex ? 'meters')
           or (v_ex ? 'secs' and not private.plan_int_ok(v_ex -> 'secs', 1, 36000))
           or (v_ex ? 'meters' and not private.plan_int_ok(v_ex -> 'meters', 1, 300000))
           or (v_ex ? 'dist' and v_ex -> 'dist' is distinct from '"m"'::jsonb) then
          return 'bad cardio target';
        end if;
      elsif v_ex ?| array['secs', 'meters', 'dist'] then
        return 'bad cardio target';
      end if;
      -- A rep range (0024): 'reps' is its bottom, 'top' its top (reps..100).
      -- Checked after 'reps', so 'reps' is a valid integer here.
      if v_ex ? 'top'
         and not private.plan_int_ok(v_ex -> 'top', (v_ex ->> 'reps')::numeric::int, 100) then
        return 'top out of range';
      end if;
      if not private.plan_int_ok(v_ex -> 'rest', 0, 600) then return 'rest out of range'; end if;
      if jsonb_typeof(v_ex -> 'step') <> 'number'
         or (v_ex ->> 'step')::numeric <= 0 or (v_ex ->> 'step')::numeric > 50 then
        return 'step out of range';
      end if;
      if jsonb_typeof(v_ex -> 'superset') <> 'boolean' then return 'bad superset'; end if;
    end loop;
  end loop;
  return null;
end;
$$;

create or replace function private.sets_problem(p_sets jsonb)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_set jsonb;
begin
  if p_sets is null or jsonb_typeof(p_sets) <> 'array' then return 'sets is not a list'; end if;
  if jsonb_array_length(p_sets) > 500 then return 'too many sets'; end if;
  if octet_length(p_sets::text) > 65536 then return 'sets too large'; end if;
  for v_set in select value from jsonb_array_elements(p_sets) loop
    -- 'secs' and 'meters' (0067) are optional.
    if jsonb_typeof(v_set) <> 'object'
       or (select array_agg(k order by k collate "C") from jsonb_object_keys(v_set) k
           where k not in ('secs', 'meters'))
          is distinct from array['exercise', 'reps', 'weight'] then
      return 'bad set';
    end if;
    if jsonb_typeof(v_set -> 'exercise') <> 'string'
       or (v_set ->> 'exercise') !~ '^[A-Za-z0-9_-]{1,64}$' then
      return 'bad exercise id';
    end if;
    if jsonb_typeof(v_set -> 'weight') <> 'number'
       or (v_set ->> 'weight')::numeric < 0 or (v_set ->> 'weight')::numeric > 1000 then
      return 'weight out of range';
    end if;
    if not private.plan_int_ok(v_set -> 'reps', 0, 1000) then return 'reps out of range'; end if;
    -- A cardio result (0067). Weight 0 and 1 rep, so that readers that don't
    -- know it count no volume and no weight record. Both were checked above.
    if v_set ?| array['secs', 'meters']
       and ((v_set ? 'secs' and not private.plan_int_ok(v_set -> 'secs', 1, 36000))
            or (v_set ? 'meters' and not private.plan_int_ok(v_set -> 'meters', 1, 300000))
            or (v_set ->> 'weight')::numeric <> 0
            or (v_set ->> 'reps')::numeric <> 1) then
      return 'bad cardio result';
    end if;
  end loop;
  return null;
end;
$$;

-- An app that doesn't know cardio sends such an exercise without its unit and
-- keys. An exercise never changes kind, so only such an app can: the stored
-- target is put back, matched by day id and exercise id. Order is kept.
create function private.keep_cardio(p_stored jsonb, p_sent jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  with stored as (
    select d.value ->> 'id' as day_id, e.value as ex
      from jsonb_array_elements(p_stored -> 'days') as d (value),
           jsonb_array_elements(d.value -> 'exercises') as e (value)
     where e.value ->> 'unit' = 'cardio'
  )
  select case
    when p_stored is null then p_sent
    else jsonb_set(p_sent, '{days}', (
      select coalesce(jsonb_agg(
        jsonb_set(d.value, '{exercises}', (
          select coalesce(jsonb_agg(
            coalesce((
              select (e.value - 'top' - 'target_weight')
                || (select jsonb_object_agg(k.key, k.value) from jsonb_each(s.ex) as k
                     where k.key in ('unit', 'reps', 'secs', 'meters', 'dist'))
                from stored s
               where coalesce(e.value ->> 'unit', 'kg') <> 'cardio'
                 and s.day_id = d.value ->> 'id' and s.ex ->> 'id' = e.value ->> 'id'
            ), e.value) order by e.ord
          ), '[]'::jsonb)
          from jsonb_array_elements(d.value -> 'exercises') with ordinality as e (value, ord)
        )) order by d.ord
      ), '[]'::jsonb)
      from jsonb_array_elements(p_sent -> 'days') with ordinality as d (value, ord)
    ))
  end
$$;

revoke all on function private.keep_cardio(jsonb, jsonb) from public, anon, authenticated;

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
  -- What is stored: the sent body after the coach's fields are dealt with.
  v_body jsonb;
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
    if v_plan.id is null then
      v_body := private.strip_coach_fields(p_body);
      if not v_m.can_build_own_plan or coalesce(p_base_version, 0) <> 0 then
        raise exception 'forbidden' using errcode = '42501';
      end if;
    else
      if p_base_version is distinct from v_plan.version then
        raise exception 'plan_changed' using errcode = 'P0001';
      end if;
      -- A client never writes the coach's fields: what is stored stays. An
      -- older app that doesn't know them doesn't lose them either.
      -- Nor does one that doesn't know cardio lose a target (0067).
      v_body := private.keep_cardio(v_plan.body, private.keep_coach_fields(v_plan.body, p_body));
      -- The merged body can have grown past the size limit.
      v_problem := private.plan_problem(v_body);
      if v_problem is not null then
        raise exception 'invalid_plan: %', v_problem using errcode = '22023';
      end if;
      if v_plan.body = v_body then
        return jsonb_build_object(
          'version', v_plan.version, 'updated_by', v_plan.updated_by, 'updated_at', v_plan.updated_at
        );
      end if;
      if private.plan_structure(v_plan.body) is distinct from private.plan_structure(v_body) then
        if not v_m.can_edit_plan then
          raise exception 'forbidden' using errcode = '42501';
        end if;
      elsif not v_m.can_edit_targets then
        raise exception 'forbidden' using errcode = '42501';
      end if;
    end if;
    v_actor := v_m;
  else
    -- A save already on its way when the membership ended must not bring the
    -- coach's fields back.
    v_body := case when v_m.status = 'ended' then private.strip_coach_fields(p_body) else p_body end;
    if v_plan.id is not null then
      -- A manager on an old app keeps the cardio targets too (0067).
      v_body := private.keep_cardio(v_plan.body, v_body);
      v_problem := private.plan_problem(v_body);
      if v_problem is not null then
        raise exception 'invalid_plan: %', v_problem using errcode = '22023';
      end if;
    end if;
    -- The manager's own membership in this gym stamps updated_by.
    select * into v_actor
      from public.memberships
     where gym_id = v_m.gym_id and person_id = v_person and status = 'active';
  end if;

  if v_plan.id is null then
    insert into public.plans (membership_id, body, version, updated_by)
    values (v_m.id, v_body, 1, v_actor.id)
    on conflict (membership_id) do nothing
    returning * into v_plan;
    if v_plan.id is null then
      raise exception 'plan_changed' using errcode = 'P0001';
    end if;
  else
    v_new_version := v_plan.version + 1;
    update public.plans
       set body = v_body, version = v_new_version,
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

create or replace function public.save_personal_plan(p_base_version int, p_body jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_problem text;
  v_plan public.personal_plans;
  v_body jsonb;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_base_version is null or p_base_version < 0 then
    raise exception 'invalid_plan: bad version' using errcode = '22023';
  end if;
  v_problem := private.plan_problem(p_body);
  if v_problem is not null then
    raise exception 'invalid_plan: %', v_problem using errcode = '22023';
  end if;

  -- One writer at a time per person, so two phones cannot both win.
  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 2));
  select * into v_plan from public.personal_plans where person_id = v_person for update;

  if not found then
    if p_base_version <> 0 then
      raise exception 'plan_changed' using errcode = 'P0001';
    end if;
    insert into public.personal_plans (person_id, body, version)
    values (v_person, p_body, 1)
    returning * into v_plan;
  else
    if p_base_version <> v_plan.version then
      raise exception 'plan_changed' using errcode = 'P0001';
    end if;
    -- An app that doesn't know cardio keeps the targets (0067).
    v_body := private.keep_cardio(v_plan.body, p_body);
    v_problem := private.plan_problem(v_body);
    if v_problem is not null then
      raise exception 'invalid_plan: %', v_problem using errcode = '22023';
    end if;
    if v_plan.body is distinct from v_body then
      update public.personal_plans
         set body = v_body, version = version + 1, updated_at = now()
       where id = v_plan.id
       returning * into v_plan;
    end if;
  end if;
  return jsonb_build_object('version', v_plan.version, 'updated_at', v_plan.updated_at);
end;
$$;

-- The same view as 0012 with three columns at the end. cardio_secs and
-- cardio_meters are the workout's best round: the longest distance, then the
-- shorter time (timed before untimed), else the longest time. is_cardio is true
-- once any set of that member and exercise is cardio; such an exercise has no
-- weight record, so a set an old app logged with a weight makes none.
create or replace view public.member_exercise_progress
with (security_invoker = true) as
with per as (
  select
    s.id as session_id,
    s.gym_id,
    s.membership_id,
    s.finished_at,
    e.value ->> 'exercise' as exercise_id,
    max((e.value ->> 'weight')::numeric) as top_weight,
    (array_agg((e.value ->> 'reps')::int
               order by (e.value ->> 'weight')::numeric desc, (e.value ->> 'reps')::int desc))[1]
      as reps_at_top,
    count(*)::int as sets_done,
    -- The best round, as [secs, meters]: one row, so both come from it.
    (array_agg(array[(e.value ->> 'secs')::numeric::int, (e.value ->> 'meters')::numeric::int]
               order by (e.value ->> 'meters')::numeric desc nulls last,
                        case when e.value ? 'meters' then (e.value ->> 'secs')::numeric end asc nulls last,
                        (e.value ->> 'secs')::numeric desc nulls last)
       filter (where e.value ?| array['secs', 'meters'])) as best_rounds,
    bool_or(e.value ?| array['secs', 'meters']) as has_cardio
  from public.workout_sessions s
  cross join lateral jsonb_array_elements(s.sets) e
  where s.gym_id is not null and s.membership_id is not null
    and (e.value ->> 'reps')::int > 0
  group by s.id, s.gym_id, s.membership_id, s.finished_at, e.value ->> 'exercise'
), kind as (
  select per.*, bool_or(has_cardio) over (partition by membership_id, exercise_id) as is_cardio
  from per
)
select
  session_id,
  gym_id,
  membership_id,
  finished_at,
  exercise_id,
  top_weight,
  reps_at_top,
  sets_done,
  not is_cardio and coalesce(
    top_weight > max(top_weight) over (
      partition by membership_id, exercise_id
      order by finished_at, session_id
      rows between unbounded preceding and 1 preceding),
    false) as is_record,
  best_rounds[1][1] as cardio_secs,
  best_rounds[1][2] as cardio_meters,
  is_cardio
from kind;
