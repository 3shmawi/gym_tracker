# Design: member requests — renew by transfer, freeze from the app (D1)

Status: **Approved** (2026-12-16, r2 after EGM review: design,
codebase-details, implementation-readiness). Owner: Mohamed. The owner asked
for both features on 2026-12-16 and accepted the recommended answers in §13.

Parents:

- `docs/designs/gym_desk.md` §6.14 (gym card links and app check-in
  requests);
- `docs/designs/gym_announcements.md` (member push, W8b).

## 1. Problem

Members of a gym that uses Azm Desk can see their gym card in the app, but
anything that changes their subscription still needs a trip to the counter:

- **Renewing** means coming in with cash. Many members in Egypt would rather
  pay by InstaPay or Vodafone Cash, and many owners already take that, but
  through WhatsApp messages that nobody records.
- **Freezing** for travel or illness means calling the gym or coming in.

## 2. Goals

- **Renew by transfer.** The owner publishes how to pay: an InstaPay handle or
  link, a wallet number, and a short instruction. A member with a linked card
  then:
  - picks a package;
  - pays outside Azm;
  - ticks "I paid";
  - enters the payer name or number and the transfer reference.
- **Freeze request.** A member with a running subscription asks to freeze it
  from the day it is applied, with an optional short reason.
- **Notification.** The owner (Web Push) and the desk (Today tile) are told
  of each new request.
- **Decision.** The owner (web) or desk staff with the new permission
  `requests` chooses **accept**, **decline** (with a reason the member sees)
  or **checking** (a note; the request keeps waiting). WhatsApp and call
  buttons reach the member from the request.
- **Effect of accepting.** A renewal becomes a normal desk subscription with a
  transfer or wallet payment. A freeze becomes a normal desk freeze.
- **The member's view.** The member sees each request's state in the app and
  gets a push (W8b, when on) when it is decided, applied or fails.

## 3. Non-goals

- Payment gateways, card payments, refunds through Azm, or checking a transfer
  automatically. The owner checks their own bank or wallet app.
- Screenshots or other uploads (deferred).
- Email (deferred). Push and in-app status only.
- Members without a linked card.
- A freeze that starts on a future date, or a fixed length. App freezes work
  like counter freezes: open-ended until the member is unfrozen at the
  counter. The package's `max_freeze_days` still applies.
- Unfreezing from the app.
- Discounts from the app.
- Captain (`desk_reports`) access to requests in v1.

## 4. What exists (checked 2026-12-16)

**Desk sync**

- A desk tx is a list of `{table, action, row}` ops. Each table must be in
  `TABLES` (`_shared/desk/rules.ts`), in `private.desk_tables()` and have a
  `public.desk_<table>` mirror. The server applies a batch in SQL
  (`desk_apply_batch` → `private.desk_try_apply` → `private.desk_apply_tx`,
  0035/0039). A refused tx becomes `rejected` in the outbox, counts as a sync
  fault and blocks later txs on its rows.
- Server-owned tables (`checkin_requests`) are pulled through a hand-written
  `union all` branch in `public.desk_pull` (0039:836–848) with an explicit
  column list, UTC-ms times, and `(status='pending' or $2>0)`. The
  `private.card_server_seq()` trigger bumps `server_seq`. The desk keeps
  only the columns in `SERVER_OWNED` (`store.ts:67–70`).
- `DeskStore.write(ops, {handled})` marks a pulled `checkin_requests` row
  handled in the same SQLite transaction (`store.ts:215–222`).
  `recordPendingRequests` (`appCheckin.ts`) is the single `afterPull` hook in
  `desk/main.tsx:57`, acting as the owner's staff row.
- `desk_api` also has online routes for the desk (`link_code`, `status`,
  `update`), authenticated with the desk key.

**Desk operations**

- `sellSubscription` (`subscriptions.ts:59`) stamps the open shift
  (`stampOf`), hard-codes `source: 'desk'`, `source_id: null`, and needs
  `subscribe`. `subscriptions.source`/`source_id` (text 20/64) exist on both
  sides.
- `shiftReport` (`cash.ts:157–171`) lists non-cash payments that carry the
  shift's `cash_session_id` on the shift's "non-cash" line.
