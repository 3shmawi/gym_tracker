# Design: N2 — renewals follow-up with WhatsApp

Status: **Draft r2** (2026-12-14). Owner: Mohamed. The owner accepts the
recommended answers in §14.

- **r1** first draft.
- **r2** resolves the EGM review (`renewals_review.md`, one reviewer, all
  lenses): the list rules are fixed (B3), web marks are deferred until W6a
  (B1, B2, M8), WhatsApp opens through a small Rust command instead of a
  plugin (M9), the link has an encoded-length cap (M7), "owes money" follows
  the server rule (M1), and rules are split by where they run (M2).

Builds on `docs/designs/gym_desk.md` (called "the desk spec" below): §6.3
derived values, §6.8 "Subscriptions (after the pilot)", §6.13 privacy, §10
the UI gate, Appendix A, and the W4a/W4b decisions. Migrations 0035 and 0036.
It shares one index migration with N3 (`docs/designs/money_reports.md`).

## 1. Problem

The pilot gym sends WhatsApp reminders by hand today (desk spec §1). The
desk already knows who is about to end, who ended and who owes money, but:

- Nobody gets a list to work through. The Members tabs "Ending soon",
  "Ended" and "Owes money" show people, not a to-do list.
- Nothing records that someone was contacted, so two people message the
  same member, or nobody does.
- The owner's Today tile says "14 ending this week" (board OwnerToday: "بتخلص
  الأسبوع ده 14 · اتبعتلهم تذكير") but no number says how many were contacted.
- `settings.wa_templates` exists (Appendix A, `settings.ts`) but nothing
  uses it and there is no editor.

## 2. Goals

- G1. Three lists:
  - **Ending soon**: the current subscription ends in the next **7 days =
    today through today + 6**, and the member has not renewed.
  - **Ended, not renewed**: ended in the last 30 days, nothing newer.
  - **Owes money**: debt > 0, by the same rule as `report_today.debts`.
- G2. Each row: name, package, end date (or debt), last visit, and a
  **WhatsApp** button that opens `https://wa.me/<number>?text=<message>`
  filled from the gym's template.
- G3. **Contacted** marks on the desk: who and when. The desk list and the
  desk Today tile show them ("9 of 14 contacted").
- G4. The owner sees the same lists on the web, read only, and exports CSV.
  Captains with `desk_reports` see the counts only.
- G5. Free. No WhatsApp API, nothing sent by our servers, nothing paid.

## 3. Non-goals

- WhatsApp Business API, bulk or automatic sending, delivery or read status
  (desk spec §3 and §12).
- SMS or email reminders.
- Member-side reminders (local notifications in Azm, desk spec §6.15).
- Names or phones for captains (§7).
- A CSV export on the desk.
- Editing templates on the web. The desk is the only writer of `settings`
  (desk spec D2).
- Marks made on the web, and the web Today "contacted" number: deferred
  (§11).

## 4. What exists today (checked 2026-12-14)

- **Desk lists**: `desksync/customers.ts` `listCustomers` has the tabs
  `expiring`, `expired` and `debt`. "Expiring" is the subscription a
  check-in would use (`pickForCheckIn`) with `daysLeft <= 7`: that is **8
  days**, and it still counts a member who already bought the next
  subscription. The debt tab leaves archived customers out.
- **Desk debt**: `queries.ts` `loadCustomerData` takes payments by
  `payments.customer_id` and drops payments with no customer id.
- **Server debt**: `report_today.debts` (0036) gives a payment to the
  customer of the subscription or credit sale it pays, whatever
  `payments.customer_id` says, over all customers. The two can differ.
- **Server "expiring"**: `report_today.expiring_week` uses the customer's
  **latest** non-voided subscription (by start date) with end in
  `[today, today + 6]`.
- **Settings**: `wa_templates` is a JSON object, up to 20 keys, each up to
  1000 characters (`cleanTemplates`). The server only checks it is an object.
- **Phones**: `cleanPhone` keeps `+` and 6–19 digits. Nothing converts them
  to international form.
- **Desk permissions** (`staff.ts`): `sell`, `subscribe`,
  `check_in_override`, `void`, `discount_over_limit`, `expenses`, `cash`,
  `stock`, `reports`. The server does not check the values.
- **Tauri**: the capability is `core:default` only, and
  `test/security/desk_test.dart` enforces it and bans the shell plugin. The
  desk cannot open an external URL yet. Custom commands live in
  `src-tauri/src/*.rs` and are registered in `lib.rs`.
- **Pull**: `DeskStore.applyPulled` skips tables that are not in
  `rules.ts` `TABLES`, and the cursor still moves past them.
