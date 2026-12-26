# Design: cardio in the plan and the workout (time and distance)

*   **Status:** Approved by the project owner, 2026-12-23
*   **Date:** 2026-12-23

## Overview

A plan can hold cardio next to the lifts: "Bike 20 min", "Run 5 km",
"Row 2000 m", "5 km in under 30 min". A member writes it in their own plan; a
coach or captain prescribes it on the web. In the workout the member logs the
time, the distance, or both, with a stopwatch or by typing. Progress shows the
distance, the time and the pace.

**Words used here**
- **Cardio exercise:** a plan exercise whose `unit` is `cardio`. Everything
  else (kg, plate, reps, seconds) is a **strength** exercise here, the plank
  included.
- **Round:** one set of a cardio exercise. Most cardio has one round;
  "3 × 500 m" has three.
- **Target:** what the plan asks for: a time, a distance, or both.
- **Result:** what the member logged for one round.
- **Best round:** of one exercise in one workout: the longest distance; when two
  are equal, the shorter time (a round with a time before one without); with no
  distance at all, the longest time.
- **Same distance:** equal after rounding to the nearest 100 m. Below 100 m,
  equal exactly. "Longer" uses the same rounding everywhere.
- **Bare set:** a set without time and distance, logged by an old app on a
  cardio exercise.
- **Old app:** a published version that doesn't know cardio.
- **Manager, client, gym plan, personal plan:** as in
  `docs/designs/coach_exercise_notes.md`.

## The Problem

- The library has no cardio, and a plan can't say "20 minutes" or "5 km".
  Members write "Treadmill" as a kg exercise and log numbers that mean nothing.
- `ExerciseUnit.seconds` is a hold: at most 100 seconds as a target
  (`plan_problem`), 999 as a result, no distance.
- A coach who wants cardio has to write it in a note.

## Goals

1. A cardio exercise in a personal plan, a gym plan and a template, with a
   target time, a target distance, or both.
2. Logging a round takes one tap when the filled-in values are right.
3. The stopwatch is right after the phone was locked or the app was killed.
4. Progress shows distance, time and pace; records are the longest distance
   and the fastest time for the same distance.
5. In the new app and on the dashboard cardio never adds to the weight volume
   and never makes a weight record. Its minutes and distance never change the
   level.
6. An old app opens every plan and synced workout that has cardio, and can't
   destroy cardio targets stored on the server.
7. The coach prescribes cardio in the web editor and sees the results on the
   member's progress page.

## Non-Goals (later work)

- GPS or route tracking, heart rate, Apple Health or Health Connect, calories,
  interval timers (EMOM, Tabata), speed, incline or resistance.
- An alert at the target time while the phone is locked (it needs a change to
  the Android rest service and its Google Play declaration).
- Miles. Weekly distance goals. A suggested next target.
- Cardio in a gym's own exercise catalogue. A coach prescribes cardio from the
  library or by typing a name in the plan.
- Cardio records and record badges on the dashboard.
- Any new permission. No location, no health platform, no motion sensor.

## Decisions by the project owner (2026-12-23)

1. **Stopwatch and typing.** Start/Stop fills in the time, which can be
   edited or typed. No alert while the phone is locked.
2. **A finished plan day of cardio only counts as one workout** for the level
   and the weekly streak, like any plan day. Minutes and distance add nothing.
3. **Records:** the longest distance, and the fastest time for the same
   distance (to the nearest 100 m). With no distance: the longest time. Pace
   is shown but is not a record, so a fast 1 km doesn't beat a 5 km.
4. **Distance is shown as written:** km or m, chosen by whoever writes the
   plan. "Row 2000 m" stays 2000 m.

## Critical User Journeys

### CUJ 1: a member adds cardio and logs it
- **Given** a member with their own plan.
- **When** they add "Treadmill" from the library, keep its 20 minutes, and in
  the workout press Start, lock the phone, come back, press Stop and Log.
- **Then** the round is saved with the time since Start. The finish sheet
  shows the cardio time, and the volume holds only the lifts.

