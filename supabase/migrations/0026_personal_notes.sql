-- Notes, part 3: the backend for backing up a member's notes
-- (docs/designs/notes.md §3). The phone writes notes offline first; with
-- backup on, they are sent here so a new phone can get them back.
--
--   * personal_notes          one row per note, the person's own (no staff policy)
--   * save_personal_notes()   up to 100 notes per call: upsert or delete each
--   * delete_my_backup()      now also erases the notes (`notes_deleted`)
--   * a cap of 10,000 notes per person
--
-- Notes are never visible to a gym: there is no policy for captains, owners or
-- the dashboard, and they are not tagged with a gym. Account deletion removes
-- them by cascade from `people` (0011).
--
-- Backup is one phone's copy, for moving to a new phone (owner decision,
-- 2026-12-02): the phone's version of a note replaces the stored one, and a
-- deleted note is deleted here too (no tombstones are kept).

-- ---------------------------------------------------------------------------
-- 1. What a note may be (the same rules as the phone's NoteRules)
--    1–1000 characters (code points), at most 20 lines, not only spaces, no
--    control characters except the new line.
-- ---------------------------------------------------------------------------
create function private.note_body_ok(p_body text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_body is not null
     and char_length(p_body) between 1 and 1000
     and btrim(p_body, E' \n') <> ''
     and coalesce(array_length(string_to_array(p_body, E'\n'), 1), 1) <= 20
     and replace(p_body, E'\n', '') !~ '[[:cntrl:]]'
$$;

create table public.personal_notes (
  person_id   uuid not null references public.people (id) on delete cascade,
  client_id   uuid not null,
  body        text not null check (private.note_body_ok(body)),
  exercise_id text check (exercise_id is null or exercise_id ~ '^[A-Za-z0-9_-]{1,64}$'),
  day_id      text check (day_id is null or day_id ~ '^[A-Za-z0-9_-]{1,64}$'),
  created_at  timestamptz not null,
  updated_at  timestamptz not null,
  stored_at   timestamptz not null default now(),
  primary key (person_id, client_id),
  check (updated_at >= created_at)
);

-- The restore pages by (created_at, client_id) within one person.
create index personal_notes_restore on public.personal_notes (person_id, created_at, client_id);

alter table public.personal_notes enable row level security;
revoke all on table public.personal_notes from anon, authenticated;
grant select on table public.personal_notes to authenticated;

create policy "read own notes" on public.personal_notes
  for select to authenticated
  using (person_id = (select private.current_person_id()));

-- ---------------------------------------------------------------------------
-- 2. save_personal_notes(p_notes)
--    p_notes: a JSON array of up to 100 items
--      {client_id, body, exercise_id, day_id, created_at, updated_at}
--      or {client_id, deleted: true}
--    Each item on its own: a deleted one is deleted (none is fine); otherwise
--    the phone's version is stored (insert, or replace the stored one).
--    A refused item doesn't fail the others.
--    Returns {stored: [ids], deleted: [ids], refused: [{client_id, reason}]}
--    with reason `invalid_note` or `too_many_notes`.
--    Errors for the whole call: forbidden (42501); not an array, more than 100
--    items or a repeated client_id: invalid_notes (22023).
-- ---------------------------------------------------------------------------
create function public.save_personal_notes(p_notes jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_item jsonb;
  v_id uuid;
  v_body text;
  v_exercise text;
  v_day text;
  v_created timestamptz;
  v_updated timestamptz;
  v_count int;
  v_exists boolean;
  v_stored jsonb := '[]'::jsonb;
  v_deleted jsonb := '[]'::jsonb;
  v_refused jsonb := '[]'::jsonb;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_notes is null
     or jsonb_typeof(p_notes) <> 'array'
     or jsonb_array_length(p_notes) > 100 then
    raise exception 'invalid_notes' using errcode = '22023';
  end if;
  if (select count(*) from jsonb_array_elements(p_notes) e
       where jsonb_typeof(e) = 'object' and e ? 'client_id')
     <> (select count(distinct e ->> 'client_id') from jsonb_array_elements(p_notes) e
       where jsonb_typeof(e) = 'object' and e ? 'client_id') then
    raise exception 'invalid_notes' using errcode = '22023';
  end if;

  -- One writer at a time per person (0022 uses keys 1 and 2), so two calls
  -- cannot both pass the cap.
  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 3));
  select count(*) into v_count from public.personal_notes where person_id = v_person;

  for v_item in select e from jsonb_array_elements(p_notes) e loop
    v_id := null;
    begin
      if jsonb_typeof(v_item) <> 'object'
         or coalesce(jsonb_typeof(v_item -> 'client_id'), '') <> 'string'
         or (v_item ->> 'client_id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception 'bad item';
      end if;
      v_id := (v_item ->> 'client_id')::uuid;

      if v_item -> 'deleted' = 'true'::jsonb then
        delete from public.personal_notes where person_id = v_person and client_id = v_id;
        if found then
          v_count := v_count - 1;
        end if;
        v_deleted := v_deleted || to_jsonb(v_id::text);
        continue;
      end if;

      if coalesce(jsonb_typeof(v_item -> 'body'), '') <> 'string'
         or coalesce(jsonb_typeof(v_item -> 'created_at'), '') <> 'string'
         or coalesce(jsonb_typeof(v_item -> 'updated_at'), '') <> 'string'
         or (v_item ? 'exercise_id' and jsonb_typeof(v_item -> 'exercise_id') not in ('string', 'null'))
         or (v_item ? 'day_id' and jsonb_typeof(v_item -> 'day_id') not in ('string', 'null')) then
        raise exception 'bad item';
      end if;
      v_body := v_item ->> 'body';
      v_exercise := v_item ->> 'exercise_id';
      v_day := v_item ->> 'day_id';
      v_created := (v_item ->> 'created_at')::timestamptz;
      v_updated := (v_item ->> 'updated_at')::timestamptz;
      if not private.note_body_ok(v_body)
         or (v_exercise is not null and v_exercise !~ '^[A-Za-z0-9_-]{1,64}$')
         or (v_day is not null and v_day !~ '^[A-Za-z0-9_-]{1,64}$')
         or v_created < '2020-01-01'::timestamptz
         or v_created > now() + interval '1 day'
         or v_updated < v_created
         or v_updated > now() + interval '1 day' then
        raise exception 'bad item';
      end if;
    exception when others then
      v_refused := v_refused || jsonb_build_object('client_id', v_id, 'reason', 'invalid_note');
      continue;
    end;

    select exists (
      select 1 from public.personal_notes where person_id = v_person and client_id = v_id
    ) into v_exists;
    if not v_exists and v_count >= 10000 then
      v_refused := v_refused || jsonb_build_object('client_id', v_id, 'reason', 'too_many_notes');
      continue;
    end if;

    insert into public.personal_notes
      (person_id, client_id, body, exercise_id, day_id, created_at, updated_at)
    values (v_person, v_id, v_body, v_exercise, v_day, v_created, v_updated)
    on conflict (person_id, client_id) do update
      set body = excluded.body,
          exercise_id = excluded.exercise_id,
          day_id = excluded.day_id,
          created_at = excluded.created_at,
          updated_at = excluded.updated_at,
          stored_at = now();
    if not v_exists then
      v_count := v_count + 1;
    end if;
    v_stored := v_stored || to_jsonb(v_id::text);
  end loop;

  return jsonb_build_object('stored', v_stored, 'deleted', v_deleted, 'refused', v_refused);
end;
$$;

revoke all on function public.save_personal_notes(jsonb) from public, anon;
grant execute on function public.save_personal_notes(jsonb) to authenticated;

revoke all on function private.note_body_ok(text) from public, anon;
grant execute on function private.note_body_ok(text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Erasing the backup also erases the notes (0022 §4, same lock key 1)
-- ---------------------------------------------------------------------------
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
  return jsonb_build_object('sessions_deleted', v_sessions, 'notes_deleted', v_notes);
end;
$$;

revoke all on function public.delete_my_backup() from public, anon;
grant execute on function public.delete_my_backup() to authenticated;
