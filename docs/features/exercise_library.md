# Feature: exercise library

A shared list of exercises the plan editor can pick from. Each has a stable
id, names in Arabic and English, a muscle group, the equipment it needs and
2–3 short steps. Free text stays as the fallback. For trainees (and solo
members); captains work in the dashboard (decision doc §20).

Design: https://claude.ai/artifact/26EDAr572B4Qr8eBLB4D75 (top row, approved
Nov 2026). Pictures: every exercise has a drawing (some are drawings of a similar
exercise; `docs/features/exercise_images.md`). A gym's captain can choose
other pictures (several per exercise, from the shared picture library); the
exercise screen then shows them first: `docs/features/gym_exercise_images.md`.

## What it does
- **Plan editor → "Add an exercise"** opens a sheet: *Pick from the library*
  or *Write your own*.
- **`/library?day=<dayId>`**: search (Arabic or English), muscle chips, an
  equipment filter, rows with picture, names, muscle, equipment and *Add* /
  *Added*. "Can't find it? Write your own" is always there; with no result it
  is the main action and keeps what was typed.
- **`/library/<exerciseId>[?day=<dayId>]`**: the exercise screen: picture,
  names, muscle, equipment, the steps, and (from the picker) *Add to {day}*
  with its starting targets. Also reachable from a plan exercise's
  "How to do this exercise" link (only for library exercises).
- Adding puts the exercise at the end of the day **with the library's id and
  starting targets** (the same as `PlanTemplates`). The same exercise may be in
  several days, not twice in one (`PlanEditError.duplicate`).
- Rights: adding needs the right to change the plan's structure
  (`PlanPermissions.editStructure`); without it the picker says the captain
  manages the exercises. Reading an exercise is always allowed. Same rules as
  the editor (full day, `save_plan` for gyms; the day of a workout in
  progress is editable like any other).

## Exercises beyond the templates
Added 2026-11-22 (field test: a coach moved a member to free weights, and the
library had only the machine versions): `flat_barbell_press` (بار مستوي),
`incline_db_press` (دمبل عالي), `barbell_row` (بار ضهر منحني), `pull_ups`
(عقلة, reps only), `alternating_cable_row` (سحب أرضي تبادل, machine plate).
Picked from the library, they keep these ids, so their history stays matched
when they are added to another day later.

`plank` (بلانك, 2026-11-23) is logged in **seconds** (3 × 30 s); Move
games' plank rounds save to it (docs/designs/plank_hold.md).

## Cardio
Eight entries in the `cardio` muscle group (treadmill, outdoor run and walk,
stationary bike, elliptical, rowing machine, stair climber, jump rope): 1
round, 60 s rest, a time or distance target, no drawing yet (placeholder).
Without the flag `cardio` (off) they are not listed or searchable, the Cardio
chip is hidden, a cardio exercise's page has no *Add* button and *Write your
own* doesn't ask "Weights / Cardio"; an id already in a plan is always found.
See [workout.md → Cardio](workout.md).

## Gym steps

The guide screen shows the steps the member's gym wrote for the exercise in
place of the library's built-in ones, with a small "From your gym" caption.

| Source | Shown when |
|---|---|
| `gym_exercise_steps` (migration 0029, `GymMedia.stepsFor`) | the gym wrote at least one step for the exercise |
| Library steps (`LibraryExercise.steps`) | the gym has none: as before, no caption |

- Rows: `exercise_id, position (1-8), text_ar, text_en`, each text at most
  300 characters, trimmed, at least one not empty. `GymExerciseStep.tryParse`
  drops any row outside the rules; at most 8 steps per exercise, a position
  once, 4000 rows per gym (`GymMedia.maxStepRows`).
- One-language rule: a step written in one language shows in both (the empty
  side is filled with the other when the row is read, as plan names).
- Steps come with the gym's pictures and videos (same cache copy, same
  fetch). A failure of the steps read alone (table not live yet, network) gives
  no steps: pictures and videos still load; the error goes to monitoring, never
  the text.
- A gym's own exercises (`gx_` + 6-20 base36 characters, made in the dashboard,
  `docs/designs/exercise_sections.md`) count as custom ids like `ex-...`:
  `GymMedia.isCustomId` accepts them, so `/library/gx_...` shows the same gym
  guide (pictures, video, steps) and "not in the library" without gym data.
