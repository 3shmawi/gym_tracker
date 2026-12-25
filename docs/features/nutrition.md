# Feature: nutrition targets

> Keep this page current — it is how a new developer or AI agent learns the feature.
> **Status: server (N1a, N2a) and the N1 app and coach's web are built. Nothing
> is visible yet:** the app is behind the PostHog flag `nutrition` (off) and the
> coach's web behind `VITE_NUTRITION`.

Spec: `docs/designs/nutrition.md` (approved 2026-12-25).

## What it does
A coach sets a client's daily protein, carbs, fat and water, with a short note.
The client answers once a day (followed / partly / not today) and counts water,
also offline. The coach sees the answers only after the client says yes. Someone
training alone can set their own targets.

**Before the flag goes on:** a nutritionist confirms the 1,200 kcal floor, the
legal review covers nutrition (and the privacy texts from N1d), and the owner
ticks **Nutrition and Weight Management** in Play Console → Health apps
(`store/play_app_content.json`). N1b must match what `website/privacy.html` →
"Nutrition targets" promises: answers and own targets leave the phone only with
backup or, for answers, the coach share, and they are stored in the private
database that phone backups leave out.

## Status
| PR | What | State |
|---|---|---|
| N1a | Server: tables, access rules, functions, tests | done |
| N1b | App: data, sync and screens | done, behind the flag `nutrition` |
| N1c | Coach's web | done, hidden by the build switch `VITE_NUTRITION` |
| N1d | Privacy, store forms | done; tick the Play health box before launch |
| N2a | Server: meals, meal templates, the check-in result | done |
| N2b | App: meals, options, ticks | next |
| N2c | Coach's web: meals table, templates | next |

The coach's web part: [dashboard.md](dashboard.md) → "Nutrition (N1c)".

## Server (migrations `0068_nutrition.sql`, `0070_nutrition_meals.sql`)
| Table | Holds | Who reads |
|---|---|---|
| `nutrition_plans` | one per client: `body`, `version` | the client and their coach, while active |
| `personal_nutrition` | one per person: own targets | the person |
| `nutrition_days` | one per person, source (`membership_id`, null = own targets) and day | the person; the coach with a share, from `since` on |
| `nutrition_shares` | `membership_id`, `since` | the client and their coach |
| `nutrition_templates` | up to 50 per coaching space: `name`, `body`, `version` | the space's coach |

RLS is on and there are no write policies: every write is one of these functions.

- `save_nutrition_plan(p_membership, p_base_version, p_body)`: the coach. Body:
  `{"targets": {"protein_g", "carbs_g", "fat_g", "water_ml"?}, "note"?,
  "meals"?}` (meals below). Base
  version 0 = no plan yet; a null body removes the plan. Returns
  `{version, updated_at}`.
- `save_personal_nutrition(p_base_version, p_body)`: the same for own targets,
  without a note or meals.
- `save_nutrition_days(p_items)`: up to 100
  `{day, updated_at, membership_id?, followed?, water_ml?, plan_version?,
  meals?, meals_total?}`.
  `followed` is `followed`, `partly` or `not_followed`. Returns `{results}` in
  the order sent: `stored`, `newer` (the account has a later answer: pull it) or
  `refused` with `invalid_day`, `day_out_of_range` or `not_your_coach`.
- `set_nutrition_share(p_membership, p_on, p_today)`: the client. `p_today` is
  the phone's date, so sharing starts from the client's today. Returns
  `{on, since}`.
- Errors: `forbidden` (42501), `plan_changed` (P0001), `invalid_nutrition: <why>`,
  `invalid_nutrition_items`, `invalid_nutrition_share` (22023); templates also
  `template_changed`, `too_many_templates` (P0001).

### Meals, ticks and templates (N2a)
- **Meals** in a coach's plan: 1–8 of `{id, name, options}`, each with 1–6
  options `{id, name, foods?, protein_g?, carbs_g?, fat_g?}`. The three macros
  are all given or all missing, with the targets' ranges. Ids match
  `^[a-z0-9]{1,16}$`; meal ids are unique in the plan, option ids in their
  meal. Names 1–60 on one line, foods 1–300 (new lines allowed), trimmed, no
  control or direction characters. Unknown keys are refused. The reason is
  `bad meals`.
