# Feature: nutrition targets

> Keep this page current — it is how a new developer or AI agent learns the feature.
> **Status: targets (N1) and meals (N2) are built on the server, in the app and in
> the coach's web. Nothing is visible yet:** the app is behind the PostHog flag
> `nutrition` (off) and the coach's web behind `VITE_NUTRITION`.

Spec: `docs/designs/nutrition.md` (approved 2026-12-25).

## What it does
A coach sets a client's daily protein, carbs, fat and water, with a short note,
and can write meals with options. With meals, the client ticks what they ate and
the day's answer follows from the ticks. Without meals, the client answers once a day (followed / partly / not today) and counts water,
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
| N2b | App: meals, option sheet, the check-in card | done, behind the flag `nutrition` |
| N2c | Coach's web: meals table, templates, the check-in result | done, hidden by the build switch `VITE_NUTRITION` |

The coach's web part: [dashboard.md](dashboard.md) → "Nutrition (N1c, N2c)".

## Meals and templates in the coach's web (N2c)
- **Meals** sit under the targets on the client's Nutrition tab: a table
  (meal, option, foods, kcal, protein, carbs, fat) and one dialog per meal for
  its name and options. Meals and options are reordered with buttons; "Make
  first" sets what the client sees first. They share the targets' draft, **Save
  plan**, **Discard** and the `plan_changed` handling.
- **Ids** are random `[a-z0-9]`, unique in their list, and never change on a
  rename, edit or reorder: the client's ticks point at them.
- **The sum** of the first options is a hint only: on target within 10 % of the
  targets' calories, else how far over or under. With a first option without
  macros, it says the total can't be worked out.
- **Meal templates** (`/g/<id>/meal-templates`, the space's coach): new, edit,
  duplicate, delete. A template has targets and meals, never a note.
- **Use a template** replaces the client's targets and meals and saves at once;
  the note and the ticked days stay. Copied ids stay as they are, and a later
  change to the template doesn't change the plan. **Save as template** does the
  reverse. So there is no "clients using it" list.
- **Check-in:** the coach sees "Nutrition this week" (day counts and dates) when
  the check-in has a readable `v: 1` result. Nothing is said when it has none,
  so a removed result can't be told from one never shared.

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
(version 2: `nutrition_plans`, `nutrition_days`, `nutrition_shares`; version 3
adds `nutrition_days.meals`, a JSON map of meal id → option id, and
`meals_total`; the pull cursor and the settings are `meta` keys starting with
`nutrition.`). Ticks that can't be read leave the day without them. A push sends
`meals` and `meals_total` only when the day has them.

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

## Meals (N2b)
A coach's plan can hold up to 8 meals, each with 1 to 6 options (name up to 60
characters, optional foods up to 300, optional protein, carbs and fat). The
phone checks the server's limits; meals that break them are dropped as a whole,
so the plan shows its targets only. Own targets never have meals.

**The answer** (`answerFromTicks`, the server's rule): every meal ticked =
followed, some = partly, none = no answer.
- Water never changes a day's answer, ticks or plan version. Sending a check-in
  first sends the waiting days (up to 3 s, best effort).
- Every tick or answer keeps only ticks of meals in the current plan and sets
  `meals_total` to the plan's number of meals.
- Water on a day without ticks adds none and leaves its answer alone.
- "I didn't follow it today" (another day: "I didn't follow it") sets not
  followed and clears the ticks; pressed again it clears the answer; ticking a
  meal replaces it.
- A day answered before the plan had meals keeps its answer until a meal is
  ticked.
- A tick takes the option picked before for that day, else the first. A pick
  made without a tick is kept only while the screen is open.

**Screen:** "Today's meals, 2 of 4" replaces "How did today go?": a tick control,
name, kcal and the picked option's foods per meal, and "2 other options", which
opens the option sheet (radio rows with kcal, foods and macros, then "Tick
{meal}"). Calories are 4/4/9 from the option's macros, to the nearest 10. Hide
calories removes kcal and macros and keeps the foods. The coach's words are
plain text in their own direction, never links. The home card says "2 of 4
meals, 1.5 L water".

**Weekly check-in** (flag on and an active share):
- Before sending, "Nutrition this week" counts followed, partly, not followed
  and not logged from the phone's days, with the server's rule: the 7 days
  before the check-in day (`due` from `my_checkin_state`), from the share's
  `since` on. No card for an empty period, or with nothing answered and no plan.
- On a sent check-in the card shows the counts the server stored
  (`coach_checkins.nutrition`) with "Remove from this check-in"
  (`stop_sharing_checkin(id, 'nutrition')`). Once removed, or when it was sent
  without counts, editing it shows no card. Older check-ins show their stored
  counts in "Past check-ins".
- "Stop sharing" a measurement (`'all'`) removes the nutrition counts too, and
  the confirm sheet says so.
- The server counts what it has when the check-in is sent; days the phone has
  not sent yet can make its numbers differ from the card.

## Analytics
No amounts, dates, notes, meal names or foods.
| Event | Properties |
|---|---|
| `nutrition_day_logged` | `followed`: `followed` / `partly` / `not_followed` / `cleared`; `has_meals`: whether the plan has meals (then sent when the derived answer changes) |
| `nutrition_option_changed` | none: another option than the current one was picked |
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
- **An N1 app can't wipe a newer app's ticks:** the server keeps the stored meal
  columns when a day is sent without them.
- **A past day's meals** are counted against the current plan, so after a plan
  change the card can differ from the day's stored answer until it is written.
- **Known limit:** the server takes days from the last 8 days only (spec). A
  phone offline for longer, or a backup turned on later, keeps older days on the
  phone only.

- **Known limit:** a day the server refused (older than 8 days) exists only on
  the phone, so "Remove it from this phone" stays hidden at sign-out.
- **Known limit:** when the private file can't be opened, the phone can't tell
  what is unsent; "Remove" may show, and the erase runs at the next start.

## Tests
App: `test/features/nutrition/` (data, sync, controller, views with golden
screenshots, flows through the router and Profile; meals in
`nutrition_meals_*_test.dart`), `test/features/gym/presentation/checkin_nutrition_test.dart`,
the upgrade to version 3 in `test/core/storage/`, the `/nutrition` cases in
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

Meals (N2b) have no recorded flow yet: the integration flows can't seed a
coach's plan.

**Hook:** your coach wrote lunch three ways. Tap the one you ate.

**Scenario:** Nutrition → "2 other options" → pick one → "Tick Lunch" → tick the
rest → the strip turns full → Weekly check-in → "Nutrition this week".

**Caption (EN):** Your coach's meals, with options. Tick what you ate and the day
answers itself; your weekly check-in counts it, only if you share. #Azm
#GymTracker #Nutrition #BuildInPublic

**Caption (AR, Egyptian):** وجبات الكوتش باختياراتها. علّم على اللي أكلته واليوم
يتحسب لوحده، والمتابعة الأسبوعية بتعدّه لو إنت مشارك. #عزم #جيم #تغذية
#BuildInPublic

**Caption (AR, Egyptian):** حدّد البروتين والكارب والدهون والمية، وبعدها دوسة
واحدة تقول اليوم مشي إزاي، حتى من غير نت. ولو معاك كوتش، أهدافه بتظهر في
التطبيق، ومش بيشوف إجاباتك غير لو وافقت. #عزم #جيم #تغذية #تمارين
#BuildInPublic

