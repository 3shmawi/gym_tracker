# Feature: nutrition targets

> Keep this page current — it is how a new developer or AI agent learns the feature.
> **Status: N1a (server, migration 0068) is in. Nothing is visible yet:** the
> app (N1b) and the coach's web (N1c) come behind the flag `nutrition` (off).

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

The coach's web part: [dashboard.md](dashboard.md) → "Nutrition (N1c)".

## Server (migration `0068_nutrition.sql`)
| Table | Holds | Who reads |
|---|---|---|
| `nutrition_plans` | one per client: `body`, `version` | the client and their coach, while active |
| `personal_nutrition` | one per person: own targets | the person |
| `nutrition_days` | one per person, source (`membership_id`, null = own targets) and day | the person; the coach with a share, from `since` on |
| `nutrition_shares` | `membership_id`, `since` | the client and their coach |

RLS is on and there are no write policies: every write is one of these functions.

- `save_nutrition_plan(p_membership, p_base_version, p_body)`: the coach. Body:
  `{"targets": {"protein_g", "carbs_g", "fat_g", "water_ml"?}, "note"?}`. Base
  version 0 = no plan yet; a null body removes the plan. Returns
  `{version, updated_at}`.
- `save_personal_nutrition(p_base_version, p_body)`: the same for own targets,
  without a note.
- `save_nutrition_days(p_items)`: up to 100
  `{day, updated_at, membership_id?, followed?, water_ml?, plan_version?}`.
  `followed` is `followed`, `partly` or `not_followed`. Returns `{results}` in
  the order sent: `stored`, `newer` (the account has a later answer: pull it) or
  `refused` with `invalid_day`, `day_out_of_range` or `not_your_coach`.
- `set_nutrition_share(p_membership, p_on, p_today)`: the client. `p_today` is
  the phone's date, so sharing starts from the client's today. Returns
  `{on, since}`.
- Errors: `forbidden` (42501), `plan_changed` (P0001), `invalid_nutrition: <why>`,
  `invalid_nutrition_items`, `invalid_nutrition_share` (22023).

**Rules**
- Calories are never stored: 4 × protein + 4 × carbs + 9 × fat, 1,200 to 6,000.
- The pull cursor is `nutrition_days.server_seq`. A phone filters by its own
  person id, because a coach's policy adds their clients' rows.
- An empty row is "not logged", never "not followed".
- When the membership ends, the plan and the share are deleted; the days stay
  the person's.
- `delete_my_backup` erases days, own targets and shares. The coach's plan stays
  while the person is a client. Deleting the account erases everything.
- Real-time kind `nutrition` ([realtime](../designs/realtime.md)).

## On the phone (N1b, slice 1: data and sync, no screens yet)
`lib/features/nutrition/`. Targets, days and shares are in the private database
(version 2: `nutrition_plans`, `nutrition_days`, `nutrition_shares`; the pull
cursor and the settings are `meta` keys starting with `nutrition.`).

`SyncNutrition` runs after the backup, on a `nutrition` signal and 2 s after a
save:
1. Takes the coach plans and shares. A coach who is also a client gets only
   their own: reads are filtered by person id and own trainee memberships.
2. Own targets, sent only with backup on.
3. Sends days. **Backup on:** every waiting day. **Backup off:** only days of a
   coach with a share, from its `since` on. Own days never leave.
4. Pulls the account's days: an unsent local edit wins, else the newest
   `updated_at`. After a `newer` answer the pull starts from 0.

| Action | What happens on the phone |
|---|---|
| Sign out, delete account | coach plans, shares, cursor and "asked" marks go; days and own targets stay |
| Delete account with "erase", "Remove from this phone" | everything about nutrition goes |
| Erase the backup | every day and the own targets wait to be sent again; shares go |

An erase asked for while the private file can't be opened is done at the next
start (`private.erase_nutrition`).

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
- **Meals are refused until N2a.** The day functions never touch the stored meal
  columns, so an N1 app can't wipe a newer app's ticks.
- **Known limit:** the server takes days from the last 8 days only (spec). A
  phone offline for longer, or a backup turned on later, keeps older days on the
  phone only.

## Tests
`supabase/tests/nutrition_plans_rls.test.sql`, `personal_nutrition_rls.test.sql`,
`nutrition_days_rls.test.sql`, `nutrition_shares_rls.test.sql`, and the nightly
demo wipe in `demo_coach_space.test.sql`.
