# Design: N3 — money reports by date range

Status: **Draft r2** (2026-12-14). Owner: Mohamed. The owner accepts the
recommended answers in §14. N3b built (2026-12-15).

- **r1** first draft.
- **r2** resolves the EGM review (`money_reports_review.md`, one reviewer,
  all lenses): `report_today` is not refactored (M1), filters use ms bounds
  (M2), the timeout rests on the role (M3), one named index migration is
  shared with N2 (M4), the previous period is a real calendar period (M5),
  categories are owner only (M6), cash sessions copy `pastShifts` (M7), and
  the perf test runs outside the default pgTAP run (N3).

Builds on `docs/designs/gym_desk.md` (called "the desk spec" below): §6.3
(business day, cash expected, payment kinds), §6.8 reports, §6.13 privacy,
§10 the UI gate, the W3a/W3b/W4b decisions, and migration 0036
(`report_today`, `can_reports`, `desk_zone`, `desk_sub_voided`). It shares
one index migration with N2 (`docs/designs/renewals_followup.md`).

## 1. Problem

The owner sees **today** only (`report_today`). To answer "how much did we
make last month?", "how much went on stock?" or "is this month better than
last month?", he has to be at the desk with a calculator. His current
program has reports (desk spec §1); without them the move is a step back.

## 2. Goals

- G1. One report for a **day, week, month or custom range** (at most 366
  days), in the gym's time zone.
- G2. It shows:
  - money in, by kind (subscriptions, sales, debt payments) and by method
  - refunds
  - money out (by category for the owner)
  - **net** = money in − refunds − money out
  - a per-day table and a simple bar chart
  - closed cash sessions with their differences
  - subscriptions sold (new vs renewal, by package)
  - top products
  - the same totals for the previous period (the previous month for a
    month, the previous week for a week)
- G3. CSV export for the owner, with no customer names.
- G4. For **today**, the range `today..today` gives exactly the same money
  as `report_today` (it has no past days to compare with).
- G5. Fast on two years of a busy gym (target: under 2 s for 366 days plus
  its previous period).

## 3. Non-goals

- Attendance reports, member reports, the Subscriptions and Stock reports
  (desk spec §8 "after the pilot").
- Profit per product (cost of goods), tax, accounting exports.
- Charts beyond one bar chart. No chart library.
- Scheduled or emailed reports.
- Reports per staff member (commissions are a non-goal of the desk spec).
- Changing `report_today` (§11).

## 4. What exists today (checked 2026-12-14)

- `report_today(p_gym_id)` (0036): the money of one business date, the open
  cash session, check-ins, new subscriptions, expiring, debts and attention
  alerts. Its money rules are the desk's (`cash.ts` `paymentKind`).
  It counts **every** payment of the day, voided sale or not (a void comes
  with its own refund row).
- It finds today's new subscriptions with
  `(to_timestamp(created_at / 1000.0) at time zone tz)::date = today`, a form
  no index can serve.
- Helpers: `private.can_reports`, `private.desk_zone`,
  `private.desk_sub_voided`, `private.desk_sub_end`.
- The mirrors have only `(gym_id, server_seq)` indexes and their primary
  keys. **No index on `business_date`.**
- The desk's `pastShifts` (`cash.ts`): closed shifts only, newest first;
  a null `counted` or `expected` counts as 0; `flagged` = |difference| > the
  **current** `settings.cash_diff_alert`; the business date and part of day
  come from the opening time.
- The owner's Today page has the money card, KPI tiles and 24 CSS bars
  (`rep-bars`, `role="img"`, `dir="ltr"`). Money is formatted by
  `desk-owner/money.ts` (Western digits in both languages).
- The desk has the `reports` permission; desk-side reports were deferred
  (W4b decisions). Weeks start on **Saturday** (W3a decision).
- The dashboard has no analytics layer and no CSV export.

## 5. Decision summary

