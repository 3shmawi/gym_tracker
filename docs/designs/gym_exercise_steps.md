# Design: the gym writes an exercise's steps

Status: **approved 2026-12-06**. Owner answers (2026-12-06): the gym's steps
**replace** the app's built-in steps; a captain fills **Arabic, English or
both**. Correction at build time: the backend has no activity-log table, so a
save stamps `updated_by` / `updated_at` with a guard trigger (like 0015)
instead of writing a log row. Built in migration `0029_gym_exercise_steps.sql`
and the dashboard (D2); the app side is a separate change.

## Problem
On the dashboard's exercise page the owner or a captain picks the pictures
(0015) and the YouTube video (0017) members see, but the how-to **steps** come
only from the app's bundled catalog (`exercise_catalog.dart`, 2–3 steps per
library exercise). A gym can't change them, and exercises written into plans
(`ex-…`) have no steps at all.

## What the user sees
- **Dashboard, exercise page**: a third card, "Steps", under Pictures and
  Video. It starts with the gym's steps, or the app's steps (greyed, "The
  app's steps") when the gym wrote none. Edit → a list of steps (1–8), each
  with an Arabic and an English box; add, remove, move up/down; Save; "Use the
  app's steps" removes the gym's. Same save bar, leave-guard and refused /
  offline messages as pictures. `ex-…` exercises start empty.
- **Exercises list**: a "Steps: yours" badge next to the pictures and video
  badges.
- **App, exercise guide** (`exercise_guide_page.dart`): the gym's steps when
  the member's gym has any for that id, else the bundled ones. A step written
  in one language shows that text in either app language (same rule as plan
  names). Plan exercises (`ex-…`) with gym steps get a steps section they
  don't have today. **Needs an app release**; until then members keep seeing
  the bundled steps (nothing breaks).

## Data (migration `0029_gym_exercise_steps.sql`)
```
gym_exercise_steps (
  gym_id      uuid  → gyms, on delete cascade
  exercise_id text  -- same check as gym_exercise_images (library id or ex-…)
  position    smallint check 1..8
  updated_by  uuid  → people, set by the trigger
  text_ar     text  check length ≤ 300, trimmed
  text_en     text  check length ≤ 300, trimmed
  check (text_ar <> '' or text_en <> '')
  created_at, updated_at  timestamptz default now(), stamped by the trigger
  primary key (gym_id, exercise_id, position)
)
```
- RLS on. Read: active members and staff of the gym (the same policy as
  `gym_exercise_videos`). Insert/update/delete: `private.can(gym_id,
  'templates_exercises')` (owner + captains with that permission, 0028).
- Save is one RPC, `set_gym_exercise_steps(p_gym, p_exercise, p_steps jsonb)`,
  like `set_gym_exercise_images`: checks the permission, validates the whole
  list (≤ 8, lengths, no control characters), deletes and inserts in one
  transaction. An empty list removes the gym's steps. `updated_by` and
  `updated_at` are stamped by the guard trigger `private.gym_exercise_steps_guard()`
  (no activity-log table exists).
- At most 500 exercises with steps per gym (the trigger refuses the 4001st row,
  500 x 8), so a gym can't fill the table.
- pgTAP `supabase/tests/gym_exercise_steps_rls.test.sql`: anon reads/writes
  nothing; a member reads only their gym; a captain without the permission and
  a member of another gym can't write; limits and hostile text are refused.

## App (Flutter, layered)
- `GymMedia` gets `stepsFor(exerciseId)`; `SupabaseGymMediaRepository` reads
  `gym_exercise_steps` with the pictures and videos (same `guard`, same cache,
  bad rows dropped like pictures).
- `exercise_guide_page.dart` passes the gym's steps to the view when present.
- Tests: repository parse (hostile rows), guide view with gym / bundled /
  one-language steps, integration flow, `screensUiTests` for the new state.

## Dashboard
- `src/exercises/media.ts`: `steps(gymId, exerciseId)` read, `saveSteps(...)`
  through the RPC, and `stepsProblem` (client-side limits); the list reads
  only the ids that have steps (for the "Steps: yours" badge); the app's
  built-in steps are copied into `src/exercises/library.ts` by the generator; `test/media.test.ts` for hostile input (empty, too long, 9 steps,
  injection-like text rendered as text).
- `ExercisePage.tsx` Steps card; strings in `en.ts` / `ar.ts`; e2e + axe.

## Privacy and docs
Steps are coaching text, not personal data; nothing logs the text. The
dashboard has no analytics, so no event is sent (the app side may add
`exercise_steps_saved { count }` later, never the text). Update
`docs/features/dashboard.md` (D2), `docs/features/exercise_library.md` (with the
app change) and `docs/security.md`.

## Out of scope
Steps for the gym's own exercises/sections (exercise_sections.md phase 2) use
this same table when that ships.
