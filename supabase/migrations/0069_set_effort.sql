-- 0069: effort per set, warm-up sets and a coach's effort target
-- (spec: docs/designs/set_effort.md).
--
-- A logged set gains two optional keys (missing = none, null refused):
--   "rir":    whole number, 0-5, the reps left after it (5 = 5 or more)
--   "warmup": only true; never together with "rir"
-- Neither goes on a cardio round. A plan exercise gains one:
--   "target_rir": whole number, 0-5; never for seconds or cardio
-- Only a manager writes "target_rir", exactly like "coach_note" (0066): a
-- client's save keeps the stored one; templates and ended memberships drop it.
--
-- A warm-up counts in no figure of the progress views: not in sets done or
-- logged, the top weight or a record, and an exercise with only warm-ups is
-- not done. Both views gain their count at the end ("warmup_sets"), and
-- member_exercise_progress the effort ("rir_at_top").
--
-- Backward compatible: every plan and set valid before stays valid, and the
-- functions and views keep their signatures (new view columns at the end). No
-- table, grant or policy changes. Tests: set_effort.test.sql.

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
      -- 'secs', 'meters' and 'dist' (0067) and 'target_rir' (0069) are
      -- optional; every other key is required, nothing else.
      if jsonb_typeof(v_ex) <> 'object'
         or (select array_agg(k order by k collate "C") from jsonb_object_keys(v_ex) k
             where k not in ('unit', 'top', 'coach_note', 'target_weight', 'secs', 'meters', 'dist', 'target_rir'))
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
      -- The coach's reps left after a set (0069): not for a hold or cardio.
      if v_ex ? 'target_rir'
         and (not private.plan_int_ok(v_ex -> 'target_rir', 0, 5)
              or coalesce(v_ex ->> 'unit', 'kg') in ('seconds', 'cardio')) then
        return 'target rir out of range';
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
    -- 'secs' and 'meters' (0067), 'rir' and 'warmup' (0069) are optional.
    if jsonb_typeof(v_set) <> 'object'
       or (select array_agg(k order by k collate "C") from jsonb_object_keys(v_set) k
           where k not in ('secs', 'meters', 'rir', 'warmup'))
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
    -- Reps left, or a warm-up; never both, and neither on a cardio round (0069).
    if v_set ?| array['rir', 'warmup']
       and ((v_set ? 'rir' and not private.plan_int_ok(v_set -> 'rir', 0, 5))
            or (v_set ? 'warmup' and v_set -> 'warmup' is distinct from 'true'::jsonb)
            or v_set ?& array['rir', 'warmup']
            or v_set ?| array['secs', 'meters']) then
      return 'bad effort';
    end if;
  end loop;
  return null;
end;
$$;

