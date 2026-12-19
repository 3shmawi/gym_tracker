-- Online coaching C2a: weekly check-ins, the server (docs/designs/online_coaching.md
-- §6.2, §7, §8, §9.2, §10; "As built (C2a)" notes there).
--
--   * coach_spaces.checkin_day (the default weekday) and two server-only columns
--     on memberships: checkin_weekday (the coach's override for one client) and
--     checkin_reminded_week (the reminder claim). Neither is in any grant.
--   * coach_checkins: one row per client and week. Written only by the RPCs below
--     (submit_checkin, stop_sharing_checkin, reply_checkin, mark_checkin_seen).
--     The client never sends numbers: the body numbers are copied from one of
--     their own body entries on the server (a snapshot).
--   * The coach opens the photos of a check-in through Storage signed URLs: the
--     staff select policy of 0055 calls private.can_see_body_object(name), which
--     is now also true for a photo id listed in a check-in the caller may read.
--   * The reminder push queue: checkin_reminder_claim (service_role only).
--
-- Docs read 2026-12-19: PostgreSQL 16 "AT TIME ZONE" (timestamp -> timestamptz
-- for a local midnight, DST-safe), "Regular expressions" (ARE: \uwxyz, [[:cntrl:]]),
-- CREATE TRIGGER (AFTER UPDATE OF ... WHEN), SELECT ... FOR UPDATE SKIP LOCKED;
-- Supabase "Storage access control" (storage.allow_any_operation) and
-- "Database Functions" (security definer with an empty search_path).

-- ---------------------------------------------------------------------------
-- 1. Columns
-- ---------------------------------------------------------------------------
-- 0 = Sunday ... 6 = Saturday (extract(dow)); 5 = Friday.
alter table public.coach_spaces
  add column checkin_day smallint not null default 5 check (checkin_day between 0 and 6);

-- Null = the space's day. Both columns are in NO grant (0028 granted memberships
-- columns by name; these are not on the list): the coach sets the weekday with
-- set_checkin_day, the client reads their due date through my_checkin_state.
alter table public.memberships
  add column checkin_weekday smallint check (checkin_weekday between 0 and 6),
  add column checkin_reminded_week date;

comment on column public.memberships.checkin_weekday is
  'The coach''s weekday for this client''s check-in (0 = Sunday); null = the space''s day. Not granted to any API role.';
comment on column public.memberships.checkin_reminded_week is
  'The week_start the reminder push was claimed for. Server only; not granted to any API role.';

-- Only a trainee row of a coaching space may carry them (0054 rule, extended).
create or replace function private.memberships_coach_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (new.contact_phone is not null or new.share_solo_since is not null
      or new.checkin_weekday is not null or new.checkin_reminded_week is not null)
     and not (new.role = 'trainee' and private.is_coach_gym(new.gym_id)) then
    raise exception 'coach_client_only' using errcode = '22023';
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. Time helpers
-- ---------------------------------------------------------------------------
create function private.coach_zone(p_gym uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select cs.time_zone from public.coach_spaces cs where cs.gym_id = p_gym),
                  'Africa/Cairo')
$$;

-- The check-in window of the week that holds (or comes after) p_at. Weeks run
-- Saturday ... Friday in the coach's zone (like the weekly summary, 0047). The
-- due day is the weekday p_weekday of that week; the window is the due day and
-- the two days after it (local 00:00 to 23:59:59.999), so it can spill into the
-- next week. week_start is the Saturday of the week the due day is in. If p_at
-- is inside the previous week's window that week is returned; otherwise the
-- current week's (not open yet, open, or already closed).
create function private.checkin_window(p_zone text, p_weekday int, p_at timestamptz)
returns table (week_start date, due date, opens timestamptz, closes timestamptz)
language plpgsql
stable
set search_path = ''
as $$
declare
  v_today date := (p_at at time zone p_zone)::date;
  v_cur date := v_today - ((extract(dow from v_today)::int + 1) % 7);
  v_off int := (p_weekday + 1) % 7;
  v_ws date := v_cur - 7;
  v_due date := v_cur - 7 + ((p_weekday + 1) % 7);
  v_opens timestamptz;
  v_closes timestamptz;
begin
  v_opens := v_due::timestamp at time zone p_zone;
  v_closes := ((v_due + 3)::timestamp at time zone p_zone) - interval '1 millisecond';
  if not (p_at >= v_opens and p_at <= v_closes) then
    v_ws := v_cur;
    v_due := v_cur + v_off;
    v_opens := v_due::timestamp at time zone p_zone;
    v_closes := ((v_due + 3)::timestamp at time zone p_zone) - interval '1 millisecond';
  end if;
  return query select v_ws, v_due, v_opens, v_closes;
