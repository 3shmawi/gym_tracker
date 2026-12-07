-- Delete a gym's own exercise (docs/designs/exercise_sections.md, "Delete").
--
-- 0032 only let staff archive a gym exercise. Owners asked for a real delete,
-- and a section whose exercises were all archived looked empty ("0 exercises")
-- but could not be deleted (the archived rows still pointed at it).
--
--   * The owner or a captain with `templates_exercises` may delete a gym
--     exercise of their gym, archived or not. Plans that use it keep it (a
--     plan stores the exercise's name and targets itself, 0007); its
--     pictures, video and steps are deleted with it.
--   * Deleting a section also deletes the archived exercises in it (they are
--     not shown anywhere). Live exercises, sub-sections and placements still
--     block the delete (foreign keys, 0032).
--
-- Backward compatible: one grant, one policy, two triggers. The published app
-- only reads these tables. Ids stay unique: a new id carries the time
-- (newGymExerciseId), so a deleted id is not handed out again in practice.

grant delete on table public.gym_exercises to authenticated;

create policy "staff remove gym exercises" on public.gym_exercises
  for delete to authenticated
  using ((select private.can(gym_id, 'templates_exercises')));

-- A deleted gym exercise takes its pictures, video and steps with it. The
-- media triggers of 0031 stay quiet: one deleted exercise is not three
-- "pictures saved / video removed / steps saved" lines in the activity log.
-- Runs only for rows the delete policy let through.
create function private.gym_exercises_after_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_prev text := coalesce(current_setting('azm.activity_suppress', true), 'off');
begin
  perform set_config('azm.activity_suppress', 'on', true);
  delete from public.gym_exercise_images where gym_id = old.gym_id and exercise_id = old.id;
  delete from public.gym_exercise_videos where gym_id = old.gym_id and exercise_id = old.id;
  delete from public.gym_exercise_steps where gym_id = old.gym_id and exercise_id = old.id;
  perform set_config('azm.activity_suppress', v_prev, true);
  return old;
end;
$$;

create trigger gym_exercises_after_delete
  after delete on public.gym_exercises
  for each row execute function private.gym_exercises_after_delete();

-- A section's archived exercises go with it (before the row goes, so the
-- foreign key only sees the live ones). Runs only for sections the delete
-- policy let through.
create function private.gym_exercise_sections_before_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.gym_exercises
   where gym_id = old.gym_id and section_id = old.id and archived_at is not null;
  return old;
end;
$$;

create trigger gym_exercise_sections_before_delete
  before delete on public.gym_exercise_sections
  for each row execute function private.gym_exercise_sections_before_delete();

revoke all on function private.gym_exercises_after_delete() from public, anon, authenticated;
revoke all on function private.gym_exercise_sections_before_delete() from public, anon, authenticated;

comment on table public.gym_exercises is
  'Exercises a gym wrote itself (gx_ ids, max 500 per gym, archived included). Read: the gym''s active members. Write and delete: owner/captain with templates_exercises. Deleting one deletes its pictures, video and steps; deleting a section deletes its archived exercises.';
