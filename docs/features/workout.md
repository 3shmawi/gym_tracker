# Feature: workout

> Keep this page current — it is how a new developer or AI agent learns the feature.

## What it does
The member follows a plan of N days (the template is a 5-day split). The home
screen shows the workout waiting for them: day name, "Day 1 of 5", every
exercise with last time's sets and a suggested weight (↑ increase, → keep,
↓ decrease, or first time). The plan moves on only when a workout is
finished: if a day is skipped, the same workout waits and the screen says
since when.

Status: slice 3 started (rest notification), plus levels.
1. **Done:** plan, history, weight suggestions, next-workout screen, offline storage, choose the next day.
2. **Done:** active workout: one-tap logging, edit/delete a set, rest timer (+15 s, skip), supersets, finish with summary and records. Saved after every change.
3. **Done:** "Rest over" notification when the phone is locked or the app is in the background.
4. **Done:** edit the whole plan in the app (days, exercises, targets, supersets).
   Next: sync to Supabase (needs accounts). With a gym account the home bar
   also shows the workspace switcher (`docs/features/gym_account_app.md`); Today
   still shows the on-device plan until plan sync (delivery step 4).

## User flows
1. First launch → "No plan yet" → **Pick a ready plan** → a sheet with three
   plans → Day 1 of the one picked, or **Build your plan** → the plan editor with
   an empty plan (below). The ready plans (`PlanTemplates.all`, 2026-11-14):
   - **Full body · 3 days** (`full_body_3`, days `fb-a`/`fb-b`/`fb-c`): the whole
     body every session; suggested (highlighted) for someone new or short on time.
   - **Upper / lower · 4 days** (`upper_lower_4`, days `ul-1`…`ul-4`).
   - **5-day split** (`split_5`, days `day-1`…`day-5`): the original plan.
   Every exercise is a library exercise with the library's names and targets, the
   day ids never repeat across plans (each plan keeps its own history), and every
   plan passes the server's plan rules (`plan_templates_test.dart`). Adding a plan
   needs an app release; plans edited remotely (a public table, edited from the
   dashboard) are a later, separate design.
2. Open the app → next workout with suggestions → **Start workout** →
   `/workout`: the dock is prefilled (today's last set; else last time's second set,
   e.g. 15, 20, 25 → 20, or its only set; else 0 kg; target reps) → **Log** (one tap) → rest timer → next set.
   Supersets alternate A → B with no rest between, rest after B. After a
   pick out of order (B first) the app still goes to the partner that owes
   the round, with no rest until the round is done, and never leaves the
   superset while it has sets left (`WorkoutFlow.afterLog`). Tap a
   logged set to edit or delete it (delete needs a second tap).
   **Finish** (flag icon, or the dock when every set is done) → summary
   (sets, volume, records) → saved to history, plan advances, back home.
   Closing the screen keeps the workout; Start resumes it.
   **Done today** (2026-12-20): once a workout is finished, home shows a
   card under the waiting workout: "Done today", the day and time of each
   workout finished today (newest first; Move rounds left out), and its
   exercises with their sets. With notes on, an exercise opens the notes
   sheet the workout uses (so a note can still be written after Finish),
   with a hint "Tap an exercise to add a note"; with notes off a row opens
   the exercise's history. Built by `GetNextWorkout` (`NextWorkout.doneToday`);
   exercises no longer in the plan are left out. Shown even while another
   workout is in progress.