end;
$$;

-- The window of one membership: its weekday, else the space's, else Friday.
create function private.checkin_week(p_membership uuid, p_at timestamptz default now())
returns table (week_start date, due date, opens timestamptz, closes timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_day int;
begin
  select m.gym_id, coalesce(m.checkin_weekday, cs.checkin_day, 5)
    into v_gym, v_day
    from public.memberships m
    left join public.coach_spaces cs on cs.gym_id = m.gym_id
   where m.id = p_membership;
  if not found then
    return;
  end if;
  return query select * from private.checkin_window(private.coach_zone(v_gym), v_day, p_at);
end;
$$;

-- Free text of a check-in: 1..1000 characters after trimming, no control
-- characters except a new line, no bidi controls (they can reorder a coach's
-- screen). The same rule for the client's notes and the coach's reply.
create function private.checkin_text_ok(p_text text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_text is not null
     and char_length(p_text) between 1 and 1000
     and translate(p_text, chr(10), '') !~ '[[:cntrl:]]'
     and p_text !~ '[\u200e\u200f\u202a-\u202e\u2066-\u2069]'
$$;

revoke all on function private.coach_zone(uuid), private.checkin_window(text, int, timestamptz),
  private.checkin_week(uuid, timestamptz), private.checkin_text_ok(text)
  from public, anon, authenticated;
grant execute on function private.checkin_text_ok(text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. coach_checkins (functions only write; clients and coaches only read)
-- ---------------------------------------------------------------------------
create table public.coach_checkins (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null,
  membership_id uuid not null,
  person_id uuid not null references public.people (id) on delete cascade,
  week_start date not null,
  submitted_at timestamptz not null,
  updated_at timestamptz not null,
  -- How many times the client sent it this week (cap 20: submit_checkin).
  submit_count smallint not null default 1 check (submit_count between 1 and 20),
  mood smallint not null check (mood between 1 and 5),
  energy smallint check (energy between 1 and 5),
  sleep smallint check (sleep between 1 and 5),
  hunger smallint check (hunger between 1 and 5),
  adherence smallint check (adherence between 0 and 100 and adherence % 10 = 0),
  notes text check (notes is null or private.checkin_text_ok(notes)),
  -- The client's own body entry, and a server-made copy of its numbers.
  entry_id uuid,
  body jsonb check (body is null or (jsonb_typeof(body) = 'object' and pg_column_size(body) <= 4096)),
  photo_ids uuid[] not null default '{}' check (cardinality(photo_ids) <= 3),
  coach_reply text check (coach_reply is null or private.checkin_text_ok(coach_reply)),
  replied_at timestamptz,
  seen_by_coach_at timestamptz,
  unique (membership_id, week_start),
  foreign key (gym_id, membership_id) references public.memberships (gym_id, id) on delete cascade
);

create index coach_checkins_gym_week on public.coach_checkins (gym_id, week_start);
create index coach_checkins_person on public.coach_checkins (person_id);

alter table public.coach_checkins enable row level security;
revoke all on table public.coach_checkins from anon, authenticated;
grant select on table public.coach_checkins to authenticated;

-- The client reads their own (also after leaving); the owner of the space reads
-- those of an active client (coach_can_read: active trainee of a coaching space).
create policy "read coach checkins" on public.coach_checkins
  for select to authenticated
  using (
    person_id = (select private.current_person_id())
    or (select private.coach_can_read(membership_id))
  );

-- A photo that is tombstoned or deleted leaves every check-in.
create function private.checkin_photo_gone()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.coach_checkins c
     set photo_ids = array_remove(c.photo_ids, old.id)
   where c.person_id = old.person_id and old.id = any (c.photo_ids);
  return null;
end;
$$;
revoke all on function private.checkin_photo_gone() from public, anon, authenticated;

create trigger checkin_photo_tombstoned
  after update of deleted_at on public.body_photos
  for each row when (new.deleted_at is not null and old.deleted_at is null)
  execute function private.checkin_photo_gone();
create trigger checkin_photo_deleted
  after delete on public.body_photos
  for each row execute function private.checkin_photo_gone();

-- ---------------------------------------------------------------------------
-- 4. The coach opens the photos of a check-in (Storage select policy of 0055)
-- ---------------------------------------------------------------------------
-- The photo id of an object name <person>/<photo>.jpg, or null for any other name
-- (so a bad cast can never raise).
create function private.body_object_photo(p_name text)
returns uuid
language sql
immutable
set search_path = ''
as $$
  select case
    when p_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
    then substr(split_part(p_name, '/', 2), 1, 36)::uuid
  end
$$;
revoke all on function private.body_object_photo(text) from public, anon, authenticated;
grant execute on function private.body_object_photo(text) to authenticated;

-- 0055's rule (shared with the gym) or: the photo id is in a check-in whose
-- client the caller may read. The coach sees only the photos put in a check-in,
-- and only while the client is active. Same Storage policy, same operation limit
-- (sign / get, never list).
create or replace function private.can_see_body_object(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.can_see_body(private.body_object_person(p_name), true)
      or coalesce((
        select exists (
          select 1 from public.coach_checkins c
           where c.person_id = private.body_object_person(p_name)
             and private.body_object_photo(p_name) = any (c.photo_ids)
             and private.coach_can_read(c.membership_id))
         where private.body_object_person(p_name) is not null
      ), false)
$$;

-- ---------------------------------------------------------------------------
-- 5. RPCs. Answers are jsonb {ok, error?}; errors are words.
-- ---------------------------------------------------------------------------

-- An integer 1..5 (or null) from a payload key; raises 22023 for anything else
-- (a string, a float, a nested value). p_max/p_step allow adherence (0..100 by 10).
create function private.checkin_int(p_payload jsonb, p_key text, p_min int, p_max int, p_step int)
returns int
language plpgsql
immutable
set search_path = ''
as $$
declare
  v jsonb := p_payload -> p_key;
  t text;
  n int;
begin
  if v is null or jsonb_typeof(v) = 'null' then
    return null;
  end if;
  if jsonb_typeof(v) <> 'number' then
    raise exception 'invalid' using errcode = '22023';
  end if;
  t := v #>> '{}';
  if t !~ '^[0-9]{1,3}$' then
    raise exception 'invalid' using errcode = '22023';
  end if;
  n := t::int;
  if n < p_min or n > p_max or n % p_step <> 0 then
    raise exception 'invalid' using errcode = '22023';
  end if;
  return n;
end;
$$;
revoke all on function private.checkin_int(jsonb, text, int, int, int) from public, anon, authenticated;

-- submit_checkin: the client's own check-in of the week whose window is open.
-- A second call in the same window updates the same row (same id, same
-- submitted_at; the coach's reply stays). Errors: not_found, closed (+ opens
-- when it is not open yet), invalid, invalid_entry, invalid_photos, too_many
-- (a check-in can be sent at most 20 times: at most that many a day).
create function public.submit_checkin(p_membership uuid, p_payload jsonb)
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
begin
  if v_person is null or p_membership is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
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
    update public.coach_checkins
       set mood = v_mood, energy = v_energy, sleep = v_sleep, hunger = v_hunger,
           adherence = v_adh, notes = v_notes, entry_id = v_entry, body = v_body,
           photo_ids = v_photos, updated_at = now(), submit_count = v_count + 1
     where id = v_id;
  else
    insert into public.coach_checkins (
      gym_id, membership_id, person_id, week_start, submitted_at, updated_at,
      mood, energy, sleep, hunger, adherence, notes, entry_id, body, photo_ids
    ) values (
      v_m.gym_id, v_m.id, v_person, v_w.week_start, now(), now(),
      v_mood, v_energy, v_sleep, v_hunger, v_adh, v_notes, v_entry, v_body, v_photos
    ) returning id into v_id;
  end if;
  perform public.realtime_signal('gym:' || v_m.gym_id::text, 'checkins');
  return jsonb_build_object('ok', true, 'id', v_id, 'week_start', v_w.week_start);
end;
$$;

-- stop_sharing_checkin: the client takes the body numbers and/or photos back out
-- of their own check-in, any time (also when the window is closed or after they
-- left). p_what: body | photo (with p_photo) | all.
create function public.stop_sharing_checkin(p_checkin uuid, p_what text, p_photo uuid default null)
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
  elsif p_what = 'all' then
    update public.coach_checkins set entry_id = null, body = null, photo_ids = '{}' where id = v_c.id;
  else
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  perform public.realtime_signal('gym:' || v_c.gym_id::text, 'checkins');
  return jsonb_build_object('ok', true);
end;
$$;

-- reply_checkin: the owner of the coaching space, for an active client.
create function public.reply_checkin(p_checkin uuid, p_text text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c public.coach_checkins;
  v_text text;
begin
  select * into v_c from public.coach_checkins where id = p_checkin for update;
  if not found or not private.i_own_coach(v_c.gym_id) or not private.coach_can_read(v_c.membership_id) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  -- An empty reply is refused (it does not clear an earlier one).
  v_text := regexp_replace(coalesce(p_text, ''), '^\s+|\s+$', '', 'g');
  if not private.checkin_text_ok(v_text) then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  update public.coach_checkins
     set coach_reply = v_text, replied_at = now(),
         seen_by_coach_at = coalesce(seen_by_coach_at, now())
   where id = v_c.id;
  perform public.realtime_signal('person:' || v_c.person_id::text, 'checkins');
  perform public.realtime_signal('gym:' || v_c.gym_id::text, 'checkins');
  return jsonb_build_object('ok', true);
end;
$$;

create function public.mark_checkin_seen(p_checkin uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c public.coach_checkins;
begin
  select * into v_c from public.coach_checkins where id = p_checkin for update;
  if not found or not private.i_own_coach(v_c.gym_id) or not private.coach_can_read(v_c.membership_id) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  update public.coach_checkins set seen_by_coach_at = now()
   where id = v_c.id and seen_by_coach_at is null;
  return jsonb_build_object('ok', true);
end;
$$;

-- set_checkin_day: the coach's weekday for one active client (null = the space's day).
create function public.set_checkin_day(p_membership uuid, p_weekday int)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
begin
  select * into v_m from public.memberships where id = p_membership for update;
  if not found or not private.i_own_coach(v_m.gym_id) or not private.coach_can_read(v_m.id) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if p_weekday is not null and p_weekday not between 0 and 6 then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  update public.memberships set checkin_weekday = p_weekday where id = v_m.id;
  return jsonb_build_object('ok', true);
end;
$$;

-- set_space_checkin_day: the default weekday of the space (owner only).
create function public.set_space_checkin_day(p_gym uuid, p_weekday int)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_gym is null or not private.i_own_coach(p_gym) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if p_weekday is null or p_weekday not between 0 and 6 then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  update public.coach_spaces set checkin_day = p_weekday where gym_id = p_gym;
  return jsonb_build_object('ok', true);
end;
$$;

-- coach_week_checkins: "This week" for the coach: one row per active client.
-- state: submitted | open (window open, nothing yet) | not_yet (before the
-- window, or the client joined after it closed) | missed (closed, nothing).
-- The core takes the time so that pgTAP can test every state at fixed times.
create function private.coach_week_core(p_gym uuid, p_at timestamptz)
returns table (membership_id uuid, week_start date, due date, state text, checkin_id uuid)
language sql
stable
security definer
set search_path = ''
as $$
  select m.id, w.week_start, w.due,
         case when c.id is not null then 'submitted'
              when p_at < w.opens or m.joined_at > w.closes then 'not_yet'
              when p_at > w.closes then 'missed'
              else 'open' end,
         c.id
    from public.memberships m
    cross join lateral private.checkin_week(m.id, p_at) w
    left join public.coach_checkins c on c.membership_id = m.id and c.week_start = w.week_start
   where m.gym_id = p_gym and m.role = 'trainee' and m.status = 'active'
   order by m.display_name, m.id
$$;

-- Not the owner of the space: no rows.
create function public.coach_week_checkins(p_gym uuid)
returns table (membership_id uuid, week_start date, due date, state text, checkin_id uuid)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym is null or not private.i_own_coach(p_gym) then
    return;
  end if;
  return query select * from private.coach_week_core(p_gym, now());
end;
$$;

-- my_checkin_state: the client's window and whether they already sent it.
create function public.my_checkin_state(p_membership uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_w record;
  v_id uuid;
begin
  select * into v_m from public.memberships
   where id = p_membership and person_id = private.current_person_id()
     and role = 'trainee' and status = 'active' and private.is_coach_gym(gym_id);
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into v_w from private.checkin_week(v_m.id, now());
  select c.id into v_id from public.coach_checkins c
   where c.membership_id = v_m.id and c.week_start = v_w.week_start;
  return jsonb_build_object(
    'ok', true, 'week_start', v_w.week_start, 'due', v_w.due,
    'opens', v_w.opens, 'closes', v_w.closes,
    'open', now() between v_w.opens and v_w.closes,
    'submitted', v_id is not null, 'checkin_id', v_id);
end;
$$;

revoke all on function public.submit_checkin(uuid, jsonb), public.stop_sharing_checkin(uuid, text, uuid),
  public.reply_checkin(uuid, text), public.mark_checkin_seen(uuid),
  public.set_checkin_day(uuid, int), public.set_space_checkin_day(uuid, int),
  public.coach_week_checkins(uuid), public.my_checkin_state(uuid)
  from public, anon, authenticated;
grant execute on function public.submit_checkin(uuid, jsonb), public.stop_sharing_checkin(uuid, text, uuid),
  public.reply_checkin(uuid, text), public.mark_checkin_seen(uuid),
  public.set_checkin_day(uuid, int), public.set_space_checkin_day(uuid, int),
  public.coach_week_checkins(uuid), public.my_checkin_state(uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- 6. The reminder push ("Time for your weekly check-in", type checkin_due)
-- ---------------------------------------------------------------------------
-- The claim core, with the time as a parameter (pgTAP tests it at fixed times).
-- A client is due when, in the coach's zone, it is the due day, 10:00 or later,
-- the window is open, nothing is submitted for the week, they have a device to
-- tell, and nothing was claimed for that week. The claim is
-- checkin_reminded_week = week_start: once per week. A send that fails is NOT
-- retried (a late reminder is worse than none); a client without a device is not
-- claimed, so a device registered later in the day still gets it.
create function private.checkin_reminder_due(p_at timestamptz, p_limit int default 50)
returns table (membership_id uuid, gym_id uuid, coach_name text, tokens jsonb)
language sql
volatile
security definer
set search_path = ''
as $$
  with due as (
    select m.id, m.gym_id, m.person_id, w.week_start
      from public.memberships m
      join public.gyms g on g.id = m.gym_id and g.deleted_at is null and g.kind = 'coach'
      cross join lateral private.checkin_week(m.id, p_at) w
     where m.role = 'trainee' and m.status = 'active'
       and p_at between w.opens and w.closes
       and (p_at at time zone private.coach_zone(m.gym_id))::date = w.due
       and (p_at at time zone private.coach_zone(m.gym_id))::time >= time '10:00'
       and m.checkin_reminded_week is distinct from w.week_start
       and not exists (select 1 from public.coach_checkins c
                        where c.membership_id = m.id and c.week_start = w.week_start)
       and exists (select 1 from public.push_tokens t where t.person_id = m.person_id)
     order by m.id
     limit greatest(1, least(coalesce(p_limit, 50), 200))
       for update of m skip locked
  ), claimed as (
    update public.memberships m
       set checkin_reminded_week = d.week_start
      from due d
     where m.id = d.id
    returning m.id, m.gym_id, m.person_id
  )
  select c.id, c.gym_id, g.name,
         coalesce((
           select jsonb_agg(jsonb_build_object('token', t.token, 'lang', t.lang)
                            order by t.updated_at desc, t.id)
             from public.push_tokens t
            where t.person_id = c.person_id), '[]'::jsonb)
    from claimed c
    join public.gyms g on g.id = c.gym_id
   order by c.id
$$;

create function public.checkin_reminder_claim(p_limit int default 50)
returns table (membership_id uuid, gym_id uuid, coach_name text, tokens jsonb)
language sql
volatile
security definer
set search_path = ''
as $$
  select * from private.checkin_reminder_due(now(), p_limit)
$$;

-- The sender is done: the tokens FCM says are dead are removed.
create function public.checkin_reminder_result(p_dead_tokens text[])
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  delete from public.push_tokens t
   where t.token = any (coalesce(p_dead_tokens, '{}'::text[]));
$$;

revoke all on function private.checkin_reminder_due(timestamptz, int),
  private.coach_week_core(uuid, timestamptz),
  public.checkin_reminder_claim(int), public.checkin_reminder_result(text[])
  from public, anon, authenticated;
grant execute on function public.checkin_reminder_claim(int), public.checkin_reminder_result(text[])
  to service_role;

-- ---------------------------------------------------------------------------
-- 9. "Delete my body data" also clears what check-ins copied
-- ---------------------------------------------------------------------------
-- 0055 body + the check-in snapshots: a person who deletes their body data
-- expects the numbers gone everywhere, including the copy their coach got.
-- The check-ins themselves (answers, notes, replies) stay.
create or replace function private.delete_body_data(p_person uuid)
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
  update public.coach_checkins
     set entry_id = null, body = null, photo_ids = '{}'
   where person_id = p_person
     and (entry_id is not null or body is not null or cardinality(photo_ids) > 0);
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
