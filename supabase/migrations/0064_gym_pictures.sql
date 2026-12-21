-- The gym's own exercise pictures (docs/designs/gym_uploaded_pictures.md §4).
--
-- What: a manager uploads a picture through the Edge Function `gym_pictures`
-- (stored on Cloudinary); this migration adds the table that tracks them
-- ("the shelf"), lets `gym_exercise_images` point at a shelf picture as well
-- as a library one, the limits (100 on the shelf, 50 uploads per gym per day),
-- the RPCs the dashboard and the function call, and the daily purge of the
-- upload ledger.
-- Why: some exercises are not in the library pictures (owner's ask,
-- 2026-12-21).
-- Docs read 2026-12-21: Supabase (RLS, generated columns, pg_cron) and the
-- Cloudinary upload/destroy/admin API pages listed in the design.
--
-- Backward compatible: a new table, a ledger, new functions; the old
-- `set_gym_exercise_images` keeps its signature (it only refuses an exercise
-- that already holds a shelf picture: `reload_needed`), so published apps and
-- an old dashboard tab keep working.
--
-- Rules (same as 0015): RLS on; anon and authenticated lose the default
-- grants, then get back only the columns they need; authorization is by
-- gym_id only (private.can / private.my_role_in).

-- ---------------------------------------------------------------------------
-- 1. public.gym_pictures: the shelf
-- ---------------------------------------------------------------------------
create table public.gym_pictures (
  -- Made by the Edge Function (random uuid), never by the client.
  id uuid primary key,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  -- The Cloudinary public id. No gym id or name in the URL.
  public_id text generated always as ('gym-pictures/' || id::text) stored,
  width smallint not null
    constraint gym_pictures_width_range check (width between 1 and 1600),
  height smallint not null
    constraint gym_pictures_height_range check (height between 1 and 1600),
  bytes integer not null
    constraint gym_pictures_bytes_range check (bytes between 1 and 2097152),
  -- Pictures belong to the gym: a captain deleting their account keeps them.
  uploaded_by uuid references public.people (id) on delete set null,
  created_at timestamptz not null default now(),
  constraint gym_pictures_public_id_key unique (public_id),
  -- Target of the composite foreign key of gym_exercise_images (section 3).
  constraint gym_pictures_gym_id_id_key unique (gym_id, id)
);

create index gym_pictures_uploaded_by_idx on public.gym_pictures (uploaded_by)
  where uploaded_by is not null;
create index gym_pictures_gym_created_idx on public.gym_pictures (gym_id, created_at desc);

comment on table public.gym_pictures is
  'A gym''s own exercise pictures on Cloudinary (the shelf, max 100). Read: the gym''s active members (columns without bytes / uploaded_by). Write: only add_gym_picture (service role) and delete_gym_picture.';

alter table public.gym_pictures enable row level security;
revoke all on table public.gym_pictures from anon, authenticated;
grant select (id, gym_id, public_id, width, height, created_at)
  on table public.gym_pictures to authenticated;

create policy "members read their gym's pictures" on public.gym_pictures
  for select to authenticated
  using ((select private.my_role_in(gym_id)) is not null);

-- ---------------------------------------------------------------------------
-- 2. private.gym_picture_uploads: append-only ledger (one row per stored
--    upload; deleting a picture does not give uploads back)
-- ---------------------------------------------------------------------------
create table private.gym_picture_uploads (
  gym_id uuid not null references public.gyms (id) on delete cascade,
  at timestamptz not null default now()
);
create index gym_picture_uploads_gym_at_idx on private.gym_picture_uploads (gym_id, at);
alter table private.gym_picture_uploads enable row level security;
revoke all on table private.gym_picture_uploads from public, anon, authenticated;

create function private.purge_gym_picture_uploads()
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n int;
begin
  delete from private.gym_picture_uploads where at < now() - interval '2 days';
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;

revoke all on function private.purge_gym_picture_uploads() from public, anon, authenticated, service_role;

-- 0063 jobs + the ledger purge. The deploy workflow runs
-- `select public.schedule_maintenance();` after `db push`.
create or replace function public.schedule_maintenance()
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    return 'pg_cron is not enabled: nothing scheduled';
  end if;
  perform cron.schedule('purge-invite-attempts', '17 3 * * *', 'select public.purge_invite_attempts()');
  perform cron.schedule('wipe-demo-data', '43 2 * * *', 'select public.wipe_demo_data()');
  perform cron.schedule('purge-gym-activity', '29 3 * * *', 'select public.purge_gym_activity()');
  perform cron.schedule('desk-silent-check', '17 * * * *', 'select private.desk_silent_check()');
  perform cron.schedule('desk-purge', '41 3 * * *', 'select private.desk_purge()');
  perform cron.schedule('purge-coach-requests', '53 3 * * *', 'select public.purge_coach_requests()');
  perform cron.schedule('purge-body-tombstones', '59 3 * * *', 'select private.purge_body_tombstones()');
  perform cron.schedule('coach-checkins-alert', '23 * * * *', 'select private.coach_checkins_alert_run()');
  perform cron.schedule('purge-coach-threads', '7 4 * * *', 'select private.purge_coach_threads()');
  perform cron.schedule('purge-guide-usage', '13 4 * * *', 'select private.purge_guide_usage()');
  perform cron.schedule('purge-gym-picture-uploads', '31 4 * * *', 'select private.purge_gym_picture_uploads()');
  return 'scheduled';