- `freeze` (`subscriptions.ts:179`) freezes from today, writes `days: null`,
  refuses a subscription that isn't `active`, and skips the
  `max_freeze_days` check only for the owner role or `ownerApproved`.
- `checkin.ts:67–125` splits a shared builder from the request variant
  (`checkInFromRequest`).

**App and server**

- `my_gym_card` / `private.desk_card_summary` return `{package, end_date,
  sessions_left, status}`: no subscription or package id.
- `private.card_person()`, the per-user `pg_advisory_xact_lock` and the
  `gym_card_attempts` throttle (0039:358, 518), `private.desk_zone(gym)`,
  `private.desk_alert(...)` (0035:693), and `private.desk_silent_check()`
  (hourly, chains `desk_app_checkin_check`).
- `gym_alerts.kind` has a CHECK list (0035:114–120). `_shared/push_text.ts`
  has a kind list and EN/AR texts.
- Member push (W8b): `push_tokens` with `lang`, `notify_members` and its
  announcement-only drain (`announce_claim`).

**Permissions**

- Desk permissions are free text in `desk_staff.permissions`
  (`staff.ts:14` `PERMISSIONS`). The server has no list of them.
  `desk_reports` is a web captain permission, not a desk one.
- The owner-PIN unlock (`StaffSession.ownerApprove`) is shared by Follow-up
  and Reports.

## 5. Decision summary

