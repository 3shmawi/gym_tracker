# Design: keep members — "stopped coming" list and the owner's weekly summary (D2)

Status: **Approved** (2026-12-16, r2 after EGM review: codebase-details and
implementation-readiness). Owner: Mohamed. The owner accepted the recommended
answers in §11.

This design builds on two earlier ones:

- `docs/designs/renewals_followup.md` (N2): the follow-up lists, contacted
  marks and WhatsApp.
- `docs/designs/money_reports.md` (N3): `report_range`.

## 1. Problem

The follow-up lists catch members **at the end** of a subscription. A member
who stops coming in the middle of a paid month is the one most likely not to
renew, and nobody notices until the subscription expires.

The owner also has to open the dashboard to see how the week went. Nothing
reaches them on its own.

## 2. Goals

- **A fourth follow-up list, `inactive`** ("Stopped coming"): members with a
  running subscription and no visit for 10 days or more. It works on the desk
  and on the owner web, with the same WhatsApp and "contacted" flow as the
  other lists.
- **A weekly summary for the owner** every Saturday morning, in the gym's
  time zone:
  - delivered as a Web Push (W7) to the owner and `desk_reports` captains;
  - also shown as a "Last week" card on the owner's Today page;
  - containing money in against the week before, net, new subscriptions,
    renewals, the "stopped coming" count, and flagged cash differences;
  - containing **no names**.

## 3. Non-goals

- Automatic WhatsApp messages: a person always presses send.
- Email.
- A summary on the desk itself.
- Per-staff performance.
- Changing the existing three lists.

## 4. What exists (checked 2026-12-16)

**The three follow-up lists**

- The server's `private.desk_followup(gym, today, customer)` (0042) and the
  desk's `desksync/followup.ts` compute the same lists. The shared JSON cases
  are in `supabase/tests/fixtures/followup_cases.json`.
- A `cur` CTE picks, per customer, the active subscription that ends first.
- `last_visit` counts only check-ins with `result in ('ok','override')` that
  aren't voided (0042:93–105, `queries.ts:33`).
- Rows are numbered with `row_number()` (0042:248–253).
- `followup_list` (0042) hard-codes the three lists in:
  - the `p_list` check (line 290);
  - the `counts` object (309–312);
  - the `contacted` object (313–316);
  - the template key array (340).
- The client copies are `FOLLOWUP_LISTS` and the `Record<FollowupList, …>`
  initialisers in `followup.ts` (lines 11, 124, 171–176) and in
  `desk-owner/api.ts`.
- `followupCsv.ts` already exports last visit for every list.

**Where the lists appear**

- The Follow-up page on the desk (N2a) and on the owner web, with CSV (N2b).
- The Members tab "Ending soon" and the desk Today tile.
- The owner web Today KPI uses `report_today.expiring_week` (0036), which is a
  separate count, not `desk_followup`.

**Contacted marks**

- The server keeps them in `desk_reminders` (0040, constraint
  `desk_reminders_list_check`). The desk keeps them in `reminders` (SQLite
  0007).
- Both have a CHECK `list in ('expiring','expired','debt')`.
- `rules.ts:458` and `reminders.ts:41` require `subscription_id` to be null
  exactly when `list = 'debt'`.
- `markFor` (`followup.ts:116`) matches a mark by subscription unless the list
  is `debt`. Debt marks count for 7 days (`business_date > today - 7`).

**Pushes and scheduling**

- Web Push (W7): `gym_alerts` rows are claimed by `push_claim` (0043:189–236),
  which returns `kind`, `amount` and `count` only. The texts come from
  `_shared/push_text.ts`, and `desk_api/push.ts` `payloadOf` always links
  `/g/<gym>/alerts`.
- The sender is the 10-minute `admin_push` sweep
  (`.github/workflows/desk-push.yml`). It skips everything while push isn't
  configured.
- The hourly pg_cron job `desk-silent-check` (`17 * * * *`, 0035:1837) makes
  the cron alerts. It runs `private.desk_silent_check()`, which also chains
  `desk_app_checkin_check()` (0039:974).
- `report_range` (0038) raises `forbidden` without an authorised user, so the
  service role can't call it.
- `MIN_BINARY` (desk `migrations.rs`) is only used by the update rollback
  check. It doesn't stop an old binary from opening a newer database.