end;
$$;

revoke all on function public.schedule_maintenance() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. gym_exercise_images accepts shelf pictures (design 4.2)
--    public_id stays the one column everybody reads and writes; two generated
--    columns split it so each kind keeps a real foreign key.
-- ---------------------------------------------------------------------------
alter table public.gym_exercise_images
  drop constraint gym_exercise_images_public_id_fkey;
drop index public.gym_exercise_images_public_id_idx;

alter table public.gym_exercise_images
  add column library_public_id text generated always as (
    case when public_id ~ '^exercises/' then public_id end
  ) stored,
  add column gym_picture_id uuid generated always as (
    case when public_id ~ '^gym-pictures/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
         then substr(public_id, 14)::uuid end
  ) stored;

alter table public.gym_exercise_images
  add constraint gym_exercise_images_library_fkey
    foreign key (library_public_id) references public.exercise_images (public_id)
    on update restrict on delete cascade,
  add constraint gym_exercise_images_gym_picture_fkey
    foreign key (gym_id, gym_picture_id) references public.gym_pictures (gym_id, id)
    on delete cascade,
  add constraint gym_exercise_images_one_source check (
    (library_public_id is not null) <> (gym_picture_id is not null)
  );

create index gym_exercise_images_library_public_id_idx
  on public.gym_exercise_images (library_public_id) where library_public_id is not null;
create index gym_exercise_images_gym_picture_idx
  on public.gym_exercise_images (gym_picture_id) where gym_picture_id is not null;

