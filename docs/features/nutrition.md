# Feature: nutrition targets

> Keep this page current — it is how a new developer or AI agent learns the feature.
> **Status: the server is in (N1a, migration 0068; N2a, migration 0070).
> Nothing is visible yet:** the app (N1b) and the coach's web (N1c) come behind
> the flag `nutrition` (off).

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
| N1b | App | next |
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

## Decisions & edge cases
Where the build is more exact than the spec:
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

## Tests
`supabase/tests/nutrition_plans_rls.test.sql`, `personal_nutrition_rls.test.sql`,
`nutrition_days_rls.test.sql`, `nutrition_shares_rls.test.sql`,
`nutrition_templates_rls.test.sql`, the check-in result in
`coach_checkins.test.sql`, and the nightly demo wipe in
`demo_coach_space.test.sql`.