### CUJ 2: a coach prescribes a run
- **Given** a client on the new app.
- **When** the coach adds "Outdoor run" on the web with 5 km in under 30 minutes.
- **Then** the client sees "5 km in under 30 min" on Today, offline too. They
  log 5 km and 29:40. The coach sees "5 km · 29:40 · 5:56 /km".

### CUJ 3: the client has an old app
- **Given** the same plan and an old app.
- **When** the client opens the plan, logs the exercise and changes its rest.
- **Then** the old app shows it as a kg exercise with 1 set of 1 rep, and logs
  whatever weight they choose, with no time or distance. The coach sees "Done"
  once the member has a real cardio round. The server keeps the cardio target
  and stores the new rest.

### CUJ 4: progress
- **Given** two earlier runs: 5 km in 31:00 and 5 km in 30:10.
- **When** the member logs 5 km in 29:40.
- **Then** the finish sheet shows a record "5 km · 29:40", and the exercise's
  history shows the time "0:30 faster" than last time.

## Technical Plan

### Plan JSON

One new value of `unit`, and three optional keys that only a cardio exercise
may have:

| Key | Type | Rule |
|---|---|---|
| `unit` | string | `"cardio"` |
| `secs` | whole number | target time, 1 to 36000 (10 hours) |
| `meters` | whole number | target distance, 1 to 300000 (300 km) |
| `dist` | string | `"m"`: distances of this exercise are written and shown in metres. Missing: km |

- A cardio exercise has `secs`, `meters` or both. With both, `secs` is the
  time limit for the distance.
- `reps` is required by every reader today, so it stays and is always 1.
  `sets` is the number of rounds. `rest`, `step`, `superset` stay as they are
  (`step` isn't used). `coach_note` is allowed; `top` and `target_weight` are
  refused.
- `null` is refused. A plan without cardio is byte for byte what it is today.

**The kind never changes.** An exercise is cardio or strength when it is
created and stays so. No editor offers a change between them; the member
deletes it and adds the other, which gets a new id. (Library ids are fixed, and
a library exercise always has its own kind.) So the server can recognise an old
app (below).

### A logged round

`{"exercise": "outdoor_run", "weight": 0, "reps": 1, "secs": 1780, "meters": 5000}`

- `secs` 1 to 36000, `meters` 1 to 300000, whole numbers, at least one of them.
  With either key, `weight` must be 0 and `reps` must be 1.
- `weight` and `reps` stay because every reader needs them, and because 0 and 1
  are neutral everywhere: volume 0, never the heaviest, and "done" (`reps > 0`
  is the test in the app and in the SQL views).
- A set with `secs` or `meters` is cardio (`LoggedSet.isCardio`), whatever the
  plan says.

**Bare sets.** An old app can log 20 kg × 1 on a cardio exercise. An exercise id
counts as cardio when the plan says so **or** any of the member's sets of it is
cardio. For such an id a bare set shows as "Done". It counts as a done set and is
left out of volume, weight records, best round, "last time", the badge and the
chart. The dashboard's view sees only sets, so there the second half of the rule
applies: before the first real cardio round, a bare set still looks like weight.
What an old app shows on its own screen can't be changed.

**The workout's id** (`WorkoutSession.clientId`) is a hash of the day, the time
and the sets. It keeps hashing only `exercise`, `weight` and `reps`. Otherwise
an old app, which drops the new keys when it restores a workout, would compute
another id for the same workout and it could be stored twice. The finish time
(microseconds) already makes workouts different. A finished workout can't be
edited, so the id never has to notice a changed time or distance.

### What old readers do (tested 2026-12-23 on today's code)

| Reader | Sees | Result |
|---|---|---|
| Old app, plan with `unit: "cardio"` and unknown keys | kg, 1 rep; unknown keys ignored | opens and is valid; saving drops the keys |
| Old app, restored workout with the new keys | 0 kg × 1 | read, volume 0, no record |
| Old app, a set without `weight` or `reps`, or with `reps` above 1000 | invalid row | the whole workout is skipped |
| Server before the migration, a set with a new key | `bad set` | the upload is refused |
| Open dashboard tab before the change | plan unreadable (`parsePlan` is strict) | can't edit it; a reload fixes it |

So the server ships first, and `reps` can't carry the seconds.

### Old apps can't destroy a target

An old app sends a cardio exercise without `unit` or its keys. Because the
kind never changes, that can only be an old app. Rule in `save_plan`, for
**every** writer, and in `save_personal_plan`:

1. For each sent exercise whose `unit` isn't `cardio`, find the stored one with
   the same day id and exercise id. No stored plan: nothing to do.
2. If the stored one is cardio, the sent one gets back `unit`, `reps`, `secs`,
   `meters` and `dist`, and loses `top` and `target_weight`. Its sets, rest,
   name, order and superset stay as sent.
3. The merged body is checked by `plan_problem` again.

Where it runs:
- `save_plan`, client: `keep_cardio(stored, keep_coach_fields(stored, sent))`,
  before the "nothing changed" and rights checks.
- `save_plan`, manager: on today's body (stripped when the membership ended). The
  second `plan_problem` check is new in this branch.
- `save_personal_plan`: after the version check and before the "is it different"
  check; the merged body is what is compared and stored.

**The phone after the update**
- Gym plan: the next sync replaces the phone's copy (same version, different
  content; built for coach notes).