- **Ticks:** `meals` (`{"<meal id>": "<option id>"}`, at most `meals_total`
  entries, `{}` = nothing ticked) and `meals_total` (1–8) come together or not
  at all, only on a coach's day. Unless `followed` is `not_followed`, the server
  sets it: all ticked = `followed`, some = `partly`, none = null. Ids aren't
  checked against the plan, which may have changed since the tick.
- **An item without `meals`** leaves the stored ticks alone (an N1 app can't
  wipe them). Its `followed` is stored as sent.
- `save_nutrition_template(p_gym, p_id, p_base_version, p_name, p_body)`: the
  space's coach. `p_id` null = new (base version 0 or null). The body is a plan
  body that has meals. An unchanged save keeps the version. Returns
  `{id, version, updated_at}`.
- `delete_nutrition_template(p_id)`: the same coach; returns `true`.
- The nightly demo wipe keeps a demo space's templates, as it keeps its plan
  templates.

### The result in the weekly check-in (N2a)
`submit_checkin` writes `coach_checkins.nutrition` on every send and re-send
(the phone sends nothing new, so older apps work):
`{"v":1,"from","to","followed","partly","not_followed","not_logged"}`.
- Only with a share. The period is the 7 days before the check-in day, from the
  share's `since` on. Null when the period is empty, or with no plan and nothing
  answered in it.
- Day counts of this coaching only; a day with only water is not logged. No
  amounts, meals or water.