- Plan-written exercises (`ex-...` ids, not in the library): if the gym has
  steps, pictures or a video for the id, `/library/<id>` shows a guide with the
  name from the member's plan ("Exercise" if not found), the gym's pictures
  (placeholder when none), video and steps; no muscle, equipment or add
  button. Otherwise it is "not in the library" as before. The guide button on
  the plan exercise screen and the history screen's how-to show under the same
  rule (`GymMedia.hasGuideContent`).
- Analytics: `library_exercise_viewed` gains `custom: true` for a plan-written
  exercise (no id, no name).
- Tests: `test/features/gym/data/gym_media_data_test.dart` (parse, hostile
  rows, order, caps, repository incl. steps failure),
  `test/features/library/presentation/exercise_guide_view_test.dart` (caption,
  fallback, one-language, custom; `exercise_guide_gym_steps` and
  `exercise_guide_custom_gym_steps` goldens), `library_flows_test.dart` (real
  router, custom ids), `test/security/deep_link_test.dart` (`/library/ex-...`).

## Stable ids: why history stays matched
History is matched to an exercise by id. The catalog is seeded with **every
exercise of `PlanTemplates`, same id, names and targets**
(`exercise_catalog_test.dart` fails if they drift). Adding "Pec Deck" from the
library to a new day gives it the id `pec_deck`, so its progress and last
weight continue. Rules for the catalog: an id is `snake_case`, **never changed
and never reused for another exercise**; to add one, append an entry in
`lib/features/library/data/exercise_catalog.dart` (both names, muscle,
equipment, 2–3 steps ≤ 140 characters each) — the test checks the shape.
Exercises the member writes keep getting `ex-<time>` ids.

## Architecture (layered)
```
lib/features/library/
  domain/entities/library_exercise.dart   LibraryExercise, MuscleGroup, Equipment
  domain/repositories/exercise_library.dart  ExerciseLibrary (all, byId)
  domain/usecases/search_exercises.dart   SearchExercises (normalizes, filters)
  data/exercise_catalog.dart              the content (23 exercises)
  data/catalog_exercise_library.dart      ExerciseLibrary over the catalog
  data/exercise_images.dart               which exercises have a picture + the licence manifest
  presentation/                           LibraryView/Page, ExerciseGuideView/Page,
                                          add-exercise sheet, illustration
```
`ExerciseLibrary` is the seam for moving the list to the server later (one
list for every gym) without touching screens. `EditPlan.addLibraryExercise` and
`PlanEditorController.addLibraryExercise` do the add.

## Search
`SearchExercises.normalize`: lower case, no Arabic diacritics or tatweel, alef
variants → ا, ى → ي, ة → ه, control and bidi characters removed, spaces
collapsed; at most 60 characters count. Every word must appear in the English
or Arabic name; names starting with the first word come first. The text is
only compared: never stored, never sent to analytics.