- Personal plan: before its first upload, the updated app reads the account's plan
  once. If the version is the one the phone knows, the exercises that are cardio
  there and kg here get their cardio targets back, by the same day and exercise
  ids. Nothing else changes. It waits while a workout is in progress or the person
  still has to choose between two plans, and is tried again after an error.

Not covered, accepted:
- Moving the exercise to another day in an old app: no stored match, so it
  becomes a kg exercise.
- Workouts an old app restored stay without time and distance on that phone.
  The server has them.

### Server

One migration, next free number (0067 today). No new table, no policy change.

- `private.plan_problem`: the rules above.
- `private.sets_problem`: the two optional keys and their rules.
- `private.keep_cardio(stored, sent)` and its use in the two save functions.
- `public.member_exercise_progress`: three columns at the end. `cardio_secs` and
  `cardio_meters` are the workout's best round. `is_cardio` is true when any set
  of that member and exercise is cardio; `is_record` is then false. The nine
  columns of today are listed by name, in order, before the new ones (`per.*`
  would put the new ones before `is_record`, which Postgres refuses), and
  `with (security_invoker = true)` is repeated, or RLS would be bypassed. Best
  round order: `meters` descending, nulls last; same `meters`: `secs` ascending,
  nulls last; no `meters`: `secs` descending.
- `public.gym_exercises` doesn't change: its unit check already refuses `cardio`.
- `plan_structure` doesn't look at units or targets, so changing a cardio target
  needs `can_edit_targets`, as for reps.
- `member_level` counts workouts, so decision 2 needs no change.

### Validation in the app

The same limits in `validatePlan`, `RestoreRows` and `ImportSession.problemWith`.
A plan exercise with `unit: "cardio"` and bad or missing targets makes the plan
invalid, like a bad `reps` today: a target is not a hint.

**Typing**
- Western and Arabic digits; `.`, `,` or `٫` as the decimal mark. Km takes at most
  2 decimals (10 m). Metres take no decimal mark, so "1,000" is refused and never
  read as 1.
- Time in the app: three fields, hours, minutes, seconds. On the web: `m:ss`,
  `mmm:ss` or `h:mm:ss`; a bare number is minutes. Seconds are 0 to 59, and so are
  minutes when hours are given.
- Changing km/m keeps the distance; to km it is rounded to 10 m. Opening and saving
  without a change never alters `meters`.
- Empty, zero, negative, too large and text show a message on the field, and Log
  stays off.
- A round faster than 60 km/h shows a line above Log: "Faster than 60 km/h. Check
  the numbers." It can still be logged; nothing is filtered later.

### Adding cardio

**Library:** a new group "Cardio" with eight exercises, two or three steps each in
both languages, one round, rest 60. Library ids never change after release.