| # | Decision |
|---|---|
| R1 | **One server table `member_requests`** holds both kinds (`renew`, `freeze`). It is server-owned and pulled by the desk, like `checkin_requests`. Members create and cancel requests only through definer RPCs. |
| R2 | **Pay options**: a new owner-only server table `gym_pay_options(gym_id pk, instapay text null, wallet text null, note text null, renew_enabled bool default false, freeze_enabled bool default false, updated_at)`.<ul><li>`instapay`: ≤ 80 characters, either a handle `[A-Za-z0-9._@-]{3,80}` or a link starting `https://ipn.eg/` (only those links are clickable).</li><li>`wallet`: `01` followed by 9 digits.</li><li>`note`: ≤ 200 characters of plain text.</li><li>Renewal is offered only when `renew_enabled` and at least one of `instapay`/`wallet` is set. Freeze is offered when `freeze_enabled`.</li></ul>Edited on the owner web (Desk page → "Pay by transfer" card). |
| R3 | **A renewal request** stores `package_id`, `package_name`, `price` (integer piastres, the server's `desk_packages` row at creation; the package must be `active=1` and not `private`), `method` (`instapay` → desk method `transfer`, `wallet` → `wallet`), `payer` (1–60 characters), `reference` (0–40, `[A-Za-z0-9-]`). The app sends only `package_id`, `method`, `payer` and `reference`; the server fills the rest. There is no stored start date: the desk picks it when it applies (R7). |
| R4 | **A freeze request** stores `subscription_id` (resolved on the server from the card's current subscription, by a helper built from `desk_card_summary` that also returns the id; it must be `active`) and `reason` (0–200). The freeze starts the day the desk applies it. |
| R5 | **States and transitions.**<ul><li>`pending` → `checking` (note; can repeat to change the note), `accepted`, `declined`, `cancelled` (member), `expired` (14 days after `created_at`, only from `pending`).</li><li>`checking` → `checking`, `accepted`, `declined`, `cancelled` (member). It never expires; after 7 days it raises an owner alert.</li><li>`accepted` → `done` (the desk applied it), `failed` (the desk couldn't apply it), `closed` (the owner resolves it by hand, with a note).</li><li>`failed` → `closed`.</li><li>`done`, `declined`, `cancelled`, `expired`, `closed` are final.</li></ul>Only accept and decline are decisions for "first wins"; a later accept or decline gets `already_decided`. Open = `pending`, `checking`, `accepted`. |
| R6 | **Who decides, always online.**<ul><li>The owner on the web (Requests page) calls `member_request_decide`.</li><li>On the desk, staff with `requests` (or anyone after the owner PIN) decide through a new **online** `desk_api` route `request_decide` (desk key; the body names `staff_id`). Accepting a renewal also needs `subscribe`. The desk checks the permissions, as it does for every desk action.</li><li>Both paths call one SQL function under `private.lock_gym`, which returns `{ok:true}` or `{ok:false, error:'already_decided'}`. Nothing goes through the outbox, so a lost race is a message ("Already decided by the owner"), not a sync fault.</li><li>Offline, the desk's decision buttons are disabled with "Needs internet". The owner checks the transfer online anyway.</li><li>`decided_by` stores `owner` or `desk:<staff_id>`.</li></ul> |
| R7 | **Applying an accepted request** is the desk's job. The `afterPull` hook runs `recordPendingRequests` and then `recordAcceptedRequests`, both never throwing. For each pulled row with status `accepted` and no local `handled_at`:<ul><li>**Guard**: if a local subscription with `source='app'` and `source_id = request id` exists, or a local freeze event with that `request_id`, mark it handled and stop.</li><li>**Renewal**: a new `sellSubscriptionFromRequest` (a shared builder plus the request variant, like `checkInFromRequest`): actor = the owner's staff row; `source='app'`, `source_id=request id`; `start_date = defaultStartDate(today)` at apply time; payment method from R3; amount = the stored price; the payment carries the open shift's `cash_session_id` if a shift is open (so it shows on the shift's non-cash line, as a counter transfer does), otherwise null; `business_date` is the apply day.</li><li>**Price**: if today's list price is higher than the stored price, apply at the stored price with `discount = list − stored` and `discount_approved_by` = the owner row (the owner accepted that amount). If it is lower, or the package is gone or inactive, fail.</li><li>**Renewed meanwhile**: if the customer got a subscription sold after the request's `created_at`, fail with `renewed_meanwhile`.</li><li>**Freeze**: check that the subscription is `active` and `frozenDaysUsed < max_freeze_days` first (no owner override), then call `freeze` with `requestId` set on the event.</li><li>The new rows and the local handled mark are written in **one** `store.write` (the `handled` option takes the table name).</li></ul>On failure the desk calls the online route `request_failed(id, fail_code)` (retried after each pull until it succeeds) and marks the row handled locally. `fail_code` ∈ `price_changed`, `package_unavailable`, `renewed_meanwhile`, `not_active`, `freeze_limit`, `customer_gone`. |
| R8 | **Marking done.** `private.desk_apply_tx` gets a step: a `subscriptions` insert with `source='app'`, or a `subscription_events` freeze with `request_id`, sets the request `done` when it is `accepted` for the same gym, customer and kind. Otherwise it is a no-op with a warning; it never raises, so it never blocks the outbox. A server unique partial index on `desk_subscriptions(gym_id, source_id) where source='app'` and on `desk_subscription_events(gym_id, request_id)` is the last guard; its violation maps to a new SQLSTATE `DK002` → `rule_failed:request_applied`. |
| R9 | **Limits.** At most 1 open request per kind per membership, and 5 a day. Counted under the per-user advisory lock and `private.lock_gym`. Errors are `{ok:false, error}` with: `not_enabled`, `no_card`, `limit_open`, `limit_daily`, `package_unavailable`, `bad_method`, `bad_payer`, `bad_reference`, `bad_reason`, `not_active`, `not_found`, `not_open`, `already_decided`, `bad_text`. |
| R10 | **Notifications.**<ul><li>New request: one `gym_alerts` row of kind `member_request` per request (via `private.desk_alert`), with `amount` = price for a renewal, null for a freeze, and `refs = {request_id, kind}`; no name. The kind check is re-created with all kinds. `push_text.ts` gets EN/AR texts. Web Push reaches the **owner** only for this kind.</li><li>A `checking` request older than 7 days, or an `accepted` one not applied after 24 hours, raises one more alert (`refs.stuck = true`), from `private.desk_silent_check()`.</li><li>The desk shows a "Requests" tile with the open count.</li><li>Member push: `member_requests.notify_pending bool`, set on accept, decline, done and failed. A service-role `member_request_claim(limit)` (`for update skip locked`, like `announce_claim`) feeds the `notify_members` drain. Text by `push_tokens.lang`: "Renewal accepted" / "اتقبل طلب التجديد", "Renewal applied", "Request declined", "We couldn't apply your request: the gym will contact you". Data `{type:'member_request', id, gym_id}`; the lock screen hides the text (W8b). It goes to every token of that person.</li></ul> |
| R11 | **Contact.** The request view shows the member's name, the phone as the desk knows it (`desk_customers.phone`), and the `payer` they typed. Desk: WhatsApp (`open_whatsapp`) with a short template and `tel:`. Web: `wa.me` and `tel:`. The decline reason and the checking note (≤ 200 each) are visible to the member. |
| R12 | **Money and reports.** An applied renewal is a normal subscription sale with a non-cash payment on the apply day. Money in by method, Today and the follow-up lists pick it up with no change. The drawer cash count is unchanged (non-cash). |
| R13 | **Privacy.**<ul><li>`payer` and `reference` are personal and financial data.</li><li>The server nulls them 90 days after the request closes (`private.desk_purge()`, re-created from its newest body). The update bumps `server_seq`, so the desk's copy is nulled at the next pull.</li><li>The server deletes rows a year after closing; the desk deletes its local copies of rows closed more than a year ago in the same `afterPull` pass.</li><li>Desk backups keep them for the backup retention (`docs/designs/gym_desk.md`).</li><li>Privacy policy (EN + AR) and the Play data-safety answers ("Financial info: other", optional) are updated.</li><li>No payer or reference in analytics, logs or alerts.</li></ul> |
| R14 | **Switches.** PostHog flag `gym_requests` gates the two app buttons. `renew_enabled`/`freeze_enabled` gate each gym; the server refuses with `not_enabled`. |
| R15 | **Reused reference.** `member_requests_list` returns `reference_seen_on` (the date of another request in the same gym with the same non-empty reference in the last 12 months). The panel shows "Reference already used on <date>". |

## 6. Design

Migration numbers are the next free ones at merge. Planned after D2: server
`0048_member_requests.sql`, desk `0010_member_requests.sql`. D1a needs W8b
(`push_tokens`, 0045) merged.

### 6.1 Server

**Tables**

1. `gym_pay_options` (R2).
2. `member_requests`:
   - `id uuid pk`, `gym_id`, `customer_id` (FK to `desk_customers`, on delete
     cascade), `membership_id`, `person_id`
   - `kind in ('renew','freeze')`, `status` (R5)
   - `created_at`, `updated_at`, `closed_at`, `server_seq` (trigger
     `private.card_server_seq()`)
   - renewal: `package_id`, `package_name`, `price bigint`,
     `method in ('transfer','wallet')`, `payer`, `reference`
   - freeze: `subscription_id`, `reason`
   - decision: `decided_by`, `decided_at`, `decline_reason`, `checking_note`,
     `fail_code`, `close_note`, `done_at`, `notify_pending bool default false`
   - checks per kind and per field (R2–R4)
3. Indexes: `(gym_id, server_seq)`, `(membership_id, created_at)`,
   `(gym_id, status)` where open, `(gym_id, reference)` where not null.
4. `request_id text null` on `desk_subscription_events`; the two unique
   partial indexes (R8).

RLS is on with no policies; access is only through these functions.

**Functions**

| Function | Who | Notes |
|---|---|---|
| `my_gym_pay_options(gym)` | linked trainee (`card_person`) | `{renew_enabled, freeze_enabled, instapay, wallet, note, packages:[{id,name,price,days,sessions}]}` (active, not private) |
| `gym_pay_options_get/set(gym, …)` | owner (`i_own`, `is_permanent`) | R2 checks |
| `member_request_create(gym, kind, payload jsonb)` | linked trainee | payload keys: renew `{package_id, method, payer, reference}`; freeze `{reason}`. R3, R4, R9; inserts the alert; `{ok, id}` |
| `member_request_cancel(id)` | the requester | from `pending` or `checking` |
| `my_member_requests(gym)` | the requester | last 20: kind, status, package name, price, dates, decline reason, checking note, fail code |
| `member_requests_list(gym, filter, before)` | owner | pages of 20, with name, phone, payer, reference, `reference_seen_on`, decided_by |
| `member_requests_open_count(gym)` | owner | the nav badge |
| `member_request_decide(id, decision, text)` | owner | `accept`, `decline`, `checking`; R5 |
| `member_request_close(id, note)` | owner | from `accepted` or `failed` |
| `private.request_decide(gym, id, decision, text, by)` | shared | the one transition function |
| `desk_request_decide(desk, staff, id, decision, text)`, `desk_request_failed(desk, id, code)` | service role (`desk_api`) | the desk routes |
| `member_request_claim(limit)` | service role | the member push queue |
| `desk_pull` (re-created) | desk | `member_requests` branch: open rows from cursor 0, every changed row after; explicit columns; UTC ms |
| `desk_apply_tx` / `desk_try_apply` (re-created) | inside the batch | R8 and `DK002` |
| `desk_silent_check` (re-created) | hourly | expiry and the stuck alerts |
| `desk_purge` (re-created) | daily | R13 |

**pgTAP**: `member_requests.test.sql`, `gym_pay_options.test.sql` and the
`_rls` files. They cover:

- personas: owner, captain (no access), linked and unlinked trainee, another
  gym's member;
- the limits and every error code;
- hostile text in payer, reference, reason and the owner texts;
- every R5 transition and `already_decided` (owner against desk);
- `done` from a matching tx, a no-op from a mismatched one, `DK002` on a
  second apply;
- the pull branch (cursor 0 and later);
- expiry, the stuck alerts, the purge and its `server_seq` bump;
- `reference_seen_on`.

**Edge Functions**

- `desk_api`: routes `request_decide` and `request_failed` (+ Deno tests).
- `notify_members`: drain `member_request_claim` after announcements
  (+ Deno tests for texts and payload).
- `push_text.ts`: the `member_request` kind.

### 6.2 Desk

- **SQLite `0010_member_requests.sql`**: the local `member_requests` table
  (pulled columns, `handled_at`, `outcome`), and `request_id TEXT` (no CHECK)
  on `subscription_events`. A new local table made in the same migration is
  exempt from the lint; added nullable columns are allowed.
- **`rules.ts`**: `request_id: id(NULL)` on `subscription_events`; `source`
  may be `'app'` with `source_id` set on subscriptions.
- **`store.ts`**: `member_requests` in `SERVER_OWNED`; `handled` names its
  table.
- **`desksync/requests.ts`**: `recordAcceptedRequests` (R7), `decide` and
  `reportFailed` (online calls), `openRequests`, local purge (R13).
- **`subscriptions.ts`**: `sellSubscriptionFromRequest`; `freeze` takes an
  optional `requestId`.
- **`main.tsx`**: the `afterPull` hook runs both passes.
- **UI**: a Today "Requests" tile; a Requests page behind `requests` or the
  owner PIN, with the list, a panel (Accept, Decline + reason, Checking +
  note, WhatsApp, Call), the apply state, and "Needs internet" when offline.
  It follows the Follow-up page and the Customer panel boards.
- **Permission** `requests` (off by default) in `PERMISSIONS` and its texts.
- **Tests**: Vitest (apply, guard, price rules, renewed meanwhile, freeze
  limit, one-transaction write, local purge) and Playwright with axe.

### 6.3 Owner web

- **Route** `/g/:gymId/requests`, named `requests`, owner only. The nav item
  sits after Alerts with the open count.
- The list, the same panel as the desk, `wa.me` and `tel:`, and Close for
  accepted/failed requests.
- **Desk page → "Pay by transfer" card**: the R2 fields, the two switches,
  and a preview of what members see.
- Tests: Vitest and Playwright with axe.

### 6.4 App (D1b)

- **Gym card page (`/profile/card`)**, behind `gym_requests` and the gym's
  switches:
  - **"Renew by transfer"**: packages and prices → the pay details with copy
    buttons and the InstaPay link → "I paid" → payer and reference →
    confirm.
  - **"Ask to freeze"**: an optional reason, and a note that the freeze
    starts when the gym applies it.
- **"My requests"** (route `/profile/card/requests`, named
  `gym_card_requests`): state, decline reason, checking note, "waiting for
  the gym's desk" for accepted, and Cancel. A tap on the push opens it.
- Layered feature `lib/features/gym_requests/`; no hard-coded strings; unit,
  widget (`screensUiTests`) and integration (demo) tests.
- Hostile-input tests for payer and reference. `tel:`/`wa.me` are never built
  from member input. Only `https://ipn.eg/` links open, in the external
  browser.

### 6.5 Analytics

No amounts and no names: `member_request_created {kind}`,
`member_request_cancelled {kind}`, `member_requests_viewed`.

## 7. Security & privacy

| Data | Personal? | Where it can end up | Control |
|---|---|---|---|
| payer, reference | yes, financial | DB, owner web, desk screens and SQLite, desk backups | definer RPCs, owner or desk `requests`; nulled 90 days after closing on both sides; never in alerts, logs or analytics |
| Pay options | the owner's business data (a wallet number may be personal) | DB, members' phones | shown only to linked members of that gym |
| Decline, checking and close texts | written by staff | the member's app (not the close note) | ≤ 200 characters, plain text |
| Money | business | desk records | the desk's normal sale rules; price rule R7 |

**Abuse cases**

- **A fake "I paid"**: nothing happens until a person accepts.
- **A reused reference**: flagged (R15).
- **Spam**: R9.
- **Someone else's card**: needs a link code from the desk.
- **Staff accepting a fake transfer**: `decided_by` names them; renewals need
  `subscribe` too.
- **Price changed**: R7.
- **Double apply**: the local guard and one-transaction write, then the
  server index (R8).

## 8. Tests

Per section in §6, plus `test/security/` cases: the new app route and deep
link, only `ipn.eg` links open, and the payer and reference never reach a
log call (a static grep test).

## 9. Docs

`docs/features/member_requests.md` (new), `desk.md`, `deep_links.md`,
`security.md`, `release.md` (the owner sets the pay options),
`website/privacy.html` (EN + AR), `store/play_app_content.json`,
`docs/design.md`.

## 10. Phases

| Phase | Content |
|---|---|
| D1a | Server (migration, pgTAP, `desk_api` routes, `notify_members` drain), desk, owner web |
| D1b | App (renew, freeze, my requests, push tap) and privacy and store texts |

Merging D1a alone is safe: no member can create a request until D1b.

## 11. Deferred

A screenshot of the transfer; email; unfreezing from the app; a future or
fixed-length freeze; automatic transfer checks; partial payments; captain
access.

## 12. Official docs to check before building

- InstaPay payment links (`ipn.eg`) format, and real InstaPay / Vodafone
  Cash reference formats against `[A-Za-z0-9-]`.
- Android 11+ package visibility for `tel:` and `https` intents.
- Play data-safety categories ("Financial info").
- Apple App Review 3.1.1 / 3.1.3(e): paying a physical gym for a physical
  service outside the app is allowed. Confirm the current wording.

## 13. Owner questions (answered with the recommendation, 2026-12-16)

- **Q1. Who decides?** The owner, plus desk staff with `requests`.
- **Q2. A screenshot?** Not in v1.
- **Q3. Email?** Not in v1 (push only).
- **Q4. Discounts from the app?** No; the list price at request time.
- **Q5. A freeze start up to 14 days ahead?** Changed in r2: the freeze
  starts when the desk applies it (the review showed a future start loses
  days when the desk is off and needs new freeze rules).

## 14. Review log

r2 (2026-12-16) resolved the EGM review:

- There are no desk "tx kinds": decisions moved to online `desk_api` routes,
  so a lost race is a message, not a rejected tx.
- The double apply is guarded locally in one transaction; the server only
  marks `done` and never raises on a mismatch.
- A full state machine with `failed` and `closed`.
- The price is fixed at request time; the start date is picked at apply time;
  `renewed_meanwhile`.
- The freeze starts on apply and keeps the package limit.
- Owner-only on the web; the decider is recorded.
- The pull sends closed rows; the purge reaches the desk.
- The member push queue and texts are defined.
- The app sends ids only; the server resolves the subscription and price.
