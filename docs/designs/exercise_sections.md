# Design: exercises grouped in sections, gym sections and gym exercises

Status: **phase 1 built** (dashboard, UI only, no backend). **Phase 2 is a
draft**: it needs the owner's answers to Q2 and Q3 and an approved spec
(`/egm:egm-review`) before any code.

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
  captains with the permission. Changes go to the activity log.
- The app: a gym member's plan already carries exercise names for non-library
  ids, so trainees see gym exercises through their plan with no app release.
  A later app release can show the gym's sections in the app's exercise
  picker for members allowed to build their own plan (Q3).

## Questions for the owner
- **Q1** ✅ answered: sections have **sub-sections** where a muscle has
  several targets (e.g. Legs → Quads / Hamstrings / Calves).
- **Q2** Should exercises already typed into plans (`ex-…`) become gym
  exercises automatically (put in a section the captain picks), or stay as they
  are?
- **Q3** Should trainees who build their own plan in the app see the gym's
  exercises and sections there? (Needs an app release.)