## States
The library is bundled, so there is no loading, error or offline state of its
own (it works offline; the global offline banner still shows). Other states:
no results, an exercise already in the day, an unknown exercise ("isn't in the
library"), an unknown day, a gym that keeps the exercises to the captain, a
full day (toast).

## Analytics events
| Event | When | Properties |
|---|---|---|
| `library_opened` | The picker opens | none |
| `library_exercise_viewed` | An exercise screen opens | `muscle` (`chest`/`back`/`shoulders`/`arms`/`legs`/`core`/`cardio`), or `custom: true` for a plan-written exercise |
| `library_custom_chosen` | "Write your own" from the picker | none |
| `library_gym_exercise_added` | A member adds one of the gym's own exercises (`gx_…`) | `from_gym_section: true` when added from a gym section (not from a search); never an id or a name |
| `plan_exercise_added` | An exercise was added (existing event) | `days`, `source` (`library` / `custom`), `kind` (`cardio` / `strength`, custom only) |
| `plan_change_refused` | The gym's rights refused it (existing event) | `kind` |

No search text, names or ids typed by the member are sent
(`test/security/exercise_library_test.dart`).

## Gym sections in the picker (Q3)
Design: `docs/designs/exercise_sections.md` (Q3). Behind
`Flags.gymExerciseSections` (`gym_exercise_sections`), off by default.
- **Who sees it:** a member who is in a gym (active membership) and may build
  their own plan (the picker already needs it). Solo members, the flag off, a
  catalog that is still loading or failed to load: the picker is exactly the
  library alone (a failure is reported once by the repository, nothing is shown).
- **What:** the gym's sections (`gym_exercise_sections`), its own exercises
  (`gym_exercises`, `gx_…`, archived ones dropped) and its placements
  (`gym_exercise_placement`), read by `SupabaseGymCatalogRepository`
  (`activeGymCatalogProvider`, loaded again when the active gym changes and each time the picker opens). Rows
  outside the database's rules are dropped when read.
- **Order** (`arrangeGymPicker`): one group per top-level section in the gym's
  order; inside it the exercises directly in the section first (the gym's own,
  then library exercises moved there, in the library's order), then each
  sub-section with its sub-heading. Empty sections are left out. Exercises
  written into plans (`ex-…`) moved by a captain are not in the library, so
  they do not show here.
- **Search:** with a word typed (and no muscle or equipment filter) the groups
  give way to a "Your gym" group with the gym's own exercises whose name fits
  (same Arabic folding as the library search, `SearchExercises.byName`), above
  the library results. With a muscle or equipment filter the gym's exercises
  are not shown (they have neither).
- **Hidden rule:** a library exercise the gym hid is removed from the whole
  picker (groups, search, filters), never deleted.
- **Adding** a gym exercise reuses `addLibraryExercise` (same duplicate / day
  full rules) with an `Exercise` built from the row: id, name, sets,
  reps, rest, weight step, unit. Its guide opens like a plan-written exercise.
- **Rollout:** deploy the app, then turn the flag on for one gym in PostHog,
  check its picker, then widen.
- **Tests:** `test/features/gym/domain/gym_catalog_test.dart` (parse good and
  hostile rows, `arrangeGymPicker`), `test/features/gym/data/gym_catalog_data_test.dart`
  (rows, missing table, error, crafted gym id),
  `library_view_test.dart` (groups, "Your gym", Arabic, `screensUiTests`
  states `library_gym_groups` and `library_gym_search`),
  `library_gym_flows_test.dart` (real router: add with the gym's targets,
  search, hidden gone, flag off, failed catalog, solo).

## Docs read (2026-11-03)
- **go_router 18.1.2** (`pubspec.lock`), its source in the pub cache: nested
  routes and `state.uri.queryParameters`. Finding: go_router itself throws a
  `FormatException` for any link whose **query** has invalid percent-encoding
  (`?day=%FF`), inside `GoRouteInformationProvider._valueHasChanged`, before our
  code runs, and for every route. This was solved by `LinkGuard`
  (`lib/core/router/link_guard.dart`, installed in `bootstrap.dart` before the
  router exists): such links are dropped before go_router and Flutter see them.
- **Flutter 3.47.8** `Semantics` / `ExcludeSemantics`: decorative pictures are
  excluded (the name beside them already says what it is).
- Unicode: Arabic letter variants are unified by our own small table (see
  Search); no package was added.

## Tests
- Pictures: `exercise_images_test.dart` (ids, manifest and files agree, complete
  entries, no banned licence, the licenses page lists every attribution),
  `exercise_illustration_test.dart` (picture or placeholder for every exercise).
- Unit: catalog integrity and sync with `PlanTemplates`, `SearchExercises`
  (spellings, ranking, filters, hostile text), `EditPlan.addLibraryExercise`.
- Widget: `LibraryView`, `ExerciseGuideView`, the add sheet (`screensUiTests`,
  32 variants + goldens each: library, filtered, added, equipment, no results,
  sheet, guide, guide with add, added, long steps, not found).
- Flows on the real router: add, same exercise in another day, read then add,
  "write your own" with the typed text, a day in progress, a gym without the
  right, crafted ids and days (the day in progress takes an exercise).
- Security: new routes in `test/security/deep_link_test.dart`; the library
  stays offline and sends fixed words only (`exercise_library_test.dart`).
- Integration: `integration_test/flows/build_plan_flow.dart` writes one
  exercise by hand and picks one from the library.

## Not done here
- Real drawings for the 4 substitute pictures (`exercise_images.md`).
- A link to the steps from the workout screen.
- Captain tools (copy a plan, templates, one change for one member): the
  dashboard, decision doc §20 (needs `plan_templates` and `plans.template_id`).
- A server-side catalog; more exercises (the seed is the 23 in the templates).

## Demo & post
Hook: "Can't remember how to do it? It's in the app."
Scenario (integration test `build_plan_flow`): build a plan → add an exercise
by writing it → *Add an exercise* → *Pick from the library* → *Arms* → search
"rope" → *Add* → back on the day, both exercises are there → edit targets → start.
Captions: EN "Pick the exercise from the library, with steps. Or write your own." ·
AR "اختار التمرين من المكتبة ومعاه الخطوات. أو اكتبه بنفسك."
Hashtags: #Azm #GymApp #Flutter #BuildInPublic
