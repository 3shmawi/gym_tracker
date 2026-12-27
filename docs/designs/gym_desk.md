# Design: Azm Desk — the gym's offline front desk on Windows

Status: **Approved** (2026-12-09, r4). Owner: Mohamed. Open questions Q2–Q7
(§13) are answered phase by phase; W0 needs none of them.

- **r2** resolved review round 1 (`design_review.md`).
- **r3** resolves round 2: three independent reviewers (design, codebase,
  implementation readiness).
- **r4** adds the owner's requests of 2026-12-09:
  - members check in from the Azm app (§6.14)
  - a member card in Azm (§6.14)
  - push notifications, with **FCM approved for push only** (§6.15)

Reviewed with EGM (two rounds, all findings resolved). UI boards: the
"Azm Desk — UI boards" Claude Design canvas (§10).

## 0. Glossary

| Term | Meaning |
|---|---|
| **Desk** | Azm Desk installed on one Windows PC and paired to one gym; it has a `desk_id`. |
| **Active desk** | The one desk per gym that may record new front-desk data. |
| **Retired desk** | A desk replaced by pairing another PC. For 30 days it may still **push**, but what it sends is held for the owner (§6.5 R8). |
| **Revoked desk** | A desk the owner cut off (for example a stolen PC). Its key is dead. |
| **Desk key** | A random 256-bit secret the desk gets at pairing; its only credential. |
| **Tx** | One local SQLite transaction (for example a sale with its lines, payment and stock moves). It is applied on the server all-or-nothing. |
| **Op** | One row change inside a tx. |
| **Chain** | A desk's sequence of ops, numbered `seq` = 1, 2, 3 … with a hash linking each op to the previous one. Each desk has its own chain. |
| **Mirror** | The server copy of a desk table, written only through the desk API. |
| **`server_seq`** | A per-gym counter the server assigns to every mirror row write. Pulls page by it. |
| **Snapshot** | A full encrypted copy of the desk's SQLite file. |
| **Cloud** | The yearly paid service: sync, snapshots, owner reports and alerts. |
| **Desk staff** | Counter workers: local profiles with a PIN, not Supabase users. The **owner** is a reserved desk staff row. |

## 1. Problem

Gym owners pay for software, but the software they pay for is a front-desk
program on one Windows PC. Trainees don't pay for a workout tracker. Our pilot
gym runs a Microsoft Access program that covers members and subscriptions
(type, sessions, renewal, dates, price, paid, remaining, coach, freeze,
private/extra subscriptions, invitations, visitors, InBody, photo, barcode),
attendance, sales, stock count, expenses, debts, reports, a manual backup
button, and WhatsApp messages sent by hand.

What the owner told us:

1. **He lost all his data before.** The previous program kept its backup
   on the same PC, and when the PC broke everything was gone. His current
   program has the same weakness.
2. **He buys software once.**
3. He can't see the gym unless he's at the desk.

The current program also has "delete subscription" and "delete attendance"
buttons, and nothing records who pressed them.

## 2. Goals