- **Analytics**: the dashboard has none (`docs/features/desk.md`), and the
  desk's PostHog (desk spec §6.13) is not wired yet.
- **Indexes**: the mirrors have only `(gym_id, server_seq)` and their
  primary keys.

## 5. Decision summary

| # | Decision |
|---|---|
| F1 | One definition of the three lists, in one pure module `desksync/followup.ts` and one set-based SQL function `private.desk_followup`. A shared JSON fixture runs on both. |
| F2 | The desk reads its **local SQLite**. The web calls a new definer RPC over the **mirrors**. |
| F3 | "Contacted" is a new **append-only desk table `reminders`**, synced as normal ops (Appendix A), mirror `desk_reminders`. Web marks are **deferred** until W6a builds server-owned pulled tables (§11). |
| F4 | Pressing **WhatsApp marks the row contacted** (channel `whatsapp`). "Mark contacted" covers a call or a word at the counter (channel `other`). Marks are never edited or deleted. |
| F5 | **Captains never see names or phones.** With `desk_reports` they see counts only. Rows, WhatsApp and CSV on the web are owner only. |
| F6 | On the desk, a new permission **`remind`** opens the lists. The owner PIN unlocks it on the spot. Off by default. |
| F7 | WhatsApp opens through a custom Rust command **`open_whatsapp(digits, text)`** that builds and opens only `https://wa.me/<digits>?text=<encoded>`. No plugin; the capability stays `core:default`. |
| F8 | The **encoded** `text` is at most **1,800 characters**. A longer message is cut by one rule (§6.6). |
| F9 | Templates: three keys (`expiring`, `expired`, `debt`), placeholders `{name}` `{package}` `{end_date}` `{amount}`, one pass, plain text. Caps are checked on the desk only. |
| F10 | "Owes money" uses the **server's** attribution rule. The desk's `loadCustomerData` is changed to match, with a shared fixture. |
| F11 | `report_today` is **not changed** in N2. Its `expiring_week` can differ from the list in rare cases (§6.1); the alignment is deferred (§11). |
| F12 | Rules are split by where they run: `rules.ts` (both sides) checks shapes only; the desk store checks the cap and ownership; the server relies on the composite FKs. |

## 6. Design

### 6.1 The lists (one definition)

All dates are the gym's business date (`businessDate` on the desk,
`private.desk_zone` on the server). A "live" subscription is a non-voided
one. Statuses are the desk spec §6.3 ones.

**Covered**: a live subscription is *covering* when its status is
`active`, `frozen` or `not_started`. A frozen subscription counts like an
active one: the member is covered and is not "ending". `no_sessions` and
`expired` never cover.

**Ending soon** (`expiring`)

1. The customer is not archived and not anonymized.
2. `current` = `pickForCheckIn` of their live subscriptions (the `active`
   one ending first). No `current` → not in this list. A customer whose
   only cover is frozen is not in this list.
3. `current.endDate` is in `[today, today + 6]`.
4. **Renewed** = another live subscription that is `not_started`, or
   `frozen`, or `active` with `endDate > current.endDate`. A renewed
   customer is not in the list. A `no_sessions` pack is never a renewal,
   whatever its dates.
5. Sorted by end date, then name.

**Ended, not renewed** (`expired`)

1. Not archived, not anonymized.
2. No live subscription is covering.
3. `ended` = the latest end among their live subscriptions, where the end
   of an `expired` one is its `endDate`, and the end of a `no_sessions` one
   is the business date of its last counted check-in. This takes the real
   last day of cover, not the latest start.
4. `ended` is in `[today − 30, today − 1]`.
5. Sorted by `ended`, newest first.

A member who uses their last session today is in no list until tomorrow.
That is accepted.

**Owes money** (`debt`), the server rule (0036 `report_today.debts`):

1. A customer's debt = Σ `agreed_price` of their live subscriptions + Σ line
   totals of their non-voided credit sales − Σ payments + Σ refunds that are
   **allocated to those subscriptions and credit sales**. A payment belongs
   to the customer of the subscription or sale it pays, not to
   `payments.customer_id`. Payments with neither are not counted.
2. Debt > 0. All customers, archived and anonymized included, so the count
   equals `report_today.debts.customers`. Archived rows say "Archived";
   anonymized rows say "Deleted member" with no phone and no button.
3. Sorted by debt, largest first.

**The desk follows the same rule**: `loadCustomerData` gives each payment to
the owner of its `subscription_id` or `sale_id` (it already has the owner
map) and stops reading `payments.customer_id` for debt. The member page,
the Members "Owes money" tab and the follow-up list all change with it. The
Members tab keeps hiding archived customers (a filter on the list, not on
the amount).