-- The body without the coach's fields (0066), now with the effort target.
create or replace function private.strip_coach_fields(p_body jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case
    when jsonb_typeof(p_body) = 'object' and jsonb_typeof(p_body -> 'days') = 'array' then
      jsonb_set(p_body, '{days}', (
        select coalesce(jsonb_agg(
          case
            when jsonb_typeof(d.value) = 'object' and jsonb_typeof(d.value -> 'exercises') = 'array' then
              jsonb_set(d.value, '{exercises}', (
                select coalesce(jsonb_agg(
                  case
                    when jsonb_typeof(e.value) = 'object' then e.value - 'coach_note' - 'target_weight' - 'target_rir'
                    else e.value
                  end order by e.ord
                ), '[]'::jsonb)
                from jsonb_array_elements(d.value -> 'exercises') with ordinality as e (value, ord)
              ))
            else d.value
          end order by d.ord
        ), '[]'::jsonb)
        from jsonb_array_elements(p_body -> 'days') with ordinality as d (value, ord)
      ))
    else p_body
  end
$$;

-- 0066's, plus the effort target: it stays on any unit that is counted in reps.
create or replace function private.keep_coach_fields(p_stored jsonb, p_sent jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  with sent as (select private.strip_coach_fields(p_sent) as body),
  stored as (
    select d.value ->> 'id' as day_id, e.value as ex
      from jsonb_array_elements(p_stored -> 'days') as d (value),
           jsonb_array_elements(d.value -> 'exercises') as e (value)
  )
  select case
    when p_stored is null then sent.body
    else jsonb_set(sent.body, '{days}', (
      select coalesce(jsonb_agg(
        jsonb_set(d.value, '{exercises}', (
          select coalesce(jsonb_agg(
            e.value || coalesce((
              select
                case when s.ex ? 'coach_note'
                  then jsonb_build_object('coach_note', s.ex -> 'coach_note') else '{}'::jsonb end
                || case when s.ex ? 'target_weight'
                     and coalesce(s.ex ->> 'unit', 'kg') = coalesce(e.value ->> 'unit', 'kg')
                  then jsonb_build_object('target_weight', s.ex -> 'target_weight') else '{}'::jsonb end
                || case when s.ex ? 'target_rir'
                     and coalesce(e.value ->> 'unit', 'kg') not in ('seconds', 'cardio')
                  then jsonb_build_object('target_rir', s.ex -> 'target_rir') else '{}'::jsonb end
                from stored s
               where s.day_id = d.value ->> 'id' and s.ex ->> 'id' = e.value ->> 'id'
            ), '{}'::jsonb) order by e.ord
          ), '[]'::jsonb)
          from jsonb_array_elements(d.value -> 'exercises') with ordinality as e (value, ord)
        )) order by d.ord
      ), '[]'::jsonb)
      from jsonb_array_elements(sent.body -> 'days') with ordinality as d (value, ord)
    ))
  end
  from sent
$$;

-- 0067's: cardio has no effort target either.
create or replace function private.keep_cardio(p_stored jsonb, p_sent jsonb)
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
              select (e.value - 'top' - 'target_weight' - 'target_rir')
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

-- 0012's, without warm-ups, plus their count.
create or replace view public.member_session_stats
with (security_invoker = true) as
select
  s.id as session_id,
  s.gym_id,
  s.membership_id,
  s.day_id,
  s.finished_at,
  private.gym_week_start(s.finished_at) as week_start,
  s.started_at,
  case when s.started_at is null then null
       else extract(epoch from s.finished_at - s.started_at)::int end as duration_seconds,
  a.sets_done,
  a.sets_logged,
  coalesce(cardinality(a.done_ids), 0) as exercises_done,
  pl.planned_sets,
  pl.planned_exercises,
  case when pl.planned_exercises is null then null
       else cardinality(pl.skipped_ids) end as skipped_exercises,
  pl.skipped_ids as skipped_exercise_ids,
  a.warmup_sets
from public.workout_sessions s
cross join lateral (
  select
    (count(*) filter (where (e.value ->> 'reps')::int > 0 and not e.value ? 'warmup'))::int as sets_done,
    (count(*) filter (where not e.value ? 'warmup'))::int as sets_logged,
    coalesce(array_agg(distinct e.value ->> 'exercise')
             filter (where (e.value ->> 'reps')::int > 0 and not e.value ? 'warmup'), '{}'::text[]) as done_ids,
    (count(*) filter (where (e.value ->> 'reps')::int > 0 and e.value ? 'warmup'))::int as warmup_sets
  from jsonb_array_elements(s.sets) e
) a
left join lateral (
  select
    sum((x.value ->> 'sets')::int)::int as planned_sets,
    count(*)::int as planned_exercises,
    coalesce(array_agg(x.value ->> 'id')
             filter (where not ((x.value ->> 'id') = any (a.done_ids))), '{}'::text[]) as skipped_ids
  from public.plans p
  cross join lateral jsonb_array_elements(p.body -> 'days') d
  cross join lateral jsonb_array_elements(d.value -> 'exercises') x
  where p.membership_id = s.membership_id and d.value ->> 'id' = s.day_id
  having count(*) > 0
) pl on true
where s.gym_id is not null and s.membership_id is not null;

-- 0067's, without warm-ups, plus their count and the effort.
create or replace view public.member_exercise_progress
with (security_invoker = true) as
with per as (
  select
    s.id as session_id,
    s.gym_id,
    s.membership_id,
    s.finished_at,
    e.value ->> 'exercise' as exercise_id,
    max((e.value ->> 'weight')::numeric)
      filter (where not e.value ? 'warmup') as top_weight,
    (array_agg((e.value ->> 'reps')::int
               order by (e.value ->> 'weight')::numeric desc, (e.value ->> 'reps')::int desc)
      filter (where not e.value ? 'warmup'))[1]
      as reps_at_top,
    (count(*) filter (where not e.value ? 'warmup'))::int as sets_done,
    -- The best round, as [secs, meters]: one row, so both come from it.
    (array_agg(array[(e.value ->> 'secs')::numeric::int, (e.value ->> 'meters')::numeric::int]
               order by (e.value ->> 'meters')::numeric desc nulls last,
                        case when e.value ? 'meters' then (e.value ->> 'secs')::numeric end asc nulls last,
                        (e.value ->> 'secs')::numeric desc nulls last)
       filter (where e.value ?| array['secs', 'meters'])) as best_rounds,
    bool_or(e.value ?| array['secs', 'meters']) as has_cardio,
    -- The fewest reps left at the heaviest weight; null when not answered there.
    (array_agg((e.value ->> 'rir')::numeric::int
               order by (e.value ->> 'weight')::numeric desc, (e.value ->> 'rir')::numeric asc nulls last)
      filter (where not e.value ? 'warmup'))[1] as rir_at_top,
    (count(*) filter (where e.value ? 'warmup'))::int as warmup_sets
  from public.workout_sessions s
  cross join lateral jsonb_array_elements(s.sets) e
  where s.gym_id is not null and s.membership_id is not null
    and (e.value ->> 'reps')::int > 0
  group by s.id, s.gym_id, s.membership_id, s.finished_at, e.value ->> 'exercise'
  -- Only warm-ups: the exercise was not done.
  having count(*) filter (where not e.value ? 'warmup') > 0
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
  is_cardio,
  rir_at_top,
  warmup_sets
from kind;
