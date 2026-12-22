# Design: a coach's note and target weight on a plan exercise

*   **Status:** Approved by the project owner
*   **Date:** 2026-12-22

## Overview

A coach (or a gym captain) builds each client's plan in the web dashboard. For
one exercise of one client they can set sets, reps, rest and a weight step,
but not two things they say every day: "knees out, pause 1 s at the bottom"
and "squat at 100 kg". This design adds both to the plan: a short **coach
note** and one **target weight**. The client sees them in the plan and during
the workout, also offline, and cannot write or edit them.

**Words used here**
- **Target weight:** the new field. The exercise's existing numbers (sets, reps,
  rest, weight step, unit) are called its **settings**; code calls them
  "targets" (`setTargets`, `can_edit_targets`).
- **Coach space / gym:** both are a `gyms` row. A **membership** links a person
  to one, with a role (owner, captain, trainee) and a status (active, ended).
- **Manager:** someone `save_plan` lets write this client's plan as staff: the
  coach (owner of the coach space), the gym's owner, or a captain with the
  `members_plans` permission for this client. Everyone else is a **client**.
- **Gym plan / personal plan:** a membership's plan is in `plans`, saved by
  `save_plan`. A person's own plan, used outside any gym or coach space, is on
  the phone and, with backup on, in `personal_plans`. This design is about gym
  plans; neither the app nor the server writes the
  fields to a personal plan. (A person could by calling the API by hand, only to
  their own row.)
- **"Close my coaching":** the coach shuts down the whole coach space, for every
  client. Removing one client is a different ending.
- **The project owner:** approves this design. "Owner" alone means the owner of a
  gym or coach space.

## The Problem

- Advice about one exercise lives in chat, away from the exercise.
- The app suggests a weight only from the client's own history
  (`SuggestWeight`), so the coach has no way to set it.
- The gym's own exercise steps (`docs/designs/gym_exercise_steps.md`) are the
  same for every member of a gym. They are not advice for one person.

## Goals

1. One plain-text note (1 to 200 characters) and one target weight per
   exercise, per client plan.
2. Only a manager of that client can set them on a gym plan; the server enforces
   it.
3. A client's save from an older app version doesn't lose them (as long as the
   exercise and its unit stay), and they appear on the phone at the first sync
   after the app is updated.
4. The target weight fills in the first set, for fixed reps and for rep ranges.
5. The coach sees on the plan page what the client last lifted next to the
   target weight, and a mark when that weight was reached.
6. After one sync and with no network, both show in the plan and the workout.
   Every changed screen passes `screensUiTests` (both languages, light and dark,
   small phone to tablet, large text) with a 200-character note, uncut.

## Non-Goals

- RPE/RIR (how hard a set felt, or how many reps were left). It is not a free addition: it needs logging per set, a new session
  field and its own screens. Later work.
- Cardio (distance, minutes), per-set schemes (pyramids, drop sets, AMRAP),
  tempo, unilateral logging. Later work.
- Notes on a day or on the whole plan; links, pictures or formatting in a
  note; a client's answer to a note (messages exist for online coaching).
- Notes or target weights in plan templates.
- Raising the target automatically; a history of targets.
- Writing either field in the mobile app.
- A push when a target is reached or a note changes.

## Decisions by the project owner (2026-12-22)

1. One target weight for all sets. It stays until the coach changes it, takes
   the place of the app's suggestion, and the client may still log another
   weight.
2. A client who changes sets or reps keeps both fields. Changing the unit
   removes the target and keeps the note. Deleting the exercise deletes both.
3. Online coaches and gym captains both get the feature.
4. The note belongs to one client: copies and templates carry neither field.
5. When the coaching ends (any way), both fields are deleted. Today a client who
   leaves or is removed loses the whole plan, and the copy "Close my coaching"
   makes is only read while restoring a backup, so a kept note would rarely be
   seen but would stay readable by a former coach. "Keep your coach's plan" is a
   separate feature, and could then keep the notes.
6. The coach sees the result on the plan page. No alert is sent.
7. No report button for a note in this feature. The client can leave the coach
   or gym (which blocks them) or write to support. Later: one report path for
   every text a coach writes. The risk until then is a question in a store
   review.

## Critical User Journeys

### CUJ 1: the coach writes, the client trains
- **Given** a client with squats 3×5 in kg, on the new app version.
- **When** the coach opens the client's plan on the web, enters 100 as the
  target weight and "Knees out", and presses Save.