A customer can be in "Owes money" and in one of the other two lists.

**Where the definition is used**

- N2a: the desk Follow-up page, the desk Members tab "Ending soon" (now 7
  days and renewals excluded) and the desk Today "ending this week" tile.
- N2b: the web Follow-up page.
- Not in N2: `report_today.expiring_week` keeps the 0036 rule (latest by
  start date). The two differ only when subscriptions overlap or a used-up
  pack started after the current one. The web Today tile links to the
  Follow-up page, whose number is the shared one.

### 6.2 Contacted marks (desk)

**Desk table `reminders`** (append-only, synced; Appendix A style):

| Table | Columns (type, null?) |
|---|---|
| reminders | customer_id, list text(`expiring`/`expired`/`debt`), subscription_id?, channel text(`whatsapp`/`other`), business_date text(date) |

Plus the common columns (`id`, `created_at`, `staff_id`, `tx_id`). The
mirror is `desk_reminders` (+ `gym_id`, `desk_id`, `server_seq`,
`received_at`), with composite FKs to `desk_customers` and
`desk_subscriptions`, in `private.desk_tables()` with `ord` 4.

**Rules, by where they run** (F12):

| Check | `rules.ts` (desk + Edge Function) | Desk store (`reminders.ts`) | Server SQL |
|---|---|---|---|
| `list`, `channel` in their closed sets; `business_date` a date | yes | — | — |
| `subscription_id` set for `expiring`/`expired`, null for `debt` | yes | — | — |
| One `reminders` op per tx, nothing else in it | yes | — | — |
| The customer and subscription exist in the gym | — | yes | composite FKs (`unknown_ref` / `cross_gym_ref`, as for every table) |
| The subscription belongs to the customer | — | yes | **no** |
| At most 1,000 marks a business day | — | yes (`DeskError('limit')`) | **no** |
| The staff member has `remind` (or the owner PIN) | — | yes | — |

The server never rejects a mark for the cap or for ownership: a refused tx
would be a support case (`diagnostics.ts`) for a harmless row.

**Which mark counts for a row**

- `expiring` and `expired`: the newest mark with the same `list` and
  `subscription_id`. It stays until that subscription leaves the list.
- `debt`: the newest `debt` mark of the customer in the last **7 days**.
  After that the row is "not contacted" again.
- The row shows "Contacted · 2 days ago · Sara · WhatsApp".