| # | Decision |
|---|---|
| M1 | One new RPC **`report_range(p_gym_id, p_from, p_to, p_prev_from, p_prev_to)`**, definer, `can_reports`. **`report_today` is not touched.** pgTAP proves today's range equals it. |
| M2 | Money is grouped by each row's own **`business_date`**. Subscriptions sold and cash sessions use `created_at` in the gym's zone, filtered with **ms bounds** worked out once, so the indexes are used. |
| M3 | **Money in ignores voids** (as `report_today`): it is cash collected; a void shows as a refund. Voids "as of now" apply only to money out, subscriptions sold and top products. |
| M4 | One named index migration, `00NN_desk_lookup_indexes.sql`, shared with N2. **N3a carries it**; if N2b lands first it carries the same file and N3a drops it. |
| M5 | No function-level `statement_timeout`. The call runs under the `authenticated` role's 8 s; the real limits are the 366-day cap and the indexes. |
| M6 | The previous period is sent by the client: the previous calendar month or Saturday week for presets, the same number of days for a custom range. |
| M7 | Captains with `desk_reports` see the report without `by_category` and without cash-session notes. **CSV is owner only.** |
| M8 | Cash sessions copy `pastShifts` exactly. |
| M9 | No server cache. The browser keeps the last few replies in memory for the session only. |
| M10 | Web first (N3a). The desk report (`reports` permission) is N3b, from local SQLite with the same rules and the same fixture. |

## 6. Design

### 6.1 Server

**Shared index migration** `00NN_desk_lookup_indexes.sql` (fixed names;
N3a carries it, M4). The N2 lookup indexes (see the N2 spec §6.3) plus:

- `desk_payments_date_idx (gym_id, business_date)`
- `desk_expenses_date_idx (gym_id, business_date)`
- `desk_sales_date_idx (gym_id, business_date)`
- `desk_subscriptions_created_idx (gym_id, created_at)`
- `desk_cash_events_kind_created_idx (gym_id, kind, created_at)`
- `desk_cash_events_session_idx (gym_id, session_id)`
- `desk_expenses_void_idx (gym_id, void_of) where kind = 'expense_void'`

Each index adds a little write cost to `desk_apply_batch`. That is accepted:
a gym writes a few hundred rows a day.

**N3a migration** (`00NN_report_range.sql`):

**`report_range(p_gym_id uuid, p_from date, p_to date, p_prev_from date
default null, p_prev_to date default null)`** (definer, `stable`,
`set search_path = ''`):

- `forbidden` unless `auth.uid()` and `private.can_reports(p_gym_id)`.
- `invalid_range` (22023) when any of these holds (each NULL checked
  explicitly, so a NULL can't slip through a negated comparison):
  - `p_from is null or p_to is null or p_from > p_to`
  - `p_to - p_from > 365`
  - `p_from < date '2020-01-01'` or `p_to > today + 1` (gym zone; + 1 allows
    a desk clock slightly ahead)
  - exactly one of `p_prev_from`, `p_prev_to` is null
  - the previous range breaks the same rules, or `p_prev_to >= p_from`
- When both previous dates are null, the previous range is the same number
  of days right before `p_from`, clamped to `2020-01-01`.
- **ms bounds**, worked out once for each range:
  `lo = (extract(epoch from (p_from::timestamp at time zone tz)) * 1000)::bigint`,
  `hi` the same for `p_to + 1`. `created_at` filters are
  `created_at >= lo and created_at < hi`.
- Output (jsonb, piastres, no customer name, phone or id):

```json
{ "as_of": "…", "from": "2026-11-01", "to": "2026-11-30", "time_zone": "Africa/Cairo",
  "money_in": { "total": 0, "subscriptions": 0, "sales": 0, "collections": 0,
                "by_method": { "cash": 0, "card": 0, "wallet": 0, "transfer": 0 } },
  "refunds": { "total": 0, "by_method": { … } },
  "money_out": { "total": 0, "stock_purchases": 0,
                 "by_category": [ { "category": "إيجار", "amount": 0 } ] },
  "net": 0,
  "days": [ { "date": "2026-11-01", "in": 0, "refunds": 0, "out": 0, "net": 0 } ],
  "subscriptions": { "count": 0, "new": 0, "renewals": 0, "value": 0,
                     "by_package": [ { "package": "شهري مفتوح", "count": 0, "value": 0 } ] },
  "products": [ { "name": "مياه", "qty": 0, "revenue": 0 } ],
  "cash_sessions": [ { "opened_at": "…", "closed_at": "…", "business_date": "…",
                       "staff_name": "سارة", "expected": 0, "counted": 0,
                       "difference": 0, "flagged": false, "note": "…" } ],
  "cash_sessions_truncated": false,
  "previous": { "from": "…", "to": "…", "money_in": 0, "refunds": 0,
                "money_out": 0, "net": 0, "subscriptions": 0 } }
```

`by_category` and `note` are left out of a captain's reply (the keys are
absent, not null).