- **Then** the client's app takes the new plan as it does today. Today shows
  100 kg with the badge "Coach's weight". The workout shows the note under the
  exercise and set 1 filled in with 100 kg. The client may log 95; set 2 then
  starts at 95, as today, and the target stays visible.

### CUJ 2: a client on an old version edits the plan
- **Given** the same plan, and a client whose app version doesn't know the
  fields and who may change the exercise's settings (the default for a coach's
  client).
- **When** they change sets from 3 to 4.
- **Then** the server stores 4 sets **and** the coach's note and target. After
  the app is updated, the next sync brings both to the phone.

### CUJ 3: the coach copies a plan
- **Given** a plan with notes and target weights.
- **When** the coach copies it to another client or saves it as a template.
- **Then** neither field is in the copy, and the dialog says so, and says that notes and target
  weights in the other client's current plan will be removed.

### CUJ 4: the coaching ends
- **Given** a client whose coach plan has a note and a target weight.
- **When** the client leaves, is removed, or the coach uses "Close my coaching".
- **Then** both fields are deleted from the plan on the server. A plan copied by
  "Close my coaching" has neither. If the client comes back, the old plan has
  neither.

### CUJ 5: training offline
- **Given** a plan with both fields, synced once.
- **When** the client trains with no network.
- **Then** the note, the target weight and the filled-in weight all work, and the
  workout is sent later, as today.

## Technical Plan

### Where the fields live

Two optional keys on an exercise in the plan JSON (`plans.body`):

| Key | Type | Rule |
|---|---|---|
| `coach_note` | string | 1–200 characters, trimmed, not only spaces; line breaks allowed; no other control characters and no direction-control characters (`private.plain_text_ok`, the rules of coach messages). **Trimmed** means neither the first nor the last character is white space, U+00A0 or U+FEFF |
| `target_weight` | number | in the exercise's own unit. `kg`: above 0, up to 1000, at most 2 decimals. `plate`: a whole number, 1 to 1000. Refused for `reps` and `seconds` |

Missing means "none"; `null` is refused. A plan without them stays exactly as
it is today.

200 characters because the whole plan is limited to 64 KB. An Arabic letter
takes 2 bytes, so 48 exercises with full notes add about 19 KB. A plan at its
maximum size (14 days of 30 exercises) with a full note on each would not fit
and is refused with the existing "too large" message.

```text
 coach's web editor ── save_plan (manager: stored as sent) ──┐
                                                             ▼
 client's app ── save_plan (client: coach fields put back) ─► plans.body
       ▲                                                     │
       └──────────── sync (cached on the phone) ◄────────────┘
```

### Older app versions

Today's parser reads the keys it knows and ignores the rest, so an older app
opens such a plan. When it saves, it writes only the keys it knows, so the
fields would be lost. Refusing its save would block every client who has not
updated. Instead the server puts the coach's fields back.

**Rule in `save_plan`, only when the writer is not a manager:**
1. Check the sent body (`plan_problem`), as today.
2. Remove `coach_note` and `target_weight` from every exercise in it, so a
   client can never write them.
3. For each exercise, find the stored one with the same **day id and exercise
   id** (an exercise id may appear in several days). Copy its `coach_note`; copy
   its `target_weight` only when the unit is the same. A missing unit means kg.
4. Check the merged body again (`plan_problem`), so a plan that grew past 64 KB
   is refused with `invalid_plan: too large` and not with a raw table error.
5. Use the merged body from here on: for the "nothing changed" check, the
   rights check and the save.

With no stored plan (the client builds the first one) step 2 still applies.

What the client ends with is decided by the plan as it is **sent**. Deleting an
exercise and adding it again, or changing its unit and changing it back, before
one send, leaves the coach's fields in place. Renaming an exercise keeps both,
as it keeps the exercise's history today.

The updated app sends the plan as it has it, both fields included; the server
ignores a client's values either way, so the app needs no second rule.

A manager's save for a membership that has **ended** is stored without both
fields. Otherwise a save already on its way when the client leaves would bring
them back.

### The phone's copy after an update

Every sync downloads the whole plan, then ignores it when the version is one the
phone already has. A phone that cached version 5 with the old app has a copy
without the fields, so after the update it would never show them.

