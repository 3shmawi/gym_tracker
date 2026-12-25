# Design: nutrition targets and meal plans

*   **Status:** Approved by the project owner, 2026-12-25. The 1,200 kcal floor still needs a nutritionist before the flag goes on.
*   **Date:** 2026-12-25 (code read at `a3ae4f4`, newest migration 0067)
*   **Boards:** [Azm nutrition and set effort](https://claude.ai/artifact/Qdq4q6HLu75TVHC2i5nxA7), boards 1–10 and 14
*   **Not reviewed with EGM yet:** the plugin was not loaded in this session.

## Overview
Nutrition is the next phase of **online coaching** (`online_coaching.md`), not a
separate product: same coach space, client, sharing rules and check-in. The only
part outside coaching is own targets for someone training alone.

A coach sets a client's daily protein, carbs, fat and water, and optionally
the meals with alternatives. The client ticks what they followed, also offline.
The coach sees it only if the client shares it. Someone training alone can set
their own targets.

## The problem
Online coaching covers training, check-ins and messages. Diet lives in chat, as
pictures and PDFs, and the check-in's 0–100 % "Followed the plan" is a memory
test at the end of the week. `online_coaching.md` §3 left nutrition out of v1.

## Goals
1. **N1:** targets, a note, one daily answer (followed / partly / not) and water.
   Own targets for a person training alone.
2. **N2:** meals with options, one tick per meal, meal templates, and the
   week's result in the check-in.
3. Everything works offline after one sync. Arabic and English, light and dark.
4. A coach never sees a tick the client didn't agree to share.

## Non-goals
- Food search, a food database, weighing or logging foods (N3, its own spec).
- **Calculating** how much someone should eat. No BMR, TDEE or goal weight.
- Barcode, AI photos, recipes, shopping lists, meal or water reminders.
- Gyms: v1 is coaching spaces and people training alone.
- Streaks, badges or scores for eating. See Safety.

## Main journeys
1. **Coach sets targets.** Omar types 160 / 210 / 69 g and 3 L for Sara and
   saves. Her app shows 2,100 kcal and his note.
2. **Client ticks offline.** Sara ticks lunch with no network, after picking
   koshary instead of chicken. It is on her phone at once and sent later.
3. **First tick.** The app asks if her coach may see this. "Keep it on my
   phone" works fully; nothing is sent to the coach.
4. **Plan changes midweek.** Days already ticked keep the plan they were
   ticked against.
5. **Client leaves.** The coach's access ends at once. Her own ticks stay hers.

## Data
Names are proposals; the builder checks them against the newest migration.

| Table | Holds | Notes |
|---|---|---|
| `nutrition_plans` | one per membership: `body` jsonb ≤ 64 KB, `version` | same version check as `plans` |
| `personal_nutrition` | one per person: own targets | uploaded only with backup on, like `personal_plans` |
| `nutrition_days` | `person_id`, `membership_id` (null = own targets), `day` date, `followed`, `meals`, `meals_total`, `water_ml`, `plan_version`, `updated_at`, `server_seq` | one row per person, source and day; the null case needs its own unique index |
| `nutrition_shares` | `membership_id`, `since` | no row = not shared; ends with the membership, like `body_shares` |
| `nutrition_templates` (N2) | `gym_id`, name, `body` | up to 50 per space |

**Plan body**
```json
{"targets": {"protein_g": 160, "carbs_g": 210, "fat_g": 69, "water_ml": 3000},
 "note": "Protein first.",
 "meals": [{"id": "m1", "name": "Lunch", "options": [
   {"id": "o1", "name": "Chicken and rice", "foods": "Grilled chicken 180 g, …",
    "protein_g": 55, "carbs_g": 72, "fat_g": 23}]}]}
```
- **Calories are never stored.** They are 4 × protein + 4 × carbs + 9 × fat,
  shown to the nearest 10, so the numbers can't disagree.
- Limits: protein and carbs 0–1000 g, fat 0–400 g, water 0–10 L; 1,200–6,000
  kcal in total; 8 meals, 6 options each; names ≤ 60, foods ≤ 300, note ≤ 500
  characters, checked by `private.plain_text_ok`.
- An option's macros are all given or all missing. If the first options don't
  add up to the target within 10 %, the coach sees a hint, never a block.

**A day**
- With meals, `followed` comes from the ticks: all = followed, some = partly.
  "Not today" is a separate choice. With no meals it is the client's answer.
- **An empty day is "not logged", never "not followed".**
- `day` is the phone's calendar date. Editable for the last 7 days; the server
  accepts from 8 days ago to tomorrow, to allow for time zones and late sends.

## Access
| Who | Plan | Days |
|---|---|---|
| Client | reads their own | reads and writes their own |
| Coach (space owner) | reads and writes while the client is active | reads only with a share, from `since` on, current stay only |
| Other clients, gyms, `anon` | nothing | nothing |

- RLS on every table; writes only through functions (`save_nutrition_plan`,
  `save_nutrition_days`, `set_nutrition_share`, template functions). Reuse
  `private.i_own_coach` and `private.coach_can_read`.
- Turning sharing off hides past days too, and clears the day counts already sent
  in check-ins (N2a). Turning it on again starts from today.
- When a membership ends, a trigger deletes the plan body and the share. The
  client's days stay theirs.
- Deleting the account, or erasing the backup, deletes all of it; "Remove from
  this phone" clears the local copy.

## On the phone
- `lib/features/nutrition/`, layered. Routes `/nutrition` and
  `/nutrition/targets`. Flag `nutrition`: off hides everything; sync of what is
  already on the phone keeps running.
- SQLite tables for days and the queue, and the pull cursor, in the private file
  (`PrivateDatabase`, [private_phone_data.md](private_phone_data.md)); same
  upgrade rules as notes.
- Sync copies the body pattern: queue, `server_seq` pull, unsent local edit
  wins, otherwise the newest `updated_at`.
- Real-time kind `nutrition` tells the phone or the coach's page to reload.
- The active workspace decides which plan shows, as it does for training.
- Days are uploaded with backup **or** the share on. Otherwise they stay local.

## Hide calories (N1b)
A switch in the nutrition screen's options sheet. On: calories and gram numbers
are hidden everywhere in the app (targets, meals, options, home card). Food
quantities, ticks, water and the coach's note stay. It is saved on the phone only,
off at first, and the coach isn't told. Own targets still show numbers while they
are being edited.

## Check-in (N2)
The server adds `nutrition` (followed, partly, not followed and not-logged day
counts of the 7 days before the check-in day) in `submit_checkin`, only with a share. The phone sends nothing new, so
old app versions keep working. The client can remove it later:
`stop_sharing_checkin` gets a new value, `nutrition`, and its `all` covers it too. The 0–100 % slider stays.

## Safety
- **Floor: 1,200 kcal**, refused by the server for coaches and own targets.
  This number is a product guess: **a qualified nutritionist must confirm it.**
- Own targets ask "I'm 18 or older"; coaching already asks on joining.
- "This isn't medical advice", with pregnancy and health conditions named, on
  the nutrition screen.
- Missed days are grey, never red. No streaks, no "you failed" wording, no push.

## Stores, privacy and law (official pages read 2026-12-25)
- **Google Play:** [Health apps declaration](https://support.google.com/googleplay/android-developer/answer/14738291)
  lists "Nutrition and Weight Management" for dietary intake, meal planning and
  diet management. Our form says "Activity and fitness" only, so it must be
  added **before** the flag goes on.
- **Apple:** [guideline 1.4.1](https://developer.apple.com/app-store/review/guidelines/)
  gives medical apps closer review and asks apps to remind users to check with a
  doctor; 5.1.3 bans using health data for ads and says apps "may not store
  personal health information in iCloud".
- **Phone backups:** we can't say from the text whether a device backup counts,
  so health data is left out of them
  ([private_phone_data.md](private_phone_data.md)). Nutrition's data goes in the
  same private file.
- **Egyptian law 151/2020:** add nutrition to the legal review already open for
  body photos and health data. The share question must match its consent wording.
- Update `website/privacy.html`, `delete-account.html`, `store/privacy_forms.md`,
  `store/play_app_content.json`. No numbers, foods or notes in analytics or logs.

**Events:** `nutrition_day_logged {followed, has_meals}`,
`nutrition_targets_saved {own}`, `nutrition_share_changed {on}`,
`nutrition_option_changed`.

## Delivery: one PR each
| PR | What | Needs |
|---|---|---|
| N1a | Server: plans, personal, days, shares, RLS, pgTAP | approval |
| N1b | App: data, sync, targets screen, own targets, share, home card | N1a |
| N1c | Coach's web: Nutrition tab with targets, note, this week | N1a |
| N1d | Privacy, store forms, delete-account texts | N1a |
| N2a | Server: meals rules, templates, check-in summary | N1a |
| N2b | App: meals, options, ticks | N1b, N2a |
| N2c | Web: meals table, templates | N1c, N2a |

The day table has the meal columns from N1a, so N2 changes no stored day.
Every PR has the tests `CLAUDE.md` asks for. Must-have cases: a coach without a
share, after leaving, and of another space reads nothing; 1,199 kcal is refused;
a late send doesn't overwrite a newer day; old check-in clients still submit.

## Alternatives not chosen
- **Meals inside the training plan (`plans.body`):** old apps drop keys they
  don't know, and one 64 KB limit would cover both.
- **Food database first:** needs a source with a usable licence and Egyptian
  foods. Targets and meal plans are useful without it.
- **Using the check-in slider only:** no daily picture, relies on memory.

## Decisions by the project owner (2026-12-25)
1. Coaching clients and people training alone first, gyms later.
2. Sharing is a question on the first tick, never automatic.
3. 1,200 kcal floor with no coach override. **Open:** a nutritionist confirms it.
4. A "Hide calories" switch, in N1b (board 14).
5. Health data leaves the phone's backups, in its own PR: replaced by
   [private_phone_data.md](private_phone_data.md) (a second file; `azm.db` stays
   in). Not part of N1 or N2.