**The rules**

- **Money in**: `payments` kind `payment` with `business_date` in range.
  The kind (subscription / sale / collection) by the 0036 rule: a `sale_id`
  payment in its sale's tx is a sale, in another tx a collection; a payment
  in its subscription's tx is a subscription; anything else is a
  collection. **No void filter** (M3).
- **Refunds**: kind `refund`, by method. `net` takes them off.
- **Money out**: `expenses` kind `expense` with `business_date` in range and
  no `expense_void` (as of now). `stock_purchases` = the
  `stock_purchase` category. `by_category` (owner): grouped by
  `lower(trim(category))`, shown with the most common spelling in the group;
  the 12 largest, the rest as `other`.
- **Net** = money in − refunds − money out. It can be negative.
- **Subscriptions sold**: `created_at` in the ms bounds, not voided (as of
  now). Renewal = the customer has an earlier non-voided subscription (the
  0036 rule). `value` = Σ `agreed_price` (sold, not collected). The 10
  largest packages by count, by `pkg_name`.
- **Top products**: `sale_lines` of `sale` rows with `business_date` in
  range and no `sale_void`. Σ `qty`, Σ `agreed_price` (after the discount
  spread). Top 10 by revenue; the product's current name.
- **Cash sessions** (M8, `pastShifts`): `closed` events joined to their
  `opened` event, where the **opening** `created_at` is in the ms bounds;
  newest first by closing time; at most 200 (`cash_sessions_truncated`).
  `staff_name` = who opened it. `expected` and `counted` from the closed
  event, **null counted as 0**. `difference = counted − expected`.
  `flagged = |difference| > desk_settings.cash_diff_alert` (the **current**
  setting, as the desk; Alerts used the setting at close time, so the two
  can differ after a change). Open sessions are not listed; Today shows the
  open one.
- **Previous period**: the same money totals and subscription count over
  the previous range.

**Grants**: `revoke all … from public, anon; grant execute … to
authenticated`. No new table and no other grant; the only helpers it calls
are the 0036 private ones, still granted to nobody.

**Time limit** (M5): Supabase sets `statement_timeout` to 8 s for
`authenticated` (checked §12). A `SET` on the function would not re-arm the
timer of the statement already running, so none is used. What is provable,
and tested: the role setting exists (`pg_roles.rolconfig`), and the plan
uses the indexes. The timing itself is measured by the perf script.

### 6.2 Web (owner dashboard)

- `desk-owner/api.ts`: `reportRange(gymId, from, to, prevFrom, prevTo)`,
  parsed defensively (wrong shape → `bad_reply`, numbers through `int()`,
  text cut to 80, `by_category` and `note` optional).
- **Route** `/g/:gymId/money`, name `money` (union `Route`, `pathOf`, and a
  parse case in the router tests for `?from=…&to=…`). Nav item "Money"
  after Today, owner and `desk_reports` captains. A bad or too-long range
  in the URL falls back to "This month".
- **Presets** and their previous period:

| Preset | Range | Previous |
|---|---|---|
| Today | today | yesterday |
| Yesterday | yesterday | the day before |
| This week | Saturday … today | last week's Saturday … the same weekday |
| Last week | Saturday … Friday | the week before |
| This month | the 1st … today | the previous month's 1st … the same day (or its last day) |
| Last month | the whole month | the whole month before |
| Custom | two dates, at most 366 days, not after today | the same number of days right before |

- The comparison is labelled with its dates ("vs 1–14 Oct").
- **Cache**: an in-memory map of the last 5 replies per (gym, range,
  previous), dropped on refresh, gym switch, sign-out and any `forbidden`.
  Nothing in `localStorage` (money data on a shared browser).
- **CSV** (owner only; the button is not rendered for captains). An
  "Export" menu with one file per table, so each opens cleanly in Excel:
  per day (with a totals row), money out by category, subscriptions by
  package, top products, cash sessions (no notes). UTF-8 with a BOM; amounts
  as plain numbers in EGP with 2 decimals; ISO dates. **Every** text cell
  (categories, package, product and staff names) starting with `=`, `+`,
  `-`, `@`, tab or CR gets a `'` prefix. Names
  `azm-money-<table>-<from>-<to>.csv`. Made in the browser.

### 6.3 UI

No new board exists. §10 of the desk spec says no UI code before an
approved board. The owner accepts building from approved patterns (§14 Q1):

- **Header**: the W4b title with one accent word, the preset chips
  (filter-chip style), the range in words with Western digits, "as of the
  last sync".
- **Money card**: the OwnerToday hero card — net as the big number, then
  money in (subscriptions, sales, debt payments), refunds, money out (with
  stock purchases), a row per method. Each total shows the change from the
  previous period ("+12% vs 1–14 Oct") only when the previous value is not
  0. For money out the colour is reversed (up is worse).
- **Bar chart**: the Today `rep-bars` CSS bars, one bar per day (per week
  over 62 days), in and out side by side, `role="img"` with "Best day:
  12 Nov, 9,450 EGP". `dir="ltr"` like the Today chart. No chart library.
- **Per-day table**: date, in, refunds, out, net, a total row; a list on a
  phone.
- **Money out by category** (owner): bars per category.
- **Subscriptions**: KPI tiles (sold, new, renewals, value) and the package
  list.
- **Top products**: a list.
- **Cash sessions**: the "past shifts" table of board Cash (shift, staff,
  expected, counted, difference with ⚑). The owner sees notes under rows.
- **States**: loading (the last numbers stay while refreshing, as Today),
  empty ("No money recorded in this period"), error with retry, offline
  (the last report, refresh disabled), `not_deployed` (as W4b).
- **RTL and numbers**: logical properties; names in `<bdi>`; money through
  `money.ts`; a negative net keeps its minus; dates with
  `Intl.DateTimeFormat` in the UI language, `numberingSystem: 'latn'`, in
  the gym's zone.
- **Accessibility**: table headers with `scope`, the chart label, 48 px
  chips on a phone, axe clean, light and dark.

### 6.4 Desk (N3b)

- `desksync/reports.ts`: `reportRange(ctx, from, to, prevFrom, prevTo)`
  over SQLite, the same output shape (no `as_of`). It reuses `paymentKind`
  **always with `salesByTx`** (without it every `sale_id` payment reads as a
  sale), and `pastShifts`' rules.
- **SQLite indexes**: `payments (business_date)`, `expenses
  (business_date)`, `sales (business_date)`, `subscriptions (created_at)`.
- The page uses the web page's view component, behind `reports` (owner PIN
  unlock). No CSV on the desk. Works offline.
- It plugs into the shared fixture made in N3a.

### 6.5 Analytics

The dashboard has no analytics layer and the desk's PostHog is not wired:
**nothing is sent in N3.** Later, with no amounts, names or ids:

- `report_range_viewed` `{preset, days_bucket}` (1, 2–7, 8–31, 32–366)
- `report_csv_exported` `{table, preset}`

## 7. Security & privacy