**Desk Today**: the "Ending this week" tile adds "9 contacted" = the
ending-soon customers with a counting mark. ("Contacted", not "reminded":
pressing WhatsApp counts even if the message wasn't sent.)

**Deploy order** (no `bad_shape` window):

1. The N2a PR merges. `.github/workflows/supabase.yml` deploys the
   migration (`desk_reminders`, `desk_tables()`) and `desk_api` (with the
   new `rules.ts`) on merge.
2. The desk installer from the same merge is built by CI and installed by
   hand at the gym (pilot, desk spec §6.12), so it always runs **after**
   step 1.
3. The ship check before installing: `desk_api` answers a `reminders` op
   from the Deno tests on the deployed project (the release checklist in
   `docs/release.md` gets this line).

Only a desk that has the `reminders` table writes or pulls these rows, and
a retired desk can't pull (403), so no old desk skips them.

### 6.3 Server

**Shared index migration** (also used by N3): one file with fixed names,
`00NN_desk_lookup_indexes.sql`. **N3a carries it.** If N2b (the first N2
phase that reads the mirrors) lands first, N2b carries the same file
unchanged and N3a drops it from its PR. The N2
indexes in it:

- `desk_subscriptions_customer_idx (gym_id, customer_id)`
- `desk_subscription_events_sub_idx (gym_id, subscription_id)`
- `desk_check_ins_sub_idx (gym_id, subscription_id)`
- `desk_payments_sub_idx (gym_id, subscription_id)`
- `desk_payments_sale_idx (gym_id, sale_id)`
- `desk_sale_lines_sale_idx (gym_id, sale_id)`
- `desk_sales_void_idx (gym_id, void_of) where kind = 'sale_void'`

**N2a migration** (`00NN_desk_reminders.sql`):

- `desk_reminders` mirror, its `desk_tables()` entry, and the index
  `desk_reminders_customer_idx (gym_id, customer_id, list)`.
- RLS on, all grants revoked, a pgTAP file (the per-table rule).
- `supabase/tests/gym_desk.test.sql` expects 17 tables.

**N2b migration** (`00NN_followup.sql`):

- `private.desk_followup(p_gym uuid, p_today date, p_customer text
  default null)` returns one row per (customer, list) with the §6.1 fields
  and the counting mark. **Set-based**: one CTE computes, for every
  subscription of the gym (or of `p_customer`), its end date (a window over
  `desk_subscription_events`), its open freeze, its used sessions (a grouped
  count of counted check-ins) and its status; no per-row plpgsql call. A
  debt CTE copies 0036. Granted to nobody.
- **`followup_list(p_gym_id uuid, p_list text)`** (definer, `stable`):
  - `forbidden` unless `auth.uid()` and `private.can_reports(p_gym_id)`.
  - `invalid_list` unless `p_list` is one of the three.
  - Always returns `date`, `as_of`, `counts {expiring, expired, debt}` and
    `contacted {expiring, expired, debt}`.
  - **Owner** (`private.i_own`): also `rows` for `p_list` (at most 500),
    `total` and `truncated`, and `templates` (the three keys of
    `desk_settings.wa_templates`). A row is `{customer_id, name, phone,
    package, end_date, days, debt, last_visit, archived, deleted,
    contacted: {at, staff_name, channel} | null}`.
  - **Captain**: no `rows`, no `templates`.
  - **Time limit**: no function-level `statement_timeout` (a `SET` on the
    function does not re-arm the timer of the statement already running).
    The call runs under the `authenticated` role's timeout, **8 s** on
    Supabase (checked §12). The real limits are the 500-row cap and the
    set-based query.

### 6.4 Desk (N2a)

- **SQLite migration**: `reminders` and `reminders (customer_id, list)`.
- **`desksync/followup.ts`** (pure): `followupLists(customers, data, marks,
  today)` → the three lists, counts and contacted counts. One bulk read like
  `todayStats`, never a query per customer.
- **`desksync/queries.ts`**: payments for debt by the owner of their
  subscription or sale (F10).
- **`desksync/reminders.ts`**: `markContacted(ctx, actor, {customerId,
  list, subscriptionId, channel})`. The checks of §6.2. One tx, one op.
- **`desksync/whatsapp.ts`** (pure, shared with the web): `waNumber(phone)`,
  `renderTemplate(template, values)`, `waText(message)` (the cap, §6.6).
- **Permission `remind`**: `PERMISSIONS`, `permText.ts` (EN + AR), the staff
  editor. Off by default.
- **Rust command `open_whatsapp(digits: String, text: String)`**
  (`src-tauri/src/whatsapp.rs`, registered in `lib.rs`):
  1. `digits` must match `^[0-9]{8,15}$`; `text` must be valid UTF-8, at
     most 1,000 code points, with no NUL or other C0 control except `\n`.
  2. It percent-encodes `text` itself (every byte outside RFC 3986
     unreserved `A–Z a–z 0–9 - . _ ~` becomes `%XX`).
  3. The encoded text must be at most 1,800 characters, else
     `too_long` (the JS side already cut it; this is the second check).
  4. It builds `https://wa.me/` + digits + `?text=` + encoded text. Nothing
     else can reach the URL.
  5. It opens it with Windows `ShellExecuteW("open", url)` through
     `windows-sys` (pinned exactly, only the `Win32_UI_Shell` feature, only
     under `cfg(windows)`). Never `cmd /c start` (`&` is a cmd operator).
     Other platforms return `unsupported`.
  6. It logs nothing (the URL holds a phone and a message).
  - The capability file stays `core:default`. Custom commands are allowed
    by it today, as `db_query` and `secret_get` are.
- **Page "Follow-up"** (route in `app/deskRouter.ts`, nav item after
  Members): §6.7. The JS calls `open_whatsapp`, and only when it returns OK,
  `markContacted`. A failed open writes no mark.
- **Settings → "Receipt and WhatsApp"** (the tab on board Settings): three
  template boxes, placeholder chips (click inserts), a live preview with a
  sample member (an 80-character name), a counter of the **encoded** budget
  ("1,240 / 1,800"), and "Reset to default". Owner only.

### 6.5 Web (owner dashboard, N2b)

- `desk-owner/api.ts`: `followupList(gymId, list)`, parsed defensively like
  `reportToday` (wrong shape → `bad_reply`).
- **Route** `/g/:gymId/followup`, name `followup` (union `Route`, `pathOf`,
  router tests). Nav item after Today, owner and `desk_reports` captains.
- **Owner**: the lists (§6.7), read only, and a WhatsApp button per row. It
  opens with `window.open(url, '_blank', 'noopener,noreferrer')`, built by
  the same `whatsapp.ts` with the same cap and a `new URL()` host check. A
  web press writes **no mark** (deferred, §11); the page says "Contacts
  from here aren't marked yet. Mark them on the desk."
- **Captain**: three count cards with the contacted counts, and "Only the
  owner sees members' names and phones." No rows, no buttons.
- **Today**: the "Ending this week" tile links to the Follow-up page. Its
  number stays `report_today.expiring_week` (F11).
- **CSV** (owner, the current list after filters):
  - Columns: name, WhatsApp link (`https://wa.me/<digits>`, no text; a
    link is text to Excel, so the number isn't mangled into `2.01E+11`),
    package, end date (ISO), days, debt (EGP, 2 decimals, plain number),
    last visit, contacted at, contacted by.
  - **Every** text cell that starts with `=`, `+`, `-`, `@`, tab or CR gets
    a `'` prefix (CSV injection). Numbers are written as plain numbers.
  - UTF-8 with a BOM (Excel shows Arabic). File name
    `azm-followup-<list>-<date>.csv`. Made in the browser from the loaded
    rows; nothing is stored on the server.
  - **When `truncated`**: the page shows "Showing the first 500 of 742" and
    the export button says "Export the first 500". The file's first line is
    `# First 500 of 742 rows`.
  - A notice before download: "This file has members' names and numbers.
    Keep it private."

### 6.6 Templates, numbers and links (hostile input)

**Templates** (desk-side checks only, F12)

- Keys `expiring`, `expired`, `debt`. Other keys in `wa_templates` are kept
  and ignored here.
- `cleanTemplates` limits these three keys to 500 code points and 15 lines
  (code points on both the counter and the check). Control characters other
  than newline are refused; bidi overrides (U+202A–U+202E, U+2066–U+2069)
  are removed at save. The server keeps checking only "an object", so a
  stored template longer than this is never refused on sync; it is cut
  when rendered.
- **Defaults** (a missing or empty key), by UI language. Arabic:
  - `expiring`: "أهلاً {name} 👋 اشتراك {package} بيخلص يوم {end_date}. تحب نجدد لك؟"
  - `expired`: "وحشتنا يا {name}! اشتراك {package} خلص يوم {end_date}. مستنيينك ترجع."
  - `debt`: "أهلاً {name}، فاضل عليك {amount}. ممكن تعدّي على الريسبشن؟"

**Rendering** (`renderTemplate`)

- **One pass**: each `{name}`, `{package}`, `{end_date}`, `{amount}` is
  replaced; a value is never scanned again, so a member named "{amount}"
  stays "{amount}". Unknown `{x}` stays as typed.
- Values: name and package cut to 80, newlines and control characters
  turned into spaces, bidi overrides removed. `{end_date}`: the long date in
  the UI language with Western digits. `{amount}`: `egp()` ("200 ج.م").
- Plain text everywhere: the preview is a text node, never HTML.

**The length cap** (`waText`): an Arabic letter is 6 encoded characters, so
1,800 encoded is about 300 Arabic letters.

1. Encode the message with `encodeURIComponent`. If it is ≤ 1,800, done.
2. Else keep the longest prefix of **whole code points** whose encoding,
   plus the encoding of " …", is ≤ 1,800.
3. If the last 40 code points of that prefix contain a space or newline,
   cut at the last one.
4. Append " …".

The preview shows the cut message and "The message was shortened". The Rust
command checks the same 1,800 limit again.

**Numbers** (`waNumber`): Arabic digits to Latin, drop spaces, dashes and
brackets, then:

| Input | Result |
|---|---|
| `01[0125]` + 8 digits (Egyptian mobile) | `20` + the 10 digits after the 0 |
| `+20` / `0020` / `20` + `1[0125]` + 8 digits | `20` + those 10 digits |
| `+` or `00`, then 8–15 digits (another country) | those digits |
| anything else (landline `02…`, too short, letters) | `null` → no button, "No mobile number" |

### 6.7 UI

No new board exists. §10 of the desk spec says no UI code before an
approved board. The owner accepts building from approved patterns (§14 Q1):

- **Desk Follow-up page**: the Members list of board Customer (dense table,
  filter chips with counts, `Ctrl+K` search). Chips: "هيخلص قريب ١٤", "خلص
  ومجددش ٦", "عليه فلوس ٩". Second chip row: "Not contacted" (default),
  "Contacted", "All". A package filter. Columns: member, package, end date /
  ended, debt, last visit, contacted, actions (WhatsApp, Mark contacted,
  open the member).
- **WhatsApp button**: the "واتساب" button on board Customer; the member
  page uses the same command.
- **Owner web page**: the W4b cards (board OwnerToday): a card per member on
  a phone, a table on a wide screen.
- **Templates**: the "الإيصال والواتساب" tab of board Settings.
- **States**: loading, empty per list ("No one ends this week"), error with
  retry, offline (the desk works offline; WhatsApp opens when the PC has
  internet), read-only desk (no Mark buttons), web "as of the last sync".
- **RTL**: logical properties only; names and packages in `<bdi>`; numbers
  `dir="ltr"`; money with Western digits (`money.ts`).
- **Keyboard (desk)**: arrows move rows, `W` opens WhatsApp, `M` marks.
- **Accessibility**: "WhatsApp to <name>" labels; 48 px targets on the web;
  axe clean; light and dark.

### 6.8 Analytics

The dashboard has no analytics layer and the desk's PostHog is not wired:
**nothing is sent in N2.** When the desk's PostHog lands, with no name,
phone, customer id or amount:

- `followup_viewed` `{list, count_bucket}` (0, 1–10, 11–50, 51+)
- `followup_whatsapp_opened` `{list, template: custom|default, shortened}`
- `followup_marked` `{list, channel}`

## 7. Security & privacy

**Personal data map**

| Data | Where it is | Where it could end up | Control |
|---|---|---|---|
| Member name, phone | desk SQLite, `desk_customers` | `followup_list` reply | owner only; captains get counts (pgTAP checks the keys) |
| | | the wa.me URL → the browser, WhatsApp (Meta) | only when staff press the button; privacy policy paragraph |
| | | **browser history** on the desk PC and the owner's phone | accepted and documented; the message holds only name, package, date, amount |
| | | **browser sync** (Chrome / Edge signed in on the desk PC uploads that history to Google / Microsoft) | `docs/security.md` and the install guide: don't sign the counter PC's browser in to sync |
| | | CSV file | owner only, notice before download, never on the server |
| | | Sentry / logs | the desk's `beforeSend` drops bodies and inputs; `open_whatsapp` logs nothing; no `console.log` of rows (test) |
| | | analytics, Web Push | never |
| Debt amount | same | the message, the CSV | owner / `remind` staff |
| Who contacted (desk staff name) | `reminders.staff_id` | the owner's web rows | owner only |
| Templates | `settings.wa_templates` | every message | owner-written; not personal data |

- **The gym is the controller** and Azm the processor (desk spec §6.13).
  The gym's own staff open WhatsApp on their own device; Azm sends nothing.
  `website/privacy.html` and `terms.html` (EN + AR) get one paragraph. The
  PDPL 151/2020 check of §6.13 covers it; record the date.
- **Why captains get no phones**: the desk spec (§6.4) and 0036 promise
  captains never get a customer's name, phone or photo. A phone list is the
  easiest data to misuse (private training offers, personal messages,
  taking members to another gym). `members_view` is about Azm trainees, not
  desk customers, so it is the wrong switch. Follow-up is counter work.
- **Desk staff** already see phones on the member page. `remind` limits who
  gets the bulk list.
- **Limits**: desk marks 1,000 a business day (desk-side); `followup_list`
  500 rows under the role's 8 s timeout.
- **No new secret.** No new Tauri plugin or permission.
- **Hostile input**: §6.6, plus a phone with letters, 20 digits, `+`,
  spaces; a name with `<script>`, `{amount}`, bidi overrides, emoji and 80
  characters; a template of 501 code points, 16 lines, a NUL; a 2,000-letter
  Arabic message; `open_whatsapp` with `digits = "20100&calc"`, `"../"`,
  an empty string, 16 digits, text with a NUL; `followup_list` with another
  gym's id, an unknown list, SQL-looking strings.

## 8. Tests

**Unit (Vitest)**

- `followup.test.ts`, from `test/fixtures/followup_cases.json` (shared with
  pgTAP): end today, today + 6 and today + 7; an early renewal
  (`not_started`); a **used-up pack ending later** (still ending); a
  **frozen second subscription** (renewed); a frozen current one (not
  ending); **two overlapping active** subscriptions; `no_sessions` with the
  last visit 30 and 31 days ago; the real last day when a short plan
  started after a long one; archived; anonymized; voided.
- `debt_cases.json` (shared with pgTAP): a payment with **no
  `customer_id`**, a payment whose `customer_id` **differs** from its
  subscription's customer, a credit sale and its collection, a refund, a
  voided sale; the desk debt equals `report_today.debts` for the same rows.
- Contacted: same subscription vs a new one, a debt mark 6 and 8 days old,
  two marks (newest wins).
- `whatsapp.test.ts`: the `waNumber` table, Arabic digits, one-pass render,
  caps, bidi removal, `waText` at 1,799 / 1,800 / 1,801 encoded, never
  splitting a code point or an emoji, the space rule.
- `settings` template caps; `reminders.ts` permission, cap and ownership.
- `rules.ts` cases for `reminders` (run on both sides).
- Web `api.ts` parsing: wrong shapes, a captain reply, `truncated`.
- CSV: BOM, quoting, the `'` prefix on every text cell (a name starting
  with `=`, `+`, `-`, `@`), the truncated header line, Arabic.

**Rust** (`cargo test`): `open_whatsapp`'s validation and encoding — the
URL for an Arabic message, refused digits and text, the 1,800 limit; the
open call is behind a trait so the test checks the exact URL without
opening anything.

**pgTAP**

- `desk_reminders_rls.test.sql`: `anon` and `authenticated` can't read or
  write it.
- `gym_desk.test.sql`: 17 mirror tables; a `reminders` tx applies; a mark
  with a subscription of **another** customer still applies (no server
  ownership check); one from another gym is refused by the FK.
- `followup.test.sql`:
  - `anon`, a trainee, a captain without and with `desk_reports`, the owner,
    another gym's owner: `forbidden`, counts only, or rows. A captain's
    reply has no `rows`, `templates`, `name` or `phone`.
  - The shared fixtures give the same lists and debts as Vitest, and the
    debt count equals `report_today.debts.customers`.
  - `p_customer` gives the same row as the full run.
  - `EXPLAIN` (with `enable_seqscan = off`) uses the lookup indexes.
  - The `authenticated` role's `statement_timeout` (from `pg_roles`) is
    recorded; the test fails if it is unset.
- **Performance** (outside the default run, the N3 perf script):
  `followup_list` on the generated gym under 1 s.

**E2E (Playwright, `sql.js` desk build and the web build, with axe)**

- Desk: staff without `remind` don't see the page; owner PIN unlock; press
  WhatsApp → the stubbed command gets the expected digits and text, and the
  row moves to "Contacted"; the template editor, counter and preview.
- Web: owner lists, filters, the WhatsApp tab URL (intercepted), the CSV
  content and the truncated notice; captain counts only; phone width,
  Arabic, dark.
- `test/security/desk_test.dart`: unchanged rule (`core:default` only); a
  new case that `windows-sys` is pinned and no opener or shell plugin is in
  `Cargo.toml` or `package.json`.

## 9. Docs to update

- `docs/features/desk.md`: "Follow-up (N2)", the `remind` permission, the
  `open_whatsapp` command, the analytics events, tests.
- `docs/designs/gym_desk.md`: Appendix A gets `reminders`; §6.8 links here.
- `docs/decisions/gym_desk.md`: F1–F12.
- `docs/security.md`: `open_whatsapp`, the CSV rules, browser history and
  sync.
- `docs/release.md`: the deploy order of §6.2.
- `website/privacy.html`, `website/terms.html` (EN + AR).
- `docs/design.md`: the pages and which boards they follow.

## 10. Phases

| Phase | Content | PR |
|---|---|---|
| N2a | Shared list definition (`followup.ts`, fixtures), the debt attribution fix, desk `reminders` (SQLite + mirror migration + `rules.ts` + pgTAP), `open_whatsapp`, `remind`, the desk Follow-up page, template editor, Members tab and desk Today tile. | 1 |
| N2b | Web: the lookup index migration if N3a hasn't landed, `desk_followup` + `followup_list` migration, pgTAP, the web page (owner lists + WhatsApp, captain counts), CSV, privacy and terms. | 1 |

## 11. Deferred

- **Marks from the web** (`gym_reminders`, a server-owned table pulled to
  the desk). Waits for **W6a**, which adds server-owned pulled tables
  properly (desk spec §6.14). The review found the current pull can't carry
  them: `applyPulled` drops tables not in `rules.ts` and moves the cursor
  past them. When it comes back: a pull-only registry on the desk, `bigint`
  ms `created_at`, `by_kind = 'web'` instead of a membership id, a backfill
  pull for desks that skipped rows, and the web marking **before** opening
  WhatsApp (a phone backgrounds the tab).
- **`report_today` alignment**: `expiring_week` with the shared definition
  and a `expiring_contacted` count for the web Today tile. Done in one PR
  together with any other `report_today` change (N3 doesn't change it), so
  no PR overwrites another's body.
- `whatsapp://send` when WhatsApp Desktop is installed (skips the browser
  and its history). Check WhatsApp's docs first.

## 12. Official docs checked (2026-12-14)

- WhatsApp Help Center, "How to use click to chat":
  https://faq.whatsapp.com/5913398998672934 (checked 2026-12-14).
  - `https://wa.me/<number>`, a full number in international format.
  - "Omit any zeroes, brackets, or dashes"; the example of what not to do
    has a `+`, so no plus.
  - Pre-filled text: `https://wa.me/<number>?text=<urlencodedtext>`.
  - No API, no account, no cost on our side.
- Supabase, "Timeouts":
  https://supabase.com/docs/guides/database/postgres/timeouts (checked
  2026-12-14): `anon` 3 s, `authenticated` 8 s.
- **Checked for N2a (2026-12-14)**: `windows-sys` 0.101.0 on crates.io (updated 2026-11-30), pinned `=0.101.0`.
  `ShellExecuteW` lives in `Win32::UI::Shell` but, in this version, is gated on `Win32_Foundation` and
  `Win32_UI_WindowsAndMessaging` as well (`SW_SHOWNORMAL`), so three features are enabled. The call type-checks for
  `x86_64-pc-windows-gnu` (a scratch crate with the same code and features). Microsoft's docs: a result above 32
  means success. **Still to check on the pilot PC**: that a 1,800-character encoded wa.me URL opens in the
  default browser and hands over to WhatsApp. If not, lower the cap.

## 13. Edge cases

- Two staff press WhatsApp for the same member: two marks; the newest shows.
- A member renews after being contacted: they leave the list; the mark stays.
- The phone is edited after a mark: the mark stays (it is about the member).
- No desk yet (web): counts are 0 and the page says the desk hasn't synced.
- An anonymized member with debt: in the debt list as "Deleted member", no
  button.
- The gym's time zone changes: the lists use the new zone at the next load.
- The owner presses WhatsApp on the web: no mark (§11); the page says so.

## 14. Open questions for the owner

The owner accepts the recommended answers (2026-12-14).

- **Q1. Boards.** Build from the existing boards (Customer list and
  WhatsApp button, Settings "Receipt and WhatsApp", OwnerToday cards) or
  design new boards? **Recommended (accepted)**: existing boards; the owner
  reviews the `./scripts/ui_review.sh` and Playwright screenshots before
  merge.
- **Q2. Who on the desk contacts members?** **Recommended (accepted)**: the
  new `remind` permission, off by default; the owner turns it on for
  trusted reception staff.
- **Q3. Names (never phones) for captains with `desk_reports`?**
  **Recommended (accepted)**: no, counts only.
- **Q4. CSV on the desk?** **Recommended (accepted)**: no.
- **Q5. Does pressing WhatsApp count as contacted?** **Recommended
  (accepted)**: yes; the label says "contacted", and "Mark contacted"
  covers calls.
- **Q6. The debt mark resets after 7 days.** **Recommended (accepted)**:
  7 days.
- **Q7. Default template wording** (§6.6). **Recommended (accepted)**: use
  them; the owner can edit them in Settings.
- **Q8. WhatsApp on the web before web marks exist?** **Recommended
  (accepted)**: yes, with the "mark it on the desk" note.

## N2b decisions (built 2026-12-15)

- **Index migration**: 0037 (N3a) already had every N2 index with the names of 6.3, and 0040 has `desk_reminders_customer_idx`; the N2b migration (`0042_followup.sql`, 0041 is R2's) adds none.
- **`desk_followup` also returns `seq`**, the row's place in its list (expiring: end date then name; expired: newest end first; debt: largest first), so `followup_list` and the pgTAP fixtures share one sort. A deleted member's name is `''`, phone null.
- **Freeze state machine** in SQL: first event of each run of equal kinds counts and a leading `unfrozen` is ignored (as `subscriptionView`), done with `lag`/`lead` over the events; the summed extension and freeze days are clamped at 1,000,000 days so a hostile desk cannot make the date arithmetic fail for the whole gym.
- **Reply**: `followup_list` also echoes `list`. `contacted.at` is a timestamp (from the mark's `created_at` ms). Templates are the string values of the three keys, cut at 1,000 characters.
- **EXPLAIN**: the body of a SQL function is not visible to `EXPLAIN`, so pgTAP checks that the lookup statements of `desk_followup` choose the named indexes (with `enable_seqscan = off`, after `analyze`), not the function's own plan.
- **Web filters**: only the Contacted filter (All default, Not contacted, Contacted) on the loaded rows; the package filter stays desk only. The CSV is the rows after that filter.
- **Page cache**: none; each list is one call (the counts of the other chips come from the last reply).
- **Privacy and terms**: one paragraph each (EN + AR). The "Last updated" date and `ConsentStore.current` were not changed here (W6b bumps them).