- The client takes it back with `stop_sharing_checkin(checkin, 'nutrition')`
  (or `'all'`); a re-send doesn't bring it back
  (`private.checkin_nutrition_removed`, which the coach can't read).
- Erasing nutrition (`delete_my_backup`, the review account reset) clears it
  from every check-in. So does the end of a share (turned off, or the coaching
  over) for that coach's check-ins: the privacy policy promises that the coach
  then sees none of the days.

**Rules**
- Calories are never stored: 4 × protein + 4 × carbs + 9 × fat, 1,200 to 6,000.
- The pull cursor is `nutrition_days.server_seq`. A phone filters by its own
  person id, because a coach's policy adds their clients' rows.
- An empty row is "not logged", never "not followed".
- When the membership ends, the plan and the share are deleted; the days stay
  the person's.
- `delete_my_backup` erases days, own targets, shares and the check-in results.
  The coach's plan stays
  while the person is a client. Deleting the account erases everything.
- Real-time kind `nutrition` ([realtime](../designs/realtime.md)).

## On the phone: data and sync
`lib/features/nutrition/`. Targets, days and shares are in the private database
(version 2: `nutrition_plans`, `nutrition_days`, `nutrition_shares`; the pull
cursor and the settings are `meta` keys starting with `nutrition.`).

`SyncNutrition` runs after the backup, on a `nutrition` signal and 2 s after a
save (a run asked for while one is going follows it, once):
0. Checks who is signed in. Another person than last time: the coach plans,
   shares, cursor and "asked" marks of the previous one go. Own targets already
   on the previous account are not copied into the new one, and give way to its
   own. What was never sent stays with the phone and joins the new account's
   backup, like workouts.
1. Takes the coach plans and shares. A coach who is also a client gets only
   their own: reads are filtered by person id and own trainee memberships.
2. Own targets, sent only with backup on.
3. Sends days. **Backup on:** every waiting day. **Backup off:** only days of a
   coach with a share, from its `since` on. Own days never leave. The shares
   are read again before each batch, so turning sharing off stops the rest; a
   share list read before a change made on the phone doesn't undo it.
4. Pulls the account's days: an unsent local edit wins, else the newest
   `updated_at`. After a `newer` answer the pull starts from 0.

| Action | What happens on the phone |
|---|---|
| Sign out, delete account | coach plans, shares, cursor and "asked" marks go; days and own targets stay |
| Delete account with "erase", "Remove from this phone" | everything about nutrition goes |
| Erase the backup | every day and the own targets wait to be sent again; shares go |

At sign-out, "Remove it from this phone" is offered only when no nutrition day
(a refused one included) or own target is still waiting to be sent.

An erase asked for while the private file can't be opened is done at the next
start (`private.erase_nutrition`).

## Screens (flag `nutrition`)
The flag is read like the others (the cached answer, then PostHog). Off: no
card, no switch, and `/nutrition` links open home. Sync runs either way.

| Where | What |
|---|---|
| Home card (`home_nutrition_card`), under the next workout | Today's answer and water, or "Set your daily targets" when training alone. No card for a gym's space, a coach with no plan yet, or without storage |
| `/nutrition` | The last 7 days, the targets and the coach's note, "How did today go?", water (±250 ml), the footer on who sees it |
| `/nutrition/targets` | Own targets: protein, carbs, fat, optional water, "I'm 18 or older". In a coach's space it opens `/nutrition` |
| Options sheet | "Hide calories" (this phone only) and, for own targets, "Change my targets" |
| Share question | After the first answer or water in a coach's space without a share. Swiped away, it asks again in the next run of the app |
| Profile → coach's card | "Share nutrition with my coach" |

The source follows the active workspace: an active coach's client space shows
the coach's plan, anything else the person's own targets. States: loading,
error with retry, no plan yet (with "Message {coach}" when messages are
available), nothing set, "{coach} updated your plan" until "Got it". A first
plan is marked seen silently.

With **Hide calories** on, no calories, grams, macro bar or target numbers show
(water keeps its amount and target); the editor of own targets still shows
numbers.

## Analytics
No amounts, dates or notes.
| Event | Properties |
|---|---|
| `nutrition_day_logged` | `followed`: `followed` / `partly` / `not_followed` / `cleared`; `has_meals`: false |
| `nutrition_targets_saved` | `own`: true |
| `nutrition_share_changed` | `on` |

## Decisions & edge cases
Where the build is more exact than the spec:
- **The strip is the last 7 days ending today** (rolling), not the Saturday to
  Friday week of the board, so every day shown can be changed.
- **A minus button takes 250 ml back**; it shows only when there is water.
- **In a gym's space there is no home card**; the link shows own targets.
- **No "discard changes?" question** on the targets editor: the app has no such
  pattern yet.
- **Water is optional** in the targets, as on board 4.
- **`since` is the client's calendar date**, sent by the phone and kept within a
  day of the server's. The server's own date could show the coach the evening
  before, or hide today.
- **A phone clock that runs ahead** is cut to the server's time, so it can't
  block later answers.
- **Days ticked before leaving a coach** can still be sent; nobody but the
  person reads them.
- **Explicit null ticks** (`"meals": null`) read like a missing key; a null
  inside `meals` is refused.
- **Known limit:** the server takes days from the last 8 days only (spec). A
  phone offline for longer, or a backup turned on later, keeps older days on the
  phone only.

- **Known limit:** a day the server refused (older than 8 days) exists only on
  the phone, so "Remove it from this phone" stays hidden at sign-out.
- **Known limit:** when the private file can't be opened, the phone can't tell
  what is unsent; "Remove" may show, and the erase runs at the next start.

## Tests
App: `test/features/nutrition/` (data, sync, controller, views with golden
screenshots, flows through the router and Profile), the `/nutrition` cases in
`test/security/deep_link_test.dart` and `test/core/router/`, and
`integration_test/flows/nutrition_flow.dart`.

Server: `supabase/tests/nutrition_plans_rls.test.sql`, `personal_nutrition_rls.test.sql`,
`nutrition_days_rls.test.sql`, `nutrition_shares_rls.test.sql`,
`nutrition_templates_rls.test.sql`, the check-in result in
`coach_checkins.test.sql`, and the nightly demo wipe in
`demo_coach_space.test.sql`.

## Demo & post
Demo: `integration_test/flows/nutrition_flow.dart` (add the `demo` label to the
PR to record it).

**Hook (first 2 seconds):** did you eat like you planned? One tap.

**Scenario:** home → the Nutrition card → Set my targets → protein, carbs, fat,
water → "I'm 18 or older" → Save → "Followed it" → two glasses of water.

**Caption (EN):** Set your daily protein, carbs, fat and water, then just tap how
the day went, even offline. With a coach, their targets show up in the app and
they see your answers only if you say yes. #Azm #GymTracker #Nutrition
#FitnessApp #Flutter #BuildInPublic

**Caption (AR, Egyptian):** حدّد البروتين والكارب والدهون والمية، وبعدها دوسة
واحدة تقول اليوم مشي إزاي، حتى من غير نت. ولو معاك كوتش، أهدافه بتظهر في
التطبيق، ومش بيشوف إجاباتك غير لو وافقت. #عزم #جيم #تغذية #تمارين
#BuildInPublic