3. Skip a day → the same workout is shown with "waiting since <day>".
4. **Change day** → pick which plan day is next (e.g. joining mid-plan).
   While a workout is in progress, home shows that workout's day (the one
   *Continue* opens). Picking another day leaves it: at once when nothing
   was logged; with sets logged, a sheet asks first ("Leave the workout in
   progress?" — those sets are not saved; *Keep training* changes nothing).
   Then *Start* begins the picked day.
   The choice holds until a workout is finished, then the plan carries on
   from there.

5. **Edit the plan** (`/plan`: the list button on the home bar, or
   Settings → Workout → Your plan; design boards 5.0–5.9). See "Plan editor".
6. **Pictures, how-to and the workout pill** (2026-11-10; design
   "Azm — exercise pictures, workout pill, how-to",
   https://claude.ai/artifact/6x6HnGjjC3BomfkW6fC9KU, approved by the owner).
   See "Exercise pictures, how-to, workout pill".

## Exercise pictures, how-to, workout pill
- **Pictures.** Home: every exercise row starts with its picture (56,
  the number in the corner; 40 when the system text is enlarged, so the
  words keep their room). Workout: the current exercise has a large picture
  (84) with "Exercise 2 of 7" above its name and the trend badge under it;
  other lines have a 40 picture (green with a check when done). Source:
  the gym's first chosen picture (`exerciseCoversProvider`), else the
  bundled drawing (`ExerciseImages`), else a dumbbell. Widget:
  `ExerciseThumb` / `NumberedExerciseThumb`
  (`features/library/presentation/widgets/exercise_thumb.dart`).
- **How to do it.** The current exercise has a **How to do it** button
  (with **Notes** beside it; both are compact buttons, `AppSecondaryButton(
  compact: true)`: 48 high, body-size label, smaller icon and padding, so
  "طريقة الأداء" stays on one line next to "ملاحظات" since 2026-12-03);
  every other line (and a superset partner) has a ▶ icon button ("How to do
  <name>"), outside the line's own tap (which picks the exercise). Both open
  the library's exercise screen (`/library/<id>`: pictures, steps, video);
  back returns to the same set. An exercise not in the library (a custom
  name) shows "not in the library".
- **Workout pill** (`WorkoutPillHost`, mounted in `AppShell` under the
  video mini player's overlay). A floating card, 196 × 64 (wider for long
  names or large text, never past the screen), on every screen **except**:
  the workout itself (the member is already in it), **the home screen** (its
  own button starts the workout, and says **Continue workout** while one is
  in progress; owner's choice, 2026-11-11, replacing "the home screen
  included"), **the plan editor** (its "Add exercise" and other bottom buttons
  sit in the same corner; the pill covered them once the screen was tracked
  correctly) and the screens before the app (welcome, joining a gym). Also
  hidden while the keyboard is open and when there is nothing to start (no
  plan, empty day). On home, *Continue workout* goes straight back and never
  asks "You already trained today"; while resting, a line above it counts
  the rest down ("Rest · 1:12 left", then "Rest is over. Next set!";
  `HomeRestLine`, the only thing that repaints each second). "The screen
  on top" comes from `topPathOf` (the last match of the router's stack): the
  router's `uri` is only the page the stack started from, so until
  2026-11-12 every screen pushed from home counted as home, and the pill
  showed on the workout screen. States:
  - **Start workout** · "Day 2 · Shoulders & Arms": starts the waiting
    day; asks "You already trained today" first when needed (same sheet as
    the home screen, `confirmTrainAgain`).
  - **Resume workout** · "<exercise> · 2/7": the ring shows the exercises
    done, the current exercise's picture inside.
  - **Rest** · "Next: set 3": the ring and the clock count down (ticks once
    a second only while resting).
  - **Go!** · "Set 3 · 50 kg" (green): the rest ran out away from the
    workout screen.
  One tap opens the workout; when the workout is under the current screen
  (the how-to page opened from it) it goes back to it instead of opening a
  second one. Drag it to any corner (`workoutPillCornerProvider`, default
  top end, under the app bar: most screens keep Save / Log / Add at the bottom); drag it past a side to tuck it there as a tab; one tap brings
  it back. **Auto-tuck** (owner, 2026-12-03: members didn't know it could
  be moved or tucked): on every newly opened screen the pill shows expanded,
  then after 2.5 s (`WorkoutPillHostState.tuckAfter`) slides into its edge
  tab (350 ms slide + fade; just switches with Reduce Motion). Once per
  screen: after the tab brings it back it stays. It tucks in every state
  (since 2026-12-21; before, a rest or "Go!" never tucked and stayed on
  screen for minutes): the tab's ring then shows the rest left (label
  "Rest: 42 s left") or a full green ring after the rest ("Rest over: tap
  to go back"). When a rest ends while it is tucked it comes out once and
  tucks again after 5 s (`WorkoutPillHostState.restOverShow`; with Reduce
  Motion it just switches). Never while being dragged. It stacks above the video mini player when both are in the same
  corner. Screen readers: one
  button with the whole state ("Resume workout: Flat Dumbbell Press, 2 of 7
  exercises done"), and a "Tuck the workout button at the edge" action.
- The pill steps aside (fades out, the rest timer keeps running) while a
  sheet, dialog or action sheet is open (`PopupRouteTracker` on the router
  counts every `PopupRoute`), while the keyboard is up, and while the page is
  scrolled down (up, or the end of the list, brings it back; never hidden by
  scroll with a screen reader on, and horizontal lists do not count). The
  video mini player is not changed (it can be dragged out of the way).
- The "Rest over" alarm follows the pill: closing the workout screen
  mid-rest no longer cancels it (see Rules → Rest over notification).
  It does not depend on the pill being on screen: on home (no pill) a rest
  that runs out still rings.

## Per workspace

Workouts are logged in one workspace at a time: solo, a gym, or a coaching
space (`WorkoutSession.membershipId`; null = solo). Plan templates reuse day
ids (`day-1`, `day-2`, …), so the home screen only looks at the active
workspace (`WorkoutRepository.workspaceMembershipId`, passed to
`GetNextWorkout` as `workspace`):

- **Per workspace:** the "Done today" card, which plan day comes next,
  "trained today" and "waiting since". A gym workout no longer shows as done
  in the coaching space, nor moves its plan to the next day.
- **Prefers this workspace:** last sets and weight suggestions use the
  active workspace's latest session with the exercise, and fall back to any
  workspace when it has none.
- **Per workspace too:** the workout in progress and the chosen next day.
  Solo keeps `workout.draft` / `workout.next_day`; a membership uses
  `workout.draft@<membership id>` / `workout.next_day@<membership id>` (an id
  that is not `^[A-Za-z0-9_-]{1,64}$` builds no key). A workout started in the
  gym is not "in progress" in the coaching space and is there again on the
  way back. The rest alarm follows the active workspace's workout.
- **Legacy draft:** stored drafts carry `ws` (`solo` or the membership id). A
  `workout.draft` without it was saved before this change: solo shows it, and
  a membership with no draft of its own takes it over, so a workout running
  during the app update is not lost.
- **Cleanup:** erasing the local history removes every workspace's keys;
  leaving a coach removes that space's draft and chosen day.
- **Stays personal (all workspaces):** notes, level, progress charts and
  history.

## Rep ranges (sets to failure)
Spec: [designs/rep_ranges.md](../designs/rep_ranges.md) (approved 2026-11-23;
field test 2026-11-22: a coach set "2 sets to failure, no fixed reps").
- **Editor**: under Reps, a **Rep range** switch. On → "Reps from" and an
  "Up to" stepper; turning it on gives the reps + 4 (12 → 12–16,
  `EditPlan.defaultRangeWidth`). `EditPlan.setRange` (null clears it);
  raising the reps above the top raises the top. Same rights and lock as
  reps. Stored as `top` (`Exercise.repsTop`), only when set; the server
  accepts it from migration 0024, the captain's dashboard shows and keeps it
  but can't edit it.
- **Shown** as `2×6–10` on Today and in the plan; the dock says "Aim 6–10".
- **Suggestion** (double progression, `SuggestWeight`): every working set at
  the top, with at least the planned number of sets → ↑; the best working
  set at or above the bottom → → same weight; all below the bottom → ↓.
  Working sets = the sets at the heaviest weight (`workingSets`), so
  warm-ups and lighter back-off sets don't count.
- **Dock pre-fill**: the first set's weight is the suggestion's; the reps are
  last time's working set of the same number (set 2 → last time's set 2,
  since failure sets drop), or the bottom when the weight changed (↑, ↓, or
  moved by hand) or there's no such set (`WorkoutFlow.rangeReps`).
- Known limit: a warm-up logged in the app counts as one of the planned sets
  (as for fixed targets).
- Older app versions ignore `top` and use the fixed rule with the bottom.
- Demo: `integration_test/flows/rep_range_flow.dart` (also run without a
  device by `test/features/workout/rep_range_e2e_test.dart`).

## Seconds (holds)
`ExerciseUnit.seconds` (*Seconds (hold)* in "Logged by", 2026-11-23,
[designs/plank_hold.md](../designs/plank_hold.md)): a set's reps are the
seconds, weight 0. Shown as a clock (`0:30`, `0:45 ×3`) the same in both
languages; the dock has one stepper (±5 s) and "Log 30 s"; progress shows
"Hold" like reps-only shows "Reps only". `ExerciseUnit.hasWeight` (kg,
plate) decides where a weight shows. The server accepts the unit from
migration 0025; the captain's dashboard shows and keeps it but doesn't
offer it. Older apps read it as kg. The library's **Plank** uses it, and
Move games' plank rounds save to it.

## Keyboard over the workout
The workout screen has no text field, only sheets over it do (notes, cardio
values), so it doesn't resize for the keyboard
(`AppScaffold(resizeForKeyboard: false)`). It used to shrink behind the sheet,
and a tall keyboard pushed the dock off the screen.

## Set effort and warm-ups
Design: [designs/set_effort.md](../designs/set_effort.md). PR E1 (server, and
the app reading and keeping `rir`, `warmup` and `target_rir`), then PR E2
(entering them, and skipping warm-ups), then PR E3 (the estimated best single
and what history rows show). E2 may only be released after E1 is deployed to
prod. The app says "reps left", never RIR or RPE.

- **Flag `set_effort`** (off, and off with no value) only guards *entering*.
  Stored warm-ups and reps left always show, and warm-ups are always skipped.
  `setEffortEnabledProvider` remembers the last answer on the phone.
- **Setting "Ask for reps left"** (Settings → Workout, shown with the flag, on
  by default, kept on the phone as `workout.ask_effort`): stops the question.
  It does not hide the warm-up switch.
- **Warm-up.** The dock's "Warm-up set" switch, then Log (still one tap for a
  normal set). On: the header reads "Warm-up set" and the button "Log warm-up
  60 × 5". It turns off after each set. Not offered for holds or cardio. A
  warm-up **starts no rest**, keeps the same set number and doesn't switch a
  superset. Its chip is grey, unnumbered ("Warm-up 60×5"); tapping it edits it.
- **Warm-ups never count** in sets done, volume, records, weight suggestions,
  pre-fills, "last time", "Done today" or history (`countedSets`,
  `working_sets.dart`). A workout with only warm-ups for an exercise is passed
  over for "last time" and is not a history entry
  (`HistoryEntry.warmups` counts them for the history row).
- **The question** (`EffortCard`): after a normal weight or rep set with reps,
  six choices 0 to 5+ under the current exercise (under the last exercise's
  line when every set is logged). Tapping the chosen one clears it. It is
  derived from the last set in the draft, so it stays during the rest and after
  a restart and goes away on the next Log. Two rows of three when a sixth of
  the width is under 48 or "5+" doesn't fit. The answer shows on the set's chip
  ("100×5, 3 left").
- **The coach's target** reads "Target: 60 kg, 2 left" (or "Target: 2 left")
  on the coach card, and "3×5 · 2 left" in the plan.
- **History rows** (not behind the flag): the date is followed by the warm-up
  count ("Thu, Dec 24, 2 warm-up sets"). At the row's end, under the change
  badge, the workout's effort: the fewest reps left among the sets at its
  heaviest weight (`HistoryEntry.effort`, the server's `rir_at_top`), e.g.
  "2 left". A workout without an answer reads "Not logged" when another of this
  exercise has one; with no answers at all, nothing shows. Cardio rows show
  neither.
- **Estimated best single** (exercise history, only with the flag on): two
  cards between the summary and the history. Epley, weight × (1 + reps ÷ 30),
  the weight itself for 1 rep, from counted sets of 1 to 10 reps with a weight
  above zero; the best estimate of each workout (`EstimateBestSingle`). kg
  exercises only. The window is the last 3 calendar months (from the same day 3
  months back, or that month's last day when it is shorter). The first card
  shows the latest estimate to one decimal, "Up / Down / No change" from the
  window's first point (compared as rounded; hidden with one point; never a
  good or bad colour), and a line chart with a spoken summary. The second card
  explains the formula and says it is not a weight to try alone. No estimate in
  the window: no cards. It is worked out on the phone, never stored, and is not
  a record, badge, notification or analytics event. Reps left don't change it.
- **Limits:** to turn a logged set into a warm-up, delete it and log it again.
  Effort can only be given for the last set. An app before E2 shows a warm-up
  as a normal set. On a very small phone with large text the dock scrolls, and
  the question's title can be above the fold while the log dock is open.

## Cardio (time and distance)
Design: [designs/cardio_logging.md](../designs/cardio_logging.md). PR 3 of 4:
planning, logging and progress in the app (the coach's web is PR 4).
- **Flag `cardio`** (off) only guards *adding*: the library's 8 cardio
  exercises, the Cardio muscle chip and the "Weights / Cardio" choice for an
  own exercise. Reading, logging, showing and editing targets never depend on
  it.
- **Plan.** `unit: cardio` with a time (`secs`), a distance (`meters`,
  `dist: "m"` when typed in metres) or both; 1 rep, no weight, step or range.
  The exercise screen has Rounds, a Time and a Distance switch (the last one
  on stays on), km / m, and Rest.
- **Limits.** 1-36000 seconds, 1-300000 metres; km takes up to 2 decimals,
  metres whole numbers. Arabic digits work.
- **Workout.** Two tiles (Time, Distance), a stopwatch (Start, Stop,
  Continue, Reset) and Log. The stopwatch is kept in the draft
  (`cardio_timer`), so it goes on through a closed app; its time wins over a
  filled-in one, and typing a time resets it. Faster than 60 km/h shows a
  warning and can still be logged. A stopwatch never logged is dropped.
- **Filled in** from an earlier round today, else last time; a time is carried
  to a distance target only when last time was the same distance.
- **Elsewhere.** Sets read "5 km · 29:40" ("Done" for a set without values);
  cardio has no volume, weight record or trend.
- **Records** (`Cardio.record`, `RecordKind`): every cardio round of today
  against every cardio round of the exercise in earlier workouts, at most one
  per exercise: longest distance (further to the nearest 100 m), else fastest
  time at a distance done before (the longer distance when two), else longest
  time (only when no round ever had a distance). First times and ties are
  none; bare sets never count. The finish sheet reads "5 km · 29:40"; a
  screen reader also hears which record it is.
- **Pace** "5:56 /km" when there is a time and at least 100 m.
- **History.** Each round with its pace, one line a round. The badge compares
  the best round with the workout before that has one (`Cardio.change`): time
  at the same distance ("0:30 faster" / "slower"), else distance
  ("↑ +1 km"), else time when neither has a distance ("↑ +5:00"). The summary
  card shows first → latest best round, that change, the best round and the
  workouts; with only bare sets there is no card and rows say "Done". The
  Progress list shows the latest best round and the change since the first.

## Coach note and target weight
Design: [designs/coach_exercise_notes.md](../designs/coach_exercise_notes.md).
In a gym or coach space the coach can set, per plan exercise, a note
(`coach_note`, 1–200 characters) and a target weight (`target_weight`, in the
exercise's unit). They are written from the dashboard only; the app reads them.
- **Read** as `Exercise.coachNote` / `targetWeight`. A value the server's rules
  would refuse (too long, control or direction characters, out of range) reads
  as none. They are written back to JSON only when set, and the server keeps
  its own values when a client saves (migration 0066).
- **Shown** in a card ("From your coach" / "From your captain") on the plan's
  exercise and under the current exercise during the workout (both exercises of
  a superset); the plan day lists the weight next to the target, and Today
  marks it "Coach's weight" / "Captain's weight". All of it is read from the
  phone's plan copy, so it works offline.
- **Prefill:** a target weight is the first set's weight, ahead of last time's
  (`SuggestWeight`, `Trend.coach`), for fixed reps, ranges and plates. A weight
  already logged today or set by hand still wins.
- **Unit change:** changing the exercise's unit drops the target, after a
  confirmation sheet.
- **Sync:** the same plan `version` with different content (an ended membership
  clears the two fields without a new version) replaces the phone's copy with
  no toast, unless an offline edit is still waiting.
- **Cleared** from the phone on sign-out, account deletion and when the
  membership ends.
- Flows: `integration_test/flows/coach_note_flow.dart` (also run without a
  device by `test/features/workout/coach_note_e2e_test.dart`).

## Rules
- **Days have stable ids** (`WorkoutDay.id`). Finished workouts, the workout
  in progress and the chosen day store the day's **id**, not its position,
  so reordering or deleting days never points them at the wrong day.
- **Next day** = the day after the last *finished* session's day in the
  current order, wrapping around (`GetNextWorkout`). No history, or that day
  was deleted → day 1 (an edit pins the right day first, below).
- **Chosen day** (`saveChosenDay`, a `ChosenDay`) wins over the computed
  day; unknown ids are ignored; finishing a workout clears it. Picked by the
  member: no waiting banner. Pinned by a plan edit (`byEdit`): the banner
  still shows.
- **Waiting** = today is after the day following the last finished session.
- **Suggested weight** (`SuggestWeight`), from the latest session that has
  the exercise (day 4 uses day 1's sets for the same exercise):
  - every working set hit the target reps, with at least the target number of
    sets → heaviest weight + the exercise's weight step (50×12 ×3 → 52.5 ↑);
  - average reps within 2 of the target → same weight (22.5×12, 12, 11 → 22.5 →);
  - otherwise → one step lighter, never below 0 (↓);
  - no sets → first time, no number.
  Lighter warm-up sets don't count against the increase. An exercise with a
  rep range uses double progression instead (see "Rep ranges").

- **Start weight** (`WorkoutFlow.startWeight`): an exercise's first set
  today starts at last time's *second* set (15, 20, 25 → 20; one set → that
  one; 0-rep sets ignored), so the member adjusts from a working weight
  instead of from 0. The home screen still shows the suggestion (↑ / → / ↓)
  next to each exercise; the dock doesn't jump to it.
- **A second workout the same day** is allowed, never blocked: after a
  workout was finished today, Start first asks "You already trained today"
  (Start another / Cancel). Resuming a workout in progress doesn't ask. The
  plan moves on as usual.
- **Any order** (field test 2026-11-03: alternating a back and a bench
  exercise wasn't possible). "Tap any exercise to do it now" sits above
  the list; tapping an unfinished exercise makes it the current one
  (`ActiveWorkoutController.pick` → `WorkoutDraft.focusId`, stored as
  `focus`, so a killed app keeps it). It stays current until another is
  picked or all its sets are logged, then the plan's order resumes. A
  running rest keeps running. Sets are counted per exercise, so the
  summary, records and "next" are right whatever the order. Event:
  `workout_exercise_picked` (`position`, `exercises`; no personal data).
- **Rest** starts after each set with the exercise's rest time; none inside
  a superset round or after the last set of the day. Stored as an end time,
  so it is right after the app was in the background or killed.
- **Rest over notification** (`RestAlarmHost` → `RestAlarmSync` →
  `RestAlarm`; app-wide since 2026-11-10, mounted in `AppShell`): while a
  rest runs and the app is **not in front** (locked, background, app
  switcher), a local notification waits for the rest's end time:
  "Rest over" / "Barbell Back Squat · set 2" (the set after the rest, in
  the app's language). In front, nothing is scheduled: the screen counts
  down, and when the rest **runs out on screen** (not skipped) it buzzes
  and **rings right away** with the in-app chime (`RestChime`: the sound
  `assets/audio/rest_over.wav` from `scripts/move_sounds.py` through
  `flame_audio`, mixed with music, plus `StrongVibration`: an Android
  pattern through the `azm/vibrate` channel, three system vibrations on
  iOS). It needs **no notification permission** (Android normal permission
  `VIBRATE`); on iOS the silent switch mutes the sound, the vibration
  still comes. Field test 2026-11-03: a vibration alone was missed at the
  gym (2026-12-05: and a notification can be turned off). It does
  not ring when the rest was skipped early, or ended more than 2 s ago
  (it already rang in the background). It is removed when the member comes back, and
  rescheduled or removed on +15 s, skip, log, edit, delete and finish.
  Closing the workout screen keeps it (the pill shows the rest): locked or
  in the background on any screen, it rings at the end; in front on
  another screen, it rings at the end too (`RestAlarmSync.ringInFront`,
  never on the workout screen itself, which rings on its own). The first
  update after a launch always cancels, so a notification
  left by a killed app never rings over the screen.
  - **Android: a foreground service rings it (2026-12-07,
    [design](../designs/rest_timer_service.md)).** Every real Android phone
    answered `on_time: false` ("Alarms & reminders" off by default on
    Android 14+), so the inexact alarm rang 10+ minutes late. Now, while a
    rest runs in front, Dart only *arms* it (`azm/rest_timer`
    `arm`/`disarm`, `RestTimer` in `core/notifications/rest_timer_channel.dart`);
    `MainActivity.onStop` starts `RestTimerService` (foreground service of
    type `specialUse`, no runtime permission): a countdown notification
    (`rest_running`, low importance) and a wake lock, then "Rest over"
    (`rest_over`, id 1) at the end; `onResume` stops it before Dart hears
    `resumed`. Dart creates both channels (`createRestChannels`) at the
    first arm. The plugin alarm is only the fallback when Android refuses
    the service (`refused` event); a rest that ends in the background never
    calls `cancel` (the service is posting). Coming back (`resumed`) still
    cancels, clearing a shown "Rest over". **Skip rest** in the app
    disarms (Android) or cancels (iOS): nothing rings. Android no longer
    shows the "Alarms & reminders" sheet (`askOnce` / `status` ignore
    exact alarms there). Tapping "Rest over" opens `/workout` (cold:
    `openedFromRest`; warm: `opened`, `onNewIntent`); only the boolean extra
    `azm.rest_over` is read. Phones whose maker kills the app when it is
    swiped away still ring nothing then (as before). Plan B if Play rejects
    `specialUse`: type `health` (design, section 3).
  - **Whole seconds (2026-12-06):** the time is sent rounded up to the
    next whole second. The plugin sends it to iOS as ISO 8601 text, and
    `DateTime.now()` on iOS carries microseconds (`.123456Z`); iOS's
    `NSISO8601DateFormatter` reads fractions only to the millisecond, so the
    date came out nil and the notice never rang with notifications allowed
    (field test). Android parses it differently.
  - **iOS start-up fix (2026-12-06):** the plugin's `initialize` answers
    whether permission was granted, so with nothing asked at start-up it
    answers `false` on iOS. `LocalNotifications` read that as a failure and
    stopped every call: no prompt, nothing scheduled, and no Notifications
    row in the app's iOS Settings. On iOS a finished `initialize` is now
    success. No capability is needed for local notifications (Push
    Notifications is for remote ones). A phone that already passed its first
    rest gets the "off" sheet at its next workout; Turn on shows the iOS
    prompt.
  - **iOS schedules it when the rest starts (2026-12-06):** iOS suspends
    the app right after it leaves the screen, before a schedule call made
    then reached the system: field test, nothing rang with the phone locked.
    So on iOS the notice waits from the rest's start (`RestAlarmSync.
    scheduleInFront`) and is rescheduled or removed on every change, like
    before; on screen it is hidden and silent (all `present*` flags off),
    the chime rings instead. Its sound is the same chime,
    `ios/Runner/rest_over.wav` in the app bundle (copied by
    `scripts/move_sounds.py`, checked by `test/security/platform_config_test.dart`).
    Android is unchanged: scheduled only in the background (its process
    isn't suspended, and a scheduled notice would pop up over the app).
  - **Background notification (2026-12-05):** Android channel `rest_over`
    (a new id: channels can't change after creation; the old `rest_timer`
    is deleted once per app run before the first schedule), importance and
    priority max, category `alarm` ("Alarm or timer request"), vibration
    pattern 0/400/200/400/200/600 ms, sound. iOS: alert, banner, list and
    sound, interruption level `timeSensitive` (2026-12-06): it skips the
    notification summary, and breaks through a Focus only when that Focus
    allows Time Sensitive Notifications (Settings → Focus → the mode →
    Apps; checked on a phone 2026-12-07: with it off the alert arrived
    silently in Notification Center). The app can't read Focus (that needs
    the Communication Notifications capability), so on iOS the
    notifications-off sheet adds one line on allowing it
    (`restFocusHint`). Needs the Time Sensitive Notifications capability on
    both App IDs (docs/release.md → One-time setup).
  - **Permission** is asked (system prompt) once, at the member's **very
    first rest**, never at launch (Apple: ask "in a context that helps
    people understand why"); remembered in `rest_alarm.asked`. After that,
    at the **first rest of every workout** the app reads the phone live
    (`RestAlarm.status`, never stored): notifications **off** → a sheet
    ("Know when your rest is over", Turn on notifications / Not now);
    Android 12+ notifications on but **Alarms & reminders off** (`late`,
    may ring up to an hour late) → the existing sheet to open that
    setting. Once per workout (by its start time): a second rest, or a
    first-ever "no", is not nagged again in the same workout. Turn on
    shows the system prompt when the phone still can, else opens the app's
    notification settings (`RestAlarm.turnOn`). Events:
    `rest_alarm_reminded`, `rest_alarm_turn_on`.
  - **Decisions (2026-12-05):** stayed on `flutter_local_notifications`
    23.0.4 (published 2026-11-23, current) rather than `awesome_notifications`
    0.12.1 (2026-07-01): switching would not change the permissions the OS
    needs. A notification, not a full-screen alarm: Android 14+ limits
    full-screen intents to calling and alarm-clock apps, the Play policy test
    forbids `USE_FULL_SCREEN_INTENT`, and a looping alarm is too much in a
    gym.
  - **Plugin:** `flutter_local_notifications` 23 (2026-11-24; its changelog:
    Flutter ≥ 3.44, Android `compileSdk` 37, AGP 9.1.1). The app sets
    `compileSdk = 37` in `android/app/build.gradle.kts` (Flutter 3.47.8's
    default is 36) and uses AGP 9.1.1 (`android/settings.gradle.kts`).
  - **Android 14+**: exact alarms ("Alarms & reminders") are off for new
    installs, and an inexact alarm can be 10 minutes to an hour late. So
    when notifications are allowed but exact alarms aren't, a sheet
    explains and opens the setting (**Open settings** / **Not now**).
    Without it the notification is scheduled **inexact**
    (`inexactAllowWhileIdle`): it may come late, but it rings. Until
    2026-11-03 nothing was scheduled, and the field test found the alarm
    silent on Android. Android 12–13 grant it by default.
  - **Tap** the notification: if the app was killed, it opens on
    `/workout`; otherwise it comes back on the screen it was on, where the
    pill says **Go!** and opens the workout. The payload is never read.
- **Records** = heavier than any earlier set of that exercise (first times
  are not records). Cardio has its own three (see "Cardio").
- Inputs are clamped: weight 0–1000 kg (NaN/∞ → 0), reps 0–999.

## Move games rounds in the history
A Move games round (`docs/features/move_games.md`) is saved as its own
session: `day_id` `move` (`WorkoutSession.moveDayId`), one set of
`push_ups`, weight 0. It is not a plan day:
- the next workout never moves on because of it, and it never makes
  "you trained today" true (`GetNextWorkout` skips Move sessions);
- for the level it counts as one workout on a day with at least 20 reps
  of rounds, never more than one a day (`GetLevel.moveRepsForLevel`);
- saving a round keeps the day the member chose (`SaveMoveRound`);
- Progress lists push-ups once they have history, even when push-ups is
  not in the plan (`extraHistoryExercisesProvider`); `/progress/push_ups`
  opens its history with no plan days;
- in a gym it uploads like any workout; the captain's dashboard shows it as
  "Move · push-up round (camera)".

## Plan editor
Days: add, rename (Arabic + English), delete, reorder. Exercises in a day:
add, rename, delete, reorder, superset with the next one. Targets: sets,
reps, rest (s), weight step (kg). Everything is saved on the phone after
each change ("Saves as you go"); there is no Save button.
- **Logged by** (`Exercise.unit`, field test 2026-11-03): *Weight (kg)*
  (default), *Machine plate* (the number on the weight stack: the stepper
  reads "7 plate" and moves one plate; sets read `#7×12`), or *Reps only*
  (no weight stepper; "Log 20 reps"; sets read `20, 18`). The weight step
  chips show only for kg. Stored as `unit` in the plan JSON, written only
  when not kg, so kg plans are unchanged; unknown values read as kg. Gym
  plans accept the key from migration `0016_plan_exercise_unit.sql` (pgTAP:
  `supabase/tests/plan_exercise_unit.test.sql`); the published app ignores
  it, so a plate exercise shows its number as kg there until it updates.
  Volume counts kg exercises only; suggestions move one plate, and keep
  weight 0 for reps only. Changing the unit doesn't convert old sets.
  Event: `plan_targets_changed` with `field: unit`.
- **Adding an exercise** opens a sheet: *Pick from the library* (the shared
  library, `docs/features/exercise_library.md`) or *Write your own* (the name
  sheet, as before). A library exercise keeps the library's id, so earlier
  workouts of it show up again.
- **Screens:** `/plan` (days; "Next" and "In progress" badges),
  `/plan/<dayId>` (exercises; supersets as A/B with the rail and the pair's
  rest), `/plan/<dayId>/<exerciseId>` (names, steppers, weight step chips,
  superset switch, delete). ⋯ on a row: rename, superset, move up/down,
  delete. Drag handles reorder; "Move up / down" do the same for screen
  readers. Deletes ask first; history is never deleted.
- **The waiting workout stays the same after any edit** (`KeepNextWorkout`):
  adding, renaming or reordering days doesn't change "next". If the waiting
  day itself is deleted, the next day after it (old order) that still exists
  waits. Done by pinning a `ChosenDay(byEdit: true)` only when the history
  alone would point elsewhere; the member's own choice is kept while its day
  exists.
- **The day of a workout in progress is editable** (2026-12-20; it used to
  be locked, owner: "I can't edit while a workout runs"): rename, add /
  delete / reorder exercises, targets, rest, ranges, supersets, library
  exercises. Only deleting the day itself is refused
  (`PlanEditError.lockedDay`, `EditPlan.deleteDay(lockedDayId:)`): the
  workout would have no day. The day shows an info banner ("Changes show in
  it right away") and "Continue the workout". Why it is safe: the workout
  points at ids and every plan save invalidates
  `activeWorkoutControllerProvider`, which reloads the plan;
  `WorkoutFlow` recomputes the cursor from the day + logged sets and stays
  safe when targets drop below what was logged, a focused exercise is
  deleted or a superset changes.
- **New ids are new**: `day-<time36>` / `ex-<time36>`, checked against every
  id in the plan, the history and ids already issued (`newPlanId`,
  `takenIds`). A deleted exercise's id is never reused, so a new exercise
  never inherits old history. Renaming keeps the id, so history stays.
- **Limits** (`PlanLimits`, checked by `EditPlan` and again by
  `LocalWorkoutRepository.savePlan`, which refuses with `ValidationFailure`):
  1–14 days, ≤ 30 exercises a day, names 1–40 characters in each language,
  sets 1–10, reps 1–100, rest 0–600 s in 15 s steps, weight step a finite
  number > 0 and ≤ 50 (choices 0.5 / 1 / 1.25 / 2 / 2.5 / 5; another stored
  value shows as its own chip). Steppers clamp to the limits.
- **Names** (`PlanNames`): one language is enough (it fills the other);
  trimmed, new lines and runs of spaces become one space, control and
  bidi-override characters removed. Injection-like text (`'; DROP TABLE`,
  `<script>`) is stored as plain JSON text, never interpreted.
- **Supersets:** "with the next one"; the last exercise of a day never keeps
  it (deleting/moving its partner ends it). The first of a pair has no rest
  of its own (its rest stepper is off: "After the pair").
- **A day with no exercises** is allowed in the plan. If it is the waiting
  day, home shows "No exercises in this day yet" and **Add exercises**
  (opens that day) instead of Start.
- **A new plan** ("Build your plan") is saved when its first day is added
  (`plan_created`, `source: editor`); the new day opens right away.
- **Old data** (saved before day ids) migrates by position when read: plan
  days get `day-1` … `day-n` (`legacyDayId`), sessions/drafts' `day` index
  and the old int chosen day map to the same ids. The template uses those
  ids too. Nothing is rewritten until the next save.
- **Solo = on this phone only.** In a gym workspace the plan lives on the
  gym's server: see "In a gym" below.

### In a gym (plan sync, rights, upload queue)
Doc read 2026-11-03: Supabase `rpc` and upsert (`ignoreDuplicates`) in
`supabase_flutter` 2.x as pinned in `pubspec.lock`; Flutter 3.47.8 overlay and
`Semantics.liveRegion`; SharedPreferences (no secrets are stored in the plan
copy or the queue).
- **Where the plan comes from.** While a gym workspace is active the screens
  read a copy of the gym plan kept on the phone (`PrefsGymPlanStore`, key
  `gym.plan.<membership id>`; the solo plan is left alone and comes back when
  the member goes solo). `GymWorkoutRepository` (a `WorkoutRepository`
  decorator, put in `workoutRepositoryProvider` by `gymProviderOverrides`)
  keeps history and the level where they were: they belong to the person, in
  any workspace. The chosen day and the draft are the membership's own (see
  "Per workspace").
- **When it syncs** (`GymSync`, started by `GymSyncHost` in `AppShell`): app
  start, the active gym changes, the app comes back to the front, the network
  returns, and after a workout ends. Offline: the copy is the plan, nothing
  is shown as an error. First time in a gym and offline: no plan yet.
- **The captain's change wins** (`SyncGymPlan`). A higher `version` replaces
  the local plan. The waiting workout stays (`KeepNextWorkout`). **A workout
  in progress is not touched**: the new plan waits (`pending`) and is applied
  when the workout ends (`workoutFinishedHookProvider`). The toast **"Your
  captain updated your plan"** (`AppToast`, 6 s, announced to screen readers,
  never blocks a tap) shows once per version, only when someone else
  (`updated_by` ≠ the member's own membership) made the change, and only when
  the plan really changed on the screen (not while it waits).
- **Saving goes to the server first** (`save_plan(membership, base_version,
  body)`); the copy on the phone changes after the server says yes. If the
  captain saved in between (`plan_changed`), the member's change is not saved,
  the captain's plan is loaded and the editor says so (`errorPlanChanged`,
  *Retry* reloads). **Offline** (network or timeout): the edit is kept on the
  phone (`StoredGymPlan.unsynced`, `version` = the base it was made on) and the
  editor shows no error. The next sync (`SyncGymPlan`: network back, app
  resumed, app start) sends it first with that base. Refused — the captain
  changed the plan meanwhile, the right was taken away, or the server won't
  take it — the edit is dropped, the server's plan replaces it and the toast
  says the captain updated the plan (decision §11/§12: the captain wins).
  Event `gym_plan_offline_edit_synced` (`result`: `uploaded` | `dropped`).
- **Quick edits are queued.** Saves (and the background sync of an offline
  edit) of one membership go out one at a time (`PlanSaveQueue`); while one is
  in flight only the newest plan waits and is sent next, on the new version, so
  fast changes never clash with themselves. The editor ignores the result of a
  save that a newer edit has passed, so the screen never goes back to an older
  plan.
- **Rights** come from the membership (`PlanPermissions.of`): *edit targets*
  (sets, reps, rest, weight step), *edit plan* (days and exercises, implies
  targets), *build own plan* (make the first plan when the captain made
  none; the server allows that once, with `base_version 0`). Without a right
  the screens hide or lock it: no add, rename, delete, ⋯ or drag handle
  (lock icons + a note "Your captain manages this plan" / "You can change
  sets, reps, rest…"); with no plan and no right to build one, "Your captain
  hasn't made your plan yet". The controller refuses the same change
  (`PlanEditError.notAllowed`, event `plan_change_refused`) and the server's
  RLS/`save_plan` refuse it a third time.
- **A right revoked while the editor is open.** The editor watches the rights:
  when they change it reloads from what is saved and locks to the new rights;
  an edit still in flight is refused (`notAllowed`) and never reaches the
  server. If the server refused first (`forbidden`), the editor shows the
  usual save failure and nothing is stored.
- **Finished workouts** (`QueueSession` + `UploadSessions`): saved on the phone
  first, tagged with the membership, and added to an append-only queue
  (`PrefsSessionOutbox`, key `gym.session_outbox`, ≤ 1000). The session id is
  the hash of day, time and sets (same as the solo import), so sending twice
  stores one row (`unique (person_id, client_id)`, `ignoreDuplicates`). Sent
  oldest first, ≤ 50 per request, one membership at a time; an entry leaves
  the queue only after the server confirmed. A transient failure keeps
  everything and retries with a back-off (30 s, 1, 2, 4 … 15 min) and on the
  next trigger; a membership the server refuses (ended) stays queued and does
  not hold back other gyms. Solo workouts are never queued.
- **Known limit:** the editor autosaves every change, and the server lets a
  trainee with only *build own plan* save once (version 0). A member who may
  only build their own plan can therefore start it, but later edits need
  *edit plan*; the captain finishes it.

## Progress (history per exercise)
How each exercise moved since the member started (design: board 3.3b,
"History").
- **Progress** (`/progress`, the chart button on the home bar): every plan
  exercise once, in plan order: first → latest heaviest weight, number of
  workouts, and the gain badge (↑ +7.5 / ↓ −2.5 / Same). Not done yet: says
  so. Each exercise is its own glass card with its picture (built as it
  scrolls in, so no glass card is taller than the screen). Day chips on top
  (*All*, *Day 1*, *Day 2* …, only when the plan has more than one day) show
  one plan day's exercises (`ExerciseProgress.dayNumbers`; cardio rows are
  in "Cardio"); Move games
  exercises are under *All* only. Tap a card for its history.
- **Exercise history** (`/progress/<exerciseId>`, also by tapping an
  exercise on the home screen): first a card about the exercise — its
  picture (the gym's cover or the drawing), the other language's name, the
  plan's target and rest, the workout it belongs to as a chip ("Chest &
  Back · Days 1, 4" — a day the plan repeats shows once, Arabic uses "،" so
  the numbers read in order) and **How to do this exercise** (the library's
  screen: pictures, steps, video; hidden for a custom exercise). Then
  "Since <first date>", first → latest, the best set and the number of
  workouts; then every time, newest first ("Today", "Tue, Oct 27"), each in
  its own small card with its sets and the change from the time before
  (built as it scrolls in: one glass card as tall as the list used too much
  memory, GYM_TRACKER-12).
- Matched by exercise id, so an exercise on two plan days (or renamed)
  keeps one history. Sets with 0 reps are left out. Dates use Western
  digits in Arabic too.
- With the `notes` flag: a "Your notes" card under the exercise card
  (newest three, Add a note, See all notes), and the latest note under the
  exercise on the home list and on the workout card, with a Notes button
  next to "How to do it" ([notes.md](notes.md)).
- Unknown ids (old or crafted links) show "This exercise isn't in your
  plan"; never done: the exercise card and how-to, then a note that every
  time will show here. History is capped at the last 200
  workouts (`LocalWorkoutRepository.maxHistory`).
## Levels
Shown in the home screen's top bar (since 2026-12-03, owner's choice; it
was a card under today's exercises): the level figure (`AzmLevelFigure`)
next to the title, with "Your level · Beginner" under it
(`LevelBarTitle`). The figure is exactly as tall as those two lines
(it grows with the system text size) and lines up with the title's top.
Tapping it opens a sheet with the full card
(`showLevelSheet` → `LevelCard`): the weeks in a row and what the next
level needs. The bar's two action icons (notes, menu) use the bar's own
spacing, with no extra gap between them. Worked out by itself from the history
(`GetLevel`); the member never picks it.
- A **week** runs Saturday → Friday and is **active** with 3+ finished
  workouts.
- **Up:** 4 active weeks in a row → intermediate (at least 12 workouts);
  8 more → pro (about 3 months in all).
- **Down:** a break (one or more finished weeks in a row that aren't
  active) drops one level: pro → intermediate → beginner. The week in
  progress never counts as a break.
- **Comeback:** a level reached before comes back in half the weeks
  (2 for intermediate, 4 for pro); the card says so.
- The best level ever reached is stored (`workout.level`), so the comeback
  stays fast after old history is trimmed. Unknown or hostile stored values
  read as beginner.
- The numbers are `GetLevel`'s constructor defaults (`workoutsPerWeek`,
  `intermediateWeeks`, `proWeeks`): change them there and in this list.

## Architecture
- Layered: `lib/features/workout/`
  - `domain/`: `WorkoutPlan`/`WorkoutDay`/`Exercise` (names in both
    languages), `WorkoutSession`/`LoggedSet`, `NextWorkout`; use cases
    `GetNextWorkout`, `SuggestWeight`; `WorkoutRepository`.
  - `data/`: `LocalWorkoutRepository` (SharedPreferences JSON, offline;
    keeps the last 200 sessions; corrupt data → `ValidationFailure`, never a
    crash), `PlanTemplates.fiveDaySplit`.
  - `domain/`, workout in progress: `WorkoutDraft`, `WorkoutFlow` (set order
    and supersets, prefill, rest), `SummarizeWorkout` (volume, records).
  - Rest notification: `domain/services/rest_alarm.dart` (`RestAlarm`,
    `RestAlarmNotice`, `RestAlarmAccess`, `RestAlarmStatus`),
    `domain/services/rest_chime.dart` + `data/services/flame_rest_chime.dart`
    (on-screen sound) with `core/haptics/strong_vibration.dart`,
    `data/services/notification_rest_alarm.dart`
    on `core/notifications/local_notifications.dart` (the plugin wrapper),
    `presentation/rest_alarm_sync.dart` (when to schedule; owned by
    `ActiveWorkoutPage`, which watches the app lifecycle),
    `widgets/rest_alerts_sheet.dart`. Wired in `Dependencies.restAlarm` and
    `Dependencies.restChime`;
    `bootstrap.dart` opens `/workout` when the notification launched the app.
  - `presentation/`: `ActiveWorkoutController` → `ActiveWorkoutPage` →
    `ActiveWorkoutView` (list with the current exercise scrolled to the top,
    `LogPanel` / `RestPanel` dock, edit and finish sheets); `NextWorkoutController` (AsyncNotifier, no automatic
    retry since `guard` retries), `NextWorkoutPage` → `NextWorkoutView`,
    `ExercisePreviewRow`, `WorkoutFormat` (numbers; LTR isolates inside
    Arabic so "22.5×12, 12, 11" is never reordered).
- State: Riverpod; `clockProvider` makes dates testable.
- Data sources: on-device only for now. Nothing leaves the phone except the
  analytics events below. The rest notification is local (no push token).
- Plan editor: `domain/usecases/plan_rules.dart` (`PlanLimits`,
  `PlanNames`, `validatePlan`, `newPlanId`), `edit_plan.dart` (`EditPlan`:
  every change as a pure function; `KeepNextWorkout`; `takenIds`),
  `entities/chosen_day.dart`. `PlanEditorController` (auto-disposed
  AsyncNotifier shared by the three screens: plan, waiting day, locked day,
  save failure + retry) → `PlanPage`/`PlanView`, `PlanDayPage`/`PlanDayView`,
  `PlanExercisePage`/`PlanExerciseView`; `widgets/plan_widgets.dart` (row,
  superset rail, name / delete / ⋯ sheets, reorderable card). Shared
  controls added to `app_controls.dart`: `AppTextField`, `AppSwitchRow`,
  `AppChoiceChip`, `AppDangerButton`.

## Rest notification setup
Package: `flutter_local_notifications` **23.0.4** + `timezone` **0.11.2**
(pub.dev and changelogs checked 2026-11-01, version re-checked 2026-12-05; 22.3.2 fixed iOS 27 exceptions
when permission is denied). Docs read the same day: Apple "Asking
permission to use notifications"; Android "Schedule alarms" and "Behavior
changes: Android 14 — schedule exact alarms are denied by default"; the
plugin README.
- **Android:** `SCHEDULE_EXACT_ALARM` only (user-granted). Not
  `USE_EXACT_ALARM`: Google Play allows it only for alarm-clock and calendar
  apps. `POST_NOTIFICATIONS` (Android 13+ prompt) comes from the plugin;
  `VIBRATE` (normal permission, no prompt) is declared in the manifest for
  the rest chime too. One receiver, `ScheduledNotificationReceiver`, not exported; no
  boot receiver (a rest doesn't survive a reboot). Core library desugaring
  on (`desugar_jdk_libs` 2.1.4, as the plugin). Small icon:
  `drawable-*/ic_stat_rest.png` (white logo silhouette from
  `assets/branding/icon_foreground.png`), kept from R8 by `res/raw/keep.xml`.
  Channel `rest_over` ("Rest timer" / "مؤقت الراحة"), max importance,
  alarm category, vibration pattern, schedule mode `exactAllowWhileIdle`. Some OEMs (Xiaomi, Huawei…) kill
  background alarms: see dontkillmyapp.com.
- **iOS:** entitlement `com.apple.developer.usernotifications.time-sensitive`
  in `Runner.entitlements` (capability **Time Sensitive Notifications** on
  `com.mohager.azm` and `com.mohager.azm.stg`); no Info.plist key.
  `AppDelegate` sets the `UNUserNotificationCenter` delegate. Alert + sound,
  interruption level `timeSensitive`.
- **Both flavors** share this (main manifest, one AppDelegate).
- **On a phone** (CI can't: the simulator would stop on the permission
  prompt, so tests fake `RestAlarm`): start a workout, log a set, allow,
  stay on screen → at 0:00 the chime rings and the phone vibrates (with
  notifications off too); lock the phone → "Rest over" at 0:00 with sound
  and vibration; turn notifications off, start a new workout → the sheet at
  its first rest; unlock early → nothing
  rings; Android 14: Not now → it still pops up, maybe late (inexact);
  turn on Alarms & reminders → on time. Since 2026-11-10 also: log a set,
  close the workout (the pill shows the rest), lock → it rings; stay on
  the home screen → it rings in front. Setup re-checked 2026-11-10 against
  the plugin README of the installed 22.3.3 (receiver, desugaring, icon
  kept from R8, iOS delegate): nothing missing.
- Routes: `/` (home) shows `NextWorkoutPage`; `/workout` the workout in
  progress (with none: an empty state with a way home); `/progress` and
  `/progress/<exerciseId>`; `/plan`, `/plan/<dayId>`,
  `/plan/<dayId>/<exerciseId>`.

## Analytics events
| Event | When | Properties |
|---|---|---|
| `plan_created` | Member picks a ready plan | `source: template`, `template` (`full_body_3` / `upper_lower_4` / `split_5`), `days` |
| `next_day_chosen` | Member picks the next day | `day` (1-based) |
| `workout_left` | A workout in progress was left by picking another day | `sets` (logged sets dropped) |
| `workout_started` | A new workout starts | `day` (1-based) |
| `workout_finished` | Finish confirmed | `day`, `sets`, `planned_sets`, `minutes`, `records`, `cardio_rounds` (a count; never a time or distance), `warmup_sets`, `effort_sets` (sets with reps left said; `sets` leaves warm-ups out), `coach_notes`, `coach_targets` (counts of the day's exercises with a note / a target; never the text or the weight) |
| `set_effort_logged` | Reps left chosen after a set (not when cleared) | `left` (0–5; 5 = 5 or more; no weights) |
| `effort_question_changed` | "Ask for reps left" switched in Settings | `on` |
| `workout_exercise_picked` | An exercise is picked out of the planned order | `position` (1-based), `exercises` |
| `progress_opened` | Progress screen opened | none |
| `exercise_history_opened` | An exercise's history opened | none (the id comes from a link) |
| `level_reached` | A new best level (once per level) | `level` (`intermediate` / `pro`) |
| `today_note_opened` | An exercise of "Done today" opened its notes sheet | `exercises` (count in that workout; no names or ids) |
| `workout_pill_tapped` | The floating workout pill was tapped | `state` (`start` / `resume` / `rest` / `rest_over`) |
| `rest_alarm_answered` | The first rest's permission question was answered | `allowed` (notifications on), `on_time` (and exact alarms on), `mode: service` (Android: `on_time` then means notifications on) |
| `rest_alarm_reminded` | The first rest of a workout found notifications or Alarms & reminders off | `status` (`off` / `late`), `mode: service` (Android) |
| `rest_alarm_service` | Android: a rest left the screen (once per rest) | `started` (`false` = Android refused the service, the plugin alarm took over; `true` is an estimate sent when the app leaves the screen) |
| `rest_alarm_turn_on` | The member tapped Turn on in the "off" sheet | `status` after the prompt (`on` / `off` / `late`) |

Every event also carries `app` (`gym_tracker`) and `environment`
(`staging` / `prod`). Screen views (`$screen`) use the route names: `home`,
`workout`, `progress`, `exercise_history`, `settings`. PostHog dashboard:
**Azm – workouts** (filtered to bundle `com.mohager.azm`).

| `plan_opened` | Plan editor opened | none |
| `plan_created` | First save of a plan built in the editor | `source: editor`, `days` |
| `plan_day_added` / `plan_day_renamed` / `plan_day_deleted` / `plan_day_moved` | A day changed | `days` (count after) |
| `plan_exercise_added` / `plan_exercise_renamed` / `plan_exercise_deleted` / `plan_exercise_moved` | An exercise changed | `days`, and `source` (`library` / `custom`) on added, with `kind` (`cardio` / `strength`) for a custom one |
| `plan_superset_changed` | Superset switched | `on`, `days` |
| `plan_targets_changed` | A target changed | `field` (`sets` / `reps` / `rest` / `weight_step` / `unit` / `range` / `cardio`), `on` (for `range`: turned on or changed vs off), `days` |
| `plan_change_refused` | The gym's rights refused an edit (safety net) | `kind` (`structure` / `targets`) |
| `gym_plan_synced` | The gym's plan was replaced, or set aside for a workout in progress | `replaced`, `deferred` |
| `gym_plan_updated_shown` | The "Your captain updated your plan" toast was shown | none |
| `gym_sessions_uploaded` | Queued workouts were sent | `count`, `left` |
| `gym_plan_offline_edit_synced` | A plan edit made offline was sent, or refused and dropped | `result` (`uploaded` / `dropped`) |

No names, ids or values typed by the member are sent.

## Feature flags
`cardio` (off): adding cardio exercises (above). `set_effort` (off): entering
reps left and warm-ups (above). (`active_workout` was removed
when the workout screen shipped.)

## Tests
- Unit: `test/features/workout/domain/` (suggestion rules with the brief's
  real numbers, next-day and missed-day logic), `data/` (round-trip, history
  cap, corrupt / injection-like / huge stored data), controller and
  `WorkoutFormat`.
- Widget: `next_workout_view_test.dart`: content, missed-day banner,
  supersets, Start gating, empty / error / loading, Arabic; plus
  `screensUiTests` for 4 states × 32 variants with screenshots.
- Progress: `get_exercise_history_test.dart` (order, changes, 0-rep sets,
  hostile ids), `progress_controller_test.dart`, `progress_view_test.dart`
  and `exercise_history_view_test.dart` (`screensUiTests` for every state),
  `estimate_best_single_test.dart`, `exercise_history_page_test.dart` (the
  `set_effort` flag shows the estimate),
  `test/security/deep_link_test.dart` (`/progress`, crafted ids); the
  leg-day integration test ends on the squat's history.
- Integration: `integration_test/app_test.dart`, first launch → template →
  next workout → settings; leg day; a month of training → Intermediate;
  rest notification (lock and unlock during a rest, +15 s, skip, close).
- Rest notification: `rest_alarm_sync_test.dart` (front/background,
  +15 s, skip, edit, close, killed app, errors), `active_workout_page_test.dart`
  (real screen and lifecycle: first-rest ask, text in English and Arabic,
  finish/close, the Android 14 sheet, the off sheet on a later workout),
  `notification_rest_alarm_test.dart` (asked once, hostile stored value,
  status and turn on, old channel deleted once, Android without exact
  alarms, channels prepared once, tap flag from the service),
  `core/notifications/rest_timer_channel_test.dart` (method names and
  arguments, errors swallowed, `refused` / `opened` events), the sync
  group "Android: rest timer service" (arm, +15 s, skip, background, refused,
  close), `core/haptics/strong_vibration_test.dart`
  (Android pattern, iOS three buzzes, errors never throw),
  `data/services/flame_rest_chime_test.dart` (vibrates even when the sound
  failed to load), `core/notifications/local_notifications_test.dart`
  (the plugin's channel on Android and iOS: no prompt at start-up, exact
  mode, loud channel details, init retry, notificationsEnabled, skipped
  without exact alarms or in the past),
  `widgets/rest_alerts_sheet_test.dart` (`screensUiTests`, both prompts
  and the iOS Focus line), and
  `test/security/` (manifest permissions, notification tap → `/workout` only).
- Levels: `get_level_test.dart` (up, down, comeback, Saturday weeks, UTC),
  repository (round trip, hostile stored values), controller (best level
  saved), `next_workout_view_test.dart` (card texts in English and Arabic),
  `widgets/level_card_test.dart` (`screenUiTests` for every level state),
  `test/core/ui/azm_level_*_test.dart` (figure vs. the design).

- Plan editor: `plan_rules_test.dart` (names, hostile and huge input,
  limits, ids), `edit_plan_test.dart` (every edit incl. the day in progress,
  only `deleteDay` refused, last day,
  supersets, clamping, `KeepNextWorkout`: reorder, delete the waiting / last
  finished day, the member's choice, the banner, migrated history),
  repository (round trip with ids, hostile names, refused invalid plans,
  migration of plan / sessions / draft / old int chosen day, hostile stored
  chosen day), `plan_editor_controller_test.dart` (build from nothing, ids
  never reused, rename keeps history, next stays after reorder/delete, the
  day in progress, failed save + retry, load error), widget tests
  `plan_view_test.dart`, `plan_day_view_test.dart`,
  `plan_exercise_view_test.dart` (every state + sheets in
  `screensUiTests`), home (plan button, Build your plan, empty day) and
  settings, `test/security/deep_link_test.dart` (`/plan` links: crafted ids,
  extra segments, links can't change data), `plan_editor_e2e_test.dart` and
  the integration demo (shared `integration_test/flows/build_plan_flow.dart`).

## Decisions & edge cases
- Android "Rest over" on a locked phone: foreground service, reviewed
  design in [rest_timer_service.md](../designs/rest_timer_service.md)
  (options, edge cases, Play declaration, manual test).
- The template is the member's real plan (`plan_templates_test.dart` pins
  it). Targets are 3×12 except abs (3×15); squat rests 120 s. Change the
  targets when the member gives them.
- **Days 4 and 5 (fixed 2026-11-10).** Until then the template repeated
  day 1's exercises on day 4 and day 2's on day 5, although the owner's plan
  trains the same muscles with other exercises. Now day 4 is بار عالي ·
  ظرافة · دفع جهاز مستوي · طرمبة واسع · كابل تجميع من فوق · جهاز همر ضيق ·
  بطن, and day 5 is دفع جهاز أمامي كتف · رفرفة دمبل جانبي كتف · حبل على الوش ⇄
  ترباس بار سميث · مسطرة كابل من تحت باي ⇄ حبل خلفي تراي · تكوير على جهاز
  الحصان ⇄ دمبل زوجي تراي. Only abs (days 1 and 4) and the rope pushdown
  (days 2 and 5) are shared, so they share their history.
  - **Saved plans are upgraded** when days 4 and 5 are still exactly the old
    copies (same day ids, never edited): on the phone when the plan loads
    (`PlanTemplates.upgrade`, `LocalWorkoutRepository.loadPlan`; skipped
    while a workout of day 4 or 5 is in progress), and on the server by
    migration `0018_template_days_4_5.sql` (gym plans in `plans` and
    personal plans; version + 1 so phones fetch it; `updated_by` null, so no
    "captain updated your plan" toast). Anything edited is left alone.
  - English names confirmed by the owner (2026-11-10), including `Lat
    Pulldown Machine` (ظرافة), `Wide-Grip T-Bar Row` (طرمبة واسع) and
    `Two-Hand DB Overhead Extension` (دمبل زوجي).
- Exercise ids are stable strings; history is matched by id, so renaming an
  exercise keeps its history. Renaming changes only that day's copy of an
  exercise that is on two days (abs on days 1 and 4); their history is
  shared.
- Day ids instead of blocking edits: reordering is free, only the day of a
  workout in progress can't be deleted, and the waiting workout never jumps.
- **Sets of an exercise deleted mid-workout are kept and saved**: they stay
  in the draft, the summary counts them and the saved session has them, so
  history never loses sets (they just have no row on the workout screen).
- **Only the day itself can't be deleted** while its workout runs.
- **Done today** tests: `get_next_workout_test.dart` (`doneToday`),
  `next_workout_view_test.dart` (card with notes on / off, Arabic wrap,
  hostile name, `screensUiTests` states), `workout_flow_test.dart` and
  `active_workout_controller_test.dart` (plan edited during the workout),
  integration `notes_flow.dart`.
- Numbers use Western digits in both languages, like gym plates.

## Demo & post
**Hook (first 2 seconds):** Log a set in one tap, between breaths.
**Scenario (what the integration test shows, with beat() pauses):**
1. Fresh install: "No plan yet".
2. Tap **Pick a ready plan** → the three plans → **5-day split** → Day 1 of 5,
   Chest & Back.
3. Scroll the seven exercises, each with its target and suggestion.
4. Open settings.
5. Second test: choose day 3 (legs), start, add 20 kg, log, rest, +15 s,
   skip, log set 2 in one tap, finish → home shows day 4.
**Caption (English):** Pick a plan once. Every time you open the app, it shows today's workout and the weight to use. Skip a day and the workout waits for you.
**Caption (Egyptian Arabic):** اختار خطتك مرة واحدة، وكل ما تفتح التطبيق هيقولك تمرين النهارده والوزن اللي تشيله. لو فوّت يوم، التمرين بيستناك.
**Hashtags:** #flutter #buildinpublic #gym #fitness

**Sets to failure (rep range):** build a plan → the barbell bench from the
library → 2 sets, reps from 6, **Rep range** on (6–10), 5 kg steps → the day
reads `2×6–10` → start → 35 kg, 8 reps (to failure), log → set 2 starts at
35 × 6, log → finish → Today says **→ Keep** 35 kg.
**Hook:** Your coach said "to failure". The app finally gets it.
**Caption (English):** Training to failure in a rep range? Azm keeps the weight while your reps climb, and tells you to go heavier only when every set hits the top.
**Caption (Egyptian Arabic):** بتلعب للفشل في مدى عدات؟ عزم بيخليك على نفس الوزن وإنت بتزوّد عدات، ويقولك تزوّد الوزن بس لما كل المجموعات توصل لآخر المدى.
**Hashtags:** #flutter #buildinpublic #gym #fitness

**Rest notification (fourth test):** start legs, log the squat, the rest
starts; lock the phone → "Rest over · Barbell Back Squat · set 2" waits
for 2:00; unlock → gone; +15 s moves it; skip removes it; close the
workout mid-rest → nothing rings.
**Caption (English):** Lock your phone between sets. Azm tells you when the rest is over, and which set is next.
**Caption (Egyptian Arabic):** اقفل موبايلك بين المجموعات، وعزم هيقولك لما الراحة تخلص والمجموعة الجاية إيه.

**Levels (third test):** a month of training → the home screen's bar shows the
intermediate figure → tap it: the level details.
**Caption (English):** Train 3 times a week and your level climbs. Take a break and it drops, but coming back is twice as fast.
**Caption (Egyptian Arabic):** اتمرّن 3 مرات في الأسبوع ومستواك يطلع. لو وقفت بينزل، بس الرجوع أسرع بالنص.

**Plan editor (fourth test):** "Build your plan" → add "صدر وتراي / Chest & Triceps" →
add Bench Press and Rope Pushdown → open Bench Press, 4 sets, 5 kg step →
back home: the new day is waiting → Start: "Set 1 of 4".
**Hook:** Your plan, your exercises, in under a minute.
**Caption (English):** Build your own plan in the app: days, exercises, sets, reps, rest. Reorder anything, and the workout waiting for you stays put.
**Caption (Egyptian Arabic):** اعمل خطتك بنفسك من التطبيق: الأيام والتمارين والمجموعات والعدات والراحة. رتّب زي ما تحب، والتمرين اللي مستنيك مش هيتغير.
**Hashtags:** #flutter #buildinpublic #gym #fitness #riverpod

**Workout pill (last test):** the 5-day plan with a picture on every
exercise → Settings: the pill waits in the corner → one tap starts day 1 →
**How to do it** on the current exercise → on the how-to page the pill shows,
then slides into its edge tab → tap the tab → the pill goes back to the same
set → log it.
**Hook:** Start or resume your workout from any screen.
**Caption (English):** Every exercise now has its picture, and how to do it is one tap away. The little workout button follows you everywhere: start, resume, or watch your rest from any screen.
**Caption (Egyptian Arabic):** كل تمرين بقى ليه صورته، وطريقة الأداء على بعد دوسة. وزرار التمرين الصغير معاك في كل حتة: تبدأ أو تكمّل أو تشوف الراحة من أي صفحة.
**Hashtags:** #flutter #buildinpublic #gym #fitness

**Coach note and target weight:** Today already shows "Coach's weight" → open
the plan → the day → the exercise: the coach's note → back → start: the note is
under the exercise and set 1 is at the coach's weight → log → finish.
**Hook:** Your coach's cue, right where you lift.
**Caption (English):** Your coach writes the cue and the weight once. They are there on every set, even without internet.
**Caption (Egyptian Arabic):** الكوتش بيكتب الملاحظة والوزن مرة واحدة، وتلاقيهم قدامك في كل مجموعة، حتى من غير نت.
**Hashtags:** #flutter #buildinpublic #gym #coaching

**Cardio** (`cardio_flow.dart`, flag on; not for posting while the flag is
off): a day with the treadmill and a run → the stopwatch → log → type 31:00
against 5 km → finish → train the day again → the run in 29:40 → the finish
sheet shows the new record → the run's history: "1:20 faster".
**Hook:** 5 km, 1:20 faster. Your app noticed.
**Caption (English):** Time it or type it: cardio sits in your plan next to your lifts, with your pace, your progress and a record when you beat yourself.
**Caption (Egyptian Arabic):** عِدّ الوقت أو اكتبه: الكارديو بقى في خطتك جنب تمارين الحديد، ومعاه سرعتك وتقدّمك ورقم جديد لما تكسر رقمك.
**Hashtags:** #flutter #buildinpublic #gym #cardio

**Warm-ups and reps left** (`set_effort_flow.dart`, flag on; not for posting
while the flag is off): a bench day, 2×8 → a 20×10 warm-up with the switch (no
rest, still set 1) → 40×8, tap "2" → rest → one tap for set 2, tap "1" →
finish: 2 of 2 sets, the warm-up isn't one.
**Hook:** How many more could you have done?
**Caption (English):** Mark your warm-ups so they never inflate your numbers, and tap how many reps you had left. Logging a set is still one tap.
**Caption (Egyptian Arabic):** علّم مجموعات التسخين عشان متدخلش في أرقامك، ودوس على عدد العدات اللي كانت فاضلة. تسجيل المجموعة لسه بدوسة واحدة.
**Hashtags:** #flutter #buildinpublic #gym #fitness

## Home menu (UX pass)
The home bar has one button, **Menu** (`home_menu_button`). It opens a sheet
(`home_menu_sheet.dart`, built on `showAppSheet`) with two cards of rows,
styled like Settings (2026-11-22): a green-tinted icon tile, the name, a short
line saying what is there, and a chevron (at least 56 high, a hairline between
rows; screen readers hear the name and the line). First card, training:
*Your plan* (when there is one), *Progress*, *Move*. Second card
(`HomeMenuEntry.secondary`): *My account* first (people with a gym account,
key `home_account_button`; a brand dot, `home_account_dot`, while gym news or
coach messages are unread: `accountUnreadProvider`), then *Gym or solo*
(people with a gym account) or
*Join your gym* (people training alone, so the way into a gym is one tap from
home), and *Settings*. Each row keeps its old key (`home_plan_button`, ...).
To add a destination, add one `HomeMenuEntry` (with its `detail`) in
`NextWorkoutView._menuEntries`. Tests: `home_menu_sheet_test.dart` (with
`screensUiTests` for the solo and gym menus), `next_workout_view_test.dart`,
`gym_flows_test.dart`, the integration tests (`openHomeMenu`).
The rows are the shared `AppMenuCard` / `AppMenuRow` (`core/ui`); the plan's
⋯ sheet uses them too (2026-12): rename, superset (with its switch), move up
/ down in one card, delete alone in a second card in the error colour.

## The phone's database
Workouts, the plan, the draft, the chosen day and the best level live in a
SQLite database (`azm.db`, `sqflite`) instead of one JSON list in
SharedPreferences. Spec: `docs/designs/never_lose_history.md` §1.
Body measurements and coach messages are not kept in it: they live in a second
file left out of phone backups
([private_phone_data.md](../designs/private_phone_data.md)).

- **Tables:** `sessions` (a row per finished workout; the key is its content
  hash `sha256(day_id|finished_at|sets)`, so the same workout can never be
  stored twice), `kv` (plan, draft, chosen day, level, markers) and
  `quarantine` (what could not be read). **No cap** on history (a sanity limit
  of 100,000 rows only stops a runaway bug); the preferences fallback still
  keeps the last 200.
- **Code:** `WorkoutDatabase` (open, create, repair, the move),
  `SqliteSessionStore` / `SqliteWorkoutKv` (`lib/features/workout/data/local/`),
  `LocalWorkoutRepository.stores(kv, sessions)` (the one repository, on either
  storage: all its behaviour tests run against both),
  `openWorkoutRepository` (the start-up choice). `WorkoutSession.clientId` is
  the hash (also the server's `client_id`).
- **The one-time move** (first start after the update): one transaction copies
  every workout (`insert or ignore`), the plan, draft, chosen day and level as
  their raw strings, checks the row count, then writes the marker. The old
  preference keys are **not** deleted: they are the fallback, and a start that
  finds them changed (a start on preferences, or an older release) moves the
  changes in again. Unreadable history goes to `quarantine` (the app starts
  with an empty history instead of an error for ever); one bad workout among
  good ones is set aside and the rest move.
- **When something is wrong:** the database cannot be opened → this start uses
  the preferences (reported to monitoring, tried again next start, no error
  screen). The file is not a database → it is renamed `azm.db.corrupt-<time>`,
  a new one is made and filled from the old keys.
- **Schema version 2** (Dec 2026) adds the `notes` table
  ([notes.md](notes.md)). An upgrade that fails is **not** treated as a
  corrupt file: the file is kept, that start uses the preferences
  (`local_db_migration_failed {reason: upgrade}`) and the next start tries
  again.
- **Speed** (CI numbers, 5,000 workouts): first read about 25 ms, saving a
  workout about 3 ms; moving 50,000 workouts about 2 s. Targets on a mid-range
  phone: save ≤ 50 ms, first read ≤ 300 ms.
- **Analytics** (no workout in them): `local_db_migrated` `{sessions:
  0|1-50|51-200|200+, ms: <50|<250|<1000|1000+}`, `local_db_migration_failed`
  `{reason: open|verify|repaired}`.
- **Tests:** `test/features/workout/data/local/workout_database_test.dart`
  (every row of the spec's move table, crashes, a corrupt file, 50,000
  workouts, speed), the repository suite on both storages, and
  `test/security/local_database_test.dart`.

