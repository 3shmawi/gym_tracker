-- 0068: nutrition targets, daily answers and sharing (docs/designs/nutrition.md, N1a).
--
--   * nutrition_plans: the coach's daily targets and note for one client.
--   * personal_nutrition: one person's own targets (training alone).
--   * nutrition_days: one answer per person, source (a coaching membership, or
--     null = own targets) and calendar day. They belong to the person.
--   * nutrition_shares: the client's yes. No row = the coach sees no day.
--
-- RLS on, select only: every write is a security definer function. Real-time
-- kind `nutrition`. delete_my_backup, wipe_demo_data and reset_review_account
-- are re-created from their newest bodies with nutrition added.
--
-- Meals (N2a) are refused by the functions here. The day table already has
-- their columns, and save_nutrition_days never touches them, so an N1 app
-- can't wipe a tick made by a newer one.
--
-- Docs read 2026-12-25: PostgreSQL 16 CREATE POLICY and partial unique indexes
-- (ON CONFLICT needs the index's WHERE clause).

-- ---------------------------------------------------------------------------
-- 1. Validation (never raises)
-- ---------------------------------------------------------------------------
create function private.nutrition_int_ok(p_val jsonb, p_min int, p_max int)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_n numeric;
begin
  -- The type first, so the cast never runs on anything else.
  if p_val is null or jsonb_typeof(p_val) <> 'number' then
    return false;
  end if;
  v_n := (p_val #>> '{}')::numeric;
  return v_n = trunc(v_n) and v_n between p_min and p_max;
end;
$$;

-- Null when the body is fine, else a short reason. {"targets": {protein_g,
-- carbs_g, fat_g, water_ml?}, "note"?}; own targets have no note.
-- Calories are never stored: 4 x protein + 4 x carbs + 9 x fat, 1,200-6,000.
create function private.nutrition_problem(p_body jsonb, p_own boolean)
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
              where k <> 'targets' and (p_own or k <> 'note')) then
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
  return null;
end;
$$;

-- A real calendar date 'YYYY-MM-DD', or null.
create function private.nutrition_day(p_val jsonb)
returns date
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_text text;
begin
  if p_val is null or jsonb_typeof(p_val) <> 'string' then return null; end if;
  v_text := p_val #>> '{}';
  if v_text !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then return null; end if;
  return make_date(substr(v_text, 1, 4)::int, substr(v_text, 6, 2)::int, substr(v_text, 9, 2)::int);
exception when others then
  return null;
end;
$$;

revoke all on function private.nutrition_int_ok(jsonb, int, int),
  private.nutrition_problem(jsonb, boolean), private.nutrition_day(jsonb)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Tables
-- ---------------------------------------------------------------------------
create table public.nutrition_plans (
  membership_id uuid primary key references public.memberships (id) on delete cascade,
  body          jsonb not null check (jsonb_typeof(body) = 'object' and octet_length(body::text) <= 65536),
  version       int not null default 1 check (version > 0),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

create table public.personal_nutrition (
  person_id  uuid primary key references public.people (id) on delete cascade,
  body       jsonb not null check (jsonb_typeof(body) = 'object' and octet_length(body::text) <= 65536),
  version    int not null default 1 check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create sequence private.nutrition_seq;

-- An empty row (no answer, no water) is "not logged", never "not followed".
create table public.nutrition_days (
  id            uuid primary key default gen_random_uuid(),
  person_id     uuid not null references public.people (id) on delete cascade,
  -- Null = own targets. Cascade, not set null: a null would turn the day into
  -- an own-targets day. Leaving a coach only ends the membership, it stays.
  membership_id uuid references public.memberships (id) on delete cascade,
  day           date not null,
  followed      text check (followed in ('followed', 'partly', 'not_followed')),
  -- N2: {"<meal id>": "<option id>"} of the ticked meals.
  meals         jsonb check (jsonb_typeof(meals) = 'object' and octet_length(meals::text) <= 2048),
  meals_total   int check (meals_total between 1 and 8),
  water_ml      int check (water_ml between 0 and 20000),
  plan_version  int check (plan_version > 0),
  updated_at    timestamptz not null,
  server_seq    bigint not null
);
create unique index nutrition_days_coach
  on public.nutrition_days (person_id, membership_id, day) where membership_id is not null;
create unique index nutrition_days_own
  on public.nutrition_days (person_id, day) where membership_id is null;
create index nutrition_days_person_seq on public.nutrition_days (person_id, server_seq);
create index nutrition_days_membership on public.nutrition_days (membership_id, day);

-- The pull cursor of the phones, set here so nobody can choose it.
create function private.nutrition_set_seq()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.server_seq := nextval('private.nutrition_seq');
  return new;
end;
$$;
revoke all on function private.nutrition_set_seq() from public, anon, authenticated;

create trigger nutrition_days_seq
  before insert or update on public.nutrition_days
  for each row execute function private.nutrition_set_seq();

create table public.nutrition_shares (
  membership_id uuid primary key references public.memberships (id) on delete cascade,
  person_id     uuid not null references public.people (id) on delete cascade,
  -- The first day the coach may see (the client's calendar date).
  since         date not null,
  created_at    timestamptz not null default now()
);
create index nutrition_shares_person on public.nutrition_shares (person_id);

alter table public.nutrition_plans enable row level security;
alter table public.personal_nutrition enable row level security;
alter table public.nutrition_days enable row level security;
alter table public.nutrition_shares enable row level security;
revoke all on table public.nutrition_plans from anon, authenticated;
revoke all on table public.personal_nutrition from anon, authenticated;
revoke all on table public.nutrition_days from anon, authenticated;
revoke all on table public.nutrition_shares from anon, authenticated;
grant select on table public.nutrition_plans to authenticated;
grant select on table public.personal_nutrition to authenticated;
grant select on table public.nutrition_days to authenticated;
grant select on table public.nutrition_shares to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Who may read what
-- ---------------------------------------------------------------------------
-- The coach: owner of the coaching space, while the client is active.
create function private.nutrition_coach(p_membership uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.coach_can_read(p_membership) and coalesce((
    select private.i_own_coach(m.gym_id) from public.memberships m where m.id = p_membership
  ), false)
$$;

-- The caller's own active client membership in a coaching space.
create function private.nutrition_client(p_membership uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.memberships m
      join public.gyms g on g.id = m.gym_id
     where m.id = p_membership and m.person_id = private.current_person_id()
       and m.role = 'trainee' and m.status = 'active'
       and g.kind = 'coach' and g.deleted_at is null
  )
$$;

-- One day of a client: only with their share, from its first day on. The share
-- ends with the stay, so `since` is always inside the current one.
create function private.nutrition_coach_day(p_membership uuid, p_person uuid, p_day date)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.nutrition_shares s
      join public.memberships m on m.id = s.membership_id
     where s.membership_id = p_membership
       and s.person_id = p_person and m.person_id = p_person
       and p_day >= s.since
  ) and private.nutrition_coach(p_membership)
$$;

revoke all on function private.nutrition_coach(uuid), private.nutrition_client(uuid),
  private.nutrition_coach_day(uuid, uuid, date) from public, anon;
grant execute on function private.nutrition_coach(uuid), private.nutrition_client(uuid),
  private.nutrition_coach_day(uuid, uuid, date) to authenticated;

create policy "client and coach read the nutrition plan" on public.nutrition_plans
  for select to authenticated
  using ((select private.nutrition_client(membership_id))
      or (select private.nutrition_coach(membership_id)));

create policy "read own nutrition targets" on public.personal_nutrition
  for select to authenticated
  using (person_id = (select private.current_person_id()));

create policy "person, or coach with a share, reads nutrition days" on public.nutrition_days
  for select to authenticated
  using (person_id = (select private.current_person_id())
      or (membership_id is not null
          and (select private.nutrition_coach_day(membership_id, person_id, day))));

create policy "client and coach read the nutrition share" on public.nutrition_shares
  for select to authenticated
  using (person_id = (select private.current_person_id())
      or (select private.nutrition_coach(membership_id)));

-- ---------------------------------------------------------------------------
-- 4. save_nutrition_plan: the coach, for an active client
--    p_base_version 0 = no plan yet; p_body null removes the plan.
--    Errors: forbidden (42501), plan_changed (P0001), invalid_nutrition (22023).
-- ---------------------------------------------------------------------------
create function public.save_nutrition_plan(p_membership uuid, p_base_version int, p_body jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan public.nutrition_plans;
  v_problem text;
begin
  -- The lock makes a save and the end of the membership wait for each other.
  -- A caller who may not write never gets to take it.
  if p_membership is null or not private.nutrition_coach(p_membership) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  perform 1 from public.memberships where id = p_membership for update;
  if not private.nutrition_coach(p_membership) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_base_version is null or p_base_version < 0 then
    raise exception 'invalid_nutrition: bad version' using errcode = '22023';
  end if;
  if p_body is not null then
    v_problem := private.nutrition_problem(p_body, false);
    if v_problem is not null then
      raise exception 'invalid_nutrition: %', v_problem using errcode = '22023';
    end if;
  end if;

  select * into v_plan from public.nutrition_plans where membership_id = p_membership for update;
  if p_base_version <> coalesce(v_plan.version, 0) then
    raise exception 'plan_changed' using errcode = 'P0001';
  end if;

  if p_body is null then
    delete from public.nutrition_plans where membership_id = p_membership;
    return jsonb_build_object('version', 0, 'updated_at', null);
  elsif v_plan.membership_id is null then
    insert into public.nutrition_plans (membership_id, body) values (p_membership, p_body)
    returning * into v_plan;
  elsif v_plan.body is distinct from p_body then
    update public.nutrition_plans
       set body = p_body, version = version + 1, updated_at = now()
     where membership_id = p_membership
    returning * into v_plan;
  end if;
  return jsonb_build_object('version', v_plan.version, 'updated_at', v_plan.updated_at);
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. save_personal_nutrition: own targets, same rules and errors
-- ---------------------------------------------------------------------------
create function public.save_personal_nutrition(p_base_version int, p_body jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_plan public.personal_nutrition;
  v_problem text;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_base_version is null or p_base_version < 0 then
    raise exception 'invalid_nutrition: bad version' using errcode = '22023';
  end if;
  if p_body is not null then
    v_problem := private.nutrition_problem(p_body, true);
    if v_problem is not null then
      raise exception 'invalid_nutrition: %', v_problem using errcode = '22023';
    end if;
  end if;

  -- One writer at a time per person, so two phones cannot both win.
  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 5));
  select * into v_plan from public.personal_nutrition where person_id = v_person;
  if p_base_version <> coalesce(v_plan.version, 0) then
    raise exception 'plan_changed' using errcode = 'P0001';
  end if;

  if p_body is null then
    delete from public.personal_nutrition where person_id = v_person;
    return jsonb_build_object('version', 0, 'updated_at', null);
  elsif v_plan.person_id is null then
    insert into public.personal_nutrition (person_id, body) values (v_person, p_body)
    returning * into v_plan;
  elsif v_plan.body is distinct from p_body then
    update public.personal_nutrition
       set body = p_body, version = version + 1, updated_at = now()
     where person_id = v_person
    returning * into v_plan;
  end if;
  return jsonb_build_object('version', v_plan.version, 'updated_at', v_plan.updated_at);
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. save_nutrition_days: the person's own days
--    Up to 100 items {day, updated_at, membership_id?, followed?, water_ml?,
--    plan_version?}; a missing or null key means "none". Returns
--    {"results": [...]}, one per item in the order sent:
--      {"result": "stored"}
--      {"result": "newer"}    the account has a later answer: pull it
--      {"result": "refused", "reason": invalid_day | day_out_of_range | not_your_coach}
--    Whole call: forbidden (42501), invalid_nutrition_items (22023).
--    The day is the phone's date: 8 days ago to tomorrow, in UTC. A former
--    client may still send days ticked before leaving; no coach can read them.
-- ---------------------------------------------------------------------------
create function public.save_nutrition_days(p_items jsonb)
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
    -- An explicit null reads like a missing key.
    v_item := jsonb_strip_nulls(v_item);
    v_day := private.nutrition_day(v_item -> 'day');
    v_at := private.body_ts(v_item -> 'updated_at');
    if v_day is null or v_at is null
       or exists (select 1 from jsonb_object_keys(v_item) k
                   where k not in ('day', 'updated_at', 'membership_id', 'followed', 'water_ml', 'plan_version'))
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
    -- A phone whose clock runs ahead must not block every later answer.
    v_at := least(v_at, now());

    select * into v_old from public.nutrition_days d
     where d.person_id = v_person and d.day = v_day and d.membership_id is not distinct from v_member;
    if not found then
      insert into public.nutrition_days
        (person_id, membership_id, day, followed, water_ml, plan_version, updated_at)
      values (v_person, v_member, v_day, v_followed, v_water, v_version, v_at);
    elsif v_old.updated_at > v_at then
      v_results := v_results || jsonb_build_object('result', 'newer');
      continue;
    elsif (v_old.followed, v_old.water_ml, v_old.plan_version, v_old.updated_at)
          is distinct from (v_followed, v_water, v_version, v_at) then
      update public.nutrition_days
         set followed = v_followed, water_ml = v_water, plan_version = v_version, updated_at = v_at
       where id = v_old.id;
    end if;
    v_results := v_results || jsonb_build_object('result', 'stored');
  end loop;
  return jsonb_build_object('results', v_results);
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. set_nutrition_share: the client turns sharing with their coach on or off
--    p_today is the phone's date, so "from today on" is the client's today;
--    it is kept within a day of the server's. On again starts from today; on
--    while on changes nothing.
-- ---------------------------------------------------------------------------
create function public.set_nutrition_share(p_membership uuid, p_on boolean, p_today date)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_utc date := (now() at time zone 'utc')::date;
  v_since date;
begin
  if v_person is null or p_membership is null or not private.nutrition_client(p_membership) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  -- Wait for an end of the membership that is on its way, then look again.
  perform 1 from public.memberships where id = p_membership for update;
  if not private.nutrition_client(p_membership) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_on is null or (p_on and p_today is null) then
    raise exception 'invalid_nutrition_share' using errcode = '22023';
  end if;
  if not p_on then
    delete from public.nutrition_shares where membership_id = p_membership;
    return jsonb_build_object('on', false, 'since', null);
  end if;
  insert into public.nutrition_shares (membership_id, person_id, since)
  values (p_membership, v_person, greatest(v_utc - 1, least(v_utc + 1, p_today)))
  on conflict (membership_id) do nothing;
  select since into v_since from public.nutrition_shares where membership_id = p_membership;
  return jsonb_build_object('on', true, 'since', v_since);
end;
$$;

revoke all on function public.save_nutrition_plan(uuid, int, jsonb),
  public.save_personal_nutrition(int, jsonb), public.save_nutrition_days(jsonb),
  public.set_nutrition_share(uuid, boolean, date) from public, anon;
grant execute on function public.save_nutrition_plan(uuid, int, jsonb),
  public.save_personal_nutrition(int, jsonb), public.save_nutrition_days(jsonb),
  public.set_nutrition_share(uuid, boolean, date) to authenticated;

-- ---------------------------------------------------------------------------
-- 8. The plan and the share end with the membership; the days stay
-- ---------------------------------------------------------------------------
create function private.nutrition_ends_with_membership()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status <> 'active' or new.role <> 'trainee' then
    delete from public.nutrition_plans where membership_id = new.id;
    delete from public.nutrition_shares where membership_id = new.id;
  elsif new.person_id is distinct from old.person_id then
    -- Another account took the membership over: it has not said yes.
    delete from public.nutrition_shares where membership_id = new.id;
  end if;
  return null;
end;
$$;
revoke all on function private.nutrition_ends_with_membership() from public, anon, authenticated;

create trigger nutrition_ends_with_membership
  after update of status, role, person_id on public.memberships
  for each row execute function private.nutrition_ends_with_membership();

-- ---------------------------------------------------------------------------
-- 9. Real-time signals, kind `nutrition` (payload only {kind}; 0052 rules)
--    plan, share -> the coach's page and the client's phone
--    day         -> the coach's page, only for a day the coach may read
--    own targets -> the person's other phone
-- ---------------------------------------------------------------------------
create function private.rt_nutrition_membership()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid := case when tg_op = 'DELETE' then old.membership_id else new.membership_id end;
  v_gym uuid;
  v_person uuid;
begin
  begin
    select m.gym_id, m.person_id into v_gym, v_person from public.memberships m where m.id = v_id;
    if v_gym is not null then
      perform public.realtime_signal('gym:' || v_gym::text, 'nutrition');
    end if;
    if v_person is not null then
      perform public.realtime_signal('person:' || v_person::text, 'nutrition');
    end if;
  exception when others then
    null;
  end;
  return null;
end;
$$;

create function private.rt_nutrition_days()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
begin
  begin
    select m.gym_id into v_gym
      from public.nutrition_shares s
      join public.memberships m on m.id = s.membership_id
     where s.membership_id = new.membership_id and s.person_id = new.person_id
       and new.day >= s.since;
    if v_gym is not null then
      perform public.realtime_signal('gym:' || v_gym::text, 'nutrition');
    end if;
  exception when others then
    null;
  end;
  return null;
end;
$$;

create function private.rt_personal_nutrition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.realtime_signal('person:' ||
    (case when tg_op = 'DELETE' then old.person_id else new.person_id end)::text, 'nutrition');
  return null;
end;
$$;

revoke all on function private.rt_nutrition_membership(), private.rt_nutrition_days(),
  private.rt_personal_nutrition() from public, anon, authenticated;

create trigger rt_nutrition_plans after insert or update or delete on public.nutrition_plans
  for each row execute function private.rt_nutrition_membership();
create trigger rt_nutrition_shares after insert or update or delete on public.nutrition_shares
  for each row execute function private.rt_nutrition_membership();
create trigger rt_nutrition_days after insert or update on public.nutrition_days
  for each row execute function private.rt_nutrition_days();
create trigger rt_personal_nutrition after insert or update or delete on public.personal_nutrition
  for each row execute function private.rt_personal_nutrition();

-- ---------------------------------------------------------------------------
-- 10. Erasing. The coach's plan is the coach's: it goes when the membership
--     ends. Deleting the account removes the rest by cascade.
-- ---------------------------------------------------------------------------
create function private.delete_nutrition_data(p_person uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(p_person::text, 5));
  delete from public.nutrition_days where person_id = p_person;
  delete from public.personal_nutrition where person_id = p_person;
  delete from public.nutrition_shares where person_id = p_person;
end;
$$;
revoke all on function private.delete_nutrition_data(uuid) from public, anon, authenticated;

-- 0055 body + nutrition.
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
  perform private.delete_nutrition_data(v_person);
  return jsonb_build_object('sessions_deleted', v_sessions, 'notes_deleted', v_notes,
    'body_deleted', (v_body ->> 'entries_deleted')::int);
end;
$$;

revoke all on function public.delete_my_backup() from public, anon;
grant execute on function public.delete_my_backup() to authenticated;

-- 0065 body + nutrition.
create or replace function public.wipe_demo_data()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sessions bigint;
  v_plans bigint;
  v_reports bigint;
  v_messages bigint;
  v_threads bigint;
  v_checkins bigint;
  v_requests bigint;
  v_payments bigint;
  v_fees bigint;
  v_nutrition bigint;
  v_nutrition_days bigint;
begin
  delete from public.workout_sessions
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_sessions = row_count;
  delete from public.plans
   where membership_id in (
     select m.id from public.memberships m join public.gyms g on g.id = m.gym_id where g.is_demo
   );
  get diagnostics v_plans = row_count;
  -- Reports first: they hold a copy of the message text.
  delete from public.content_reports
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_reports = row_count;
  delete from public.coach_messages
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_messages = row_count;
  delete from public.coach_threads
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_threads = row_count;
  delete from public.coach_checkins
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_checkins = row_count;
  delete from public.coach_join_requests
   where status = 'pending' and gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_requests = row_count;
  delete from public.coach_payments
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_payments = row_count;
  delete from public.coach_fees
   where gym_id in (select id from public.gyms where is_demo);
  get diagnostics v_fees = row_count;
  delete from public.nutrition_plans
   where membership_id in (
     select m.id from public.memberships m join public.gyms g on g.id = m.gym_id where g.is_demo
   );
  get diagnostics v_nutrition = row_count;
  delete from public.nutrition_days
   where membership_id in (
     select m.id from public.memberships m join public.gyms g on g.id = m.gym_id where g.is_demo
   );
  get diagnostics v_nutrition_days = row_count;
  -- The next reviewer is asked about sharing again.
  delete from public.nutrition_shares
   where membership_id in (
     select m.id from public.memberships m join public.gyms g on g.id = m.gym_id where g.is_demo
   );
  return jsonb_build_object(
    'sessions', v_sessions, 'plans', v_plans,
    'reports', v_reports, 'messages', v_messages, 'threads', v_threads,
    'checkins', v_checkins, 'requests', v_requests,
    'payments', v_payments, 'fees', v_fees,
    'nutrition_plans', v_nutrition, 'nutrition_days', v_nutrition_days
  );
end;
$$;

revoke all on function public.wipe_demo_data() from public, anon, authenticated;
grant execute on function public.wipe_demo_data() to service_role;

-- 0034 body + nutrition.
create or replace function private.reset_review_account(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid;
begin
  delete from auth.refresh_tokens where user_id = p_user_id::text;
  delete from auth.sessions where user_id = p_user_id;

  select id into v_person from public.people where auth_user_id = p_user_id;
  if v_person is not null then
    delete from public.workout_sessions where person_id = v_person and gym_id is null;
    delete from public.personal_plans where person_id = v_person;
    delete from public.personal_state where person_id = v_person;
    delete from public.personal_notes where person_id = v_person;
    perform private.delete_nutrition_data(v_person);
  end if;
end;
$$;

revoke all on function private.reset_review_account(uuid) from public, anon, authenticated;