- G1. The front desk works **fully offline** on Windows.
- G2. **No data loss**: when a PC is lost or broken, the owner pairs a new
  one and gets everything back (target: under 10 minutes for 2 years of one
  gym's data).
- G3. The owner sees the gym from his phone (web dashboard): today's money,
  attendance, and **alerts on voids, overrides, discounts, cash
  differences and missing or rewritten records**.
- G4. A gym moves from its Access program without retyping.
- G5. One codebase with the existing captain dashboard.

## 3. Non-goals

- Several desks writing at the same time; branches; commissions;
  payroll.
- Turnstiles, fingerprint or RFID (barcode only).
- WhatsApp Business API (v1 opens a ready `wa.me` message).
- macOS / Linux desk builds; online payment for licenses.
- **Preventing** an admin on the PC from editing local data. We **detect**
  it (§6.6).
- The trainee app showing subscription status (later spec).

## 4. What exists today (checked 2026-12-09)

**`dashboard/`**

- Preact 11 + TypeScript + Vite on `https://azmm-dash.pages.dev`. Decision
  `docs/decisions/gym_accounts.md` §7: a plain web app.
- D0–D5 are built.
- Feature folders, a union `Route` in `app/router.ts`, and the Supabase
  session in `localStorage` (`core/supabase.ts`).
- Turnstile at sign-in (`auth/turnstile.ts`).
- No Sentry or PostHog.
- The build always runs `parseConfig` (Supabase URL + key) and writes
  `_headers`. `scripts/check_dist.mjs` requires web `connect-src` to be
  exactly `'self'` + project URL + its `wss:`.
- CI builds the dashboard with a placeholder URL.

**Supabase**

- `gyms`, `people`, `memberships`, and `staff_permissions` (4 values).
  - The values are checked in the `memberships_staff_shape_ok` constraint,
    `private.can`, `can_for`, `visible_trainees` (0028) and
    `private.clean_staff_permissions` (0030).
  - They are also checked in `private.memberships_staff_shape` and
    `set_staff_access`, whose current definitions are in 0031.
- The owner check is `private.i_own` (0020).
- `gym_activity` has a closed `kind` list. It is written only by
  `private.log_activity`, which needs a current person who is an active
  owner or captain, so a service-role caller logs nothing.
- `schedule_maintenance()` (0010, last replaced in 0031) must be run by
  hand after a deploy.
- Private-schema helpers are reached from Edge Functions through `public`
  definer functions granted to `service_role` only (0006 pattern).

**Edge Functions**

- `supabase/functions/` has `_shared/` (e.g. `read_json_body.ts`, 1 KB
  default), `redeem_invite`, `review_sign_in` and `delete-account`, each
  with index/handler/validate + Deno tests.
- They are declared in `supabase/config.toml`. `review_sign_in` has
  `verify_jwt = false` and throttles by IP hash plus a global cap
  (`review_sign_in_attempts`, 0034).
- They are deployed by `.github/workflows/supabase.yml`.

**Other**

- `.github/workflows/supabase-keepalive.yml` exists, so the project is
  probably on the free tier (Q6).
- The mobile app is for trainees only, and stays so.

## 5. Decision summary

| # | Decision |
|---|---|
| D1 | **One codebase, two builds**: the web dashboard and **Azm Desk** (Tauri 2, Windows). Desk routes are only in the desk build; management routes (D0–D5) are only in the web build. |
| D2 | **The desk's SQLite file is the source of truth.** The server mirrors it. |
| D3 | **One active desk per gym**, paired with a one-time code from the web dashboard. Moving to a new PC is the same pairing. |
| D4 | **No owner or captain session ever sits on the desk.** It holds only a desk key (§6.2). |
| D5 | **Money and attendance are append-only.** Corrections are new rows. |
| D6 | **Tamper evidence**: per-desk hash chains. The server records and alerts on every gap, break and rollback, but **never refuses money because of the audit**. |
| D7 | **Our own sync**: outbox, one Edge Function `desk_api`, txs applied all-or-nothing under a per-gym lock, and pulls by `server_seq`. |
| D8 | **Three backup layers**: ops, daily encrypted snapshots, and daily encrypted local copies. Backup keys are never deleted while the gym exists. |
| D9 | **Pricing**: the license is one-time and per gym; Cloud is yearly, first year included. Server data is kept for 12 months after Cloud ends, with warnings before any purge. **Changed by the owner on 2026-12-27:** two plans, a subscription with everything and an offline Desk paid once, and server data is kept for 90 days. Details and the texts still to change: [owner_console.md](owner_console.md) §7.1, §8.4 and §10.5. |
| D10 | **UI is designed in Claude Design and approved before each phase's UI code** (§10). Backend work doesn't wait for boards. |
| D11 | **Members can check in from Azm**, but the desk stays the only writer. The app creates a *check-in request* on the server, and the desk turns it into the official check-in when it syncs (§6.14). |
| D12 | **Notifications** (§6.15): <ul><li>member reminders are **local notifications** scheduled by Azm</li><li>owner alerts use **Web Push**</li><li>gym announcements to members use **FCM**, the only Firebase product allowed (owner decision, 2026-12-09)</li></ul> |

## 6. Design

### 6.1 Builds

- **The build flag** `import.meta.env.VITE_SHELL` (`web` | `desk`) selects
  the route table. Desk routes are in `app/deskRouter.ts`, loaded by a
  dynamic `import()` behind the flag.
- **New feature folders**: `customers/`, `subscriptions/`, `checkin/`,
  `cash/`, `sales/`, `expenses/`, `reports/`, `desksync/`, `deskstaff/`,
  `importer/`.
- **Build config** is made shell-aware:
  - `parseConfig` takes the shell.
  - The desk build needs the Supabase URL and the publishable key, plus the
    Sentry DSN and PostHog key (desk only).
  - The desk build writes no `_headers`; its CSP is in `tauri.conf.json`.
  - `check_dist.mjs` gets a desk mode.
  - The desk CI job takes the real values from the existing `ENV_PROD_JSON`
    secret (publishable only), through `env:` and `mask_secrets.sh` as the
    rules require.
- **Markers**: the web `dist/` must not contain `AZM_DESK_BUILD` (a string
  defined only in desk code). The desk `dist/` must not contain
  `AZM_WEB_MANAGE` (defined only in the management pages).
- **The web build is unchanged** apart from new report and desk-admin pages.
  No Sentry or PostHog is added to it, and its CSP stays as it is.
- **`DeskStore`** is the only data access for desk pages. Its interface:
  - `tx(fn)` runs a local tx that also writes the outbox
  - `query(sql, params)`
  - typed repositories on top
  
  Backends:
  - production: `@tauri-apps/plugin-sql` (SQLite via sqlx)
  - Vitest: Node's `node:sqlite`
  - Playwright on a test build: `sql.js` (wasm)
  
  All three run the same migration SQL.
- **`ReportSource`**: the desk computes reports locally, and the web calls
  the report RPCs.
- **Tauri CSP**:
  - `default-src 'self'`
  - `connect-src`: `https://<project>.supabase.co/functions/v1/` and
    `https://<project>.supabase.co/storage/v1/object/` (path-prefix
    matching as in `build/headers.ts`), plus the Sentry ingest host and
    the PostHog host
  - `img-src 'self' data: blob:`, `media-src 'self' blob:`
  - no remote scripts, and no Turnstile (the desk never signs in by email)
- **Tauri capabilities**:
  - `sql` (app data DB)
  - `keyring`
  - `dialog`
  - `fs` scoped to the app data folder and the chosen backup folder, with
    `persisted-scope`
  - `opener` limited to `https://wa.me/*`
  - no shell, no updater
  
  A security test checks the CSP and capabilities files.
- **Why Tauri**:
  - Flutter desktop would mean rewriting D0–D5.
  - A PWA keeps data in evictable browser storage, which is the owner's
    exact past failure.
  - Tauri reuses the code and the WebView2 runtime that ships with Windows
    10/11.

### 6.2 Pairing, keys and desk states

1. **The owner starts pairing** from the web dashboard: "Set up the desk" or
   "Move the desk to a new PC". The RPC is `desk_pairing_create(gym_id)`:
   - It needs an owner session (`private.i_own`).
   - It returns an 8-character code in the invite alphabet. The code is
     single use, lasts 10 minutes and is stored as an HMAC with the
     invite pepper.
   - It logs `gym_activity` kind `desk_pairing_created`.
2. **The PC is paired.** On the desk, the owner types the code and a device
   name, then **sets the owner PIN** (the code proves he's the owner). The
   desk calls `desk_api` route `pair`, which runs these steps under a lock
   on the gym:
   1. Check the code.
   2. Throttle attempts like `review_sign_in`: per IP hash, 10 tries per
      hour, plus a global cap of 500 per hour. A wrong code counts.
   3. Mark the current active desk `retired` (with `retired_at`).
   4. Rotate the backup key (§6.7).
   5. Create `gym_desks` (active), generate the desk key and store its
      SHA-256.
   6. Raise the alert `desk_paired`.
   
   It returns `desk_id`, the desk key, **every backup key the gym has**
   (`key_id` → key), the gym's name, and whether a snapshot exists.

   Since 2026-12-17 the desk makes the key and sends its hash
   (docs/designs/desk_safe_pairing.md); the reply has no desk key, and a retry
   with the same hash finishes the same pairing.
3. **Where the keys live**: the desk key and the backup keyring are in
   **Windows Credential Manager** (keyring plugin). There is no Supabase
   Auth session on the desk, so there is no owner power, no `localStorage`
   session and no Turnstile.
4. **What each desk state may call**:

   | Route | Active | Retired (≤ 30 days) | Revoked / retired > 30 days |
   |---|---|---|---|
   | `push` | yes | yes, the txs are **held** (§6.5 R8) | no (`401 desk_revoked`) |
   | `pull` | yes | no | no |
   | `snapshot_put_url` / `snapshot_get_url` | yes | no | no |
   | `photo_put_url` / `photo_get_url` | yes | no | no |
   | `status` | yes | yes (to learn it is retired) | no |

   The desk key can never read gym members, plans, the activity log or
   another gym, change gym settings, or pair a desk. An active desk may pull
   at any time: the PC already holds all of this gym's data, so pulling
   gives it nothing new.
5. **Revoking.** "This PC was stolen or lost" on the dashboard calls RPC
   `desk_revoke(gym_id, desk_id)` (owner). The key dies at once, the
   backup key rotates, and `gym_activity` gets kind `desk_revoked`. The
   gym then has no active desk until the owner pairs a new one.
6. **Settings on the desk** (packages, products, desk staff, discount limit,
   receipt header, time zone) are front-desk data. They are changed with
   the owner PIN and synced as ops. Gym-level settings stay in the web
   dashboard.
7. **Several owners**: any active owner may create a pairing code or revoke.
8. **Offline**: no limit. Banners appear at 24 h ("Not synced since …")
   and at 7 days ("Not backed up for N days").

### 6.3 Local data model

The full column types are in Appendix A.

**Conventions**

- Money is integer **piastres** and always **positive**. Direction comes
  from the kind.
- **Caps**:
  - payment, refund and sale line: 50,000,000 piastres
  - expense: 1,000,000,000 piastres
- **Text caps**:
  - name: 80
  - phone: 20
  - note: 500
  - reason: 200
  - category: 40
- Ids are UUID v7, made on the desk. Every synced row has `id`,
  `created_at` (UTC ms, from the desk clock), `staff_id` and `tx_id`.
- **The business day**:
  - The gym's IANA time zone is in `settings` (default `Africa/Cairo`).
  - Rows recorded while a cash session is open get that session's
    `cash_session_id` and `business_date`, so a shift past midnight stays
    on its day.
  - Otherwise the local date in the gym's zone is used.
  - `cash_session_id` and `business_date` are stamped on `payments`,
    `expenses`, `sales` and `check_ins`.

**Mutable tables** (an update op carries the whole row):

- `customers`
- `packages`
- `products`
- `desk_staff`
- `settings`

**Append-only tables**:

- `subscriptions` (with list_price, discount, agreed_price and
  discount_approved_by)
- `subscription_events` (`frozen`, `unfrozen`, `extended`, `voided`)
- `payments` (kind `payment` | `refund`, allocated to a subscription or a
  sale)
- `check_ins`
- `check_in_voids`
- `sales` (kind `sale` | `sale_void`)
- `sale_lines`
- `stock_moves`
- `expenses` (kind `expense` | `expense_void`; category
  `stock_purchase` is how a purchase costs money)
- `cash_session_events` (`opened`, `closed`)
- `staff_events` (`pin_lockout`, `owner_pin_used`)

**Local-only tables** (never synced; they are in snapshots and local
copies):

- `staff_pins`
- `outbox`
- `meta`

**Rules per tx** (one module `desk_rules.ts`, used by the desk before
writing and by the Edge Function before applying; a test runs the same
cases on both):

- **A subscription sale** is a `subscriptions` row, plus a `payments`
  row if anything is paid now.
  - `agreed_price = list_price − discount`.
  - A discount over the limit needs `discount_approved_by` = a staff id
    with `discount_over_limit`, or the owner.
- **A sale** is a `sales` row, plus `sale_lines`, a `stock_moves` row
  per line (`-qty`), and a `payments` row unless `on_credit`.
  - `agreed_price` is the **line total**: `unit_price × qty − discount`.
- **A sale void** is a `sales` row (`sale_void`, `void_of`), plus
  reversing `stock_moves`, plus a `refund` payment for the amount paid.
  All of this is in one tx.
- **A stock purchase** is `stock_moves` (`purchase`, `+qty`, `unit_cost`)
  plus an `expenses` row (`stock_purchase`), in one tx.

**Derived values** (views):

- **End date** (inclusive) = start_date + package days − 1 + Σ extended
  days + Σ closed frozen spans.
  - A frozen span runs from the freeze date to the unfreeze date − 1.
  - While a freeze is open, the end date is shown as "frozen", with days
    left counted at the freeze date.
- **Sessions left** = package sessions − (non-voided check-ins with
  result `ok`/`override`). A null package `sessions` means unlimited.
- **Status** (first match wins):
  1. `voided`
  2. `frozen` (an open freeze)
  3. `not_started` (today < start)
  4. `expired` (today > end)
  5. `no_sessions` (sessions left = 0)
  6. `active`
- **Debt per customer** = Σ agreed_price of non-voided subscriptions + Σ
  agreed_price of non-voided **credit** sales − Σ payments + Σ refunds
  **allocated to those subscriptions and credit sales**. Payments for
  cash sales are allocated to the sale and are not counted here.
- **Cash expected** for a session = the opening float + cash payments −
  cash refunds − expenses (`paid_from_drawer`, not voided), over the rows
  with that `cash_session_id`.

**Check-in** (board 3):

1. Read the barcode → find the customer (archived or anonymized customers →
   `unknown`).
2. If they already checked in today with `ok`/`override` → show "Already
   in at 18:02". Nothing is written.
3. Look at the customer's non-voided subscriptions with start ≤ today:
   - Pick the `active` one with the earliest end date. Write a check-in
     with result `ok` and that subscription.
   - If none is active, write a check-in with the result of the most
     recent subscription's status (`frozen` / `expired` / `no_sessions`),
     or `none` if there is no subscription.
4. A refused result shows an **Override** button. It needs
   `check_in_override` or the owner PIN, plus a reason. It writes a second
   check-in row with result `override` and the chosen subscription (that
   uses up a session).
5. If debt > 0, a debt badge shows on any result. It is not a result
   itself.

**Packages and subscription actions**

- **Packages**: `days` is required (1–3650). `sessions` is optional
  (null = unlimited). `max_freeze_days` defaults to 30.
- **Freeze**: only an `active` subscription with no open freeze. The total
  frozen days stay ≤ `max_freeze_days`; above that needs the owner PIN.
- **Unfreeze** closes the open freeze.
- **Extend** (1–365 days) is a free extension. It always needs the owner
  PIN and raises an alert.
- **Barcodes**: new customers get `A` + 8 digits (a per-gym counter in
  `meta`, Code 128). Imported customers keep their old barcode if it's
  unique.

**Desk staff permissions**:

| Permission | Lets them |
|---|---|
| `sell` | make sales |
| `subscribe` | sell, renew and freeze subscriptions |
| `check_in_override` | let in a customer who would be refused |
| `void` | void a sale, subscription, check-in or expense, or refund |
| `discount_over_limit` | give a discount above the gym's limit |
| `expenses` | record expenses |
| `cash` | open and close cash |
| `stock` | record purchases |
| `reports` | see reports on the desk |

- **The owner** is the reserved `desk_staff` row with `role = owner` and
  every permission plus settings.
- A missing permission can be unlocked on the spot with the owner PIN,
  which logs `owner_pin_used`.
- **PINs**:
  - 6 digits, hashed with Argon2id in Rust.
  - Locked after 5 wrong tries, for 1 / 5 / 30 min, which logs
    `pin_lockout`.
  - PINs deter; §6.6 is the real control.
  - `staff_pins` is never synced. A restore **from a snapshot** keeps
    PINs, because the snapshot is the whole file. A restore without a
    snapshot sets only the owner PIN at pairing; the owner then sets
    everyone else's.
- **Deleting a customer** anonymizes them (name → "Deleted customer";
  phone, photo, notes and birth year are cleared). Money rows stay.
- **SQLite settings**: WAL, `foreign_keys=on`, and a daily
  `integrity_check` (a failure leads to "Repair from backup").
- **Migrations** live in `src-tauri/migrations/`, numbered and
  append-only.
- **Pruning**: sent outbox rows are pruned after 30 days if a later
  snapshot exists.

**W3a decisions (2026-12-13)**
- **Stamping.** A payment, check-in or expense carries the open shift's
  `cash_session_id` and its `business_date`. With no shift open the id is null
  and the date is the local date in the gym's time zone.
  A shift left open 20 hours or more (forgotten) keeps its drawer id, but rows
  go back to the calendar date, so check-ins and Today don't stay on an old day.
- **Allocation.** A debt payment is split over the unpaid subscriptions, oldest
  first, one `payments` row per subscription in one transaction. Overpaying is refused.
- **Refund reason.** The reason is required and shown to the owner in the
  dialog but not stored (the `payments` row has no column for it). A refund is
  a `refund` row linked by `refund_of`; the total refunded never passes the payment.
- **Expense void.** An `expense_void` row (same amount, category and drawer flag,
  `void_of` set) carries the reason in `note`.
- **Weeks start on Saturday** in the expenses period tabs.
- **Cash close.** The expected amount is recomputed at close; a note is required when the
  count differs; a snapshot is due at the close (`cash_close_pending` meta flag, read by the backup sync).

**W3b decisions (2026-12-13)**
- **Discount spread.** A sale's discount is an integer from 0 to the gross total. It is spread over
  the lines in proportion to their gross amounts, largest remainder first (ties to the earlier
  line), so the parts add up to the discount exactly and no line goes below zero. Over the gym's
  limit it needs `discount_over_limit` or the owner PIN (one PIN for the whole sale); the server
  raises the alert by itself (`sale_lines` has no approver column).
- **Selling more than the stock count needs the owner PIN** (owner decision 2026-12-17): the basket
  shows the exact shortfall per product; stock can still go below zero after that, and it shows as
  "n short", never a minus. Stock is always the sum of `stock_moves`.
- **Same rule for the drawer** (owner decision 2026-12-17): an expense paid from the drawer that is larger
  than what the open shift's drawer holds (the shift report's `expected`) shows the exact shortfall in the
  form and needs the owner PIN (`expense_over_drawer`; one PIN). If `expected` is still below zero (old
  data), the Cash page shows it with its sign and a warning instead of calling the difference "over".
- **Credit.** A credit sale needs a live customer, has `on_credit = 1` and no payment. Debt
  payments go to subscriptions first, then credit sales, oldest first; such a payment carries
  `sale_id` and no `subscription_id`. In the shift report a payment on a sale made in a later tx
  is a collection, not a cash sale.
- **Sale void.** The reason is required and shown, not stored (no column), like refunds. A
  `sale_void` row, a reversing `sale_void` stock move per line, and a `refund` of what was paid
  (less earlier refunds). A credit sale refunds only what was already collected on it (nothing,
  usually): its debt disappears because the sale is voided.
- **Purchase.** One tx: a `purchase` stock move, a `stock_purchase` expense (`note` = "name × qty")
  and the product's `cost` set to the new unit cost (the whole row). A zero total is refused: a free
  item is a stock count. Voiding the expense also writes an `adjust` move of `-qty` in the same tx,
  found by the expense's `tx_id`.
- **No product categories.** The board's chips (drinks, supplements, accessories) need a column the
  schema doesn't have; only "All" is shown until a later phase adds one.
- **Receipt.** 80 mm wide (`@page receipt { size: 80mm auto }`): the gym's receipt header, date and
  time, lines, discount, total, method and the staff's first name. No customer and no phone.

### 6.4 Server objects

There is one migration per phase. Every table has RLS on, all grants
revoked from `anon` and `authenticated`, and a pgTAP file.

**Mirror tables** `desk_<table>`, for every synced table:

- Columns: the desk columns + `gym_id`, `desk_id` (the writer), `server_seq`
  and `received_at`.
- Primary key `(gym_id, id)`, with composite FKs `(gym_id, x_id)` (the 0028
  pattern).
- **No grants to `authenticated`**.

**Desk tables**:

- `gym_desks`: id, gym_id, device_name, key_hash, status (`active` /
  `retired` / `revoked`), paired_at, retired_at, revoked_at, last_seen_at,
  `chain_seq`, `chain_hash` (the last verified link).
  - A partial unique index allows one active desk per gym.
- `desk_txs`, the ledger: tx_id, gym_id, desk_id, first_seq, last_seq,
  last_hash, payload_hash, status (`applied` / `rejected` / `held` /
  `blocked` / `dropped`), code?, blocked_by?, received_at, and payload
  (jsonb, kept 90 days only for `rejected`, `held` and `blocked`).
  - Primary key `tx_id`.
  - Index `(desk_id, last_seq)` for rollback checks.
- `desk_chain_events`: desk_id, kind (`gap`, `break`, `rollback`,
  `local_restore`), at_seq, expected, details. Each one raises an alert.
- `desk_pairings`, plus `desk_pairing_attempts` (the `review_sign_in`
  throttle pattern).
- `gym_alerts`: id, gym_id, at, kind (a closed list, Appendix C),
  staff_name?, amount?, reason?, refs jsonb (ids only), seen_at.
- `private.gym_backup_keys`: gym_id, key_id, key, created_at,
  rotated_at. **Never deleted while the gym exists.** It is read through
  the `public` definer function `desk_backup_keys(gym_id)`, granted to
  `service_role` only (0006 pattern).
- `gym_licenses`: gym_id, license (`none` / `trial` / `perpetual`),
  trial_until, cloud_until, updated_at, `needs_full_upload`. Written by
  the service role only.
- `desk_push_limits` (rate limit).
- **Storage**: `desk-snapshots` and `desk-photos`, private, with **no
  policies**. All access is through signed URLs from `desk_api`.

**Writes**: one `public` definer function `desk_apply_batch(desk_id,
batch jsonb)`, granted to `service_role` only and called by `desk_api`.
It runs in one transaction:

- It takes `pg_advisory_xact_lock` on the gym, so all writes for one gym
  are serialized and `server_seq` values are committed in order.
- Each tx is applied inside its own `BEGIN … EXCEPTION` block (§6.5).

**`desk_reports` permission** (5th value):

- **Database**: the constraint list and `cardinality <= 5`, `private.can`,
  `can_for`, `private.clean_staff_permissions`, `set_staff_access` (0031
  definition) and `private.memberships_staff_shape` (0031 definition).
  `memberships_staff_shape` keeps the **4-value** default.
- `private.visible_trainees` stays as it is: it doesn't involve money.
- **Dashboard**: `gyms/permissions.ts` adds the value, but the "Full
  captain" preset stays the 4 training permissions. `ui/StaffAccess.tsx`
  shows it as a separate "Money and reports" switch.
- There is no backfill.

**Owner RPCs** (owner session, `private.i_own`): `desk_pairing_create`,
`desk_revoke`, `gym_desk_status`, `desk_held_txs`, `desk_held_decide(tx_id,
accept)`.

**Report RPCs** (owner, or a captain with `desk_reports`):

- `report_today`
- `report_subscriptions`
- `gym_alerts_list`
- `gym_alert_seen`

They return aggregates. They never return customer phone or photo to
captains. The owner gets the phone in the expiring list, for the WhatsApp
button.

**`gym_activity` kinds added**: `desk_pairing_created` and `desk_revoked`.
Both are logged from owner-session RPCs, so `log_activity` has its person.
Pairing completion and license changes go to `gym_alerts` instead.

**Dashboard files**: `activity/activity.ts`, `ui/activityText.ts` and
`i18n/en.ts` / `ar.ts` get the new kinds.

**Edge Function `supabase/functions/desk_api/`** follows the existing
layout (index, handler, validate, Deno tests):

- `config.toml`: `[functions.desk_api] verify_jwt = false`. The reason: the
  desk has no JWT; the function checks the desk key itself.
- The key goes in the header `x-desk-key`.
- `readJsonBody` limits: 1 MB for `push`, 4 KB for other routes.

**Scheduled jobs**:

- **In `schedule_maintenance()`** (pg_cron):
  - hourly: `desk_silent` alerts
  - daily: purge expired held and rejected payloads, pairing cleanup, and
    Cloud-expiry warnings
- **New**: the deploy workflow runs `select public.schedule_maintenance()`
  after `db push`.
- **Outside Supabase**, in a new scheduled GitHub workflow modelled on
  `supabase-keepalive.yml`:
  - snapshot retention through a `desk_api` admin route (the Storage API
    can't be driven from SQL), authenticated by a CI secret passed through
    `env:`
  - the **developer health check**: a project-wide push failure, or a
    paused or unreachable project, opens a GitHub issue

### 6.5 Sync

#### Push

`POST /functions/v1/desk_api/push` with header `x-desk-key`.

The request:

```json
{ "desk_id": "…", "client_time": 1765300000000, "app_version": "1.0.0",
  "local_restore": null,
  "txs": [ { "tx_id": "…", "resend": false, "ops": [
      { "seq": 1041, "prev_hash": "…", "hash": "…",
        "table": "payments", "action": "insert", "row": { … } } ] } ] }
```

`local_restore` is `{ "at": …, "copy_seq": … }` on the first push after
restoring a local copy.

The response:

```json
{ "server_time": …, "chain_seq": 1041,
  "results": [ { "tx_id": "…", "status": "applied" } ] }
```

Per-tx statuses: `applied`, `duplicate`, `conflict`, `held`,
`rejected` (with `code`), `blocked` (with `blocked_by`).

Whole-request errors use HTTP statuses (Appendix B).

**Hashes** (one module, used by the desk and the Edge Function; both are
TypeScript):

- `op_hash = SHA-256( prev_hash_bytes || JCS({tx_id, seq, table, action,
  row}) )`, in hex. JCS is **RFC 8785** canonical JSON.
- The genesis `prev_hash` is 64 zeros for every desk's seq 1.
- `payload_hash` of a tx = `SHA-256( JCS({tx_id, ops: [{table, action,
  row}]}) )`. It has **no seq**, so the same tx sent by two desks has the
  same payload hash.
- The server **recomputes** both from the received JSON. Cross-language
  test vectors check this.

**Rules** (`desk_apply_batch`, under the gym lock):

- **R1. Auth.** `sha256(x-desk-key)` must match the `desk_id` in the body,
  with a state allowed by the §6.2 table. Otherwise the status is `401`.
- **R2. The chain is checked for every tx**, whatever happens to its rows.
  For each op in seq order:
  - expected = `chain_seq + 1`, with `prev_hash = chain_hash`, and the hash
    must recompute.
  - A mismatch records a `desk_chain_events` row and raises an alert:
    - `gap`: seq > expected
    - `rollback`: seq ≤ `chain_seq`, unless `local_restore` is given, in
      which case it is `local_restore`
    - `break`: right seq, wrong `prev_hash` or a wrong hash
  - Then the server **re-anchors** to the incoming op (`chain_seq = seq`,
    `chain_hash = hash`) and carries on. It **never** refuses a tx because
    of the chain.
- **R3. Idempotency.** Before applying, look up `tx_id` in `desk_txs`:
  - **Same payload hash**:
    - `applied` → `duplicate`.
    - `held` and the sender is the active desk → apply now as active
      (step R4) and mark it `applied`. This is a snapshot's unsent tx that
      the old PC also sent.
    - `rejected` and `resend` → validate again (after an app update).
  - A tx marked `resend` is **not checked against the chain** (R2), because
    its seqs were already counted when it first arrived.
  - **Different payload hash** → `conflict` and alert `desk_conflict`.
    Nothing is applied.
- **R4. Apply all-or-nothing.**
  1. Validate every op with `desk_rules.ts` (types, caps, references
     inside the gym, tx shape from §6.3, the action allowed for the
     table).
  2. Write the rows: inserts, or **updates in arrival order** for mutable
     tables. There is one writer, and arrival follows the desk's chain, so
     no wall-clock comparison is needed. An update to an unknown row gives
     `rejected:unknown_row`.
  3. Assign `server_seq` from the gym's counter.
  4. Insert `desk_txs` (`applied`).
  5. Create alerts (Appendix C).
  
  Any failure rolls back the whole tx's rows, and `desk_txs` records it as
  `rejected` with the code and the payload.
- **R5. Time** is never a reason to reject. A row more than 1 day ahead of
  server time is applied and raises `clock_wrong` (once a day per desk).
  When `client_time` is more than 10 minutes off, the desk shows a
  "clock is wrong" banner.
- **R6. Dependencies.** A tx that references a row from a `rejected` or
  `held` tx is answered `blocked` (with `blocked_by`) and is stored in
  `desk_txs` with status `blocked` and its payload. Its seqs **are**
  counted in the chain, so this isn't a gap.
  - When the tx it depends on is applied, the server applies the blocked
    tx in the same lock, oldest first, then reports it as `applied` in the
    response or in `status`.
  - The desk never resends it with a new seq. A `resend` (R3) is outside
    the chain.
- **R7. Batches.** Up to 500 ops or 1 MB. A tx is never split, and a single
  larger tx is sent alone (with an absolute limit of 5,000 ops, which a
  desk tx never reaches).
- **R8. A retired desk's txs are held, not applied.** They are stored
  whole as `held`, alert `late_ops`. The owner sees them in Alerts →
  "Records from the old PC":
  - **Accept** → `desk_held_decide` applies the tx (R4, under the gym
    lock).
  - **Reject** → `dropped`.
  
  Accepted rows reach the active desk through its next pull.
- **R9. Cloud and limits.** If Cloud has expired, the response is HTTP 402
  `cloud_expired`. More than 30 calls a minute gets HTTP 429
  `rate_limited` with `Retry-After`. The desk keeps the outbox and backs
  off (1, 2, 4 … 300 s).
- **R10. The pusher** runs at start, every 20 s while online, 3 s after a
  local write (at most 10 s after the first write of a burst), on
  reconnect, and after a cash close. Each run is a push followed by a pull.

#### Pull

`POST desk_api/pull { "after_server_seq": n, "include_own": false,
"limit": 1000 }`. The gym comes from the key.

- It returns rows from every mirror table, and from the server-owned tables
  `desk_customer_links` and `checkin_requests` (§6.14), with `server_seq >
  n`, in `server_seq` order, as `{table, row}`. Server-owned rows also get
  a `server_seq` from the same gym counter under the gym lock. The desk
  stores them in local read-only tables.
- It also returns `through`: the highest `server_seq` the server examined,
  so the cursor moves even when all rows are filtered out.
- With `include_own: false`, rows written by this desk are skipped.
- `server_seq` values are committed in order per gym (the gym lock in §6.4),
  so a cursor never skips a row.
- The desk upserts by primary key, so overlap is harmless. It keeps
  `meta.pulled_through`.

#### Full upload after a purge

`needs_full_upload`, set when Cloud is renewed after a purge, is reported
by `status`. The desk then sends every row as `upsert` txs with
`"mode": "full"`:

- These are outside the chain; the server checks their payload hashes
  only.
- After that the server sets `chain_seq` and `chain_hash` to the desk's
  current link.
- The flag is cleared.

**Why not PowerSync** (checked 2026-12-09): its Tauri SDK is alpha, its
connector is in Rust, and it is an extra hosted service. Our rules are
simple because of D3 and D5.

### 6.6 Tamper evidence

The chain (§6.5 R2) turns local edits into owner alerts:

| What someone does on the PC | What the owner sees |
|---|---|
| deletes an unsent op | `ops_gap` |
| edits an unsent op | `ops_break` |
| restores an old copy to hide something | `ops_rollback`; or `restore_from_local` when the desk flagged it, which is still shown to the owner |
| stops syncing | `desk_silent` after 24 h |

**Honest limit**: someone who deletes a sale **and** recomputes every later
hash before the next push can hide it. The desk holds no secret its user
can't read. The defences are:

- pushing every 20 s, and within seconds of each write
- the silence alert
- the cash-close count
- a standard Windows account for workers, separate from the owner's admin
  account (install guide)

### 6.7 Backup and restore

| Layer | When | Where | Keeps |
|---|---|---|---|
| Ops | within ~10 s when online | mirrors | while Cloud lasts, plus 12 months (§6.10) |
| Snapshot | once per business day, at the first start after 03:00 gym time, and at cash close if more than 20 h since the last one | `desk-snapshots/<gym>/<desk>/<ts>.bin` | 7 daily + the Friday snapshot of each of the last 4 weeks |
| Local copy | daily | `%LOCALAPPDATA%\com.mohager.azm.desk\backups\` (Tauri `app_local_data_dir()/backups`), plus an optional extra folder (USB or a Google Drive folder) | 7 daily |

**Snapshot and local copy format**:

1. `VACUUM INTO` a temp file. Its `meta` holds `snapshot_seq` (the chain
   tip) and `snapshot_pulled_through` (`meta.pulled_through` at that
   moment, taken right after a pull).
2. zstd.
3. XChaCha20-Poly1305 with the current backup key.
4. A header with the format version and `key_id`.

**Photos** (W2c-2, approved by the owner 2026-12-10):

- Stored as files `photos/<uuid>.jpg` in the PC's data folder (480 x 480 JPEG,
  at most 80 KB); `customers.photo_id` is part of the synced row, the bytes are not.
- Sent to the private `desk-photos` bucket through signed upload URLs
  (`photo_put_url`), from a local-only queue `photo_queue` (backoff 1 min, 5 min,
  30 min, then 2 h; 5 uploads per run), after a good push and pull. A PC that
  lacks a photo of a live member downloads it through `photo_get_url`
  (10 per run).
- Local copies carry the photos in a companion file `<copy>.photos` (own
  container `AZMPH1`, sealed with the same key as the copy) instead of a zip,
  so no new crate is needed. Restoring a copy restores its photos.
- Cloud snapshots never contain photos.
- `admin_retention` also deletes photos no live customer of the gym points to,
  once they are older than 24 h. A deleted (anonymised) member's photo goes
  from the PC at once and from the cloud within a day.

**Backup keys**:

- One key is current per gym.
- It is **rotated** when a desk is retired or revoked: a new key for new
  files.
- Old keys are **kept for as long as the gym exists**, so any old snapshot
  or USB copy can still be opened.
- The active desk holds the full keyring (from `pair`, and new keys from
  `status`) in Credential Manager.
- Honest limit: this protects copies outside the PC and our bucket, not
  against our own service role.
- **The live DB is not encrypted.** The install guide asks for Windows
  device encryption or BitLocker. SQLCipher is not in `tauri-plugin-sql`.

**Restore on a new PC** (G2):

1. The owner makes a code on the dashboard.
2. On the new PC: type the code and set the owner PIN. `pair` returns the
   keyring.
3. `snapshot_get_url` → download → decrypt with the snapshot's `key_id` →
   open.
4. **Start a new chain**: this desk's seq starts at 1 with the genesis
   hash. The snapshot's **unsent outbox txs are renumbered and re-hashed
   under the new desk, keeping their `tx_id`s**. If the old PC sends them
   too, they are `duplicate` (or, if the old PC's copy is still held, they
   are applied: R3).
5. Pull with `include_own: true` from `snapshot_pulled_through`. This
   brings back every row the server got after the snapshot, including
   offline rows that arrived late.
6. Download photos in the background.
7. Push the renumbered outbox.

Without a snapshot, step 5 pulls from 0. Each step shows progress, and the
restore resumes from its cursor after an interruption. Restoring from a
snapshot keeps the PINs; without one, only the owner PIN is set.

**Restore from a local copy** (on the same PC, offline or for a corrupt
file):

1. Backup → choose a copy → the current file is kept as
   `broken-<date>.db` (never deleted automatically).
2. Open the copy, and set `meta.local_restore`.
3. Selling works at once.
4. On the next push the server records `local_restore` (alerting the owner),
   and the desk pulls with `include_own: true` from the copy's
   `snapshot_pulled_through`. That brings back rows the server already had,
   so debts and cash are right again.
5. Rows from the lost period that **never** reached the server are gone,
   and the alert says so.

**Sizing** (check against the plan, Q6): a gym with 500 customers and
300 check-ins a day → about 120k rows a year → about 60 MB of mirrors.
Snapshots are about 10 MB × 11, and photos about 40 MB. That's roughly
200 MB per gym-year.

### 6.8 Owner reports and alerts

The web dashboard has these pages (owner, and captains with `desk_reports`).
The desk has the same pages (`reports` permission).

- **Today**: money in by method, money out, cash expected, check-ins by
  hour, the open cash session.
- **Alerts**: the kinds in Appendix C. Each shows who, when, the amount,
  the reason and a link. It also has "Records from the old PC" for held txs
  (owner only: accept or reject).
- **Money** (N3a, web): any date range with a comparison, a chart, tables and an owner CSV;
  see [money_reports.md](money_reports.md) and `docs/features/desk.md`.
- **Subscriptions** (after the pilot): expiring in 7 days with a WhatsApp
  button (owner), expired and not renewed, debts.

Alerts arrive when the desk syncs, and the page says "as of last sync".
They are also sent to the owner's phone with Web Push (§6.15).

### 6.9 Import from the current program

- **Reader**: `mdb-reader` (Buffer polyfill), run in a worker. The file
  limit is 200 MB, and memory is tested on a 4 GB PC.
- **Wizard**: file → detect a known program by its table names (one mapper
  per program; the pilot's first, Q3) → preview (counts, 20 sample rows,
  problems) → import → report.
- **Parallel run**: re-import is allowed until the owner presses "Go live".
  It replaces the imported rows, keyed by `source_id`. Imported rows are
  normal txs (`source = import`). A re-import sends a void for each
  replaced row, so the chain and the mirror stay consistent.
- **Hostile input**:
  - a password-protected file → "Remove the password in Access first"
  - a corrupt, empty or oversized file → a clear error
  - text is trimmed and capped
  - nothing is rendered as HTML

### 6.10 Licensing and Cloud

- **Per gym**, in `gym_licenses`, so a new PC works straight away.
- **Pilot**: no signed tokens. `status` returns the license and the Cloud
  state, and the desk caches them. The pilot gets `perpetual` + Cloud.
  Ed25519 offline tokens come after the pilot.
- **No license**: a 14-day trial, then read-only (data can still be read
  and exported). Accepted risk: changing the clock extends an offline
  trial.
- **When Cloud ends**:
  - push returns 402, and local copies continue
  - a banner shows on the desk
  - the owner sees warnings on the dashboard at 30, 7 and 1 days before
  - the data is kept read-only for **12 months**
  - before any purge: warnings at 60, 30 and 7 days, and "Export
    everything"
- **After a purge, if Cloud is renewed**: `needs_full_upload` (§6.5).

### 6.11 Hardware

- **Barcode scanner**: USB keyboard wedge. A scan field keeps focus. A burst
  of keys ending in Enter, ≤ 50 ms per key, counts as a scan; slower typing
  is search.
- **Receipts**: 80 mm through the print dialog with a print stylesheet.
- **Cards**: A4, 8 per page.
- **Webcam**: `getUserMedia` in WebView2. Photos are 480 px, JPEG ≤ 80 KB.

### 6.12 Distribution and updates

Docs checked 2026-12-09:

- Tauri builds MSI and NSIS.
- Microsoft's winapp CLI (public preview) has a Tauri guide that packs an
  MSIX, and the Store signs MSIX on submission.
- Azure Artifact Signing is for individuals in the US and Canada only.

**Pilot**: an unsigned NSIS installer from CI, installed by us, with the
SmartScreen warning explained. Updates are done by hand.

**After the pilot** (Q2): the Store with MSIX, or an OV certificate.

### 6.13 Privacy, security and monitoring

- **Personal data**: customer names, phones, optional photos, gender, birth
  year, and attendance. The gym is the controller and we are the processor.
  Before the pilot:
  - update `website/privacy.html` and `terms.html` (EN + AR)
  - **check Egypt's Personal Data Protection Law 151/2020 and its
    executive regulations** for processor duties and transfers abroad, and
    record the date
- **Gym data deletion**: on the owner's request, after 30 days, with
  "Export everything" offered first.
- **Secrets map**:

  | Secret | Where |
  |---|---|
  | Desk key, backup keyring | Credential Manager on the desk; the server keeps the key hash and `private.gym_backup_keys` |
  | Pairing code | shown once; HMAC on the server |
  | Publishable Supabase key, Sentry DSN, PostHog key | desk env (publishable), from `ENV_PROD_JSON` in CI |
  | Service role | Supabase only |
  | Retention / health workflow secret | a GitHub secret, through `env:` only |

- **Sentry (desk only)**: `@sentry/browser` 11 has no `sendDefaultPii`: every
  `dataCollection` category is off, breadcrumbs are dropped, and `beforeSend`
  (`scrubEvent`) removes request, user and extra data and scrubs messages. A test
  checks it (checked 2026-12-17).
- **PostHog (desk only)**, events:
  - `desk_paired`
  - `desk_restore_finished`
  - `import_finished` (counts)
  - `snapshot_failed`
  - `sync_rejected` (code)
  - `go_live`

### 6.14 Check-in from the Azm app, and the member card

> The desk can show the same door QR on its check-in screen: see [desk_door_code.md](desk_door_code.md).

**Linking a customer to their Azm account**

A desk customer and an Azm trainee are linked by a one-time code made at the
desk:

1. On the customer page, the desk calls the new `desk_api` route
   `link_code(customer_id)` (active desk only). It returns a 6-character
   code (the invite alphabet, 24 hours, single use, HMAC stored).
2. The member opens Azm, which must already show them as a trainee of this
   gym (the existing join flow). They go to Profile → "Link my gym card"
   and type or scan the code.
3. RPC `link_gym_card(code)` (an authenticated trainee of that gym, throttled
   like invites) writes `desk_customer_links(gym_id, customer_id,
   membership_id, linked_at, unlinked_at)`.

This table is **owned by the server**, not by the desk. The desk receives
it through `pull`, which now also returns server-owned tables, and shows
"Linked to Azm" on the customer page. Either the owner or the member can
unlink. One customer has at most one active link, and one membership has
at most one active link.

**The member card in Azm** (works offline)

- RPC `my_gym_card(gym_id)` returns the linked customer's barcode, name and
  a **subscription summary**: package name, end date, sessions left, status,
  and `as_of` (the last desk sync).
- Azm caches the result, so the card shows without internet.
- The card shows the barcode as **Code 128 and a QR** (the same value as the
  printed card) at full brightness. At the desk, the employee scans it from
  the phone screen.
- **Hardware**: this needs a **2D imager scanner**. Laser scanners usually
  can't read screens. The install guide says so.
- This path needs **no internet on the phone or at the desk**, so it is the
  main way. The printed card stays as the fallback.

**Self check-in with the gym's printed QR** (when the counter is busy)

- Each gym has a check-in code: 16 random characters. The server stores its
  HMAC in `gym_checkin_codes`. The owner prints it from the dashboard
  ("Print the check-in QR") and can **rotate** it, which makes the old one
  stop working at once.
- The QR holds `azm-checkin:<code>`. It is **not a URL**, so no deep link
  and no change to the `/join/*` app-links setup. Only Azm's in-app
  scanner (`mobile_scanner`, already in the app) reads it. A phone camera
  just shows text.
- In Azm, the member goes to the gym card → "Check in" → scans. RPC
  `checkin_request(code)` runs these steps:
  1. Requires an active trainee membership in that gym and a **linked**
     customer.
  2. Throttled to 10 attempts an hour per person.
  3. If there is already a request, or a check-in from the mirror, for this
     customer on the gym's business date → `already_in`.
  4. Otherwise it inserts `checkin_requests(id, gym_id, customer_id,
     membership_id, at server time, hint, status pending)`.
  5. `hint` is the subscription status from the mirror (as of the last
     sync).
  6. The app shows the hint: "You're in" / "Your subscription ended — see
     the desk".
- **The desk records the request**:
  - The desk pulls new requests within its 60-second push+pull cycle.
  - For each request it runs **the same check-in decision as a scan** (§6.3)
    with `at` = the request time. It writes the official `check_ins` row
    with `source = app` and `request_id`.
  - It shows it in today's list with an "from the app" mark and the
    customer's photo, so the employee can see who walked in.
  - When the `check_ins` tx is applied, the server marks the request
    `recorded`.
  - If the desk's result differs from the hint (for example the desk knows
    the subscription expired an hour ago), the row is flagged on the desk
    for the employee, and the member's app shows the desk's result after
    the next sync.
- **Desk offline**: requests wait on the server (`pending`). They are
  recorded with their original time when the desk is back. Requests still
  pending after 2 days are shown to the owner in Alerts.
- **Phone offline**: the member shows their card at the desk instead.
- **Abuse**: a printed code can be photographed. The defences are:
  - it needs a linked account
  - one check-in per business day
  - the desk's list with photos
  - the owner can rotate the code
  - a new alert `app_checkin_far` when the same member's requests come more
    than 3 times in a week while the desk records no scan or app check-in
    within 5 minutes before or after. This one is a heuristic, and the owner
    can turn it off.

  If abuse happens anyway, a later version shows a code that changes every
  30 seconds (TOTP from a per-gym secret, computed offline) on a small
  screen at the door.
- **Privacy**: no location is used.

**Server objects added** (RLS, pgTAP):

| Object | Access |
|---|---|
| `desk_customer_links` | read: owner, the linked trainee (own row); write: RPCs only |
| `gym_checkin_codes` | read and write: owner RPCs only |
| `checkin_requests` | read: the trainee (own rows) and the owner; write: RPC only |
| `link_code` desk route | active desk |
| RPCs `link_gym_card`, `unlink_gym_card`, `my_gym_card`, `checkin_request` | trainee |
| RPCs `checkin_code_rotate`, `checkin_code_print` | owner |

`checkin_request` and `my_gym_card` read the mirrors **only through definer
functions** that return the caller's own customer.

**W6a decisions** (migration `0039_gym_card_links.sql`, built 2026-12-14)

- **Printing the QR is rotating it.** The server keeps only the HMAC of the code, so it cannot show the
  old code again. "Print QR" asks first, makes a new code (`checkin_code_rotate`), shows the QR once and
  prints it; the QR already hanging at the door stops working at once. The code lives in the page's memory
  only, never in storage, logs or the URL. `checkin_code_print` returns only `{exists, rotated_at, far_alert}`.
- **The owner's staff row is the system actor.** The desk records app requests as the owner row
  (`meta.owner_staff_id`), after each pull. There is no separate "system" staff row.
- **`app_checkin_far` switch**: a column `far_alert` on `gym_checkin_codes` (default on), set by
  `checkin_far_alert_set` from the owner's Desk page.
- **Failures are returned, not raised**, by `link_gym_card` and `checkin_request`
  (`{ok:false, error}`), so the failed-attempt row is kept for the throttle. Attempts live in an extra table,
  `gym_card_attempts` (no policies, nothing granted), purged after 30 days.
- **`source` is optional** on a pushed `check_ins` row (absent = `desk`), so desks built before W6a keep
  working. `source = app` needs `request_id` and the reverse.
- **An expired request is still recordable.** After 2 days a pending request becomes `expired` and the owner
  gets one `app_checkin_pending` alert a day (its `amount` is a count, not money); a desk that comes back
  can still record it with the original time. Requests of a customer who already has a counted check-in on
  that day are expired without counting.
- **Link rules**: the desk asks for a code only for a customer that reached the server (`unknown_customer`
  otherwise); a new code ends the older unused ones; 20 codes an hour per gym. The desk never unlinks;
  the owner unlinks from the web member page (`unlink_gym_card(gym, customer)`), the trainee from the app.


### 6.15 Notifications

Announcements to members are specified in [gym_announcements.md](gym_announcements.md) (W8a: stored and shown in the app; W8b/W8c: FCM push).

| Who | What | How | Cost |
|---|---|---|---|
| **Member** | "Your subscription ends in 3 days" / "1 day" / "2 sessions left" | **Local notifications** in Azm (`flutter_local_notifications`, already used). Scheduled from the cached `my_gym_card` summary every time it refreshes. No server is involved. | free |
| **Owner** (and `desk_reports` captains) | the alerts in Appendix C | **Web Push** (VAPID) from the dashboard. A notification shows the kind and the amount, never a customer name. | free |
| **Members of a gym** | announcements from the owner ("Closed tomorrow", "New hours") | **Firebase Cloud Messaging** (HTTP v1 API) for Android and iOS (FCM delivers to iOS through APNs) | free |

**Web Push (owner)**

- The dashboard asks for permission **only after** the owner presses
  "Alerts on this phone" in Alerts. It then saves the subscription in
  `push_subscriptions(id, membership_id, endpoint, p256dh, auth,
  created_at, last_ok_at)`. Owners and `desk_reports` captains only; RLS
  limits each person to their own rows.
- When `desk_apply_batch` creates alerts, `desk_api` sends them **after the
  commit**, in the same request, so no `pg_net` is needed.
  - The cron-made `desk_silent` alert is sent by the scheduled workflow's
    route.
  - A subscription that answers 404 or 410 is deleted.
- **Secrets**: the VAPID private key is a Supabase secret. The public key is
  in the dashboard env (public by design).
- **iOS**: works only when the dashboard is added to the Home Screen. The
  Alerts page explains this. The dashboard needs a web app manifest and a
  service worker (both new, and both under the dashboard's CSP).

**FCM (members)**

- **Owner decision (2026-12-09)**: Firebase is allowed **for Cloud Messaging
  only**. No Analytics, Crashlytics, Remote Config or any other Firebase
  product. Automatic data collection is turned off
  (`firebase_messaging_auto_init_enabled` and the analytics flags). The
  CLAUDE.md stack line "no Firebase" becomes "Firebase Cloud Messaging only
  (push)", recorded in `docs/decisions/push_notifications.md` in the PR
  that adds it.
- **App**: the `firebase_core` and `firebase_messaging` packages (versions
  checked from pub.dev at the time). The app asks for permission **after**
  the member links a gym card, never at first start. It saves `push_tokens(id,
  person_id, platform, token, updated_at)` through an RPC (own rows only).
  The token is removed on sign-out and account deletion.
- **Sending**: the owner writes an announcement in the dashboard (board 9).
  RPC `gym_announce(gym_id, title, body)` (owner, 3 a day) stores it.
  - The Edge Function `notify_members` sends it with the FCM HTTP v1 API to
    the gym's active trainees' tokens. It removes tokens FCM reports as
    unregistered.
  - It is also shown in the app's gym page, so members without push still
    see it.
- **Secrets and config**:
  - The FCM service-account JSON is a **Supabase secret** only.
  - `google-services.json` and `GoogleService-Info.plist` hold API keys
    that are not secret but trip `test/security/`. They are **written in
    CI from a GitHub secret** (through `env:` and `mask_secrets.sh`) and
    git-ignored.
  - The API key is restricted to the app's package and bundle ID in Google
    Cloud.
  - `docs/security.md` gets these steps.
- **Privacy**: push tokens are personal data. `website/privacy.html` (EN + AR)
  and the store data-safety answers (`store/play_app_content.json`, App
  Privacy) are updated in the same PR.

**Before building**, check the current official docs:

- FCM HTTP v1 and its quotas
- `firebase_messaging` setup for Android and iOS
- the APNs key upload in Firebase
- Web Push on iOS Safari
- the VAPID libraries for Deno

Record the dates.

## 7. Edge cases

- **A crash mid-tx**: SQLite rolls back the rows and their outbox ops
  together.
- **A timeout after the server applied a tx**: the next push gets
  `duplicate`.
- **Two PCs pairing at the same moment**: the gym lock makes one active
  and the other retired. pgTAP checks this.
- **The old PC comes back after a move**: its txs are held for the owner
  (R8), and its screen says "This PC is no longer the desk".
- **The same tx from the old PC and from the restored snapshot**: the
  first to arrive is held (old PC) or applied (new desk). The second
  becomes `duplicate`, or applies the held one (R3).
- **A frozen subscription at check-in**: refused, with Override available
  (which raises an alert).
- **A package price change**: subscriptions keep their snapshot.
- **A wrong clock**: rows are applied and the owner is alerted.
- **Weeks offline**: the backlog drains under the rate limit.
- **Disk full**: the write fails cleanly, and sales stop with a message.
- **Arabic search**: أ/إ/آ → ا, ة → ه, ى → ي, Arabic-Indic digits → Latin
  digits.
- **An owner removed from the gym**: the desk is unaffected, and another
  owner can revoke it.
- **The gym has no active desk** (after a revoke): `status` from the
  revoked key fails, and the dashboard shows "No desk — set one up".

## 8. Phases

**Pilot (one gym)**

| Phase | Content | Waits for |
|---|---|---|
| W0 | Tauri shell, `VITE_SHELL`, shell-aware config and dist check, CSP and capabilities, a Windows CI job (an unsigned NSIS artifact) | — |
| W1a | Backend and sync: mirrors for the W1a–W3 tables, `gym_desks`, pairing, `desk_api` (pair, push, pull, snapshot, status), the chain, the ledger, held txs, `gym_alerts`, the jobs, pgTAP. Desk side: `DeskStore`, outbox, hashes, pusher/puller, snapshots, local copies, both restores. The UI is a bare debug screen. | — |
| W1b | Desk shell UI: navigation, PIN switch, sync/backup status, pairing, restore, the Backup page | boards 1, 2, 10 |
| W2 | Customers, packages, subscriptions, check-in, cards, desk settings | boards 3, 4, 5, 11 |
| W3 | Payments, debts, expenses, cash sessions, simple sales and purchases (Q7) | boards 6, 7, 8 |
| W4 | Web: Today, Alerts, held records, desk setup/revoke, `desk_reports` | board 9 |
| W5 | Import from the pilot's program, Go live | Q3, board 10 |
| W6 | Azm app: link the gym card, the member card (offline), local reminders. Desk: link codes, app requests in today's list. Server: links, check-in codes, requests. Dashboard: print/rotate the check-in QR | boards 12, 13 |
| W7 | Web Push for owner alerts | board 9 |
| — | Privacy policy and terms, the PDPL check, the Supabase plan, install at the gym | Q6 |

**W0 smoke test** (on `windows-latest`):

1. Build the desk bundle and the NSIS installer.
2. Run the exe with `--smoke`. In this mode no window opens; the app:
   - opens a SQLite DB in a temp folder
   - runs the same migrations the SQL plugin runs
   - writes one row to `desk_meta` and reads it back
   - exits 0 (any failure exits 1)

W1a extends it: write one sale tx and check the outbox holds its ops with
a valid chain.

**After the pilot**:

- stock counts and waste
- the Subscriptions and Stock reports
- signed license tokens
- Store MSIX
- FCM gym announcements (W8, its own PR with the decision record)
- the rotating door code, if abuse happens

**Every phase** ships with:

- tests:
  - Vitest
  - Playwright on the `sql.js` test build (with axe)
  - pgTAP
  - Deno tests for `desk_api`
  - the smoke test
- docs updated in the same PR:
  - `docs/features/desk.md`
  - `docs/decisions/gym_desk.md`
  - `docs/security.md`
  - `docs/release.md` (desk builds, versioning, running
    `schedule_maintenance` after a deploy)
  - `docs/design.md` (boards)

## 9. Tests (beyond the usual)

**Push**

- duplicate
- the same `tx_id` with a different payload → conflict
- a crash between apply and ack
- one op failing → nothing of its tx applied
- a tx over the batch limit
- a gap, a break, and a rollback with and without `local_restore`, each
  re-anchoring
- a rejected tx followed by later txs: no false gap
- a `blocked` dependency
- `resend` after a rule change
- a retired desk → held → accept / reject
- a held tx resent by the new desk → applied once
- a revoked key
- 402 and 429
- a hostile batch: another gym's ids, a negative or huge amount, a
  non-UUID, oversize JSON, an update to an insert-only table, a reference
  to another gym's customer, an update to an unknown row

**Concurrency**

- two pushes for one gym at the same time, while a pull reads: no row is
  skipped (pgTAP, two sessions)

**Restore**

- snapshot + pull = the original, compared row by row, including:
  - rows created offline before the snapshot and pushed after it
  - updates made after the snapshot
  - a snapshot's unsent outbox sent by both PCs
- an interrupted restore that resumes
- a restore across a backup-key rotation
- a local-copy restore while online catches up

**Hashes**

- JCS and hash vectors, the same in the desk build and in Deno

**Money** (property tests)

- debt = the formula for any mix (credit and cash sales, discounts,
  refunds, voids)
- cash expected = the formula

**Domain**

- the check-in decision table: every status, an already-in-today repeat,
  an override, several subscriptions
- the end date with freezes and extensions
- Arabic normalization
- the 50 ms scanner rule
- `desk_rules.ts` cases run on both sides

**PIN**

- lockout timing
- `staff_pins` never in any op

**Import**

- the pilot's file → expected counts
- re-import replaces rows
- corrupt, password-protected, empty and oversized files
- injection strings

**pgTAP**

- `anon`, trainee, a captain with and without `desk_reports`, the owner,
  and another gym's owner:
  - nobody reads the mirrors directly
  - the report RPCs return only what's allowed
  - nobody writes the mirrors
- Storage has no policies
- the pairing race and throttle
- the key states from the §6.2 table

**App check-in and card** (§6.14)

- pgTAP and RPC tests for `link_gym_card` and `checkin_request`:
  - not a trainee, another gym's code, a rotated code
  - wrong, expired or used link codes
  - throttling
  - a second request on the same day → `already_in`
  - a trainee reads only their own card, link and requests
- the desk records a pulled request with the request's time, and its result
  can differ from the hint
- a request plus a desk scan on the same day → one counted check-in
- Azm widget tests for the card offline and every check-in result
  (`screensUiTests`)
- an integration test (demo) for "link the card → check in with the QR"
- deep-link tests: the `azm-checkin:` text is not a link and opens nothing
  outside the scanner

**Notifications** (§6.15)

- local reminders are scheduled from the summary and replaced when the end
  date changes
- Web Push sends after commit, deletes on 410, and contains no customer
  name
- FCM: a token is saved only after permission, removed on sign-out and
  account deletion; `gym_announce` is owner-only and limited to 3 a day
- a security test fails if any Firebase package other than `firebase_core`
  / `firebase_messaging` is added, or if the config files are committed

**Security**

- the build markers
- the capabilities and CSP files
- Sentry scrubbing
- no `localStorage` session in the desk build
- `verify_jwt = false` only for `desk_api` (and the existing
  `review_sign_in`)

## 10. UI design gate (Claude Design)

No UI code for a phase until its boards are designed in Claude Design and
approved by the owner. They follow the existing Design System, adapted for
a desktop counter:

- keyboard-first, with visible shortcuts
- a minimum of 1366×768, dense lists
- check-in feedback readable from 2 m
- Arabic RTL first, light and dark

| Board | Screens | Phase |
|---|---|---|
| 1. Shell | window layout, navigation, staff PIN pad and lockout, sync/backup status, banners (offline, not synced, retired, clock wrong) | W1b |
| 2. Pairing and restore | enter code, set owner PIN, restore steps and progress, trial and license states | W1b |
| 3. Check-in (home) | scan field, result card for every status, debt badge, "already in", today's list, override with reason, owner PIN unlock | W2 |
| 4. Customer | search, profile (photo, barcode, subscriptions, payments, check-ins, debt), new customer with webcam, card print, anonymize | W2 |
| 5. Subscription | new / renew (package, start, coach, discount, payment), freeze, unfreeze, extend, void with reason | W2 |
| 6. Sales | product grid + scan, basket, payment or credit, receipt preview, void | W3 |
| 7. Expenses and purchases | expense, purchase, void | W3 |
| 8. Cash | open, close (counted vs expected, difference note), history | W3 |
| 9. Owner web | Today and Alerts (phone and desktop), held records, the "Money and reports" switch, set up / move / revoke the desk | W4 |
| 10. Backup and import | Backup page (layers, last times, rejected and blocked txs, send diagnostics, local restore), import wizard, Go live | W1b, W5 |
| 11. Desk settings | packages, products, desk staff and permissions, discount limit, receipt header, extra backup folder, time zone | W2 |
| 12. Azm: gym card | link with a code (type / scan), card with barcode + QR at full brightness, offline state, subscription summary, unlink, reminder settings | W6 |
| 13. Azm: self check-in | scan the gym QR, results (in / already in / ended / not linked / wrong code / no internet), desk result differs; on the desk, today's list with the "from the app" mark; in the dashboard, print and rotate the QR | W6 |

Every board shows empty, loading, error and offline states. The approved
links go in `docs/design.md`.

**Visual reference from the owner (2026-12-09)**: a light "glass"
dashboard (a hospital admin concept seen on TikTok). The boards take these
ideas from it:

- a floating dark rail for navigation (on the right in RTL)
- a large page title with one accent word
- a row of KPI cards (Today: money in, check-ins, active subscriptions,
  expiring this week)
- cards with a ring gauge (packages: active vs capacity; coaches: active
  trainees)
- people cards with a status pill (customer or coach: Active / Frozen /
  Expired / No sessions)
- a donut with a legend (subscriptions by status, "in the gym now")
- filter chips with counts
- a `Ctrl+K` search for customers from anywhere

Adjustments for a gym counter:

- **Contrast**: the reference's grey-on-lavender text fails the contrast
  check, so text uses the Design System's text levels.
- **No italics in Arabic** (Cairo has none): the accent word uses the brand
  colour instead.
- **Light glass**: blur is kept to a few large surfaces, because
  `backdrop-filter` is slow on old counter PCs. There is a "reduce effects"
  setting.
- **Density**: the check-in, customer list and sales screens stay dense
  and high-contrast. The airy card layout is for Today, Alerts, the owner's
  web pages and the staff and coach pages.

## 11. Official docs checked (2026-12-09)

- Tauri 2 core releases (runtime-wry 2.12.4, 2026-11-16). Pin the version
  in W0.
- `tauri-plugin-sql` 2.4.0.
- Tauri Windows code signing; Microsoft code signing options and MSIX
  signing (the Store signs; Artifact Signing is for individuals in the US
  and Canada only).
- The winapp CLI Tauri guide (MSIX, preview).
- PowerSync Tauri SDK (alpha).
- `mdb-reader` (Access 97–2019, Buffer).

**To check before W1a**:

- Supabase plan limits and Edge Function limits (body size, time)
- the Tauri 2 keyring plugin (which crate, and that it's maintained)
- the persisted-scope plugin
- a JCS library for TypeScript that runs in Deno and in the browser
- an Argon2id crate
- `sql.js`

## 12. Later (separate specs)

- WhatsApp Business API; several desks per gym; branches.

## 13. Open questions for the owner

- ~~Q1~~ **Decided 2026-12-09**:
  - local reminders for members
  - Web Push for the owner
  - FCM (push only) for announcements
- Q2. After the pilot: Microsoft Store (MSIX) or an OV certificate?
- Q3. A copy of the pilot's Access file, with personal data replaced.
- Q4. Prices for the license and for Cloud.
- Q5. Does the pilot gym have one PC at the counter?
- Q6. **Supabase plan**: the free tier pauses projects and has no backups.
  Money records need at least Pro with daily backups before the pilot.
  Do we upgrade?
- Q7. Are sales (water, creatine) needed in the pilot (W3)?
  **Decided 2026-12-13: yes.** Sales are in W3, split into W3a (cash shifts,
  expenses, debt payments, refunds) and W3b (products, cashier, purchases).

---

## Appendix A — column types (desk; the mirror adds gym_id, desk_id, server_seq, received_at)

The common columns, on every synced row, are `id text(uuid) pk`,
`created_at int`, `staff_id text`, `tx_id text`.

| Table | Columns (type, null?) |
|---|---|
| customers | name text(80), phone text(20)?, gender text(`m`/`f`)?, birth_year int?, photo_id text?, barcode text unique, notes text(500)?, azm_membership_id text?, source text, source_id text?, archived_at int?, anonymized_at int?, updated_at int |
| packages | name text(80), days int(1–3650), sessions int?, list_price int, max_freeze_days int default 30, private int(0/1), active int(0/1), updated_at int |
| products | name text(80), barcode text?, price int, cost int?, low_stock_level int?, active int(0/1), updated_at int |
| desk_staff | name text(80), role text(`owner`/`staff`), permissions text(json array), active int(0/1), updated_at int |
| settings | id = 'gym', time_zone text, discount_limit_pct int(0–100), cash_diff_alert int, receipt_header text(200), wa_templates text(json), updated_at int |
| subscriptions | customer_id, package_id, pkg_name text, pkg_days int, pkg_sessions int?, start_date text(date), list_price int, discount int, agreed_price int, discount_approved_by text?, coach_name text(80)?, source text, source_id text? |
| subscription_events | subscription_id, kind text, on_date text(date), days int?, reason text(200)? |
| payments | customer_id?, kind text, amount int, method text, subscription_id?, sale_id?, refund_of?, cash_session_id?, business_date text, source text |
| check_ins | customer_id, subscription_id?, at int, result text, override_reason text(200)?, cash_session_id?, business_date text, source text(`desk`/`app`)? (absent = `desk`), request_id? (set exactly when `source = app`) |
| check_in_voids | check_in_id, reason text(200) |
| sales | customer_id?, kind text, void_of?, on_credit int(0/1), cash_session_id?, business_date text |
| sale_lines | sale_id, product_id, qty int, unit_price int, discount int, agreed_price int |
| stock_moves | product_id, qty int, kind text, unit_cost int?, sale_id? |
| reminders | customer_id, list text(`expiring`/`expired`/`debt`), subscription_id?, channel text(`whatsapp`/`other`), business_date text(date) (append-only; N2a, [renewals_followup.md](renewals_followup.md) 6.2) |
| expenses | category text(40), amount int, kind text, void_of?, paid_from_drawer int(0/1), note text(500)?, cash_session_id?, business_date text |
| cash_session_events | session_id text, kind text, float int?, counted int?, expected int?, note text(500)? |
| staff_events | kind text, details text(json) |
| outbox (local) | seq int pk, tx_id, table text, action text, row text(json), prev_hash text, hash text, created_at int, sent_at int?, status text?, code text? |
| meta (local) | key text pk, value text (keys: desk_id, gym_id, pulled_through, next_barcode, local_restore, snapshot_seq, …) |
| staff_pins (local) | staff_id pk, hash text, failed int, locked_until int? |

## Appendix B — `desk_api` routes and errors

| Route | Body → success | Errors (HTTP, code) → what the desk does |
|---|---|---|
| `pair` | `{code, device_name, key_hash?}` → `{desk_id, desk_key?, keys:[{key_id,key}], gym:{id,name}, has_snapshot}` | 400 `bad_request`; 404 `code_unknown`; 410 `code_expired` / `code_used`; 429 `throttled` → show the message, let them retry; 409 `key_in_use` → make a new key, retry once (the reply has no `desk_key` when `key_hash` is sent) |
| `push` | §6.5 | 401 `desk_key_invalid` / `desk_revoked` → a "This PC is no longer the desk" screen; 402 `cloud_expired` → banner, keep the outbox; 413 `too_large` → split the batch; 429 `rate_limited` → back off per `Retry-After`; 5xx → back off |
| `pull` | §6.5 → `{rows:[{table,row}], through}` | 401; 403 `not_active` (retired) |
| `snapshot_put_url` | `{bytes}` → `{url, path}` | 401; 402; 403 |
| `snapshot_get_url` | `{}` → `{url, key_id, snapshot_pulled_through}` or 404 `none` | 401; 403 |
| `photo_put_url` / `photo_get_url` | `{photo_id}` → `{url}` | 401; 402; 403 |
| `status` | `{}` → `{desk_state, license, cloud_until, needs_full_upload, new_keys:[…], server_time, unseen_alerts}` | 401 |
| `link_code` | `{customer_id}` → `{code, expires_at}` | 401; 403 `not_active`; 404 `unknown_customer` (not yet synced); 429 |

Per-tx `rejected` codes:

- `bad_shape`
- `bad_type`
- `over_cap`
- `text_too_long`
- `unknown_ref`
- `cross_gym_ref`
- `unknown_row`
- `action_not_allowed`
- `rule_failed:<rule>` (from `desk_rules.ts`)

## Appendix C — alert kinds

| Kind | Raised by | Shows |
|---|---|---|
| `void` | a sale_void / expense_void / subscription `voided` op | staff, amount, reason |
| `refund` | a payment of kind refund | staff, amount |
| `check_in_void` | a check_in_voids op | staff, customer (owner only), reason |
| `override` | a check-in with result override | staff, reason |
| `discount_over_limit` | a subscription or sale line with a discount above the limit | staff, approver, amount |
| `extended` | a subscription_events `extended` op | staff, days |
| `owner_pin_used` | staff_events | what it unlocked |
| `pin_lockout` | staff_events | staff |
| `cash_difference` | a cash_session_events `closed` op with \|counted − expected\| > setting | staff, difference |
| `ops_gap` / `ops_break` / `ops_rollback` / `restore_from_local` | desk_chain_events | seq, expected |
| `desk_conflict` | R3 | tx |
| `late_ops` | R8 | count, link to held records |
| `clock_wrong` | R5 (once a day) | offset |
| `desk_silent` | cron (24 h with no push from the active desk) | last seen |
| `desk_paired` | pair | device name |
| `app_checkin_pending` | cron: requests pending more than 2 days | count |
| `app_checkin_far` | cron heuristic (§6.14), the owner can turn it off | member (owner only), count |

## W5 decisions (import and Go live)

- A generic Access mapper ships while Q3 (the pilot's exact schema) is open; the pilot's mapper becomes a second registry entry later.
- Re-import voids the replaced imported subscriptions with the reason `import_replaced`; the void alerts that follow are accepted.
- No desk analytics for import or Go live (no `import_finished` / `go_live` events).
- `import_index` (source id to bundle hash), `import_last` (counts and time) and `go_live_at` live in the local `meta` table; nothing about the import goes to the server except the normal rows.
- `mdb-reader@3.2.2` and `buffer@6.0.3` checked on 2026-12-14; loaded only on the desk, inside a Worker.


## W4a decisions (owner web Desk page, `desk_reports`)

- `desk_reports` stays outside the presets so choosing a preset never grants money access by accident.
- The pairing countdown counts from the moment the code arrives (not the server `expires_at`),
  so a wrong browser clock cannot show a dead code as live.
- Open: `gym_desk_status` has no last-snapshot time or pending-upload count; add them if the
  owner needs them (a later phase).

## W4b decisions (owner web Today and Alerts)

- Landing order: `members_view` -> Members, then `templates_exercises` -> Exercises, then
  `desk_reports` -> Today, else "no access yet". The owner still lands on Members; a captain with
  only `desk_reports` lands on Today.
- "Unseen" on the Alerts page is a client-side filter of the pages already loaded; "Needs a
  decision" counts the server's `unseen` plus one when held records are shown.
- Bulk held decisions are sequential (oldest first, one `desk_held_decide` per batch) and stop at
  the first failure, then both lists reload; the notice says how many batches were done.
- No unseen badge in the nav and no polling from the shell; that waits for Web Push (W7).
- The desk-side Today and Alerts (`reports` permission) are deferred to a later phase.

## W7 decisions (Web Push)

Docs checked on 2026-12-15: RFC 8291 (message encryption; read in full, the Appendix A example is a test),
RFC 8292 (VAPID; the JWT claims, the `Authorization: vapid t=..., k=...` form and the 24 h limit), RFC 8188
(the `aes128gcm` content coding and its 86-byte header), MDN `PushManager.subscribe` and `Notification.requestPermission`,
and Apple's "Sending web push notifications in web apps and browsers" (Web Push on iOS and iPadOS works only for a web app
added to the Home Screen, which needs a web app manifest; the permission must be asked from a user gesture).
Nothing was set up from memory: the code follows these pages, not an earlier version of them.

- Migration number is `0043` (`0041` and `0042` belong to changes still in review).
- `push_subscriptions` has `lang` (`en` / `ar`, the dashboard language at the time) so the notification text is in the owner's language
  without a lookup of the person. A subscription belongs to a **membership** (owner or captain with `desk_reports`); the sender asks
  "is this membership an active owner or `desk_reports` captain **now**" for every alert, so a captain who loses the permission, an ended
  membership or a deleted gym stops receiving at once, without a trigger.
- The database checks the endpoint: `https`, at most 1000 characters, host `fcm.googleapis.com`, `updates.push.services.mozilla.com`,
  `*.push.apple.com` or `*.notify.windows.com`, no userinfo, no port, no whitespace. The sender checks the same rule again right before
  every request (a bad row can never make the Edge Function call another host), with `redirect: 'manual'` and a 10 s timeout.
  `p256dh` is exactly 87 and `auth` exactly 22 base64url characters.
- A shared browser: a new subscription for an endpoint deletes the same endpoint of **another person**; at most 10 subscriptions per
  membership (the oldest are deleted).
- `gym_alerts.pushed_at` marks what was sent. The migration marks every existing alert as sent (no backlog is pushed). `push_claim`
  also marks alerts older than one day as sent without sending them (a push service is not a log). The claim is `for update skip locked`,
  so two runs never send the same alert. The ids are picked once, in a `with picked as materialized (...)` CTE (0071): inside
  `in (select ... limit n for update skip locked)` the planner may run the subquery again per row and claim more than the limit.
- Delivery is at most once. An alert is marked sent when it is claimed, before the request; a failed or timed-out request is counted
  and not retried (a phone that is off still gets the push service's own 24 h `TTL`). This is the safe side: a duplicate notification
  is worse than a missed one, because the alert itself stays in the Alerts page.
- What a notification shows: the gym's name (title) and the kind with an amount (money kinds), a number of days (`extended`) or a count
  (`late_ops`, `app_checkin_pending`, `app_checkin_far`). Never a customer, staff name, phone or reason; `push_claim` does not return
  them, so the Edge Function cannot send them. The money is in the dashboard's currency (EGP); the schema has no per-gym currency yet.
- At most 5 notifications per subscription per run (newest first) plus one "N more alerts" summary (its `tag` replaces the previous summary).
- Sending runs in the same request as `push` after a successful batch (`EdgeRuntime.waitUntil` when the runtime has it, otherwise the
  request waits at most 8 s); a failure never changes the desk's answer. The alerts the cron jobs make (`desk_silent`, `app_checkin_pending`,
  ...) are sent by `.github/workflows/desk-push.yml`, every 10 minutes, through the admin route `admin_push` (same token, no CORS).
- The VAPID private key is a P-256 JWK in the Supabase secret `VAPID_PRIVATE_KEY`; `VAPID_SUBJECT` (a contact `https:` or `mailto:`)
  is the repository variable of the same name, default `https://azmm.pages.dev`. Without the key, `drainPush` returns
  `not_configured` **without claiming**, so alerts wait for the day the key is set (those older than a day are then marked sent).
- The dashboard's public key is `VITE_VAPID_PUBLIC_KEY` (public by design). Empty hides the panel. The desk (Tauri) build never
  has a service worker, a manifest or the panel; `check_dist.mjs` checks both builds.
- The service worker has no fetch handler and no cache. A tap opens only `/g/<gym id>/alerts` of the same origin, else `/`.
- Only the dashboard's CSP changes: `worker-src 'none'` becomes `'self'` (the manifest was already `manifest-src 'self'`).
- On sign-out the dashboard unsubscribes this phone on the server and in the browser first, waiting at most 3 s.
- The pgTAP file is `push_subscriptions_rls.test.sql` (the repo's rule: a table's test file starts with the table name).