| Data | Personal? | Where it could end up | Control |
|---|---|---|---|
| Money totals, package and product names | no (private business data) | the reply, CSV, browser memory | `can_reports`; CSV owner only; no `localStorage` |
| Expense categories | **may be** ("salary Ahmed") | the reply, CSV | **owner only** (M7); captains get the total and stock purchases |
| Desk staff names, cash differences | yes (employees) | the reply, CSV | owner and `desk_reports` captains; they already see them in Alerts and Today |
| Cash-session notes | may be (free text) | the reply | owner only; never in the CSV |
| Customer name, phone, id | yes | — | **never** in `report_range` (pgTAP checks the keys) |

- **Hostile input**: non-dates, `from > to`, 367 days, a far past or future
  date, NULLs, one previous date without the other, a previous range that
  overlaps → `invalid_range`. A category, product or staff name with
  `<script>`, `=HYPERLINK(…)`, bidi overrides and 80 characters is shown as
  text and prefixed in the CSV.
- **Limits**: 366 days (and 366 for the previous range), the role's 8 s,
  200 cash sessions, top 10 and 12 lists; a reply stays around 30 KB.
- **No new secret, table or grant** beyond the RPC.
- **Logs**: the reply is never logged; the dashboard has no Sentry; the
  desk's `beforeSend` drops bodies.

## 8. Tests

**pgTAP** (`supabase/tests/report_range.test.sql`, the default run)

- **Permissions**: `anon`, a trainee, a captain without and with
  `desk_reports`, the owner, another gym's owner. A captain's reply has no
  `by_category` and no `note` keys.
- **Range checks**: each `invalid_range` case, NULLs included; 366 days
  passes, 367 fails; a previous range that overlaps fails.
- **Same as Today**: on fixtures dated today, `report_range(today, today)`
  money in (total, kinds, methods), refunds and money out equal
  `report_today`'s. `report_today` itself is unchanged.
- **Correctness** (from `supabase/tests/fixtures/money_cases.json`, shared
  with N3b): a payment in another kind's tx, a collection on a credit sale,
  a sale voided later (still in money in, out of top products), an expense
  voided later (out of money out), a refund, a stock purchase, a shift past
  midnight (stays on its day), a forgotten shift (calendar date), a gap day
  (zeros), the 23:30 / 00:30 Cairo edge for `created_at`, renewals vs new,
  a voided subscription, a discount spread, a session with null `counted`
  (0), a flagged difference with the current threshold, "Rent" and "rent"
  grouped, a calendar previous month (March vs February).
- **Indexes**: with `set local enable_seqscan = off`, `EXPLAIN` of the
  money, subscriptions and cash-session queries uses the named indexes
  (proves the ms-bound and `business_date` filters can use them).
- **Timeout**: `pg_roles.rolconfig` for `authenticated` has a
  `statement_timeout`; the function has no `proconfig` timeout.
- **No personal data**: no `phone` or `customer_id` key anywhere; `name`
  only inside `products`.

**Performance** (outside `supabase test db`):
`supabase/perf/report_range_perf.sql` and `scripts/perf_reports.sh`. It
generates two gyms with 2 years of data each (1,500 customers, 250
payments, 300 check-ins, 60 sales and 4 expenses a day), runs a 366-day
call with its previous period as `authenticated`, and fails over 2 s
(median of 3). It also times N2's `followup_list` (under 1 s). CI runs it in
a separate step of the Supabase workflow on the local stack, after pgTAP;
it can also run by hand. Its result goes in `docs/performance.md`.

**Unit (Vitest)**

- `api.ts` parsing (wrong shapes, a captain reply without the owner keys).
- Presets and their previous periods: Saturday weeks, month ends, leap
  years, "this month" on the 31st vs a 30-day month, the 366-day rule, the
  query string round trip.
- The change and its sign for money out; bucketing into weeks over 62 days.
- CSV: BOM, numbers, the `'` prefix on every text cell (staff names
  included), Arabic.
