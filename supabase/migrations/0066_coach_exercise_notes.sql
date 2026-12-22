-- 0066: a coach's note and target weight on a plan exercise
-- (spec: docs/designs/coach_exercise_notes.md).
--
-- Plan JSON gains two optional exercise keys (missing = none, null refused):
--   "coach_note":    text, 1-200 characters, trimmed, plain_text_ok (0060)
--   "target_weight": number in the exercise's unit; kg: above 0, up to 1000,
--                    at most 2 decimals; plate: whole, 1-1000; never for
--                    reps or seconds
-- Only a manager writes them: save_plan puts the stored values back into a
-- client's save. A membership that ends loses them, and templates never keep
-- them.
--
-- Backward compatible: every plan valid before stays valid, and save_plan and
-- the template trigger keep their signatures. No table, grant or policy
-- changes. Tests: coach_exercise_notes.test.sql.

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
      -- 'unit' (0016), 'top' (0024), 'coach_note' and 'target_weight' (0066)
      -- are optional; every other key is required, nothing else.
      if jsonb_typeof(v_ex) <> 'object'
         or (select array_agg(k order by k collate "C") from jsonb_object_keys(v_ex) k
             where k not in ('unit', 'top', 'coach_note', 'target_weight'))
            is distinct from array['id', 'name', 'reps', 'rest', 'sets', 'step', 'superset'] then
        return 'bad exercise';
      end if;
      if v_ex ? 'unit'
         and (jsonb_typeof(v_ex -> 'unit') <> 'string'
              or v_ex ->> 'unit' not in ('kg', 'plate', 'reps', 'seconds')) then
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

-- The body without the coach's fields. Order is kept. Whatever does not have
-- the shape of a plan comes back as it was (plan_problem refuses it, not this).
create function private.strip_coach_fields(p_body jsonb)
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
                    when jsonb_typeof(e.value) = 'object' then e.value - 'coach_note' - 'target_weight'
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

-- A client's body (already checked by plan_problem) with the coach's fields as
-- they are stored, matched by day id and exercise id. The target weight stays
-- only while the unit is the same.
create function private.keep_coach_fields(p_stored jsonb, p_sent jsonb)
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
      v_body := private.keep_coach_fields(v_plan.body, p_body);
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

-- A membership that ends (left, removed, the coach closed coaching, account
-- deletion) keeps neither field.
create function private.plans_end_coach_fields()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.plans
     set body = private.strip_coach_fields(body), version = version + 1,
         updated_by = null, updated_at = now()
   where membership_id = new.id
     and body is distinct from private.strip_coach_fields(body);
  return null;
end;
$$;

create trigger plans_end_coach_fields
  after update of status on public.memberships
  for each row when (new.status = 'ended' and old.status is distinct from new.status)
  execute function private.plans_end_coach_fields();

-- 0019's guard, plus the first statement.
create or replace function private.plan_templates_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid;
begin
  -- One client's note must never reach another client through a template (0066).
  new.body := private.strip_coach_fields(new.body);

  select m.id into v_actor
    from public.memberships m
   where m.gym_id = new.gym_id
     and m.person_id = private.current_person_id()
     and m.status = 'active';

  if tg_op = 'INSERT' then
    perform pg_advisory_xact_lock(hashtextextended('plan_templates:' || new.gym_id::text, 0));
    if (select count(*) from public.plan_templates t where t.gym_id = new.gym_id) >= 50 then
      raise exception 'too_many_templates_in_gym' using errcode = '23514';
    end if;
    new.version := 1;
    new.created_by := v_actor;
    new.created_at := now();
  else
    new.gym_id := old.gym_id;
    new.created_by := old.created_by;
    new.created_at := old.created_at;
    new.version := case when new.body is distinct from old.body then old.version + 1 else old.version end;
  end if;
  new.updated_by := v_actor;
  new.updated_at := now();
  return new;
end;
$$;

revoke all on function private.strip_coach_fields(jsonb), private.keep_coach_fields(jsonb, jsonb),
  private.plans_end_coach_fields() from public, anon, authenticated;
