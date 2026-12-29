-- Consent for body measurements and photos, enforced (docs/designs/body_consent.md §4.3).
--
-- Needs the app version with the consent screen on the members' phones: an
-- older one has no way to say yes (its uploads stay on the phone).
--
-- Without a yes (`member_consents`, 0080):
--   * new or changed measurements and photos are refused (`consent_required`);
--     deletes always pass;
--   * sharing can't be turned on, or widened to photos; off always passes;
--   * a check-in can't carry a measurement or photos; the answers alone go;
--   * staff see nothing: rows, files, `get_body_entries_for`, and check-ins
--     that hold a copy of a measurement. The member still sees their own.
-- Nothing is deleted: what staff could see comes back with a yes.
--
-- Every function below is its newest body plus the consent lines.
-- Undo: a migration that restores the bodies of 0055, 0058 and 0070.

-- ---------------------------------------------------------------------------
-- 1. The rule. Photos belong to measurements: they need both.
-- ---------------------------------------------------------------------------
create function private.body_allowed(p_person uuid, p_photos boolean)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.has_consent(p_person, 'body')
     and (not coalesce(p_photos, false) or private.has_consent(p_person, 'body_photos'))
$$;
revoke all on function private.body_allowed(uuid, boolean) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. What staff see
-- ---------------------------------------------------------------------------
create or replace function private.can_see_body(p_person uuid, p_photos boolean)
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
  if not private.body_allowed(p_person, p_photos) then
    return false;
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
           and private.body_allowed(private.body_object_person(p_name), true)
      ), false)
$$;

create or replace function public.get_body_entries_for(p_membership_id uuid)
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
  if not found or not private.body_allowed(v_m.person_id, false) then
    return jsonb_build_object('shared', false, 'photos', false, 'entries', '[]'::jsonb);
  end if;
  return jsonb_build_object(
    'shared', true,
    'photos', v_share.photos and private.body_allowed(v_m.person_id, true),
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

-- A check-in with a copy of a measurement is hidden from the coach, whole:
-- RLS can't hide one column. Photo ids alone open nothing (the files above).
create function private.coach_can_read_checkin(p_membership uuid, p_person uuid, p_has_body boolean)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.coach_can_read(p_membership)
     and (p_has_body is false or private.body_allowed(p_person, false))
$$;
revoke all on function private.coach_can_read_checkin(uuid, uuid, boolean) from public, anon;
grant execute on function private.coach_can_read_checkin(uuid, uuid, boolean) to authenticated;

drop policy "read coach checkins" on public.coach_checkins;
create policy "read coach checkins" on public.coach_checkins
  for select to authenticated
  using (
    person_id = (select private.current_person_id())
    or (select private.coach_can_read_checkin(membership_id, person_id,
          body is not null or entry_id is not null))
  );

-- ---------------------------------------------------------------------------
-- 3. What a member sends. Consent is read under the same lock (key 4) as the
--    withdrawal, so nothing slips in beside it.
-- ---------------------------------------------------------------------------
create or replace function public.save_body_entries(p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_allowed boolean;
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
  v_allowed := private.body_allowed(v_person, false);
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
        if not v_allowed then
          raise exception 'refuse:consent_required';
        end if;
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

create or replace function public.save_body_photos(p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_allowed boolean;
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
  v_allowed := private.body_allowed(v_person, true);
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
        if not v_allowed then
          raise exception 'refuse:consent_required';
        end if;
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

create or replace function public.set_body_share(p_membership_id uuid, p_on boolean, p_photos boolean)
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
    perform pg_advisory_xact_lock(hashtextextended(v_person::text, 4));
    -- Taking photos out of a share that is on is not sharing more.
    if not private.body_allowed(v_person, v_photos)
       and (v_photos or not exists (
         select 1 from public.body_shares s
          where s.membership_id = p_membership_id and s.person_id = v_person)) then
      raise exception 'consent_required' using errcode = '22023';
    end if;
    insert into public.body_shares (person_id, grantee_kind, membership_id, photos)
    values (v_person, 'gym', p_membership_id, v_photos)
    on conflict (membership_id) do update set photos = excluded.photos;
    return jsonb_build_object('on', true, 'photos', v_photos);
  end if;
  delete from public.body_shares where membership_id = p_membership_id and person_id = v_person;
  return jsonb_build_object('on', false, 'photos', false);
end;
$$;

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
  -- And the withdrawal's lock (after 5, like delete_my_backup).
  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 4));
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
    if not private.body_allowed(v_person, false) then
      return jsonb_build_object('ok', false, 'error', 'consent_required');
    end if;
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
    if cardinality(v_photos) > 0 and not private.body_allowed(v_person, true) then
      return jsonb_build_object('ok', false, 'error', 'consent_required');
    end if;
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

-- ---------------------------------------------------------------------------
-- 4. A gym adding a measurement for a member: `not_shared` without a yes
-- ---------------------------------------------------------------------------
create or replace function public.save_body_entry_for(p_membership_id uuid, p_entry jsonb)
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
  perform pg_advisory_xact_lock(hashtextextended(v_m.person_id::text, 4));
  if not private.body_allowed(v_m.person_id, false) or not exists (
    select 1 from public.body_shares s
     where s.membership_id = v_m.id and s.person_id = v_m.person_id and s.grantee_kind = 'gym'
  ) then
    raise exception 'not_shared' using errcode = '42501';
  end if;
  if not private.body_entry_ok(p_entry, 'staff') then
    raise exception 'invalid_body_entry' using errcode = '22023';
  end if;
  v_id := (p_entry ->> 'id')::uuid;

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