New rule: when the versions are **equal** and the two plans differ in content,
the server's plan replaces the phone's, without a toast. A lower version is
still ignored. An unsent edit still goes first. When a workout is in progress
nothing is changed or kept waiting; the next sync after it does the work (today a
plan that arrives during a workout is kept until it ends and then shows "your
captain updated your plan", which would be untrue here).

The same rule repairs the cases where the server put a field back that the
phone's copy no longer has (an exercise deleted and added again, or a unit
changed twice, before one send).

### The weight the client sees

`SuggestWeight` returns the coach's target when the exercise has one, before it
looks at history, with a new trend value `coach`. Every screen that shows the
suggestion then shows the target with one badge, "Coach's weight" / "وزن
الكوتش" ("Captain's weight" / "وزن الكابتن" in a gym), and never "lighter" beside it.

First weight of a set, in order:
1. the weight of the last set logged today for this exercise (as today);
2. the suggestion, when the exercise has a coach's target (new) or a rep range
   (as today);
3. last time's weight (as today);
4. 0.

Reps are filled in as today. While a target is set the app does not suggest a
heavier weight: that is decision 1. The editor's help text tells
the coach.

### Who can write

| Person | Coach's fields |
|---|---|
| Coach (owner of a coach space); gym owner; captain with `members_plans` for that client | set, change, remove, in the web editor |
| Client, whatever they send | never written; the stored values stay |
| Client with the right to change the plan's structure | deleting the exercise deletes them |

A gym owner who trains on their own gym plan counts as a manager, so their app
sends both fields as it has them. If they save before the updated app's first
sync, or from an old app, their own fields are lost. Accepted.

### Copies, templates, endings

- **Copy to other clients:** the dashboard removes both fields in the one
  function that only copies use (`PlansRepository.replace`). The server can't
  tell a copy from an edit.
- **Templates:** the database removes both from every template it stores, in the
  trigger that already guards `plan_templates`. One client's note must never
  reach another client, so this doesn't depend on each screen remembering it.
- **Apply a template / copy onto a client:** replaces the plan, as today. When
  a chosen client already has a plan, the dialog always says that coach notes and
  target weights in it will be removed. (It doesn't know which plans have some.)
- **"Apply to everyone on this template"** (sends one exercise's settings to the
  other clients on it) and **Reset** (one exercise back to the template's
  settings) change named fields only, so each client's own note stays. A changed unit removes the target.
- **A membership ends** (any path): a database trigger deletes both fields from
  that plan and raises its version. "Close my coaching" ends the memberships
  first and copies the plans after, so its copy is already clean.
- **The phone's copy** of a gym plan is deleted on sign-out, on account deletion,
  and when a refresh from the server says the membership is not active any more
  or no longer lists it. Today it stays in the app's storage. An edit made
  offline and not sent yet goes with it at sign-out: accepted. When a session
  ends by itself nothing is deleted, so such an edit survives; if another person
  signs in, their first refresh removes the copy.

### Screens in the app

| Screen | Change |
|---|---|
| Plan → exercise | A card "From your coach" above the exercise's settings, read-only: the note and the target weight. Shown only when one of them exists |
| Plan → day list | the detail line adds the target ("3×5 · 100 kg") |
| Today | the target as the weight, the "Coach's weight" badge. Not the note: up to 200 characters under several exercises would crowd the list |
| Workout, current exercise (and its superset partner) | the badge, then a "From your coach" block under the name with the target weight as text ("Target: 100 kg") and the note in full, above the member's own latest note. The block stays the same whatever weight is logged |
| Workout, other exercises | the weight, as today; the note appears when the exercise becomes current |

- The coach's note and the member's own notes look different: a "From your
  coach" / "من الكوتش" label with its own icon. In a gym it reads "From your
  captain" / "من الكابتن".
- The note wraps and is never cut off. Its direction follows its text. It is
  plain text: no links.
- **States:** the fields come with the plan, so loading, error with retry,
  empty and offline are the screens' existing states. A client changing the
  unit of an exercise that has a target first gets a confirmation: "This
  removes your coach's target weight." ("captain's" in a gym.)
- A malformed `coach_note` or `target_weight` in a stored plan is ignored, here
  and in the dashboard: a hint must never make a plan unreadable.

### Screen on the web (plan editor)

Under each exercise's row, a second line holds **Target weight** (a number
field with its unit, hidden for reps and seconds) and **Note for this client**
(a text area with an "n/200" counter). When both are empty it is one button,
"Add a note or target weight". Both are part of the page's draft: Save,
Discard, the leave warning and the "someone else saved" list work as they do
today, and that list names the changed field without showing the note's text.