| id | English | Arabic | Equipment | Target |
|---|---|---|---|---|
| `treadmill` | Treadmill | مشاية | machine | 20 min |
| `outdoor_run` | Outdoor run | جري في الشارع | bodyweight | 5 km |
| `outdoor_walk` | Outdoor walk | مشي في الشارع | bodyweight | 30 min |
| `stationary_bike` | Stationary bike | عجلة ثابتة | machine | 20 min |
| `elliptical` | Elliptical | أوربتراك | machine | 20 min |
| `rowing_machine` | Rowing machine | جهاز التجديف | machine | 2000 m |
| `stair_climber` | Stair climber | جهاز السلم | machine | 10 min |
| `jump_rope` | Jump rope | نط الحبل | bodyweight | 5 min |

They use the placeholder picture until pictures with a licence are added.

**Own exercise, in the app and on the web:** the name form gets a choice
"Strength / Cardio", which can't be changed later. Cardio starts with 20 minutes.
Turning Distance on starts it at 5 km, or 2000 m in metres.

### Screens in the app

| Screen | Cardio |
|---|---|
| Plan → exercise | Targets: rounds, a Time switch with minutes and seconds, a Distance switch with a value and km/m, rest. The last switch that is on can't be turned off. No reps, range, weight step or unit chooser |
| Plan → day, Today, history header | "20 min", "5 km", "5 km in under 30 min", "3 × 500 m". No weight and no suggestion badge; "Last time: 5 km · 29:40" |
| Workout, log panel | the target, the time with Start/Stop, the distance, one Log button that says what it will save ("Log 29:40 · 5 km") |
| Fix a set | the same two fields |
| Finish sheet | the volume tile becomes "Cardio" (total time, else total distance) when the workout has no weight; with both, a line under the tiles: "Cardio: 45 min · 7.2 km" |
| Progress list and history | below |

**What is filled in** (each round)

| The plan asks for | Distance | Time |
|---|---|---|
| distance | the target | last time's, only if that round was the same distance |
| time | last time's, only if that round had the same `secs` | the target |
| both | the target | as in the first row. The limit is never filled in |

- After an earlier round today, that round's values are used instead.
- "Last time" is the same-numbered cardio round of the newest workout that has a
  cardio round of this exercise, else that workout's last cardio round.
- A value with no source stays empty ("—"), and may stay empty when logging, as
  long as the other one is there.

So one tap repeats last time or confirms the target. A time copied from the past
is equal to it, so one tap can never make a "fastest" record.

**km or m** when showing an old result: the plan's `dist`; if the plan no longer
has the exercise, the library's; else km.

**The stopwatch**
- The draft stores the exercise, the time collected before the last Start, and the
  moment of the last Start. Nothing ticks in the background: the time shown is
  worked out from the clock, so it is right after a lock, a kill or a restart. A
  clock that went backwards never shows less than the collected time; the most is
  10 hours. Seconds round down.
- Start, Stop, Continue, Reset. Its time replaces the filled-in time. Start ends a
  running rest.
- It exists from Start until Log, Reset, a typed time (which replaces it), or the
  end of the workout. While it exists, running or stopped, Start on another cardio
  exercise is off, with the text "In use on Treadmill". Strength sets can be logged.
- Log while it runs saves the time so far. Below 1 second it counts as no time.
- It is dropped when its exercise leaves the day or has no rounds left, checked
  when the draft is opened and when the plan changes.
- Finishing the workout while it exists: the sheet says "The stopwatch isn't
  logged". No sound and no notification at the target time.

### Records and progress

In the app. Every cardio round of today is compared with **every** cardio round of
the same exercise in earlier workouts, not only the best ones.

| Record | When |
|---|---|
| Longest distance | an earlier round has a distance, and today's longest is longer than all of them |
| Fastest time | not the longest; an earlier round has the same distance and a time, and a round of today has less time than all of those |
| Longest time | no round, today or earlier, has a distance, and today's longest is longer than all |

At most one per exercise and workout, the first that fits. Two "fastest" at
different distances: the longer distance is shown. The first time is never a
record.

- **Pace** is time ÷ distance, "5:56 /km", when both exist and the distance is
  at least 100 m. It is worked out, never stored.
