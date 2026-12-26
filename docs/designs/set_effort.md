# Design: effort per set, warm-up sets and estimated best single

*   **Status:** Approved by the project owner, 2026-12-25
*   **Date:** 2026-12-25 (code read at `a3ae4f4`)
*   **Boards:** [Azm nutrition and set effort](https://claude.ai/artifact/Qdq4q6HLu75TVHC2i5nxA7), boards 11–12
*   **Not reviewed with EGM yet:** the plugin was not loaded in this session.

## Overview
After logging a set, the lifter can tap how many more reps they had left
(0 to 5+). They can mark a set as a warm-up, and see an estimated best single
over time. The coach can set a target such as "2 left". Coaches call this RIR
(reps in reserve); the app says "left" in plain words.

## Goals
1. Logging a set stays one tap. Effort is optional and asked **after** Log.
2. Warm-ups never count in sets done, volume, records or weight suggestions.
3. Old app versions still open every plan and workout.

## Non-goals
RPE as a second scale, tempo, drop sets, changing the suggested weight from
effort, percentage-based plans, effort on cardio or timed holds.

## Data
| Where | Key | Rule |
|---|---|---|
| a logged set | `rir` | whole number 0–5; 5 means "5 or more"; missing = not answered |
| a logged set | `warmup` | only `true`; missing = a normal set; never together with `rir` |
| a plan exercise | `target_rir` | 0–5, written by a coach or captain only |

- `private.sets_problem` refuses unknown keys today, so **the server ships
  first**. An upload from a new app to an old server would be refused.
- `target_rir` follows `coach_note`: a client can't write it, the server puts it
  back when an old app saves (`keep_coach_fields`), and copies, templates and
  ended memberships drop it.
- `LoggedSet` already ignores unknown keys, so an old app shows a warm-up as a
  normal set. Accepted: on that phone only, its volume is a little higher.

## Every place that must skip warm-ups
- App: `workingSets`, `SuggestWeight`, `SummarizeWorkout`, records, set counter,
  and the pre-fill (the first working set must not start at the warm-up weight).
- Server: `sets_done` / `done_ids` and top weight in the member progress views
  (0012, last changed in 0067). An exercise with only warm-ups is not done.
- Web: progress tables and charts, which show warm-ups as a count.

Today `workingSets` treats sets lighter than the heaviest as not working sets.
That stays for old data; `warmup` is the clear signal for new data.

## Estimated best single
- Epley: **weight × (1 + reps ÷ 30)**, and the weight itself for 1 rep.
- Best normal set of a workout with 1–10 reps, kg exercises only.
- Always labelled "estimated", with the formula on screen. It is not a record
  and gets no badge or push. Computed when shown, never stored.
- Effort isn't used in it: two people judge "2 left" differently.

## Screens
- **Workout:** a six-button row appears under the logged set and goes away on the
  next Log. A "Warm-up set" switch sits in the dock and turns off after each set.
- **Plan:** the coach's target reads "2 left" beside sets and reps.
- **Exercise history:** the estimate chart, then workouts with their effort.
- **Coach's web:** a target field in the plan editor; effort in member progress.
- Screen readers hear "2 reps left", and every button is at least 48 high.

Flag `set_effort` hides **entering** it in the app. Showing stored values never
depends on the flag, as for cardio.

## Delivery: one PR each
| PR | What | Needs |
|---|---|---|
| E1 | Server: keys, views, keep and strip rules, pgTAP; app reads and keeps them | approval |
| E2 | App: effort row, warm-up switch, all skip rules | E1 live |
| E3 | App: estimated best single | E2 |
| E4 | Web: target, progress | E1 live |

E2 may only be released after E1 is deployed to prod.
Must-have tests: a 60 kg warm-up doesn't change the 100 kg suggestion, volume or
records; a plan saved by an old app keeps `target_rir`.

## Decisions by the project owner (2026-12-25, the recommended answers)
1. The app says "reps left", not RPE or RIR.
2. It asks after every normal set, skipping is free, and a switch in Settings
   stops the question.
3. Everyone sees the estimate, coached or not.

## Added while building
- Neither `rir` nor `warmup` is allowed on a cardio round, and `target_rir` is
  only for `kg`, `plate` and `reps` exercises. It goes away when the unit changes
  to seconds or cardio.
- `save_plan` didn't need a change: its helpers do the work.
- The progress views add `warmup_sets` and `rir_at_top`: the fewest reps left
  among the sets at the heaviest weight, empty when none was answered.
- The app drops a bad `rir`, `warmup` or `target_rir` instead of refusing the
  whole workout or plan.
- E2: a warm-up starts no rest, keeps the same set next and doesn't switch a
  superset. To turn a logged set into a warm-up, delete it and log it again.
- E2: the question is only about the last logged set, so it needs no state of
  its own and survives a restart. Two rows of three buttons when six would be
  under 48 wide.
- E2: a finished workout with only warm-ups still moves the plan on and counts
  as a workout, because both count workouts, not sets.
- E3: the estimate card is behind the `set_effort` flag too, like the rest of
  the track. Warm-up counts and reps left on history rows are not: they show
  what was really logged.
- E3: the estimate uses the last three calendar months, kg only, sets of 1 to
  10 reps. "Not logged" shows only when another workout has an answer.
- Web: reps left is a list, not a text box, so it can't be invalid. Timed holds
  offer only a note (the button says "Add a note").
- Web: the warm-up and reps-left columns show only for an exercise that has such
  a value. A workout with only warm-ups of an exercise has no progress row, so
  those warm-ups appear only in the recent workouts' count.
