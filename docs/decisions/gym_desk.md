# Decision: Azm Desk is a Tauri 2 shell of the dashboard

Status: accepted (2026-12-09). Spec: [../designs/gym_desk.md](../designs/gym_desk.md) §6.1.

## Context
Gym owners want a front desk that works offline on a Windows PC: check members
in, take payments, keep a local record, sync when the internet is back. The
captain dashboard (`dashboard/`, Preact + TypeScript) already has the
language, design system, Supabase client and tests.

## Decision
Build the desk as the **same code** with a second build (`vite build --mode
desk`) wrapped by **Tauri 2**, with local data in **SQLite** through the
official SQL plugin. Windows only, NSIS installer.

## Alternatives
- **Flutter desktop** (reuse the app): a second UI for the same screens, no
  share of the dashboard's code or tests, and a Windows Flutter toolchain in CI.
- **PWA**: no reliable offline database or file access, no installer, and
  the browser can clear its storage.

## Consequences
- One front end, two shells; `VITE_SHELL` keeps their code apart and
  `check_dist.mjs` checks the markers.
- A Rust toolchain and crates to maintain: exact pins, `Cargo.lock` committed
  and scanned by OSV, Dependabot for `cargo`.
- A new, small attack surface: a strict CSP and a one-plugin capability file,
  pinned by `test/security/desk_test.dart`.
- Signing, auto-update and real config come in later phases (spec §6.12).

## Update 2026-12-09: our own database commands, not `tauri-plugin-sql`
`tauri-plugin-sql` is dropped. Its pool cannot hold a transaction across
calls, and every desk tx must write its rows, its outbox ops and the new
chain tip atomically (spec §6.3, §6.5). The desk now has its own commands in
Rust (`src-tauri/src/db.rs`): `db_query` (read-only: `SELECT` / `WITH` only)
and `db_tx` (a list of statements in ONE transaction), on one SQLite
connection (a single writer; WAL, foreign keys on, 5 s busy timeout), with
our own migration runner (`_migrations`). `sqlx` stays as a direct, pinned
dependency. Secrets use our own commands over the `keyring` crate
(Windows Credential Manager), with an allow-list of two names.
Consequences: the window's capability is exactly `core:default`; less
third-party code in the window's reach; the read-only guard and the allow-list
are ours to test (`test/security/desk_test.dart`).
Why not `tauri-plugin-keyring` or similar: one more plugin, one more
capability, for four lines of Rust.

## Update 2026-12-14: money reports by date range (N3a)
Spec `docs/designs/money_reports.md` (decisions M1-M10). One owner-side RPC, `report_range`, answers a whole range
(money, per-day series, subscriptions, products, cash sessions, previous period) so a page is one request. Money rows
use `business_date`; `created_at` filters use epoch-ms bounds from the gym's zone. Expense categories and cash notes
are owner only; the CSV is built in the browser, owner only, with a `'` prefix on formula-like text. 14 named indexes
(0037) back the lookups. The perf script is a CI step in `ci.yml` (where pgTAP already runs). Money-in classification
uses left joins (measured 7x faster than correlated `EXISTS`).

## Update 2026-12-14: renewals follow-up with WhatsApp (N2a)

Spec: [designs/renewals_followup.md](../designs/renewals_followup.md), decisions F1-F12 as approved there:
F1 one definition of the three lists (`followup.ts`, shared JSON cases); F2 the desk reads its local SQLite;
F3 "contacted" is the append-only synced table `reminders` (mirror `desk_reminders`); F4 pressing WhatsApp marks
the row (channel `whatsapp`), "Mark contacted" is channel `other`; F5 captains never see names or phones (N2b);
F6 permission `remind`, the owner PIN unlocks it on the spot; F7 a custom Rust command `open_whatsapp(digits, text)`,
no plugin, capability stays `core:default`; F8 at most 1,800 encoded characters; F9 three templates, four
placeholders, one pass, plain text, caps on the desk only; F10 debt uses the server's attribution rule (the desk's
`loadCustomerData` was changed to match); F11 `report_today` is unchanged; F12 `rules.ts` checks shapes only, the
desk store checks the cap and ownership, the server relies on the composite FKs.
Built differently from the spec text: the desk has no `app/deskRouter.ts` (routing is `ShellPage.tsx` and the
`ShellView.tsx` menu); `windows-sys` needs three features (`Win32_Foundation`, `Win32_UI_Shell`,
`Win32_UI_WindowsAndMessaging`); the encoder is stricter than `encodeURIComponent` (also `! \' ( ) *`) and a
1,000 code-point cap matches Rust; a country-20 number that is not a mobile is refused.

