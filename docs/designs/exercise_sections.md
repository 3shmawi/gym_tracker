# Design: exercises grouped in sections, gym sections and gym exercises

Status: **phase 1, phase 2 (dashboard) and the Q3 app picker built**; the
picker is behind `Flags.gymExerciseSections` (off until turned on per gym). Phase 2 decided 2026-12-06 (Q1–Q3
answered); its spec is below ("Phase 2 spec") and was built as written, with
the small decisions listed at its end.

## Phase 1 (UI only, no backend) — group the Exercises page by muscle
- The Exercises page shows one collapsible section per muscle group, in a
  fixed order: Chest, Back, Shoulders, Legs, Arms, Core, then "Written by you"
  (exercises typed into plans, `ex-…`). Each header shows the count and how
  many have the gym's pictures/video.
- Search and the filters (All / Has your media / No pictures / No video) work
  across sections; empty sections hide; a "jump to" row of section chips at
  the top (scrolls, phone friendly).
- The plan editor's "Add exercise" picker uses the same sections.

Sub-sections for the library (a fixed map in
`dashboard/src/exercises/sections.ts`; `dashboard/test/sections.test.ts`
fails when a library id has no place): Chest → Upper / Middle / Flies &
cables; Back → Width (pulldowns, pull-ups) / Thickness (rows); Shoulders →
Front / Side / Rear / Traps; Arms → Biceps / Triceps / Forearms; Legs →
Quads / Hamstrings / Calves; Core (no sub-sections). A section with one
sub-section shows no sub-heading.

## Phase 2 (backend) — the gym's own sections and exercises
Owner/captains (with `templates_exercises`, see gym_staff_roles.md) can:
- **Add a section or a sub-section inside one** (Arabic + English name, e.g.
  "Warm-up", "Cardio", "Glutes"), rename it, reorder it, delete it when empty.
- **Add an exercise to a section**: Arabic + English name, default sets / reps /
  rest / weight step, unit (kg, lb, seconds), optional pictures (library
  search, as today) and a YouTube video (as today).
- **Move** any exercise (library or own) to another section, for this gym only.
  Library exercises can be hidden from the gym's list, never deleted.

Data (migration, new tables, RLS + pgTAP):
- `gym_exercise_sections (id uuid, gym_id, parent_id null → a section, a
  non-null → a sub-section (2 levels only), name_ar, name_en, position,
  created_at)` — 1–40 characters each, at most 50 per gym.
- `gym_exercises (id text 'gx-…', gym_id, section_id, name_ar, name_en, sets,
  reps, rest_seconds, step, unit, archived_at)` — at most 500 per gym; ids
  never reused.
- `gym_exercise_placement (gym_id, exercise_id, section_id, hidden)` for
  library exercises moved or hidden.
- Read: active members of the gym (the app shows the names); write: owner +
  captains with the permission. Rows stamp `updated_by` (there is no activity-log table).
- The app: a gym member's plan already carries exercise names for non-library
  ids, so trainees see gym exercises through their plan with no app release.
  A later app release can show the gym's sections in the app's exercise
  picker for members allowed to build their own plan (Q3).

## Questions for the owner
- **Q1** ✅ answered: sections have **sub-sections** where a muscle has
  several targets (e.g. Legs → Quads / Hamstrings / Calves).
- **Q2** ✅ answered: exercises typed into plans (`ex-…`) **stay as they are**
  (same id, so plans, workout history and their pictures / video / steps are
  untouched). `gym_exercise_placement` accepts `ex-…` ids as well as library
  ids, so a captain can **move one into a section** ("Move to section"); the
  rest stay in "Written by you". Nothing is converted automatically.
- **Q3** ✅ answered: **yes, as a second step**. Phase 2 ships on the dashboard
  first (trainees already see gym exercises through their plans). Then an app
  release shows the gym's sections and exercises in the app's exercise picker
  for members allowed to build their own plan, behind
  `Flags.gymExerciseSections` (turn it on one gym at a time). It reads the
  same tables members already read: no new access rules.

## Phase 2 spec (approved 2026-12-06 by the owner's standing go-ahead: "take the recommendations")

### Decisions
- **Ids.** A gym exercise id is `gx_` + 6–20 base36 characters (`gx_m3k9w2a1`).
  It matches the plan id rule (`^[A-Za-z0-9_-]{1,64}$`) and the media tables'
  id rule (`[a-z][a-z0-9_]*`), so pictures (0015), video (0017) and steps
  (0029) work for it with no change. Ids are never reused: rows are never
  deleted (archive instead), the key is global.
