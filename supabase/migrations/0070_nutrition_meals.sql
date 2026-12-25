-- 0070: nutrition meals, meal templates and the week's result in the check-in
-- (docs/designs/nutrition.md, N2a). 0069 is another open change.
--
--   * A plan may carry meals with options (not own targets).
--   * save_nutrition_days takes the ticks; the server derives the day's answer.
--     An item without them (an N1 app) leaves stored ticks alone.
--   * nutrition_templates: a coach's saved plans, up to 50 per space.
--   * coach_checkins.nutrition: day counts of the 7 days before the check-in
--     day, set by submit_checkin, only with a share. The client can take it
--     back with stop_sharing_checkin; ending the share or erasing nutrition
--     removes it.
--
-- wipe_demo_data is unchanged: it keeps a demo space's owner-made plan
-- templates, so it keeps the nutrition templates too.

-- ---------------------------------------------------------------------------
-- 1. Validation (never raises)
-- ---------------------------------------------------------------------------
-- Trimmed plain text of 1..p_max characters; new lines only with p_lines.
create function private.nutrition_text_ok(p_val jsonb, p_max int, p_lines boolean)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_text text;
begin
  if p_val is null or jsonb_typeof(p_val) <> 'string' then return false; end if;
  v_text := p_val #>> '{}';
  return private.plain_text_ok(v_text, p_max)
     and v_text !~ '[\u2028\u2029]'
     and v_text !~ '^[\s\u00a0\ufeff]|[\s\u00a0\ufeff]$'
     and (p_lines or strpos(v_text, chr(10)) = 0);
end;
$$;