- **History row:** "5 km · 29:40 · 5:56 /km" (all rounds when there are more),
  with the change of the best round from the workout before: the time when both have
  the same distance and a time, else the distance when it differs, else the time
  when neither has a distance, else no badge. Faster and
  longer are "up". Slower or shorter has the quiet "down" tone lifts use today.
- **Summary card:** first → latest best round, the best (longest) one, workouts.
- **No suggestion.** Pushing cardio load up automatically needs effort or heart
  rate, which the app doesn't have. The coach sets the target; "last time" is
  shown.

### Coach's web

- **Plan editor:** a cardio row has rounds, the target as text, and rest; the
  step and unit cells are empty. The line under it has time (mm:ss), distance
  with km/m, the last result and the note. The stair climber and jump rope ask
  for a time only, unless a distance is already set. The coach's note works;
  the target weight is hidden. Under the row: "Last: 5 km · 29:40 · 12 Dec".
  Help text, once per day: "The client needs the newest app to see time and distance."
- "Someone else saved", undo, the leave warning, copy, templates, "apply to
  everyone" and Reset cover the new fields. A target is not a coach's note: it is
  copied and kept in templates, like reps. When the two sides differ in kind (an
  old app moved the exercise), Reset and "apply to everyone" leave it and say
  "Delete it and add it again".
- **Member progress:** a cardio row shows the best round's distance, time and pace,
  and the number of rounds; the chart draws the distance, or the time when no
  workout has a distance. A workout with only bare sets shows "Done". The existing
  count is renamed "Weight records". Cardio records are in the member's app only.
- **Azm Desk** doesn't read plans or workouts: nothing to do.

### Formats

- Western digits in both languages, as today, inside a left-to-right isolate.
- A result: `29:40`, `1:05:30`. A target of whole minutes: "20 min" / "20 دقيقة";
  otherwise the clock.
- Distance: up to 2 decimals in km ("5", "7.25"), whole metres. "km" / "كم",
  "m" / "م". Pace "/km" / "/كم".
- "5 km in under 30 min" / "5 كم في أقل من 30 دقيقة".
- Screen readers hear words: "29 minutes 40 seconds, 5 kilometres".

### States

Cardio comes with the plan and the history, so loading, empty, error with retry
and offline are the screens' existing states. Everything works offline. All
changed screens pass `screensUiTests` (both languages, dark mode, small phone to
tablet, large text, touch targets of at least 48).

### Analytics

No times, distances, names or ids. `workout_finished` gets `cardio_rounds` (a
count). The dashboard has no analytics.

### Store rules