-- ---------------------------------------------------------------------------
-- 4. Limits and the upload functions (design 4.3)
-- ---------------------------------------------------------------------------
-- Shelf under 100 pictures and under 50 uploads in the last 24 hours.
create function private.check_gym_picture_limits(p_gym_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if (select count(*) from public.gym_pictures where gym_id = p_gym_id) >= 100 then
    raise exception 'shelf_full' using errcode = '23514';
  end if;
  if (select count(*) from private.gym_picture_uploads
       where gym_id = p_gym_id and at > now() - interval '24 hours') >= 50 then
    raise exception 'too_many_uploads' using errcode = '23514';
  end if;
end;
$$;

revoke all on function private.check_gym_picture_limits(uuid) from public, anon, authenticated;

-- Called by the Edge Function with the user's own JWT, before anything is
-- stored: may this person upload now?
create function public.can_upload_gym_picture(p_gym_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym_id is null or not private.can(p_gym_id, 'templates_exercises') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  perform private.check_gym_picture_limits(p_gym_id);
end;
$$;

revoke all on function public.can_upload_gym_picture(uuid) from public, anon;
grant execute on function public.can_upload_gym_picture(uuid) to authenticated;

-- Called by the Edge Function with the service role, after Cloudinary stored
-- the file. The caller was already checked by can_upload_gym_picture; the
-- limits are checked again under a per-gym lock so parallel uploads can't
-- pass together.
create function public.add_gym_picture(
  p_id uuid,
  p_gym_id uuid,
  p_person_id uuid,
  p_width int,
  p_height int,
  p_bytes int
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('gym_pictures:' || p_gym_id::text, 0));
  perform private.check_gym_picture_limits(p_gym_id);
  insert into public.gym_pictures (id, gym_id, width, height, bytes, uploaded_by)
  values (p_id, p_gym_id, p_width, p_height, p_bytes, p_person_id);
  insert into private.gym_picture_uploads (gym_id) values (p_gym_id);
end;
$$;

revoke all on function public.add_gym_picture(uuid, uuid, uuid, int, int, int)
  from public, anon, authenticated;
grant execute on function public.add_gym_picture(uuid, uuid, uuid, int, int, int) to service_role;

-- The shelf for staff: sizes and "used by N exercises" (bytes is not a column
-- members can read).
create function public.list_gym_pictures(p_gym_id uuid)
returns table (
  id uuid,
  public_id text,
  width int,
  height int,
  bytes int,
  created_at timestamptz,
  used_by int
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym_id is null or not private.can(p_gym_id, 'templates_exercises') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query
    select p.id, p.public_id, p.width::int, p.height::int, p.bytes, p.created_at,
           (select count(distinct g.exercise_id)::int
              from public.gym_exercise_images g
             where g.gym_id = p.gym_id and g.gym_picture_id = p.id)
      from public.gym_pictures p
     where p.gym_id = p_gym_id
     order by p.created_at desc, p.id;
end;
$$;

revoke all on function public.list_gym_pictures(uuid) from public, anon;
grant execute on function public.list_gym_pictures(uuid) to authenticated;

-- Removes a picture from the shelf and from every exercise that used it.
-- Returns the public id so the Edge Function can destroy the Cloudinary file.
-- The cascade is quiet; one `exercise_pictures_saved` row per changed
-- exercise is written afterwards, with the deleting person as actor (like a
-- save from the dashboard).
create function public.delete_gym_picture(p_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_public text;
  v_ex text[];
  v_e text;
begin
  select gym_id, public_id into v_gym, v_public
    from public.gym_pictures where id = p_id;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if not private.can(v_gym, 'templates_exercises') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select coalesce(array_agg(distinct exercise_id), '{}') into v_ex
    from public.gym_exercise_images where gym_id = v_gym and gym_picture_id = p_id;

  perform set_config('azm.activity_suppress', 'on', true);
  delete from public.gym_pictures where id = p_id;
  perform set_config('azm.activity_suppress', 'off', true);

  foreach v_e in array v_ex loop
    perform private.log_exercise_pictures(v_gym, v_e);
  end loop;
  return v_public;
end;
$$;

revoke all on function public.delete_gym_picture(uuid) from public, anon;
grant execute on function public.delete_gym_picture(uuid) to authenticated;

-- Weekly sweep (desk_api admin_gym_picture_sweep): drops the pictures of gyms
-- closed more than 30 days ago, then returns every live public id so the
-- caller can destroy Cloudinary files that have no row.
create function public.gym_picture_sweep()
returns setof text
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform set_config('azm.activity_suppress', 'on', true);
  delete from public.gym_pictures
   where gym_id in (select id from public.gyms where deleted_at < now() - interval '30 days');
  perform set_config('azm.activity_suppress', 'off', true);
  return query select p.public_id from public.gym_pictures p;
end;
$$;

revoke all on function public.gym_picture_sweep() from public, anon, authenticated;
grant execute on function public.gym_picture_sweep() to service_role;

-- ---------------------------------------------------------------------------
-- 5. Saving an exercise's pictures
-- ---------------------------------------------------------------------------
-- 0031 body, but the list may hold library ids and the gym's own shelf ids.
-- A picture of another gym is a foreign-key error, a URL a check error.
create function public.set_gym_exercise_pictures(
  p_gym_id uuid,
  p_exercise_id text,
  p_public_ids text[]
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
  if p_exercise_id is null or p_public_ids is null
     or coalesce(array_ndims(p_public_ids), 1) <> 1
     or array_position(p_public_ids, null) is not null then
    raise exception 'invalid_list' using errcode = '22023';
  end if;
  if cardinality(p_public_ids) > 6 then
    raise exception 'too_many_pictures' using errcode = '23514';
  end if;
  if (select count(distinct x) from unnest(p_public_ids) as x) <> cardinality(p_public_ids) then
    raise exception 'duplicate_picture' using errcode = '22023';
  end if;

  if cardinality(p_public_ids) > 0 then
    perform set_config('azm.activity_suppress', 'on', true);
  end if;
  delete from public.gym_exercise_images
   where gym_id = p_gym_id and exercise_id = p_exercise_id;

  perform set_config('azm.activity_suppress', 'off', true);
  insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position)
  select p_gym_id, p_exercise_id, t.public_id, t.ord::smallint
    from unnest(p_public_ids) with ordinality as t (public_id, ord);
end;
$$;

revoke all on function public.set_gym_exercise_pictures(uuid, text, text[]) from public, anon;
grant execute on function public.set_gym_exercise_pictures(uuid, text, text[]) to authenticated;

-- 0031 body + one refusal: an old dashboard tab (or an old Desk) drops shelf
-- ids when it loads, so saving would wipe them. It must reload instead.
create or replace function public.set_gym_exercise_images(
  p_gym_id uuid,
  p_exercise_id text,
  p_public_ids text[]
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
  if p_exercise_id is null or p_public_ids is null
     or coalesce(array_ndims(p_public_ids), 1) <> 1
     or array_position(p_public_ids, null) is not null then
    raise exception 'invalid_list' using errcode = '22023';
  end if;
  if cardinality(p_public_ids) > 6 then
    raise exception 'too_many_pictures' using errcode = '23514';
  end if;
  if (select count(distinct x) from unnest(p_public_ids) as x) <> cardinality(p_public_ids) then
    raise exception 'duplicate_picture' using errcode = '22023';
  end if;
  if exists (
    select 1 from public.gym_exercise_images
     where gym_id = p_gym_id and exercise_id = p_exercise_id and gym_picture_id is not null
  ) then
    raise exception 'reload_needed' using errcode = '22023';
  end if;

  if cardinality(p_public_ids) > 0 then
    perform set_config('azm.activity_suppress', 'on', true);
  end if;
  delete from public.gym_exercise_images
   where gym_id = p_gym_id and exercise_id = p_exercise_id;

  perform set_config('azm.activity_suppress', 'off', true);
  insert into public.gym_exercise_images (gym_id, exercise_id, public_id, position)
  select p_gym_id, p_exercise_id, t.public_id, t.ord::smallint
    from unnest(p_public_ids) with ordinality as t (public_id, ord);
end;
$$;

revoke all on function public.set_gym_exercise_images(uuid, text, text[]) from public, anon;
grant execute on function public.set_gym_exercise_images(uuid, text, text[]) to authenticated;