-- The id of a meal or an option.
create function private.nutrition_id_ok(p_val jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_typeof(p_val) = 'string' and p_val #>> '{}' ~ '^[a-z0-9]{1,16}$', false)
$$;

-- 1..8 meals {id, name, options}, each with 1..6 options
-- {id, name, foods?, protein_g, carbs_g, fat_g}: the three macros all or none.
create function private.nutrition_meals_ok(p_meals jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_meal jsonb;
  v_option jsonb;
  v_meal_ids text[] := '{}';
  v_option_ids text[];
  v_macros int;
begin
  -- Every type is checked before the value is used.
  if p_meals is null or jsonb_typeof(p_meals) <> 'array' then return false; end if;
  if jsonb_array_length(p_meals) not between 1 and 8 then return false; end if;
  for v_meal in select e from jsonb_array_elements(p_meals) e loop
    if jsonb_typeof(v_meal) <> 'object' then return false; end if;
    if exists (select 1 from jsonb_object_keys(v_meal) k where k not in ('id', 'name', 'options')) then
      return false;
    end if;
    if not private.nutrition_id_ok(v_meal -> 'id')
       or not private.nutrition_text_ok(v_meal -> 'name', 60, false) then
      return false;
    end if;
    if (v_meal ->> 'id') = any (v_meal_ids) then return false; end if;
    v_meal_ids := v_meal_ids || (v_meal ->> 'id');
    if jsonb_typeof(v_meal -> 'options') is distinct from 'array' then return false; end if;
    if jsonb_array_length(v_meal -> 'options') not between 1 and 6 then return false; end if;
    v_option_ids := '{}';
    for v_option in select e from jsonb_array_elements(v_meal -> 'options') e loop
      if jsonb_typeof(v_option) <> 'object' then return false; end if;
      if exists (select 1 from jsonb_object_keys(v_option) k
                  where k not in ('id', 'name', 'foods', 'protein_g', 'carbs_g', 'fat_g')) then
        return false;
      end if;
      if not private.nutrition_id_ok(v_option -> 'id')
         or not private.nutrition_text_ok(v_option -> 'name', 60, false) then
        return false;
      end if;
      if (v_option ->> 'id') = any (v_option_ids) then return false; end if;
      v_option_ids := v_option_ids || (v_option ->> 'id');
      if v_option ? 'foods' and not private.nutrition_text_ok(v_option -> 'foods', 300, true) then
        return false;
      end if;
      v_macros := (v_option ? 'protein_g')::int + (v_option ? 'carbs_g')::int
                + (v_option ? 'fat_g')::int;
      if v_macros = 3 then
        if not private.nutrition_int_ok(v_option -> 'protein_g', 0, 1000)
           or not private.nutrition_int_ok(v_option -> 'carbs_g', 0, 1000)
           or not private.nutrition_int_ok(v_option -> 'fat_g', 0, 400) then
          return false;
        end if;
      elsif v_macros <> 0 then
        return false;
      end if;
    end loop;
  end loop;
  return true;
end;
$$;

-- The ticks of one day: {"<meal id>": "<option id>"}, at most p_total entries.
create function private.nutrition_ticks_ok(p_meals jsonb, p_total jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_meals is null or jsonb_typeof(p_meals) <> 'object' then return false; end if;
  if not private.nutrition_int_ok(p_total, 1, 8) then return false; end if;
  if (select count(*) from jsonb_object_keys(p_meals)) > (p_total #>> '{}')::numeric then
    return false;
  end if;
  return not exists (
    select 1 from jsonb_each(p_meals) t
     where t.key !~ '^[a-z0-9]{1,16}$' or not private.nutrition_id_ok(t.value)
  );
end;
$$;

revoke all on function private.nutrition_text_ok(jsonb, int, boolean),
  private.nutrition_id_ok(jsonb), private.nutrition_meals_ok(jsonb),
  private.nutrition_ticks_ok(jsonb, jsonb) from public, anon, authenticated;

-- 0068 body + meals.
create or replace function private.nutrition_problem(p_body jsonb, p_own boolean)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_t jsonb;
  v_note text;
  v_kcal numeric;
begin
  if p_body is null or jsonb_typeof(p_body) <> 'object' then return 'not an object'; end if;
  if octet_length(p_body::text) > 65536 then return 'too large'; end if;
  if exists (select 1 from jsonb_object_keys(p_body) k
              where k <> 'targets' and (p_own or k not in ('note', 'meals'))) then
    return 'bad shape';
  end if;
  v_t := p_body -> 'targets';
  if v_t is null or jsonb_typeof(v_t) <> 'object' then return 'bad targets'; end if;
  if exists (select 1 from jsonb_object_keys(v_t) k
              where k not in ('protein_g', 'carbs_g', 'fat_g', 'water_ml')) then
    return 'bad targets';
  end if;
  if not private.nutrition_int_ok(v_t -> 'protein_g', 0, 1000) then return 'protein out of range'; end if;
  if not private.nutrition_int_ok(v_t -> 'carbs_g', 0, 1000) then return 'carbs out of range'; end if;
  if not private.nutrition_int_ok(v_t -> 'fat_g', 0, 400) then return 'fat out of range'; end if;
  if v_t ? 'water_ml' and not private.nutrition_int_ok(v_t -> 'water_ml', 0, 10000) then
    return 'water out of range';
  end if;
  v_kcal := 4 * (v_t ->> 'protein_g')::numeric + 4 * (v_t ->> 'carbs_g')::numeric
          + 9 * (v_t ->> 'fat_g')::numeric;
  if v_kcal < 1200 then return 'calories too low'; end if;
  if v_kcal > 6000 then return 'calories too high'; end if;
  if p_body ? 'note' then
    if jsonb_typeof(p_body -> 'note') <> 'string' then return 'bad note'; end if;
    v_note := p_body ->> 'note';
    if not private.plain_text_ok(v_note, 500)
       or v_note ~ '[\u2028\u2029]'
       or v_note ~ '^[\s\u00a0\ufeff]|[\s\u00a0\ufeff]$' then
      return 'bad note';
    end if;
  end if;
  if p_body ? 'meals' and not private.nutrition_meals_ok(p_body -> 'meals') then
    return 'bad meals';
  end if;
  return null;
end;
$$;
revoke all on function private.nutrition_problem(jsonb, boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. save_nutrition_days: 0068 body + meals and meals_total
--    Items may carry {meals: {"<meal id>": "<option id>"}, meals_total: 1..8},
--    both or neither, only with membership_id. Unless followed is
--    'not_followed', the answer comes from the ticks: all = followed, some =
--    partly, none = null. Ids aren't checked against the plan: it may have
--    changed since the tick.
-- ---------------------------------------------------------------------------
create or replace function public.save_nutrition_days(p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_today date := (now() at time zone 'utc')::date;
  v_item jsonb;
  v_day date;
  v_at timestamptz;
  v_member uuid;
  v_followed text;
  v_water int;
  v_version int;
  v_raw jsonb;
  v_meals jsonb;
  v_total int;
  v_ticked int;
  v_old public.nutrition_days;
  v_results jsonb := '[]'::jsonb;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 100 then
    raise exception 'invalid_nutrition_items' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 5));

  for v_item in select e from jsonb_array_elements(p_items) with ordinality as x (e, ord) order by ord loop
    if jsonb_typeof(v_item) <> 'object' then
      v_results := v_results || jsonb_build_object('result', 'refused', 'reason', 'invalid_day');
      continue;
    end if;
    -- An explicit null reads like a missing key. v_raw keeps the ticks as
    -- sent, so a null inside them is refused and not silently dropped.
    v_raw := v_item;
    v_item := jsonb_strip_nulls(v_item);
    v_day := private.nutrition_day(v_item -> 'day');
    v_at := private.body_ts(v_item -> 'updated_at');
    if v_day is null or v_at is null
       or exists (select 1 from jsonb_object_keys(v_item) k
                   where k not in ('day', 'updated_at', 'membership_id', 'followed', 'water_ml', 'plan_version',
                                   'meals', 'meals_total'))
       -- Ticks: both keys or neither, and only for a coach's day.
       or (v_item ? 'meals') <> (v_item ? 'meals_total')
       or (v_item ? 'meals' and (not v_item ? 'membership_id'
           or not private.nutrition_ticks_ok(v_raw -> 'meals', v_item -> 'meals_total')))
       or (v_item ? 'membership_id' and (jsonb_typeof(v_item -> 'membership_id') <> 'string'
           or v_item ->> 'membership_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'))
       or (v_item ? 'followed' and (jsonb_typeof(v_item -> 'followed') <> 'string'
           or v_item ->> 'followed' not in ('followed', 'partly', 'not_followed')))
       or (v_item ? 'water_ml' and not private.nutrition_int_ok(v_item -> 'water_ml', 0, 20000))
       or (v_item ? 'plan_version' and not private.nutrition_int_ok(v_item -> 'plan_version', 1, 2147483647)) then
      v_results := v_results || jsonb_build_object('result', 'refused', 'reason', 'invalid_day');
      continue;
    end if;
    if v_day not between v_today - 8 and v_today + 1 then
      v_results := v_results || jsonb_build_object('result', 'refused', 'reason', 'day_out_of_range');
      continue;
    end if;
    v_member := (v_item ->> 'membership_id')::uuid;
    if v_member is not null and not exists (
      select 1 from public.memberships m join public.gyms g on g.id = m.gym_id
       where m.id = v_member and m.person_id = v_person and m.role = 'trainee'
         and m.status in ('active', 'ended') and g.kind = 'coach'
    ) then
      v_results := v_results || jsonb_build_object('result', 'refused', 'reason', 'not_your_coach');
      continue;
    end if;

    v_followed := v_item ->> 'followed';
    v_water := (v_item ->> 'water_ml')::numeric::int;
    v_version := (v_item ->> 'plan_version')::numeric::int;
    v_meals := null;
    v_total := null;
    if v_item ? 'meals' then
      v_meals := v_raw -> 'meals';
      v_total := (v_item ->> 'meals_total')::numeric::int;
      -- "Not today" is the client's own choice; else the ticks say it.
      if v_followed is distinct from 'not_followed' then
        select count(*) into v_ticked from jsonb_object_keys(v_meals);
        v_followed := case when v_ticked = 0 then null
                           when v_ticked = v_total then 'followed'
                           else 'partly' end;
      end if;
    end if;
    -- A phone whose clock runs ahead must not block every later answer.
    v_at := least(v_at, now());

    select * into v_old from public.nutrition_days d
     where d.person_id = v_person and d.day = v_day and d.membership_id is not distinct from v_member;
    if not found then
      insert into public.nutrition_days
        (person_id, membership_id, day, followed, meals, meals_total, water_ml, plan_version, updated_at)
      values (v_person, v_member, v_day, v_followed, v_meals, v_total, v_water, v_version, v_at);
    elsif v_old.updated_at > v_at then
      v_results := v_results || jsonb_build_object('result', 'newer');
      continue;
    else
      -- An item without ticks (an older app) leaves the stored ones alone.
      if v_meals is null then
        v_meals := v_old.meals;
        v_total := v_old.meals_total;
      end if;
      if (v_old.followed, v_old.meals, v_old.meals_total, v_old.water_ml, v_old.plan_version, v_old.updated_at)
         is distinct from (v_followed, v_meals, v_total, v_water, v_version, v_at) then
        update public.nutrition_days
           set followed = v_followed, meals = v_meals, meals_total = v_total,
               water_ml = v_water, plan_version = v_version, updated_at = v_at
         where id = v_old.id;
      end if;
    end if;
    v_results := v_results || jsonb_build_object('result', 'stored');
  end loop;
  return jsonb_build_object('results', v_results);
end;
$$;
revoke all on function public.save_nutrition_days(jsonb) from public, anon;
grant execute on function public.save_nutrition_days(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Meal templates of a coaching space (functions write; the owner reads)
-- ---------------------------------------------------------------------------
create table public.nutrition_templates (
  id         uuid primary key default gen_random_uuid(),
  gym_id     uuid not null references public.gyms (id) on delete cascade,
  name       text not null check (char_length(name) between 1 and 60),
  body       jsonb not null check (jsonb_typeof(body) = 'object' and octet_length(body::text) <= 65536),
  version    int not null default 1 check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index nutrition_templates_gym on public.nutrition_templates (gym_id);

alter table public.nutrition_templates enable row level security;
revoke all on table public.nutrition_templates from anon, authenticated;
grant select on table public.nutrition_templates to authenticated;

create policy "coach reads own nutrition templates" on public.nutrition_templates
  for select to authenticated
  using ((select private.i_own_coach(gym_id)));

-- p_id null = new (base version 0 or null). The body is a plan body with meals.
-- Errors: forbidden (42501), invalid_nutrition (22023), template_changed,
-- too_many_templates (P0001).
create function public.save_nutrition_template(
  p_gym uuid, p_id uuid, p_base_version int, p_name text, p_body jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_t public.nutrition_templates;
  v_problem text;
begin
  if p_gym is null or not coalesce(private.i_own_coach(p_gym), false) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  -- One writer per space, so two saves can't both take the 50th place.
  perform pg_advisory_xact_lock(hashtextextended('nutrition_templates:' || p_gym::text, 0));
  if p_id is not null then
    select * into v_t from public.nutrition_templates where id = p_id and gym_id = p_gym for update;
    if not found then
      raise exception 'forbidden' using errcode = '42501';
    end if;
  end if;
  if not private.nutrition_text_ok(to_jsonb(p_name), 60, false) then
    raise exception 'invalid_nutrition: bad name' using errcode = '22023';
  end if;
  v_problem := private.nutrition_problem(p_body, false);
  if v_problem is null and not p_body ? 'meals' then
    v_problem := 'no meals';
  end if;
  if v_problem is not null then
    raise exception 'invalid_nutrition: %', v_problem using errcode = '22023';
  end if;
  if coalesce(p_base_version, 0) <> coalesce(v_t.version, 0) then
    raise exception 'template_changed' using errcode = 'P0001';
  end if;

  if p_id is null then
    if (select count(*) from public.nutrition_templates t where t.gym_id = p_gym) >= 50 then
      raise exception 'too_many_templates' using errcode = 'P0001';
    end if;
    insert into public.nutrition_templates (gym_id, name, body) values (p_gym, p_name, p_body)
    returning * into v_t;
  elsif (v_t.name, v_t.body) is distinct from (p_name, p_body) then
    update public.nutrition_templates
       set name = p_name, body = p_body, version = version + 1, updated_at = now()
     where id = p_id
    returning * into v_t;
  end if;
  return jsonb_build_object('id', v_t.id, 'version', v_t.version, 'updated_at', v_t.updated_at);
end;
$$;

create function public.delete_nutrition_template(p_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
begin
  select gym_id into v_gym from public.nutrition_templates where id = p_id;
  if v_gym is null or not coalesce(private.i_own_coach(v_gym), false) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  delete from public.nutrition_templates where id = p_id;
  return true;
end;
$$;

revoke all on function public.save_nutrition_template(uuid, uuid, int, text, jsonb),
  public.delete_nutrition_template(uuid) from public, anon;
grant execute on function public.save_nutrition_template(uuid, uuid, int, text, jsonb),
  public.delete_nutrition_template(uuid) to authenticated;

create function private.rt_nutrition_templates()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  begin
    perform public.realtime_signal('gym:' ||
      (case when tg_op = 'DELETE' then old.gym_id else new.gym_id end)::text, 'nutrition');
  exception when others then
    null;
  end;
  return null;
end;
$$;
revoke all on function private.rt_nutrition_templates() from public, anon, authenticated;

create trigger rt_nutrition_templates after insert or update or delete on public.nutrition_templates
  for each row execute function private.rt_nutrition_templates();

-- ---------------------------------------------------------------------------
-- 4. The week's result in the check-in
-- ---------------------------------------------------------------------------
-- Day counts only: no amounts, meals or water.
alter table public.coach_checkins
  add column nutrition jsonb
  check (nutrition is null or (jsonb_typeof(nutrition) = 'object' and pg_column_size(nutrition) <= 512));

-- Check-ins whose client took the result back: a re-send must not add it again.
-- Not the coach's business, so it is not a column of coach_checkins.
create table private.checkin_nutrition_removed (
  checkin_id uuid primary key references public.coach_checkins (id) on delete cascade
);
alter table private.checkin_nutrition_removed enable row level security;
revoke all on table private.checkin_nutrition_removed from public, anon, authenticated;

-- The 7 days before the check-in day p_due, from the share's first day on. Null
-- without a share, for an empty period, or with no plan and nothing answered.
-- A day with no answer (water only, or no row) is not logged.
create function private.checkin_nutrition(p_membership uuid, p_person uuid, p_due date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_from date;
  v_to date := p_due - 1;
  v_followed int;
  v_partly int;
  v_not int;
begin
  select greatest(s.since, p_due - 7) into v_from from public.nutrition_shares s
   where s.membership_id = p_membership and s.person_id = p_person;
  if v_from is null or v_to is null or v_from > v_to then
    return null;
  end if;
  select count(*) filter (where d.followed = 'followed'),
         count(*) filter (where d.followed = 'partly'),
         count(*) filter (where d.followed = 'not_followed')
    into v_followed, v_partly, v_not
    from public.nutrition_days d
   where d.person_id = p_person and d.membership_id = p_membership
     and d.day between v_from and v_to;
  if v_followed + v_partly + v_not = 0
     and not exists (select 1 from public.nutrition_plans p where p.membership_id = p_membership) then
    return null;
  end if;
  return jsonb_build_object('v', 1, 'from', v_from, 'to', v_to,
    'followed', v_followed, 'partly', v_partly, 'not_followed', v_not,
    'not_logged', v_to - v_from + 1 - v_followed - v_partly - v_not);
end;
$$;
revoke all on function private.checkin_nutrition(uuid, uuid, date) from public, anon, authenticated;

-- A share that ends (turned off, the coaching over) takes the counts already
-- sent with it: the coach then sees no day, not even as a number.
create function private.nutrition_share_ended()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.coach_checkins set nutrition = null
   where membership_id = old.membership_id and nutrition is not null;
  if found then
    begin
      perform public.realtime_signal('gym:' || m.gym_id::text, 'checkins')
         from public.memberships m where m.id = old.membership_id;
    exception when others then
      null;
    end;
  end if;
  return null;
end;
$$;
revoke all on function private.nutrition_share_ended() from public, anon, authenticated;

create trigger nutrition_share_ended after delete on public.nutrition_shares
  for each row execute function private.nutrition_share_ended();

-- 0058 body + nutrition. Same payload: older apps send nothing new.
create or replace function public.submit_checkin(p_membership uuid, p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_m public.memberships;
  v_w record;
  v_key text;
  v_mood int;
  v_energy int;
  v_sleep int;
  v_hunger int;
  v_adh int;
  v_notes text;
  v_entry uuid;
  v_entry_row public.body_entries;
  v_body jsonb;
  v_photos uuid[] := '{}';
  v_ph jsonb;
  v_item jsonb;
  v_id uuid;
  v_count smallint;
  v_nutrition jsonb;
begin
  if v_person is null or p_membership is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  -- The nutrition result is read under the same lock as save_nutrition_days
  -- and the erasing. Before the membership lock: a new day locks that row too.
  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 5));
  select * into v_m from public.memberships
   where id = p_membership and person_id = v_person and role = 'trainee' and status = 'active'
     and private.is_coach_gym(gym_id)
   for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;

  select * into v_w from private.checkin_week(v_m.id, now());
  if now() < v_w.opens then
    return jsonb_build_object('ok', false, 'error', 'closed', 'opens', v_w.opens);
  elsif now() > v_w.closes then
    return jsonb_build_object('ok', false, 'error', 'closed');
  end if;

  -- Shape: an object with known keys only.
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  for v_key in select jsonb_object_keys(p_payload) loop
    if v_key not in ('mood', 'energy', 'sleep', 'hunger', 'adherence', 'notes', 'entry_id', 'photo_ids') then
      return jsonb_build_object('ok', false, 'error', 'invalid');
    end if;
  end loop;

  begin
    v_mood := private.checkin_int(p_payload, 'mood', 1, 5, 1);
    v_energy := private.checkin_int(p_payload, 'energy', 1, 5, 1);
    v_sleep := private.checkin_int(p_payload, 'sleep', 1, 5, 1);
    v_hunger := private.checkin_int(p_payload, 'hunger', 1, 5, 1);
    v_adh := private.checkin_int(p_payload, 'adherence', 0, 100, 10);
  exception when sqlstate '22023' then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end;
  if v_mood is null then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;

  v_item := p_payload -> 'notes';
  if v_item is not null and jsonb_typeof(v_item) <> 'null' then
    if jsonb_typeof(v_item) <> 'string' then
      return jsonb_build_object('ok', false, 'error', 'invalid');
    end if;
    v_notes := regexp_replace(v_item #>> '{}', '^\s+|\s+$', '', 'g');
    if v_notes = '' then
      v_notes := null;
    elsif not private.checkin_text_ok(v_notes) then
      return jsonb_build_object('ok', false, 'error', 'invalid');
    end if;
  end if;

  v_item := p_payload -> 'entry_id';
  if v_item is not null and jsonb_typeof(v_item) <> 'null' then
    if jsonb_typeof(v_item) <> 'string'
       or (v_item #>> '{}') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      return jsonb_build_object('ok', false, 'error', 'invalid');
    end if;
    v_entry := (v_item #>> '{}')::uuid;
    select * into v_entry_row from public.body_entries e
     where e.id = v_entry and e.person_id = v_person and e.deleted_at is null
       and e.measured_at >= now() - interval '10 days';
    if not found then
      return jsonb_build_object('ok', false, 'error', 'invalid_entry');
    end if;
    v_body := jsonb_strip_nulls(jsonb_build_object(
      'v', 1,
      'measured_at', v_entry_row.measured_at,
      'weight_kg', v_entry_row.weight_kg,
      'body_fat_pct', v_entry_row.body_fat_pct,
      'muscle_kg', v_entry_row.muscle_kg,
      'waist_cm', v_entry_row.waist_cm,
      'chest_cm', v_entry_row.chest_cm,
      'hips_cm', v_entry_row.hips_cm,
      'arm_cm', v_entry_row.arm_cm,
      'thigh_cm', v_entry_row.thigh_cm,
      'neck_cm', v_entry_row.neck_cm,
      'body_water_kg', v_entry_row.body_water_kg,
      'visceral_fat', v_entry_row.visceral_fat,
      'bmr_kcal', v_entry_row.bmr_kcal,
      'inbody_score', v_entry_row.inbody_score,
      'kind', v_entry_row.kind));
  end if;

  v_ph := p_payload -> 'photo_ids';
  if v_ph is not null and jsonb_typeof(v_ph) <> 'null' then
    if jsonb_typeof(v_ph) <> 'array' then
      return jsonb_build_object('ok', false, 'error', 'invalid');
    end if;
    if jsonb_array_length(v_ph) > 3 then
      return jsonb_build_object('ok', false, 'error', 'invalid_photos');
    end if;
    for v_item in select * from jsonb_array_elements(v_ph) loop
      if jsonb_typeof(v_item) <> 'string'
         or (v_item #>> '{}') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        return jsonb_build_object('ok', false, 'error', 'invalid');
      end if;
      v_photos := v_photos || (v_item #>> '{}')::uuid;
    end loop;
    if (select count(distinct x) from unnest(v_photos) x) <> cardinality(v_photos)
       or (select count(*) from public.body_photos p
            where p.id = any (v_photos) and p.person_id = v_person and p.deleted_at is null)
          <> cardinality(v_photos) then
      return jsonb_build_object('ok', false, 'error', 'invalid_photos');
    end if;
  end if;

  select c.id, c.submit_count into v_id, v_count from public.coach_checkins c
   where c.membership_id = v_m.id and c.week_start = v_w.week_start for update;
  if found then
    if v_count >= 20 then
      return jsonb_build_object('ok', false, 'error', 'too_many');
    end if;
    -- Once taken back (stop_sharing_checkin) it stays away.
    if not exists (select 1 from private.checkin_nutrition_removed r where r.checkin_id = v_id) then
      v_nutrition := private.checkin_nutrition(v_m.id, v_person, v_w.due);
    end if;
    update public.coach_checkins
       set mood = v_mood, energy = v_energy, sleep = v_sleep, hunger = v_hunger,
           adherence = v_adh, notes = v_notes, entry_id = v_entry, body = v_body,
           photo_ids = v_photos, nutrition = v_nutrition, updated_at = now(),
           submit_count = v_count + 1
     where id = v_id;
  else
    insert into public.coach_checkins (
      gym_id, membership_id, person_id, week_start, submitted_at, updated_at,
      mood, energy, sleep, hunger, adherence, notes, entry_id, body, photo_ids, nutrition
    ) values (
      v_m.gym_id, v_m.id, v_person, v_w.week_start, now(), now(),
      v_mood, v_energy, v_sleep, v_hunger, v_adh, v_notes, v_entry, v_body, v_photos,
      private.checkin_nutrition(v_m.id, v_person, v_w.due)
    ) returning id into v_id;
  end if;
  perform public.realtime_signal('gym:' || v_m.gym_id::text, 'checkins');
  return jsonb_build_object('ok', true, 'id', v_id, 'week_start', v_w.week_start);
end;
$$;
-- 0058 body + p_what 'nutrition', which 'all' covers too.
create or replace function public.stop_sharing_checkin(p_checkin uuid, p_what text, p_photo uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_c public.coach_checkins;
begin
  if v_person is null or p_checkin is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into v_c from public.coach_checkins where id = p_checkin and person_id = v_person for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if p_what = 'body' then
    update public.coach_checkins set entry_id = null, body = null where id = v_c.id;
  elsif p_what = 'photo' and p_photo is not null then
    update public.coach_checkins set photo_ids = array_remove(photo_ids, p_photo) where id = v_c.id;
  elsif p_what = 'nutrition' then
    update public.coach_checkins set nutrition = null where id = v_c.id;
  elsif p_what = 'all' then
    update public.coach_checkins
       set entry_id = null, body = null, photo_ids = '{}', nutrition = null
     where id = v_c.id;
  else
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  if p_what in ('nutrition', 'all') then
    insert into private.checkin_nutrition_removed (checkin_id) values (v_c.id)
    on conflict do nothing;
  end if;
  perform public.realtime_signal('gym:' || v_c.gym_id::text, 'checkins');
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.submit_checkin(uuid, jsonb), public.stop_sharing_checkin(uuid, text, uuid)
  from public, anon;
grant execute on function public.submit_checkin(uuid, jsonb), public.stop_sharing_checkin(uuid, text, uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Erasing
-- ---------------------------------------------------------------------------
-- 0068 body + the check-in results.
create or replace function private.delete_nutrition_data(p_person uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(p_person::text, 5));
  -- Shares first: ending one locks its row, then the check-ins.
  delete from public.nutrition_shares where person_id = p_person;
  -- The counts a coach got in check-ins; the check-ins themselves stay.
  update public.coach_checkins set nutrition = null
   where person_id = p_person and nutrition is not null;
  delete from public.nutrition_days where person_id = p_person;
  delete from public.personal_nutrition where person_id = p_person;
end;
$$;
revoke all on function private.delete_nutrition_data(uuid) from public, anon, authenticated;

-- 0068 body; only the order of the two erasers differs.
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
  -- Nutrition first: its lock (5) is taken before any check-in row is locked,
  -- the same order as submit_checkin.
  perform private.delete_nutrition_data(v_person);
  v_body := private.delete_body_data(v_person);
  return jsonb_build_object('sessions_deleted', v_sessions, 'notes_deleted', v_notes,
    'body_deleted', (v_body ->> 'entries_deleted')::int);
end;
$$;
revoke all on function public.delete_my_backup() from public, anon;
grant execute on function public.delete_my_backup() to authenticated;