## 5. Decision summary

| # | Decision |
|---|---|
| K1 | **The `inactive` definition.**<ul><li>The customer is live: not archived, not deleted.</li><li>`cur` (the active subscription ending first) exists, and its status today is `active`.</li><li>`days = today - greatest(coalesce(last_visit, cur.start_date), cur.start_date)`.</li><li>Included when `days >= 10` and `cur.start_date <= today - 10`.</li><li>A customer in the `expiring` result is left out, so nobody shows in both lists. A customer whose ending subscription is already renewed isn't in `expiring`, so they can show here. That is intended: they paid but stopped coming.</li></ul>Row: the same columns as `expiring`, with `subscription_id` = `cur.id`, `package_name`, `end_date`, `last_visit`, `days` and `debt`. Order: `days desc, name, customer_id`. The threshold of 10 days is a constant in v1. |
| K2 | **One definition, both sides.** `private.desk_followup` and `followup.ts` gain the list. New cases in `followup_cases.json`, with the expected in/out and `days` for each:<ul><li>never visited, started 9 days ago → out; started 10 days ago → in, `days` 10;</li><li>last visit 9 days ago → out; 10 days ago → in, 10; 11 days ago → in, 11;</li><li>a visit before a renewal that started 12 days ago → in, 12;</li><li>frozen → out; ending in the `expiring` window → out;</li><li>a voided or refused check-in 2 days ago, real visit 15 days ago → in, 15;</li><li>an archived customer → out;</li><li>two active subscriptions → the one ending first.</li></ul>The cases run in pgTAP and Vitest. |
| K3 | **Contacted marks for `inactive`.**<ul><li>A mark names the row's subscription (`cur.id`), like `expiring`. It counts while `business_date > today - 7`, like debt.</li><li>The rule "`subscription_id` is null exactly when `list = 'debt'`" stays as it is in `rules.ts` and `reminders.ts`.</li><li>Server: drop and re-add `desk_reminders_list_check` with four lists.</li><li>Desk: SQLite migration (the next free number; planned `0009_reminders_inactive.sql`) rebuilds `reminders` with the same columns and the wider CHECK. Steps: create `reminders_new`, copy, drop `reminders`, rename, re-create `reminders_customer_list_idx` and the other indexes. No `BEGIN`, `COMMIT` or `PRAGMA` (`db::migrate` wraps each migration in a transaction; nothing references `reminders`). A `-- migration-lint: allow drop …` comment explains the drop. `MIN_BINARY` is not raised: the old binary still reads and writes the rebuilt table and ignores `inactive` marks.</li></ul> |
| K4 | **Where `inactive` appears.**<ul><li>A 4th tab on the desk's Follow-up page, labelled "Stopped coming" / "بطّلوا ييجوا".</li><li>A 4th list on the owner web Follow-up page, with the existing CSV columns.</li><li>A count on the **desk** Today tile only. The web doesn't add it to the Today KPI; the web shows it on the "Last week" card (K8).</li><li>A new WhatsApp template `inactive`, with the desk's existing placeholders (`{name}`, `{package}`, `{end_date}`, `{amount}`; there is no `{gym}`). Defaults: EN "Hi {name}, we miss you! Your {package} is still running until {end_date}. See you soon?"; AR "أهلاً {name}، وحشتنا! اشتراكك {package} لسه شغال لحد {end_date}. مستنيينك؟".</li></ul>`followup_list` gains `inactive` in all four places (§4), with the same 500 cap and the same owner and captain shapes. |
| K5 | **When the weekly summary is built.**<ul><li>Table `gym_weekly_summaries(gym_id, week_start date, created_at, payload jsonb)`, primary key `(gym_id, week_start)`.</li><li>`private.weekly_summary_run()` runs from the existing hourly `private.desk_silent_check()`, which is re-created from its 0039 body with one more `perform`. No new cron job, and it works before Web Push is set up.</li><li>For each gym with an active desk (`gym_desks.status = 'active'`, gym not deleted): `local = now() at time zone private.desk_zone(gym)`. If `local` is Saturday at 09:00 or later, `week_start = local::date - 7` (the Saturday that started the week just ended, Saturday … Friday).</li><li>Insert the row with `on conflict do nothing returning`. Only when a row comes back, insert the alert in the same transaction.</li><li>Catch-up: only the week that just ended, and only until Monday 23:59 local time. A deploy later in the week, or a desk that comes back later, skips that week. Older weeks are never sent.</li><li>An error in one gym is caught, logged with `raise warning` (gym id only), and the run goes on.</li></ul> |
| K6 | **The contents** (`payload`, versioned):<br>`{v:1, week_start, week_end, as_of, money_in, prev_money_in, change_pct, net, new, renewals, inactive, flagged}`<ul><li>The money queries move from `report_range` into `private.report_range_core(gym, from, to)`, with no auth check, granted to nobody. `report_range` keeps its check and calls the core. A pgTAP case shows both give the same totals for the `money_cases.json` November week.</li><li>`money_in` is gross money in. `net = in - refunds - out`, as in 0038.</li><li>`change_pct = round(100 * (in - prev_in) / prev_in)`, or null when `prev_in` is 0.</li><li>`new` and `renewals` are subscriptions sold, split by the `report_range` renewal rule.</li><li>`flagged` uses the alert threshold in effect at build time, with no 200-session limit on the count.</li><li>`inactive` is counted at build time.</li><li>`as_of` is the desk's `last_seen_at`, so a stale desk is visible.</li><li>Integers only, in piastres. No names, phones, notes or ids of people.</li></ul> |
| K7 | **Delivery.**<ul><li>A `gym_alerts` row of kind `weekly_summary`: `amount = money_in`, `refs = {week_start, change_pct, new, inactive}`, null `staff_name` and `reason`, `seen_at = now()` (so it doesn't raise the unseen badge).</li><li>The kind check is re-created with all current kinds plus `weekly_summary` (plus `member_request` if D1 lands first).</li><li>`push_claim` is dropped and re-created with a new `summary jsonb` column, filled from `refs` only for this kind, re-granted to `service_role`. The header comment that says refs are never returned is updated.</li><li>Push text (EN): title "Last week at {gym}", body "{in} EGP in ({±pct}%) · {new} new · {inactive} stopped coming". AR: "الأسبوع اللي فات في {gym}"، "{in} ج.م دخل ({±pct}%) · {new} جديد · {inactive} بطّلوا ييجوا". The "(±pct%)" part is left out when `change_pct` is null. Amounts are rounded to whole EGP with a thousands separator and Western digits.</li><li>The tap opens `/g/<gym>` (owner Today). `payloadOf` gets a per-kind URL.</li><li>Alerts shows it as an info row (the `chart` icon) with the same text, and no action.</li></ul> |
| K8 | **The "Last week" card** on the owner web Today page, from `weekly_summary_latest(gym)` (owner or `desk_reports`, the same shape for both). It returns the newest row's payload, or null when there is none or it was built more than 14 days ago, which hides the card. Links: Money with `from`/`to` set to the week, and Follow-up on the `inactive` list. |
| K9 | **Opt-out.** `push_subscriptions.weekly bool not null default true`. A definer RPC `push_set_weekly(p_endpoint text, p_on boolean)`, scoped by `private.current_person_id()` like `push_unsubscribe`. Re-subscribing keeps the current value. The push panel reads it through the existing select policy and shows a switch. `push_claim` adds `and (c.kind <> 'weekly_summary' or s.weekly)`. |
| K10 | **Retention.** `private.desk_purge()` is re-created from its newest body and deletes `gym_weekly_summaries` rows with `week_start < current_date - 365`. Alert rows follow the existing alert retention. |

## 6. Design

Migration numbers are the next free ones at merge. The plan is:

- D2a: server `0046_followup_inactive.sql`, desk `0009_reminders_inactive.sql`;
- D2b: server `0047_weekly_summary.sql`;
- D1 (member requests) takes the numbers after these.

### 6.1 D2a — the `inactive` list

**Server `0046`**

1. Re-create `private.desk_followup` from 0042 with an `inactive` CTE (K1)
   and an `inactive_marks` CTE (K3). The `marks` CTE stays limited to
   `expiring` and `expired`.
2. Re-create `followup_list` with `inactive` in all four places.
3. Widen `desk_reminders_list_check`.
4. pgTAP: the new shared cases in `followup_list.test.sql`, and the mark
   window: a 6-day-old mark shows "contacted", a 7-day-old one doesn't.

**`_shared/desk/rules.ts`**

- Accept `list = 'inactive'` in reminder rows. The debt ⇔ null rule doesn't
  change.

**Desk**

- `followup.ts`: the list, `FOLLOWUP_LISTS`, the `Record` initialisers, and an
  `inactive` branch in `markFor` (same subscription and less than 7 days).
- `reminders.ts`: accept `inactive`.
- SQLite `0009` (K3).
- Follow-up page: the 4th tab and the `inactive` template in Settings.
- Today tile: the count.
- Tests: Vitest on the shared cases and the marks, the migration lint test,
  and Playwright on the tab with axe.

**Owner web**

- `desk-owner/api.ts` types, the 4th list on the Follow-up page, and the CSV.
- Tests: Vitest and Playwright with axe.

### 6.2 D2b — the weekly summary

**Server `0047`**

1. `private.report_range_core` and the thin `report_range` (K6).
2. `gym_weekly_summaries` (RLS on, no policies), `private.weekly_summary_build`,
   `private.weekly_summary_run`, and `weekly_summary_latest`.
3. Re-create `private.desk_silent_check()` (K5).
4. The `gym_alerts` kind check, `push_subscriptions.weekly`, `push_set_weekly`
   and the new `push_claim` (K7, K9).
5. Re-create `private.desk_purge()` (K10).
6. pgTAP `weekly_summary.test.sql`:
   - not due on Saturday 08:59 Cairo time, due at 09:00;
   - two runs make one row and one alert;
   - no active desk means nothing;
   - a Tuesday run skips the week;
   - the payload numbers on the November fixture week match `report_range`;
   - `prev_money_in = 0` gives a null `change_pct`;
   - the payload has no `name`, `phone` or `customer_id` key;
   - an opted-out subscription doesn't get the claim, and an opted-in one does;
   - purge;
   - an `_rls` file for the new table.

**Edge Function**

- `push_text.ts`: the `weekly_summary` text (K7).
- `push.ts`: `ClaimRow.summary` and the per-kind URL.
- Deno tests: the EN/AR texts with and without a change, a negative change,
  0 new, and the URL.

**Owner web**

- Today: the "Last week" card.
- Alerts: the `weekly_summary` row.
- Push panel: the weekly switch.
- Tests: Vitest and Playwright with axe.

## 7. Security & privacy

- **The `inactive` rows** carry the same data as the existing lists: names and
  phones, owner only, and the desk staff with `remind`. No new personal data.
- **The summary** holds aggregates only. A pgTAP test proves the payload has
  no `name`, `phone` or `customer_id` key.
- **Push texts** carry numbers only.
- `private.report_range_core` is granted to nobody; only definer functions
  call it.

## 8. Docs

- `docs/features/desk.md` (Follow-up `inactive`, weekly summary).
- `renewals_followup.md` (a status line linking here).
- `docs/security.md`.
- `docs/design.md`.

## 9. Phases

| Phase | Content |
|---|---|
| D2a | `inactive` list: server, desk, web, shared cases |
| D2b | Weekly summary: server, push text, web card, opt-out |

## 10. Official docs to check

- SQLite "ALTER TABLE: making other kinds of table schema changes" (the
  12-step rebuild).
- Web Push payload size limits: the existing W7 sender caps it.

## 11. Owner questions (answered with the recommendation, 2026-12-16)

- **Q1. Threshold.** Recommended: 10 days, fixed in v1.
- **Q2. Send time.** Recommended: Saturday 09:00, the gym's time (delivered
  by about 09:30, after the hourly run and the push sweep).
- **Q3. Who receives the summary.** Recommended: the owner and `desk_reports`
  captains, with a per-device opt-out.

## 12. Review log

r2 (2026-12-16) resolved the EGM review:

- `report_range` can't be called by the service role → `report_range_core`.
- `push_claim` can't carry the numbers → a new `summary` column.
- The payload is defined.
- The run moves from `admin_push` to the hourly `desk_silent_check`.
- `MIN_BINARY` isn't raised; the rebuild is old-binary safe.
- `inactive` marks are per subscription.
- An opt-out write path is added.
- Migration numbers are coordinated with D1.