- **Units** are the plan's own (`kg`, `plate`, `reps`, `seconds`): plans have
  no `lb`. Targets use the plan limits (sets 1–10, reps 1–100, rest 0–600 in
  15 s steps, weight step 0.5/1/1.25/2/2.5/5 … ≤ 50), names 1–40 characters
  per language, Arabic, English or both (the plan name rule).
- **Where things show** on the Exercises page, in this order: the gym's own
  sections (their order, sub-sections inside), then the built-in muscle
  sections with every library exercise the gym didn't move or hide, then
  "Written by you" (`ex-…` not moved), then "Hidden" (collapsed; to unhide).
  Built-in sections can't be renamed or deleted.
- **Moving.** Any library or `ex-…` exercise can be placed in a gym section or
  sub-section (`gym_exercise_placement`, Q2); "Back to its own section" deletes
  the placement. Library exercises can be hidden, never deleted. Gym
  exercises (`gx_`) move by changing their `section_id`, and are archived
  (gone from the list and the picker; plans that use one keep it).
- **Delete a section** only when empty (no sub-sections, exercises or
  placements): foreign keys `on delete restrict`; the dashboard shows
  "Empty the section first".
- **Who:** read = any active member or staff of the gym
  (`private.my_role_in(gym_id) is not null`); write = `private.can(gym_id,
  'templates_exercises')`. There is no activity-log table: rows stamp
  `updated_by` / `updated_at` with a guard trigger like 0015.
- **App.** A gym exercise in a member's plan already shows by its name; the
  guide opens for it like for `ex-…` (pictures / video / steps). Q3's app
  picker comes later behind `Flags.gymExerciseSections`.

### Data (migration 0032_gym_exercise_sections.sql)
- `gym_exercise_sections (id uuid pk, gym_id, parent_id uuid null → sections
  on delete restrict, name_ar, name_en, position int 1–1000, created_at,
  updated_at, updated_by)`. Trigger: parent in the same gym and top-level
  (2 levels only); `parent_id` and `gym_id` never change; ≤ 50 per gym.
- `gym_exercises (id text pk, gym_id, section_id uuid not null → sections on
  delete restrict, name_ar, name_en, sets, reps, rest_seconds, step numeric,
  unit, position, archived_at, created_at, updated_at, updated_by)`.
  Trigger: section in the same gym; `id`/`gym_id` never change; ≤ 500 per gym
  (archived included). No delete grant.
- `gym_exercise_placement (gym_id, exercise_id, section_id uuid null →
  sections on delete restrict, hidden bool, pk (gym_id, exercise_id))`;
  `exercise_id` is a library-shaped or `ex-…` id, never `gx_…`; section in the
  same gym; a row is either placed or hidden (or both: hidden wins);
  ≤ 1000 per gym.
- pgTAP `gym_exercise_sections_rls.test.sql`: anon nothing; member reads own
  gym only, writes nothing; owner and captain with the permission write;
  captain without it can't; other gym can't; 3rd level refused; cross-gym
  parent / section refused; limits; non-empty delete refused; hostile names.

### Decisions made while building
- The database tests are one file per table (`gym_exercise_sections_rls`,
  `gym_exercises_rls`, `gym_exercise_placement_rls`), because
  `test/security/supabase_backend_test.dart` wants a file per table.
- The placement table also stamps `created_at`, `updated_at`, `updated_by`.
- Names are saved with both languages filled (the plan rule); sets, rest, step
  and unit are selects, reps a number field.
- PostgREST has no upsert here (`gym_id`, `exercise_id` have no update grant):
  the repository updates, then inserts, and updates again on a race (23505).
- `moveSection` renumbers 1..n and writes only the rows that changed.
- An archived gym exercise page is read only, with a note.
- If the gym's sections fail to load, the Exercises page shows the phase 1
  layout with a banner and **Try again**; New exercise is off.

### Delete (migration 0033, 2026-12-07, asked by the owner)
Archive alone was not enough: owners wanted a gym exercise gone, and a section
whose exercises were all archived showed "0 exercises" yet could not be deleted.
- The owner or a captain with `templates_exercises` may delete a gym exercise,
  archived or not (delete grant + policy). Plans that use it keep it (a plan
  stores the name and targets). An after-delete trigger deletes its pictures,
  video and steps, with the activity log quiet.
- Deleting a section first deletes its archived exercises (before-delete
  trigger); live exercises, sub-sections and placements still block it.
- "Ids are never reused" now rests on the id itself: a new `gx_` id carries the
  time in milliseconds, so a deleted id does not come back.
- Dashboard: **Delete** next to **Archive** on the exercise page (and alone on
  an archived one), with a confirmation; on success it goes back to the list.