- Help text: "Only this client and your team see it. It shows after they update
  the app." and, for the weight, "Stays until you change it. The app won't
  suggest a heavier weight meanwhile."
- Bad input shows a message on the field and Save stays off. Text is checked,
  not silently changed, except for trimming and line endings.
- Changing the unit clears the target and says so. For someone with view rights
  only, both are plain text.
- **Last lifted:** under the target weight, "Last: 100 kg × 5 · 12 Dec" ("Last:
  plate 7 × 5 · 12 Dec"): the
  heaviest set of the latest workout that has the exercise, on any day of the
  plan. **"Reached"** beside it when that weight is at or above the target
  weight; the reps are there for the coach to judge. The mark is for kg only: a
  workout stores no unit, so after a change from kg to plate an old 100 kg would
  count as plate 100. While loading, when it can't be loaded, when the exercise
  was never logged, or when it isn't in the newest 500 results, the line is left
  out and the editor works. With no target weight there is no line.
- Offline, right-to-left, dark mode, 200 % zoom: the page's existing rules.

### Store rules (official pages read 2026-12-22)

- **Google Data safety** ([page](https://support.google.com/googleplay/android-developer/answer/10787469):
  "collect" is "transmitting data from your app off a user's device") and **Apple
  App Privacy** ([page](https://developer.apple.com/app-store/app-privacy-details/):
  "transmitting data off the device"): the note is written on the web, and the
  client's app receives it. A plan save or a backup can carry it back to our
  server, under types both forms already declare. **No new
  type** in either form. The pages don't discuss text one person writes about
  another on a website; this is our reading. The notes in `store/` get one
  paragraph that says it.
- **Is it new user content?** Yes, for the rules on user content: another
  person writes it and the client sees it. Google's
  [policy](https://support.google.com/googleplay/android-developer/answer/9876937) asks for in-app
  blocking for one-to-one content and for a system to report content; Apple
  [guideline 1.2](https://developer.apple.com/app-store/review/guidelines/) asks for a way to report, block and contact. Leaving the coach
  or gym is the block and contact exists. Reporting this text comes later (decision 7).
- **Privacy policy:** a coach or captain can write a note and a target weight on
  the plan; the client, that coach or gym's owner and the staff who may view
  that client can read them; they are deleted when the membership ends or the
  account is deleted. A note may mention an injury, so it is treated as health
  data. On Android and iOS the phone's copy can be part of the phone's own
  backup, like the rest of the plan today; `docs/security.md` says so.

### Analytics

No text, no weight, no names, no ids. The dashboard has no analytics.

| Event | New properties |
|---|---|
| `workout_finished` (exists) | `coach_notes`, `coach_targets`: how many exercises of the day had one (answers "do coaches use it, and does it reach clients?") |

The note never goes to logs, errors, push or the activity log.

## Alternatives Considered

### A: a separate table (membership, day, exercise)
*   **Pros:** an old app can't erase it; copies and templates never carry it.
*   **Cons:** its own access rules, sync, phone cache and clean-up when an
    exercise is deleted; two saves that can disagree; the conflict view has to
    read both.
*   **Reason for Rejection:** more moving parts than one merge rule. It is the
    fallback if the merge proves fragile.

### B: a separate JSON column on `plans`
*   **Pros:** same row and version; an old app can't erase it.
*   **Cons:** every reader joins two documents. Managers need a second
    parameter or function to write it. Entries must be cleaned up on delete, unit
    change, copy and template, or a new plan that uses the same ids inherits old
    notes.
*   **Reason for Rejection:** the cost moves from one server function to every
    reader and writer.

### C: refuse saves from old versions
*   **Reason for Rejection:** clients could not edit their plan until they
    update.

### D: show the target beside the app's suggestion
*   **Reason for Rejection:** Rejected by author: two weights that disagree
    leave the client to guess.

### E: mark the phone's copy as "old format" and download it once
*   **Reason for Rejection:** the plan is downloaded on every sync anyway, so
    comparing it is enough, and the comparison also covers later new fields.

## Risks & Mitigations

| Risk | What happens | Mitigation |
|---|---|---|
| The merge rule has a gap | a client's save loses a note | pgTAP for every case; the fields never leave the server's copy otherwise |
| A copy to another client carries a note | one client reads another's note | one dashboard function strips it and has a test; the server can't check this. Templates are stripped by the database |
| Two staff save the same plan within a second or two | the later save wins and a note is lost | existing gap of the dashboard's version check (`plans.ts`); accepted, it needs a server change to every manager save |
| A target weight gets old | the client stays on one weight | the coach's help text; last lifted and "Reached" on the plan page |
| "Reached" on a lighter or heavier day with the same exercise | the mark compares the latest workout, not the day | reps, weight and date are shown; accepted |
| Notes fill the 64 KB plan | the coach's save is refused with "too large". A client's offline edit that no longer fits is dropped, as any refused edit is today | 200 characters; about 48 full notes take 19 KB |
| A coach writes health details | health data in a plan | readers are limited; deleted at the end; never logged; the editor says who sees it |
| A hurtful note, no report button | a store reviewer may ask | decision 7 |

## Non-Functional Requirements

- **Security:** the validator, the merge rule, the two triggers and the copy function
  are the gates; pgTAP and the dashboard's tests prove them. Text is shown as text on both sides (hostile strings are tested). No
  new table, and nothing new that a client or `anon` may call. No secrets.
- **Performance:** the merge walks at most 420 exercises once per client save.
- **Rollout:** three PRs, in this order.
  1. **Server and the dashboard's "read and keep"**, so nothing can write the
     fields yet and no dashboard refuses them. (`parsePlan` refuses unknown
     keys, so a tab opened before this PR shows such a plan as unreadable until
     it is reloaded. It can't edit it; copying another client's plan onto it
     still replaces it, as a copy always does.)
  2. **App.**
  3. **Web editor**, merged when the version of PR 2 is live on both stores. Data
     is safe earlier; waiting avoids a coach writing notes that no client can see
     yet. It also replaces a feature flag: nothing appears until a coach can
     write.
- **Rollback:** revert PR 3 and no new field is written; existing ones keep
  working. To clear them, one SQL statement runs `strip_coach_fields` over
  `plans` and raises the versions. PR 1's migration is safe to leave in place.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Four-digit numbers are migrations in `supabase/migrations/`. A function is
replaced by copying its latest body into the new migration. The rules are in the
Technical Plan; this part says where they go.

### Texts

| Where | English | Arabic |
|---|---|---|
| Badge, coach space / gym | Coach's weight / Captain's weight | وزن الكوتش / وزن الكابتن |
| Card title, coach space / gym | From your coach / From your captain | من الكوتش / من الكابتن |
| Target in the card, kg / plate | Target: {w} kg / Target: plate {w} | المستهدف: {w} كجم / المستهدف: بلاطة {w} |
| Screen reader, note | Note from your coach: {note} (captain) | ملاحظة من الكوتش: {note} (الكابتن) |
| App, unit change, title | Change the unit? | تغيّر الوحدة؟ |
| App, unit change, body | This removes your coach's target weight. (captain's) | ده هيشيل الوزن اللي الكوتش حدده. (الكابتن) |
| Web, closed row button | Add a note or target weight | ضيف ملاحظة أو وزن مستهدف |
| Web, fields | Target weight / Note for this client | الوزن المستهدف / ملاحظة للعميل ده |
| Web, note help | Only this client and your team see it. It shows after they update the app. | العميل ده وفريقك بس اللي بيشوفوها. بتظهر بعد ما يحدّث التطبيق. |
| Web, weight help | Stays until you change it. The app won't suggest a heavier weight meanwhile. | بيفضل لحد ما تغيّره. التطبيق مش هيقترح وزن أتقل طول ما هو موجود. |
| Web, weight error, kg / plate | Enter a weight from 0.01 to 1000 / Enter a whole number from 1 to 1000 | اكتب وزن من 0.01 لـ 1000 / اكتب رقم صحيح من 1 لـ 1000 |
| Web, note error | Up to 200 characters, plain text only | لحد 200 حرف، نص عادي بس |
| Web, unit changed | The target weight was removed because the unit changed. | الوزن المستهدف اتشال عشان الوحدة اتغيرت. |
| Web, last lifted | Last: {weight} × {reps} · {date} / Reached | آخر مرة: {weight} × {reps} · {date} / وصله |
| Web, copy and template dialogs | Coach notes and target weights are not copied. | ملاحظات الكوتش والأوزان المستهدفة مش بتتنسخ. |
| Web, a plan is replaced | Coach notes and target weights in the current plan will be removed. | ملاحظات الكوتش والأوزان المستهدفة في الخطة الحالية هتتشال. |
| Web, change list | coach note / target weight | ملاحظة الكوتش / الوزن المستهدف |

Words already used in the ARB and `ar.ts` files (kg, plate) win over this table.

### PR 1: server, and the dashboard reads and keeps

1. `supabase/migrations/0066_coach_exercise_notes.sql` (create; take the next
   free number on `main`):
   - `private.plan_problem(jsonb)` (latest: 0025): accept the two keys, checked
     after `unit`. Errors: `bad coach note`, `target weight out of range`.
   - `private.strip_coach_fields(p_body jsonb)`: the body without the two keys,
     same order. A body of the wrong shape comes back unchanged, so the existing
     check still refuses it.
   - `private.keep_coach_fields(p_stored jsonb, p_sent jsonb)`: steps 2 and 3 of
     the rule. `p_stored` may be null.
   - `public.save_plan` (latest: 0031): the merge, or the strip for a manager on
     an `ended` membership, goes after the version check (a stale save still
     answers `plan_changed`) and before the "same body" check, as `v_body := …`.
     Use `v_plan.id is null` for "no stored plan", not `found`. Same signature,
     answer and errors.
   - Trigger `plans_end_coach_fields` on `public.memberships`, after update of
     `status`, when it becomes `ended`: `strip_coach_fields(body)`,
     `version + 1`, `updated_by` null, only when the body changes. Security
     definer, `search_path = ''`.
   - `private.plan_templates_guard()` (0019): strip `new.body` before it compares
     the old and new body, so a note alone doesn't raise the version.
   - The two helpers are revoked from `public`, `anon` and `authenticated`,
     unless a caller that isn't security definer needs them.
2. `supabase/tests/coach_exercise_notes.test.sql` (create):
   - validator: 200 and 201 characters, empty, spaces only, untrimmed (space,
     line break, U+00A0), line break inside, control characters, U+2028,
     direction characters, wrong types, null, HTML and SQL-like text; good and
     bad weights per unit; plans without the keys;
   - a client's save: keys absent, forged, unit changed, same exercise id in two
     days, exercise deleted, first plan, unchanged (no new version), merged body
     over 64 KB, `can_edit_targets` and `can_edit_plan` still enforced;
   - managers: with and without the permission, a coach of another space, a save
     after the end (stored without the fields), a pending member (kept);
   - endings: leave, removed, `close_coaching`, a client who comes back;
   - templates: stored without the keys, version unchanged, applied.
3. `dashboard/src/plans/model.ts`: `coachNote?`, `targetWeight?` in `parsePlan`,
   `toBody`, `planProblem`; `withoutCoachFields(plan)`. Both go **before** `top`
   in every object that is built: `PlanPage` compares drafts as JSON text.
4. `dashboard/src/core/plainText.ts` (create): the text rule, taken from
   `coaching/messages.ts`, which then uses it. It also refuses U+2028 and U+2029,
   as the app does.
5. `dashboard/src/plans/diff.ts`, `text.ts`, `src/i18n/en.ts`, `ar.ts`: two new
   `TargetField` values with their `diff.f.*` keys (the only texts of PR 1). `TARGETS` in
   `templateDiff.ts` doesn't get them; `templateChanges` there compares
   `withoutCoachFields` plans.
6. `dashboard/src/plans/edit.ts`: `setTargets` drops the target weight when the
   unit changes; `setCoachFields(plan, dayId, exerciseId, { note?, weight? })`,
   null clears.
7. `dashboard/src/plans/plans.ts`: `replace` sends `withoutCoachFields(plan)`.
8. `dashboard/test/plans.test.ts`, `templates.test.ts`, `messages.test.ts`.
9. Docs: this spec, `docs/designs/README.md`, `docs/security.md`,
   `docs/features/dashboard.md`, `docs/release.md` (order of the three PRs).

### PR 2: the app

1. `lib/features/workout/domain/entities/workout_plan.dart`: `coachNote`
   (`String?`), `targetWeight` (`double?`) in JSON, `==`, `hashCode` and
   `withRange`. `copyWith` keeps both, can't set them, and drops the target
   weight when the unit changes.
2. `lib/core/text/plain_text.dart` (create): `CheckinText.isValidUpTo` moves here
   so that `workout` doesn't import `gym`; `checkin.dart` calls it.
   `plan_rules.dart`: the limits, and `validatePlan` checks both fields.
3. `next_workout.dart`: `Trend.coach`. `suggest_weight.dart`: the target first.
   `workout_flow.dart`: the suggestion is used for a range **or** a target.
4. `sync_gym_plan.dart`, `_apply`: the equal-version rule, comparing
   `jsonEncode(plan.toJson())`. The test "an older or equal version never replaces
   a newer local plan" in `sync_gym_plan_test.dart` is split: older is still
   ignored, equal with other content is replaced without a toast.
5. Clearing the phone's plans:
   - `GymPlanStore.clearExcept(Set<String> membershipIds)` in
     `gym_plan_repository.dart`, `prefs_gym_plan_store.dart` (the `gym.plan.*`
     keys), `in_memory_plan_sync.dart` and `test/helpers/plan_sync_fakes.dart`;
   - `end_account.dart`: sign-out and account deletion call it with an empty set;
     `HandleSessionEnded` doesn't;
   - `RefreshMemberships` calls it with the active ids after a successful answer.
     The store removes each copy inside `PlanSaveQueue.exclusive` for its id, so a
     running sync can't write it back.
     A failed refresh clears nothing;
   - wiring in `lib/core/di/dependencies.dart` and `gym_providers.dart`.
6. Views: `Trend.coach` uses `AppTone.neutral`. The pages read
   `activeMembershipProvider` and pass `bool isCoachSpace` to
   `plan_exercise_view.dart`, `active_workout_view.dart` and
   `exercise_preview_row.dart` (and the view that builds it). New
   `lib/features/workout/presentation/widgets/coach_card.dart` (`CoachCard`),
   used by the plan and the workout, with the existing `AdaptiveIcons.coach`.
   `plan_day_view.dart` shows the target; the unit confirmation is in the plan
   exercise page.
7. `active_workout_controller.dart`: the two counts on `workout_finished`.
8. `lib/l10n/app_en.arb`, `app_ar.arb`: the table above.
9. Tests, in the files that mirror these: JSON round trip, absent and malformed
   values; suggestion and first-weight order; sync (equal version with other and
   with the same content, lower version, unsent edit first, during a workout with
   no toast after it, offline); plans cleared on sign-out and on an ended
   membership, not on a failed refresh, a session that ends by itself or a switch
   of workspace; events without text or weight; hostile
   text. `screensUiTests` for each changed screen with a 200-character note in
   both languages.
10. `integration_test/flows/coach_note_flow.dart` (create) and its call in
    `integration_test/app_test.dart`: open the plan, see the note, start the
    workout, log at the target, finish.
11. Docs and store: `docs/features/workout.md`, `online_coaching.md`,
    `gym_account_app.md`; `docs/security.md`; `website/privacy.html` (both
    languages); `store/privacy_forms.md`, `store/play_app_content.json`.

### PR 3: the web editor

1. `dashboard/src/ui/CoachFields.tsx` (create), used by `PlanDayView.tsx`.
2. `dashboard/src/progress/progress.ts`:
   `lastTopSets(membershipId): Promise<Result<ReadonlyMap<string, ExercisePoint>>>`,
   newest point per exercise id, from the newest 500 rows of
   `member_exercise_progress`. `PlanPage` loads it once and passes the map down;
   `src/app/App.tsx` gives `PlanPage` the progress repository.
3. Texts in `CopyPlanDialog.tsx`, `ReplaceDialog` (`TemplateParts.tsx`) and the
   "save as template" dialog (`NameDialog` in `PlanDialogs.tsx`).
4. `dashboard/src/i18n/en.ts`, `ar.ts`; `src/styles/app.css`.
5. Tests: `dashboard/test/plan-ui.test.tsx`, `progress.test.ts`; the fake server
   `dashboard/e2e/fixtures/supabase.ts` (strips templates);
   `dashboard/e2e/plans.spec.ts`, `plans-a11y.spec.ts`, `plans-security.spec.ts`.
6. Docs: `docs/features/dashboard.md`. `store/` What's new texts when it goes live.

### Verification Plan
- The checks in `CLAUDE.md` → "Definition of done" for each PR.
- `scripts/local_pgtap/run.sh supabase/tests/<file>`; CI runs the real stack.
- By hand after PR 1: a client body without the keys, saved over a plan that has
  them, keeps them.

*Drafted with EGM*