- The cache is dropped on gym switch and `forbidden`.

**E2E (Playwright, with axe)**

- Owner: open Money, switch presets, a custom range, the comparison label,
  the chart label, the table total, the CSV menu and file content.
- Captain with `desk_reports`: no categories, no notes, no CSV button.
- Captain without it: not found.
- Phone width, Arabic, dark, offline.
- N3b: the desk page behind `reports`, owner PIN unlock.

## 9. Docs to update

- `docs/features/desk.md`: "Owner web: Money (N3a)", later "Desk reports
  (N3b)", the analytics events, tests.
- `docs/designs/gym_desk.md` §6.8: link here.
- `docs/decisions/gym_desk.md`: M1–M10.
- `docs/security.md`: CSV owner only, the prefix rule, categories owner only.
- `docs/design.md`: the page and the boards it follows.
- `docs/performance.md`: the target and how to run the perf script.

## 10. Phases

| Phase | Content | PR |
|---|---|---|
| N3a | The shared index migration (unless N2b carried it), `report_range`, pgTAP, the fixture, the perf script and CI step; web `api.ts`, route and nav, the Money page, CSV, Vitest, Playwright. One PR if it stays under ~1,500 changed lines; otherwise split into N3a-1 (server) and N3a-2 (web). | 1 (or 2) |
| N3b | Desk: `reports.ts`, SQLite indexes, the page behind `reports`. | 1 |

## 11. Deferred

- Moving `report_today`'s money into a shared helper. If it is ever done,
  it goes in one PR together with N2's deferred `report_today` changes
  (`expiring_week` definition, `expiring_contacted`), so no PR overwrites
  another's body.
- Open cash sessions in the range list.

## 12. Official docs checked (2026-12-14)

- Supabase, "Timeouts":
  https://supabase.com/docs/guides/database/postgres/timeouts (checked
  2026-12-14): `anon` 3 s, `authenticated` 8 s; a function-level setting is
  meant for special exemptions.
- **To check before N3a**: PostgreSQL `AT TIME ZONE` on the project's
  Postgres version; MDN `Intl.DateTimeFormat` (`numberingSystem`) and
  `Blob` downloads in iOS Safari; OWASP "CSV Injection" for the prefix
  rule. Record the dates in `docs/features/desk.md`.

## 13. Edge cases

- **Not synced**: the report shows what the server has, "as of the last
  sync". Rows that arrive later change past days.
- **Held records** (desk spec R8) are not in the mirrors until accepted.
- **Time zone changed** mid-range: money uses the stored `business_date`
  and doesn't move; subscriptions and sessions use the current zone.
- **Today in the range**: today grows as the desk syncs.
- **A range before the desk existed**: zeros, with the empty state.
- **Products** are never deleted (only inactive), so names are there.
- **A threshold change**: `flagged` follows the current setting; an old
  alert may disagree.

## 14. Open questions for the owner

The owner accepts the recommended answers (2026-12-14).

- **Q1. Boards.** Build from the existing boards (OwnerToday cards and bars,
  Cash "past shifts", filter chips) or design a new board?
  **Recommended (accepted)**: existing boards; the owner reviews the
  screenshots before merge.
- **Q2. Desk reports** for staff with `reports`? **Recommended
  (accepted)**: yes, in N3b, after the web page has been used for a few
  weeks.
- **Q3. CSV on the desk?** **Recommended (accepted)**: no.
- **Q4. What do captains with `desk_reports` see?** **Recommended
  (accepted)**: the report without expense categories (salaries, rent) and
  without cash-session notes; no CSV.
- **Q5. Money in = collected or sold?** **Recommended (accepted)**:
  collected (it matches the drawer and Today); subscriptions sold also show
  their price.
- **Q6. Voids in past periods** apply as of now (money out, subscriptions,
  products). **Recommended (accepted)**: keep it; the void shows in Alerts
  with its date.
- **Q7. "This month" compares with the same days of last month.**
  **Recommended (accepted)**: yes, labelled with the dates.