Official pages read 2026-12-23.
- **Google Data safety** ([page](https://support.google.com/googleplay/android-developer/answer/10787469)):
  fitness info is "exercise or other physical activity"; location is the "user
  or device physical location". A typed time and distance are fitness info,
  already declared. The stopwatch reads only the clock.
- **Apple App Privacy** ([page](https://developer.apple.com/app-store/app-privacy-details/)):
  "Fitness and exercise data" (Fitness), already declared; the location types
  describe where the user or device is.
- **Google Health apps form** ([page](https://support.google.com/googleplay/android-developer/answer/14738291)):
  "Activity and fitness" covers workout logging, as declared today.
- **No new data type and no new permission.** `store/play_app_content.json` and
  `store/privacy_forms.md` get one note that says so; `website/privacy.html`
  names time and distance among the workout data.

## Alternatives Considered

### A: distance in `weight`, time in `reps`
*   **Pros:** no server change for distance.
*   **Reason for Rejection:** `reps` stops at 1000 (16 minutes), and every old
    reader counts it as weight: tested, 5 km in 15 minutes adds 4500 kg of volume.

### B: more units, `minutes` and `distance`
*   **Reason for Rejection:** "5 km in under 30 min" needs both, and each unit
    would repeat every rule.

### C: a separate `cardio` list beside `exercises` and `sets`
*   **Pros:** old apps never see it.
*   **Reason for Rejection:** the order of the day and supersets are lost, old
    apps would erase the whole list on a save, and the client would not know they
    have cardio to do.

### D: refuse saves from old apps, or force the update
*   **Reason for Rejection:** nobody on an old app could edit a plan. The forced
    update stays available if something goes wrong.

### E: let an exercise change between cardio and strength
*   **Reason for Rejection:** the server could not tell that from an old app,
    and one history would mix kg and km.

### F: best pace as a record
*   **Reason for Rejection:** Rejected by author: a fast 1 km would beat a 5 km.

## Risks & Mitigations

| Risk | Mitigation |
|---|---|
| A client on an old app sees 1 set of 1 rep with a weight | the coach's help text; the exercise's name and the coach's note still show |
| The merge rule brings a deleted target back | it only runs when the same day and exercise ids exist in both bodies; pgTAP covers delete, move and re-add |
| A typed mistake becomes a record for ever | the 60 km/h line; the Log button repeats the values; a set can be fixed until the workout is finished. After that it stays, as for lifts today |
| Half-built cardio reaches members between PRs | the `cardio` flag hides every way to add it in the app; the web editor comes last |

## Rollout

Flag `cardio` (off by default) gates **adding** cardio in the app: the library
group, the Add button on a cardio exercise's page, and the "Cardio" choice in the
name form. Reading, logging, showing and editing targets never depend on it, so a
coach's plan always works.

1. **Server**, and the dashboard's "read and keep". Title `chore:`, so no app
   release. This dashboard part needs no new column, so the order in which the
   database and the site deploy doesn't matter.
2. **App: plan and logging.** The flag is off: the release notes and store texts
   don't mention cardio, and the release has `[skip social]`.
3. **App: progress and records**, and the dashboard's table leaves cardio out. Then
   the flag goes on for staging, then prod. The store's "What's new" mentions cardio
   in the release where members get it.
4. **Web: coach's editor and member progress**, merged when the version of PR 3
   is live on both stores.

**Rollback:** turn the flag off, revert PR 4. The migration stays: every plan and
workout valid before is valid after.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

A SQL function is replaced by copying its newest body into the new migration.

### PR 1: server and "read and keep"

| File | Change |
|---|---|
| `supabase/migrations/0067_cardio.sql` | everything under "Server" |
| `supabase/tests/cardio.test.sql` | plan rules (each key: good, limits, wrong type, null, on a kg exercise, no target, with `top` / `target_weight`); set rules; `keep_cardio` for a client, a manager, an ended membership, a personal plan, a first save, a delete, a move, a re-add; rights (targets only vs structure); the view: best round order, bare sets, `is_record` false, still `security_invoker`, another gym reads nothing; every older body still valid |
| `dashboard/src/plans/model.ts` | unit `cardio`, `secs`, `meters`, `dist` in `Plan`, `parsePlan`, `toBody`, `planProblem` |
| `dashboard/src/plans/{edit,diff,templateDiff}.ts` | keep and compare the fields; `setTargets` never changes the kind; `copyTargets` copies the three keys and refuses a different kind |
| `dashboard/src/ui/{PlanDayView,TemplateParts}.tsx`, `i18n/{en,ar}.ts` | a cardio row reads its target as text, not editable yet; no unit chooser |
| `dashboard/test/*`, `docs/features/{workout,trainee_dashboard_data,gym_accounts_backend,dashboard}.md`, `docs/security.md` | tests and docs |

### PR 2: plan and logging in the app

Paths under `lib/features/` unless they start elsewhere.

| File | Change |
|---|---|
| `workout/domain/entities/workout_plan.dart` | `ExerciseUnit.cardio`; `Exercise.targetSecs`, `targetMeters`, `inMeters`; JSON; `copyWith`, `withRange`, equality |
| `workout/domain/entities/workout_session.dart` | `LoggedSet.secs`, `meters`, `isCardio`; `clientId` hashes the three old keys |
| `workout/domain/entities/cardio.dart` (new) | limits, "same distance", pace, best round, parsing of typed values (the digit clean-up of `body_entry_rules.dart` moves to `core/text/` and both use it) |
| `workout/domain/entities/workout_draft.dart` | `CardioTimer` (exercise id, collected ms, started at) |
| `workout/domain/usecases/{plan_rules,edit_plan}.dart` | rules; `addExercise` with a kind; `setCardioTargets` |
| `workout/domain/usecases/{suggest_weight,working_sets,summarize_workout,workout_flow,get_next_workout}.dart` | cardio and bare sets skipped by weight code; `Trend.none`; "last time" and what is filled in; cardio totals |
| `workout/presentation/{active_workout_controller,plan_editor_controller,plan_exercise_page}.dart` | log and edit a round; the stopwatch; the target callbacks |
| `workout/presentation/widgets/cardio_panel.dart`, `cardio_value_sheet.dart` (new) | the log panel and the typing sheet |
| `workout/presentation/{active_workout_view,plan_exercise_view,plan_day_view,workout_format,progress_format,workout_analytics}.dart`, `widgets/{log_panel,exercise_preview_row,done_today_card}.dart` | the screens above; every `switch` on the unit; the unit chooser never lists cardio |
| `workout/presentation/{progress_view,exercise_history_view}.dart` | plain "5 km · 29:40" rows, no kg, no change badge (PR 3 adds the rest) |
| `library/domain/entities/library_exercise.dart`, `library/data/exercise_catalog.dart`, `library/presentation/*` | `MuscleGroup.cardio`, eight exercises; the group is hidden without the flag, `byId` still finds them; the kind choice in the name form |
| `backup/data/restore_rows.dart`, `gym/domain/entities/solo_import.dart` | the new keys and their limits |
| `backup/domain/usecases/run_backup.dart`, `backup/data/prefs_backup_settings.dart` | the one-time read of the account's plan |
| `gym/domain/entities/gym_catalog.dart` | `cardio` is not a unit of a gym exercise: such a row is skipped |
| `core/feature_flags/feature_flags.dart`, `lib/l10n/app_{en,ar}.arb` | flag `cardio`; texts |
| `supabase/functions/guide/actions.json` | the eight ids, in the catalogue's order. Without the flag the guide can open such a page, which has no Add button |
| `dashboard/scripts/library_from_dart.mjs`, `src/exercises/{library,types,sections}.ts`, `src/ui/{PlanDialogs,ExercisesPage}.tsx`, `i18n/{en,ar}.ts` | all eight are generated with their unit and targets (the parity tests need every id); both pickers hide them until PR 4 |
| `test/**`, `dashboard/test/{library,sections}.test.ts` | unit, hostile input, a fixed `clientId` for an old workout, widget tests with `screensUiTests`. Counts of 43 become 51. The picture tests, in the app and on the web, name the eight that have none yet |
| `integration_test/flows/cardio_flow.dart` | a demo-style flow |
| `docs/features/{workout,exercise_library,backup}.md`, `store/` notes, `website/privacy.html` | docs |

### PR 3: progress in the app

| File | Change |
|---|---|
| `workout/domain/usecases/{get_exercise_history,summarize_workout}.dart`, `domain/entities/exercise_history.dart` | cardio entries, records with a kind |
| `workout/presentation/{progress_format,progress_view,exercise_history_view}.dart`, the finish sheet | the rows, badges, summary card and chart |
| `dashboard/src/progress/progress.ts` | reads the three new columns; cardio is left out of the kg table and of `lastTopSets` until PR 4 |
| `supabase/functions/guide/knowledge.ts` | what cardio is and how to log it |
| `docs/features/workout.md` | "Demo & post" |

### PR 4: coach's web

`plans/edit.ts` (`NewExercise` with a kind and targets), `PlanDayView.tsx`, a new
`CardioFields.tsx`, `PlanPage.tsx`, `PlanDialogs.tsx` (library and own exercise; the
fixed `unit: 'kg'` goes), `ExercisesPage.tsx`, `CoachFields.tsx` (no weight for
cardio), `progress.ts`, `MemberProgress.tsx`, `i18n/{en,ar}.ts`; Playwright flows
with axe, 320 px, both languages; `docs/features/{dashboard,online_coaching}.md`.
