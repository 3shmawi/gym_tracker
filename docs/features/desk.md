# Feature: Azm Desk (Windows front desk app, `dashboard/src-tauri/`)

> Spec: [`../designs/gym_desk.md`](../designs/gym_desk.md) (approved 2026-12-09,
> §6.1 Builds, §8 Phases). Decision: [`../decisions/gym_desk.md`](../decisions/gym_desk.md).
> The same code as the [captain dashboard](dashboard.md): `dashboard/` also
> builds as a Windows app with Tauri 2 (`vite build --mode desk`).

## Scope

| Phase | What | State |
|---|---|---|
| **W0** | The shell only: build flag, a placeholder desk page, the Tauri project with the SQL plugin and one migration, a strict CSP and capabilities, `--smoke`, a Windows CI job that builds an unsigned NSIS installer | **built (this doc)** |
| **W1a-1** | Server side of sync: migration 0035, the `desk_api` Edge Function, shared hash/rules modules, pgTAP and Deno tests (no desk code) | **built (see "W1a-1 Server")** |
| **W1a-2** | The desk side of sync: local schema, `DeskStore` (outbox + hash chain), the `desk_api` client, pairing, pusher/puller, secrets in Credential Manager, a bare debug screen, a stronger `--smoke`, the desk CI in its own workflow | **built (see "W1a-2 Local data and sync")** |
| **W1b** | PINs, staff, shell state (logic) and the shell UI: pairing, lock screen, staff switch, owner PIN, banners, Backup page | **built (see "W1b logic" and "W1b UI")** |
| W2 and later | Today, check-in, customers, subscriptions, sales, cash, import, signing | not started (spec §8) |

## Design
W1b brings the first real screens (the shell, pairing, the staff switch and
the Backup page), built from the approved boards in docs/design.md. The old
**sync debug screen** (W1a-2, below) stays in dev builds only (`#debug`).
The other screens come with W2+ and need their own boards.

## How it is built
- **Build flag**: `import.meta.env.VITE_SHELL` is `web` (default) or `desk`
  (`--mode desk`). `src/main.tsx` loads `app/webMain.tsx` or `desk/main.tsx`
  with a dynamic `import()`; the unused one is left out of the bundle.
- **Markers**: the web build sets `data-build="AZM_WEB_MANAGE"`, the desk build
  `AZM_DESK_BUILD`. `scripts/check_dist.mjs` (and `--desk`) fails when a bundle
  contains the other shell's marker.
- **Config**: `parseConfig(env, 'desk')` needs the Supabase URL and the
  publishable key, refuses `VITE_TURNSTILE_SITE_KEY` (the desk never signs in by
  email) and ignores the Cloudinary name.
- **CSP**: no `_headers`. `build/deskCsp.ts` writes the per-build CSP to
  `src-tauri/desk.gen.conf.json` (git-ignored), which `tauri build --config`
  merges over `tauri.conf.json` (whose CSP is the base one, for `tauri dev`).
- **Rust**: `src-tauri/` (`Cargo.toml` with exact `=` pins, `Cargo.lock`
  committed, toolchain 1.97.0 in `rust-toolchain.toml`). `src/migrations.rs`
  lists the SQL files in `migrations/`; `src/db.rs` applies them to
  `azm_desk.db` at start (own runner, table `_migrations`).
  `capabilities/default.json` allows exactly `core:default` for the main
  window.
- **Smoke**: `azm-desk --smoke` opens a throw-away SQLite file in the temp
  folder, applies every migration (twice: idempotent), writes one sale tx
  (customer, product, sale, sale line, stock move, payment) with its outbox ops
  and hash chain, verifies the chain from GENESIS and the row counts, checks a
  bad tx rolls back, and exits 0 (1 on any error). No window, no real data. CI
  runs it on the release binary.

## Run and build
Needs Node 22, Rust (rustup picks 1.97.0) and the WebView: WebView2 on Windows
(preinstalled on Windows 11), WebKitGTK on Linux, WKWebView on macOS.
Placeholder values are enough to build and test.

**Pairing and syncing from a Mac** needs `npm run desk:app` with your real
project's URL and publishable key exported, then
`open src-tauri/target/debug/bundle/macos/*.app`. `desk:dev` cannot reach the
server, on purpose, for two reasons:
- the base CSP in `tauri.conf.json` allows no network (only the generated
  `src-tauri/desk.gen.conf.json` allows your project);
- `desk_api` answers CORS only for Tauri's own origins (`tauri://localhost`,
  `http://tauri.localhost`), and `tauri dev` pages come from
  `http://localhost:5173`.
So every call fails and the desk says it is offline. `desk:app` serves the
built files from `tauri://localhost` with the generated CSP, like the Windows
release. Use `desk:dev` for the screens only.

On a Mac the desk key and the backup keyring go to the login keychain (service
`com.mohager.azm.desk`; macOS may ask once to allow access). Windows uses
Credential Manager (the desk makes its key first and keeps it between tries); other systems have no store and pairing stops with
"Something went wrong" before the code is spent. To pair the Mac again from
scratch, delete the two `com.mohager.azm.desk` items in Keychain Access and
the app's data folder (`~/Library/Application Support/com.mohager.azm.desk`).

```bash
cd dashboard
export VITE_SUPABASE_URL=https://abcdefghijklmnopqrst.supabase.co
export VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_dev_placeholder_key
npm ci
npm run desk:dev      # tauri dev: Vite on :5173 in desk mode + the window (no server, see below)
npm run desk:app      # macOS: a debug Azm Desk.app that pairs and syncs with your project
npm run desk:build    # Vite desk bundle + NSIS installer (Windows)
cargo test --locked --manifest-path src-tauri/Cargo.toml
src-tauri/target/release/azm-desk.exe --smoke   # after desk:build
```

The installer lands in `src-tauri/target/release/bundle/nsis/`. It is unsigned.

## Layout
```
dashboard/
  src/desk/            main.tsx (start, wiring), DeskApp.tsx (what the window
                       shows), *Page.tsx (state) + *View.tsx (data + callbacks),
                       DebugView.tsx (dev only)
  src/styles/desk.css  desk classes (imported by the desk entry only)
  src/desksync/        db, store, api, pairing, sync, secrets, ids, debug,
                       pin, staff, deskState, diagnostics
  src/app/webMain.tsx  the web dashboard's entry
  build/deskCsp.ts     the desk CSP
  src-tauri/           Tauri project: Cargo.toml, tauri.conf.json,
                       capabilities/, migrations/, src/, icons/
```

## CI
Job **Desk (Windows)** in its own workflow, `.github/workflows/desk.yml`
(runs when a PR touches `dashboard/`, `supabase/functions/_shared/desk/` or the
workflow itself; a separate file so desk-only PRs do not start the iOS and
Android jobs of `ci.yml`): `npm ci`, `cargo test --locked`, `npm run desk:build`,
the smoke test, `check_dist.mjs --desk`, and uploads the unsigned installer as
the artifact `azm-desk-nsis-unsigned` (14 days). The `dashboard` job also builds
the desk bundle and runs `check_dist.mjs --desk`. Placeholder config, no
secrets. Dependabot watches the crates (`cargo`, `/dashboard/src-tauri`).

## Releases (R1, signed installers)
Every merge to `main` that changes the desk can make a signed GitHub prerelease
`desk-vX.Y.Z` (`.github/workflows/desk-release.yml`; flow, versioning, gates
and the one-time owner steps: [release.md → Desk releases](../release.md);
spec: [designs/desk_releases.md](../designs/desk_releases.md)). The binary has
three extra modes for CI, with no window: `--release-info <file>` (version,
`MIN_BINARY`, migration hashes), `--smoke-keep <dir>` and
`--smoke-upgrade <dir>` (a database with sales made by one build and opened by
another: upgrade and downgrade). `AZM_DESK_VERSION` sets the app version in
`desk.gen.conf.json`. The updater public key is in `tauri.conf.json`
(`plugins.updater`). The in-app update is R2 (next section).
No new analytics events in R1.

## Monitoring (Sentry)
Errors only, from `src/desk/monitoring.ts` (`@sentry/browser` 11.28.0, checked
2026-12-17). Sent: unhandled errors and promise rejections, plus the unexpected
failures of pairing (`where=pairing`) and sync (`sync_run`, `sync_local_copy`,
`sync_snapshot`); never the expected ones (offline, code used, known API
statuses). Never sent: breadcrumbs, request data, user, cookies, input values,
local variables, source lines. `scrubEvent` also replaces phones and other runs
of 5+ digits, emails and key-like strings in messages, and strips query strings
from file names. Release name `azm-desk@<version>`. Off in dev and when
`DESK_SENTRY_DSN` is unset (the repository variable becomes `VITE_SENTRY_DSN`;
the desk CSP then allows only that project's envelope URL). Tests:
`test/desk-monitoring.test.ts`.

## Updates (R2, feed + in-app update)
Spec: [designs/desk_releases.md](../designs/desk_releases.md) §6.5-6.11 and its
"R2 decisions". Runbook: [release.md](../release.md) → "Desk updates".
- **Server**: migration `0041_desk_releases.sql` (`desk_releases`,
  `desk_update_control`, `gym_desks.app_version` and `last_update_check_at`;
  RLS on, no policy, nothing granted to `anon` or `authenticated`; pgTAP in
  `supabase/tests/desk_releases_rls.test.sql` and
  `desk_update_control_rls.test.sql`). `desk_api` route `update` (POST,
  `x-desk-key`, body `{current, target:'windows', arch:'x86_64'}`) records the
  version and the time, then answers `{ok, update, paused}`: paused gives
  `update:null`; else the newest non-blocked release newer than `current`; a
  desk on a blocked release gets its `rollback_to`. It is not behind Cloud (a
  gym whose Cloud ended still updates) and has no CORS (Rust calls it).
- **Registering**: the `publish` job of `desk-release.yml` inserts the release
  through `scripts/desk_control.sh register` (service key through `env:`, masked,
  sent to curl on stdin). Missing config is a `::notice::`, never a failure.
  `desk-control.yml` (environment `desk-control`) pauses, resumes, blocks and
  unblocks.
- **Rust** (`src-tauri/src/update.rs`, `tauri-plugin-updater =2.14.1`, used from
  Rust only, the capability stays `core:default`): our own HTTP call asks the
  feed, then `restore_update` hands the answer to the plugin with NO headers, so
  the desk key never reaches the GitHub download. Rust decides (§6.8): newer, or
  a rollback not below `desk_meta.min_binary` and `MIN_ROLLBACK`. The signature
  must be for the offered version (`requireSignedVersion`). Off while the
  committed public key is the `AZM-PLACEHOLDER`. Never logs the key or the feed
  body. Before installing: re-check, a pre-update copy (`backups/pre-update/`,
  newest 3, `Before update X.Y.Z`), then `Db::close_for_update` (a closing fence:
  calls in flight finish, new ones get `closing`, WAL checkpointed). If the
  install fails the app restarts.
- **Webview** (`src/desksync/updates.ts`, `src/desk/updateUi.tsx`): check 2 min
  after start, then hourly; a failed download is retried after 5 and 30
  minutes, then at the next hourly check. The top bar shows **Restart to
  update** (`dk.update.*`, 48 px). It stays on screen, `aria-disabled`, with the
  reason as tooltip while: a cash shift is open; a dialog or form is open;
  printing; a backup copy, restore, import or pairing runs; a sync is in
  flight. It opens a dialog (Restart now / Not now). The Cash page offers the
  same restart when no shift is open (after closing). Settings → Updates:
  version, last check, state, owner-only Check now, "Updates are paused by
  Azm". Backup lists the pre-update copies.
- **Self-update test** (Windows CI, `desk-release.yml`, every release and PR dry
  run): throwaway key, build A and B (feature `update-selftest`, versions
  `X.Y.Z-selftest.N`, a feed on `127.0.0.1` from `scripts/desk_selftest_server.mjs`);
  a signature for another version is refused, then A updates itself to B for
  real (pre-update copy, fence, installer), B starts and passes `--smoke`, and
  the server log proves the download carried no desk key.
- **Migration lint** accepts findings when `MIN_BINARY` is raised, with a
  warning that prints the §6.8 wait SQL.
- **Analytics**: the dashboard has no analytics layer, so no events are added
  (`desk_update_refused` etc. are not reported yet).
- **Open**: `MIN_ROLLBACK` is `0.1.0` in `update.rs`; set it to the first R2
  release version before the first R2 release.

## Versions checked (2026-12-09)
`@tauri-apps/cli` 2.13.0, `tauri` 2.13.0, `tauri-build` 2.8.0,
`sqlx` 0.9.1 (direct dependency; `tauri-plugin-sql` was dropped in W1a-2),
`keyring-core` 1.1.0 + `windows-native-keyring-store` 1.1.0 (Windows only),
`sha2` 0.11.3, `@tauri-apps/api` 2.13.0, Rust 1.97.0.
W1a-3: `zstd` 0.14.5 (no default features), `chacha20poly1305` 0.11.0,
`getrandom` 0.4.4, `base64` 0.23.1, Deno 2.9.6.
- https://docs.rs/keyring-core/1.1.0/
- https://docs.rs/windows-native-keyring-store/1.1.0/
- https://docs.rs/zstd/0.14.5/
- https://docs.rs/chacha20poly1305/0.11.0/
- https://docs.rs/getrandom/0.4.4/
- https://docs.rs/base64/0.23.1/
- https://v2.tauri.app/distribute/windows-installer/
- https://v2.tauri.app/security/csp/

## Decisions & edge cases
- Approved spec: [designs/gym_desk.md](../designs/gym_desk.md).
- [designs/desk_safe_pairing.md](../designs/desk_safe_pairing.md): the desk
  makes its own key and saves it before it calls `pair`, sending only the
  SHA-256, so a lost answer or a restart never leaves the gym with no desk: a
  retry (any code) finishes the same pairing, and `key_in_use` makes a new key.
- `tauri build` needs `src-tauri/desk.gen.conf.json`, so run
  `vite build --mode desk` first (`npm run desk:build` does both).
- No Tauri plugin crate at all (the `plugins.updater` entry in
  `tauri.conf.json` is only the release public key until R2) (W1a-2 dropped the SQL plugin:
  [decision update](../decisions/gym_desk.md)); no shell, updater or http
  plugin (`test/security/desk_test.dart`).

## W1a-1 Server (migration 0035, `supabase/functions/desk_api/`)
Docs read 2026-12-09: Supabase Edge Functions, Storage signed URLs
(`createSignedUploadUrl`, `createSignedUrl`), pg_cron, pgTAP.

**Tables** (all RLS on, no policies, no grants to `anon` / `authenticated`;
only the definer functions and the service role touch them):
`gym_desks` (key hash, state, chain tip; one active desk per gym),
`desk_gym_state` (the per-gym `server_seq` counter), `desk_pairings` +
`desk_pairing_attempts`, `desk_txs` (the ledger, PK `(gym_id, tx_id)`),
`desk_tx_rows` (ids of rows from txs that are not applied, for R6),
`desk_chain_events`, `gym_alerts` (the Appendix C kinds), `gym_licenses`
(service role; no row = allowed, the pilot), `desk_push_limits`,
`private.gym_backup_keys` (never deleted while the gym exists) and the 16
mirrors `desk_<table>` (`desk_customers` ... `desk_staff_events`; the list
lives in `private.desk_tables()`). Buckets `desk-snapshots` and `desk-photos`
are private with no policies. `gym_activity` gets the kinds
`desk_pairing_created` and `desk_revoked`.

**Functions**
- Owner (authenticated, owner check inside): `desk_pairing_create`,
  `desk_revoke`, `gym_desk_status`, `desk_held_txs`, `desk_held_decide`.
- `desk_api` (service role only): `desk_pair`, `desk_auth`, `desk_status`,
  `desk_rate_check`, `desk_apply_batch`, `desk_pull`, `desk_backup_keys`.
- Every write takes `private.lock_gym(gym)` (advisory lock). Each tx is
  applied in its own sub-block (`private.desk_try_apply`): all rows or none.
- Jobs: `private.desk_silent_check()` (hourly, `desk_silent`) and
  `private.desk_purge()` (daily). Migration 0035 calls
  `public.schedule_maintenance()`, so both are scheduled at deploy when
  `pg_cron` is on.

**Routes** (`POST /functions/v1/desk_api/<route>`, header `x-desk-key` except
`pair`): `pair`, `push`, `pull`, `status`, `snapshot_put_url`,
`snapshot_get_url`, `photo_put_url`, `photo_get_url`. Errors are
`{ok:false, error}` with the Appendix B codes. Details that the spec leaves
open:
- The desk key is 32 random bytes as 43 base64url characters; the database
  stores `SHA-256(hex)` of that **text**.
- `status` returns every backup key as `keys` (the desk keeps the ones it
  lacks), and only to the active desk.
- `snapshot_get_url` returns `{url, path}`: the newest object under
  `desk-snapshots/<gym>/`. The snapshot's `key_id` and
  `snapshot_pulled_through` are read from the file's header by the desk.
- `desk_pull` rows carry `server_seq`; JSON-text columns (`permissions`,
  `wa_templates`, `details`) come back as JSON, not text.
- `push` answers `results` plus the blocked txs it released as extra `applied`
  results.

**Shared code** (`supabase/functions/_shared/desk/`, pure TypeScript, Web
Crypto only; the desk imports it later): `jcs.ts` (RFC 8785), `hash.ts`
(`opHash`, `payloadHash`), `rules.ts` (`validateTx`, Appendix A/B), and
`vectors.json`, hashes computed independently with Python `hashlib`; the desk's
tests must assert the same file.

**Decisions**
- Row ids of **insert** ops only are tracked for R6 (an update changes a row
  that already exists).
- The mirror has no unique constraint on `barcode` (the desk's own SQLite
  keeps it): a lost-copy restore must not block a tx for a barcode.
- `desk_apply_batch` never refuses for the chain (R2); a held tx keeps the
  Edge Function's `invalid_code` and is rejected with it when the owner
  accepts it.

**Test it**
```bash
supabase test db        # supabase/tests/gym_desk.test.sql (CI; needs Docker)
cd supabase/functions
for d in desk_api _shared/desk; do (cd $d && deno lint && deno fmt --check && deno test --frozen --no-prompt); done
```

## W1a-2 Local data and sync (`src-tauri/`, `src/desksync/`)
Docs read 2026-12-09: `keyring-core` 1.1.0 with `windows-native-keyring-store`
1.1.0 as the default store, Windows only (the generic `keyring` 4.2.0 also
pulls the Linux Secret Service stack, `zbus`, which has unmaintained
advisories; on other OSes the secret commands answer `secret_store`),
`sqlx` 0.9.1 (dynamic SQL needs `AssertSqlSafe`: the commands wrap the
statements the desk's own code builds), Tauri 2 commands.

**Local schema** (`migrations/0002_desk_tables.sql`, `STRICT`): the 16 synced
tables of Appendix A with the same CHECKs as the server mirrors
(`supabase/migrations/0035_gym_desk.sql`). Foreign keys are
`DEFERRABLE INITIALLY DEFERRED`: a tx's rows may be written in any order and
are checked at COMMIT. `customers.barcode` is unique. JSON columns
(`desk_staff.permissions`, `settings.wa_templates`, `staff_events.details`)
are TEXT. Local only: `outbox`, `staff_pins`, and `desk_meta` (from 0001) as
THE meta table (keys: `desk_id`, `gym_id`, `gym_name`, `pulled_through`,
`paired_at`, `chain_seq`, `chain_hash`, `next_barcode`, `last_push_at`,
`last_pull_at`).

**Database commands** (`src/db.rs`): `db_query(sql, params)` (read-only) and
`db_tx(stmts)` (one transaction; rolls back on any error), one SQLite
connection, WAL, foreign keys on. See [security.md](../security.md#azm-desk-windows-dashboardsrc-tauri).
`DeskDb` (`src/desksync/db.ts`) is the TypeScript interface; tests use
`node:sqlite` with the same migration files (`test/desksync/nodeDb.ts`).

**`DeskStore.write(ops)`** (`src/desksync/store.ts`): one in-process queue (one
writer at a time); makes the tx id (UUID v7, `ids.ts`); stamps `tx_id` and a
missing `created_at`; validates with the shared `rules.validateTx` (a bad tx
throws `DeskRuleError(code)` and nothing is written); reads the chain tip from
meta; computes each op's hash with the shared `opHash` (seq = tip + 1...); then
ONE `db_tx` with the row inserts or updates, the outbox rows and the new tip.
Column names come from the rules' table allow-list; values are parameters.
`pendingTxs`, `markResults`, `applyPulled` (upsert by id, known tables and
columns only, never the outbox) and `getMeta` / `setMeta` live there too.

**Shared code**: the desk bundles `supabase/functions/_shared/desk/{jcs,hash,rules}.ts`
(not copied) through the alias `@desk-shared/*` (Vite and Vitest;
`vite.config.ts` lets the dev server read the folder). tsc type-checks the same
files through `paths` (with `allowImportingTsExtensions`); Deno lints and tests
them too.

**Pairing** (`pairing.ts`): `pair(code, deviceName)` calls `desk_api/pair`,
stores `desk_key` and `backup_keys` (JSON) in Credential Manager, then meta
(`gym_id`, `gym_name`, `pulled_through = 0`, `paired_at`, and last of all
`desk_id`). It refuses when `desk_id` is already set. No unpair in W1a-2.

**Sync loop** (`sync.ts`, `Syncer`): a run is push then pull; at start, every
20 s, on the window's `online` event, on "Sync now" and shortly after a local
write; one run at a time. `DeskStore.onWrite` tells the syncer about each
committed `write()`; it runs 3 s after the last write of a burst, never later
than 10 s after the first one (`WRITE_DEBOUNCE_MS`, `WRITE_MAX_WAIT_MS`), and
at least 5 s after the previous run started. It never jumps the queue during a
backoff or a `Retry-After` pause, and not when the PC is revoked. A run with
nothing in the outbox does not call `push` (only `push` is rate limited, 30 calls
a minute per desk), so the 20 s cadence costs three pulls a minute. `status`
stays at most every 10 min; snapshots, photos and local copies keep their own
timing. The owner web pages (Today, Money, Follow-up, Alerts, Requests, Desk)
reload themselves every 30 s while the tab is visible and online
(`desk-owner/useAutoRefresh.ts`), silently: the data stays, no spinner, a failed
background call shows nothing; so a sale at the desk reaches the owner's phone
in well under a minute.
Push sends whole txs in batches of at most 500 ops / ~1 MB (a bigger single tx
goes alone). Pull loops `after_server_seq = pulled_through` (limit 1000) until a
short page and moves the cursor to `through`.

| Server answer | What the desk does |
|---|---|
| `applied`, `duplicate` | marks the tx sent (`sent_at`, `status`) |
| `held`, `blocked`, `rejected`, `conflict` | marks it sent with the status and `code`; never resent by itself. A `blocked` tx later reported `applied` is updated |
| 401 (`desk_key_invalid`, `desk_revoked`) | state `revoked`, stops for good |
| 402 `cloud_expired` | keeps the outbox, stops pushing, still pulls; asks `status` each run until Cloud is back |
| 413 `too_large` | splits the batch in half and retries; one tx still too big is marked `rejected` / `too_large` locally |
| 429 | next run after `Retry-After` |
| network, 5xx | state `offline`, backoff 1, 2, 4 ... 300 s; resets on success |
| other 4xx | the code is shown as the last error, backoff |

**Debug screen** (`DeskApp.tsx`, Arabic first, English too): unpaired = code +
device name + Pair; paired = gym name, state, last record number, ops waiting,
pulled-through, last push and pull, last error, **Sync now** and **Write test
customer** (inserts a customer with the barcode `A` + 8 digits from the meta
counter `next_barcode`, signed by a fixed placeholder staff id). It is a
check screen, not the product UI.

**Run it**: `cd dashboard && npm run desk:app` on a Mac (needs a real
Supabase project in `VITE_SUPABASE_URL`; see "Run and build": `desk:dev`
cannot reach the server). Tests: `npm test`, `cargo test --locked
--manifest-path src-tauri/Cargo.toml`.

**Not in W1a-2** (snapshots and `status` keys came in W1a-3): photos, unpair, "no longer
the desk" screen, banners, PINs, front desk screens.

## W1a-3 Snapshots, local copies, both restores, retention
Spec: [designs/gym_desk.md](../designs/gym_desk.md) §6.7, §6.4, §6.5 (R2, R3).
Docs read 2026-12-09 (docs.rs links above; the Supabase CLI page for
`secrets set` could not be fetched in full, so the deploy step uses the same
`--project-ref` flag as the existing CLI steps; check `supabase secrets set
--help` if the CLI is upgraded).

**File format** (`.azmbak`, snapshots and local copies alike, `src-tauri/src/backup.rs`):
`"AZMDESK\0"` (8 bytes), version `1`, `key_id` length (1 to 64) and the
`key_id` text, a 24-byte random nonce, then XChaCha20-Poly1305 of
`zstd(level 10)` of the SQLite file. The **associated data is every header
byte** before the ciphertext, so a changed key id, version or nonce fails to
open. Errors are short codes: `bad_format`, `unknown_key`, `decrypt_failed`,
`too_large` (more than 512 MiB after decompression: a bounded decoder).

**Keys**: the keyring is the `backup_keys` secret, `[{key_id, key}]` with
`key` the base64 of 32 bytes, **oldest first** as the server's
`desk_keyring` returns it. The wire format has no "current" flag, so the
current key is the **last** one. Keys are read inside Rust from Credential
Manager; the webview only gets sealed bytes and result structs. `status`
keys are merged into the secret before each snapshot (`syncKeys`), so a
rotation (a desk retired or revoked) is picked up; old keys stay, so every
old file still opens.

**Making a copy**: `VACUUM INTO` a temp file in `<app_data>/tmp/`, then
`snapshot_seq` (the chain tip), `snapshot_pulled_through` and `snapshot_at`
are written into the **copy's** `desk_meta` (never the live one), and
`local_restore` and `restore_step` are removed from the copy. The temp file
is deleted on every path (and the folder is cleaned at start).

**Schedule** (`backup.ts`, run by the syncer after each run):
- Snapshot: once per business day at the first run after 03:00 local time,
  only after a good sync while Cloud is active. At cash close it is also due
  when the last one is over 20 h old (`snapshotDue(now, last, atCashClose)`;
  cash close itself comes in W3). It asks `snapshot_put_url`, then PUTs the
  bytes to the signed URL the way supabase-js `uploadToSignedUrl` does (raw
  body; `x-upsert`, `cache-control`, `content-type`). A 402 skips quietly.
- Local copy: once per local day, even offline and with Cloud expired, to
  `%LOCALAPPDATA%\com.mohager.azm.desk\backups` (Tauri
  `app_local_data_dir()/backups`) and to `desk_meta.backup_extra_dir` when
  that is an absolute existing folder (USB or a cloud-drive folder; a failing
  extra folder is `extra_failed`, not an error). Each folder keeps the newest
  7 files named `^\d{13}\.azmbak$`; other files are never touched.
- A failure records `lastSnapshotError` / `lastLocalError` (a code) and pauses
  that backup for 10 minutes; it never stops the sync loop.

**Restore from the Cloud (new PC)**, after pairing; resumable through
`desk_meta.restore_step` (`download` → `renumber` → `pull` → done):
1. `snapshot_get_url` (404 `none`: pull everything from 0 with `include_own`),
   download, `backup_restore_snapshot`. Rust decrypts, keeps this PC's
   `desk_id`, gym, name, `paired_at` and device name, drops the old chain
   (`chain_seq`, `chain_hash`, `local_restore`), sets `pulled_through` to the
   snapshot's, `pull_include_own = 1` and `restore_step = renumber`. The old
   file becomes `broken-<yyyymmdd-hhmmss>.db` (never deleted).
2. `renumberUnsent()`: in one transaction the sent ops are dropped and the
   unsent ones renumbered from seq 1 and re-hashed from GENESIS, keeping
   `tx_id`s. If the old PC sends them too, the server says `duplicate`.
3. Pull with `include_own` until a short page; then `restore_step` is
   deleted and the next sync pushes the renumbered outbox. While a restore is
   unfinished the syncer neither pushes nor pulls; the debug screen shows
   "Continue the restore".
An unknown key id refreshes the keys from `status` once and retries.

**Restore from a local copy (same PC)**: `backup_local_restore(name)` accepts
only `^\d{13}\.azmbak$` (`bad_name` otherwise; never a path). The live file
is kept as `broken-*.db`, the copy opens with `local_restore =
{at, copy_seq}`, `pulled_through` = the copy's, `pull_include_own = 1`; its
own `desk_id` and chain stay. The next push sends `local_restore` (even with
nothing to push) and clears it only after the server answered; the pull then
uses `include_own` and clears the flag on the first short page.

**Retention** (server): `desk_api` route `admin_retention`, header
`x-desk-admin` compared in constant time (both SHA-256 hashed first) with the
function secret `DESK_ADMIN_TOKEN`. It does not exist (404) when the secret is
unset or shorter than 32 characters, refuses any request with an `Origin`
(403) and answers counts only. Rule (`retention.ts`, per gym): keep the
newest file overall, every file under 24 h, the newest file of each of the 7
most recent UTC days that have files, and the newest file of each Friday (UTC)
within 28 days; names that do not parse are never deleted. Workflow
`desk-retention.yml` runs daily (02:41 UTC): a non-2xx answer or an
unreachable project opens (or comments on) the issue "Desk backend health
check failed" and fails the run.

**Owner step** (once): `openssl rand -hex 32 | gh secret set DESK_ADMIN_TOKEN`,
then re-run **Supabase deploy** (it sets the function secret). Until then the
workflows only warn.

**Not in W1a-3**: photos (they come with the customer screen, W2), cash close,
the install guide's BitLocker advice screen.

**Tests**: Rust in `src/backup.rs` (format, tamper, bomb, names, retention of
7, copy meta, swap keeps `broken-*`, failed restore puts the old file back)
and `--smoke` (copy and restore into a second database, row by row);
`dashboard/test/desksync/backup.test.ts`, `sync-backup.test.ts`,
`store.test.ts` (renumber), `test/desk-ui.test.tsx`; Deno
`desk_api/retention.test.ts` and `handler.test.ts`;
`test/security/desk_test.dart`.

## W1b logic: PINs, staff, pairing flow, shell state (no UI yet)

The screens come later from approved boards; this part is the logic they use
(`src-tauri/src/pin.rs`, `src/desksync/{pin,staff,deskState,pairing}.ts`).

- **PIN hashing** (Rust, `argon2` 0.6.0, checked 2026-12-10): exactly 6 ASCII
  digits, Argon2id with m = 19456 KiB, t = 2, p = 1 (OWASP minimum), a random
  salt, stored as a PHC string in `staff_pins` (migration `0003`, adds
  `lock_level`). The UI maps Arabic digits to ASCII (`normalizePin`) before it
  calls Rust; Rust refuses anything else with `bad_pin`.
- **Commands**: `pin_set(staff_id, pin, owner_pin?)`, `pin_verify(staff_id, pin)`
  (`{ok, locked_until, tries_left, newly_locked}`), `pin_has`,
  `pin_clear(staff_id, owner_pin)`, `db_integrity_check`. Errors are short
  codes: `bad_pin`, `bad_staff`, `owner_first`, `owner_pin_wrong`, `locked`,
  `no_pin`, `owner_protected`.
- **Lockout**: the 5th wrong try locks for 1 minute, then 5, then 30 (`lock_level`
  0, 1, 2+); a right PIN resets the ladder. A try while locked is not counted
  and is not checked. The first lock of a try returns `newly_locked: true`, and
  the desk records a synced `staff_events` op `pin_lockout`
  (`{staff_id, locked_until}`).
- **Owner row**: the owner's PIN is keyed by the reserved id `owner`, not by the
  `desk_staff` uuid. Until it exists only `owner` can be set (`owner_first`);
  after, every change and every `pin_clear` needs the owner's PIN, and a wrong
  one counts as a failed owner try. `StaffSession.ownerApprove(pin, action)`
  records `owner_pin_used` (`{action}`, cut at 64 characters).
- **`staff_pins` is Rust only**: `db_query` and `db_tx` refuse any SQL that
  mentions `staff_pins` (any case, quoted or not), or uses `ATTACH`,
  `DETACH`, `VACUUM`, `PRAGMA` or `load_extension`, with `forbidden_table`.
- **Restore keeps PINs**: a Cloud snapshot restore keeps the snapshot's staff
  PINs but replaces its `owner` row with this PC's (the PIN just set at
  pairing). A local-copy restore keeps the copy's PINs as they were.
- **Pairing flow** (`completePairing`): pair, `pin_set('owner')`, restore from
  Cloud, then an owner `desk_staff` row (all 9 permissions) is created as a
  synced op only if the restore brought none; the row id goes in meta
  `owner_staff_id` (last). `pairingStep()` says where to continue after a
  restart: `code`, `owner_pin`, `restore` (also while `restore_step` or the
  owner row is unfinished; meta `restore_done` marks the restore), `done`.
  The PIN is checked before the one-time code is spent. Errors map to
  `code_unknown`, `code_expired`, `code_used`, `throttled`, `offline`,
  `bad_pin`, `error`.
- **Shell state** (`shellState(input, now)`, pure): chip `synced` / `sending` /
  `offline` / `error` (a non-network failure, or rejected or blocked txs);
  banners, most important first, numbers only: `retired`, `revoked`,
  `clock_wrong` (|server - desk clock| over 5 min), `no_backup` (no snapshot and
  no local copy for 7 days), `not_synced` (no good push or pull for 24 h),
  `cloud_ended`, `offline` (only without `not_synced`), `trial` (days left of
  14 from `paired_at`, when the license is not `perpetual`), `trial_over`.
  Mode: `normal`, `read_only` (trial over or revoked), `repair` (integrity
  check failed), `unpaired`, `pairing`.
- **What `status` leaves in meta** (so the shell works offline): `desk_state`,
  `license`, `cloud_until`, `server_offset` (server time minus desk clock),
  `checked_at`. A sync run asks `status` at most every 10 minutes; a `push` or
  `status` 401 `desk_revoked` / `desk_key_invalid` sets `desk_state` = `revoked`.
- **Read-only is enforced in `DeskStore.write`** (throws `read_only`, nothing
  written), not only in the UI. Reads, meta writes, sync and restore still work.
- **Integrity**: `db_integrity_check` runs at the first start of each local
  day (`checkIntegrity`); the day and result are kept in meta
  (`integrity_day`, `integrity_result`) so repair mode survives a restart.
- **Server**: no migration change. `staff_events` kinds `pin_lockout` and
  `owner_pin_used` and the `desk_staff` shape already exist in `rules.ts`, the
  local CHECK and `0035`.

**Tests**: Rust `src/pin.rs` (round trip, wrong PIN, ladder 1/5/30 with a fake
clock, locked tries not counted, `owner_first`, `owner_pin_wrong`, bad PINs
including Arabic digits), `src/db.rs` (`forbidden_table`), `src/backup.rs`
(owner PIN kept in a snapshot restore, copy PINs kept in a local restore);
`test/desksync/{staff,deskState,pairingFlow}.test.ts`;
`test/security/desk_test.dart`.

## W1b UI: the shell, pairing, staff switch, Backup page

Boards (approved, see docs/design.md): Main, Rail, Shell (board 1), Pairing
(board 2), Backup (board 10, the Backup page only). Arabic first (RTL, Cairo);
English works. Strings are `dk.*` in `src/i18n/en.ts` and `ar.ts`; styles are
`src/styles/desk.css` on the dashboard tokens (`.ink` is the board's dark
panel; `--ink`, `--ink2`, `--ink-err` are the only new tokens). Language and
theme come from `core/prefs.ts` (the desk's default language is Arabic; the
Settings screen of W2 will change them).

**What the window shows** (`DeskApp`): pairing until `pairingStep` is `done`;
repair mode when the daily integrity check failed; else the shell, which
starts on the **lock screen** (nobody is signed in until a PIN is typed).

| Screen | Where | States |
|---|---|---|
| Boot | `StateViews.BootView` | opening the data (progressbar), could not open (retry) |
| Pairing 1 of 3 | `PairingView.CodeStep` | 8 code boxes (left to right, invite alphabet in capitals, paste fills all, auto-advance, Backspace goes back) + device name; every error code (`code_unknown`, `code_expired`, `code_used`) puts the message here |
| Pairing 2 of 3 | `PairingView.PinStep` | owner PIN typed twice (pad or keyboard); mismatch starts again; `bad_pin` |
| Pairing 3 of 3 | `PairingView.RestoreStep` | `<progress>` + the steps (download, open, what happened after the copy); `throttled`, `offline`, `error` with a retry; a restart resumes by itself |
| Lock screen / F12 switch | `StaffSwitchView` | staff list (radios) + PIN pad; wrong PIN (tries left); no PIN yet; error; **lockout** with a `role="timer"` countdown (1, 5, then 30 minutes; "another person"); F12 opens it over the shell as a dialog |
| Owner PIN dialog | `OwnerPinView` via `useOwnerGate` | once per action, `owner_pin_used` is logged; wrong or locked PIN; Esc cancels |
| Shell | `ShellView` | rail (Today, Backup, Settings, staff avatar), top bar (gym, date and time, sync chip, staff), banners, the page |
| Sync chip | `role="status"` with a button inside | synced · from N min, uploading N, offline · N waiting, upload stopped; opens Backup |
| Banners | `shellState` order, errors `role="alert"` | retired, revoked, clock wrong, no backup (action: make a copy now), not synced, Cloud ended, offline, trial, trial over |
| Settings | `PlaceholderView` | placeholder until W2 Settings |
| Today, Check-in, Members | see W2b-1 below | the Today of a revoked PC explains the lock |
| Backup page | `BackupView` / `BackupPage` | three layer cards, restore from a local copy (owner PIN), refused txs card with "send a report to support", extra folder (read-only), loading, error with retry, offline, read-only |
| Repair | `RepairPage` | newest local copy goes back after the owner PIN; none: says so |

**Keyboard**: F1 help (G4, `dashboard/src/guide/`; also the Help button at the bottom of the rail); F12 staff switch; digits type into the PIN (Arabic-Indic digits
are mapped to 0-9 by `normalizePin` before `pin_verify` / `pin_set`);
Backspace deletes; Enter confirms; Esc clears the typed digits, then goes back
or closes. Ctrl K focuses the member search (W2b-1). Dialogs reuse `ui/Dialog.tsx` (focus trap, focus returns).

**Read-only** (trial over, revoked): the trial-over banner shows and the
restore is disabled; `DeskStore.write` refuses writes anyway.

**The support report** ("send a report to support") copies text to the
clipboard (`desksync/diagnostics.ts`): app version, desk state, license, mode,
chip, the number waiting, counts by status and server code of the refused txs,
the last sync / copy times and error codes. Never rows, names, amounts, ids or
keys: only values that look like short codes are written. The Backup page says so.

**Secrets**: the PIN and the pairing code live in component state only, are
cleared after every try and on unmount, and are never logged, rendered after
submit, or sent anywhere but `pin_*` / `desk_api/pair`.

**Deferred**: the other rail items (subscriptions, sales, cash, expenses,
reports) with their screens (W2b-2+; check-in, members and the Ctrl K search
landed in W2b-1); choosing the extra backup folder (needs a dialog plugin; the page shows
`desk_meta.backup_extra_dir` and says it is set in Settings) and the link
"move data from the old program" (W5, hidden); the "member photos in the
background" step of the restore (the photos download on the first runs after the restore, W2c-2); the revoked screen's
"start with a new code" button (needs an un-pair flow); the staff-PIN
management (W2 Settings).

**Tests**: Vitest `test/desk-shell.test.tsx`, `desk-pairing.test.tsx`,
`desk-backup.test.tsx` (every view in every state, keyboard flows, lockout
with fake timers, owner dialog, pairing steps and error codes, restore resume,
backup restore, report content, banner order, RTL, read-only; harness
`test/deskHarness.tsx`). Playwright project **desk** (`e2e/desk-*.spec.ts`,
`vite build --mode desk` served on :4174) runs the real desk bundle in Chromium
with a fake Tauri bridge (`e2e/fixtures/desk.ts`: `window.__TAURI_INTERNALS__`
backed by node:sqlite with the app's migrations, the fake PIN and backup
commands, and `page.route` for `desk_api`): pairing, shell, backup, and
`desk-a11y.spec.ts` (axe wcag2a/aa/21a/21aa, Arabic and English, light and
dark, 1366x768, every screen above). The dashboard job in `ci.yml` runs them
with `npm run e2e`.

**Demo & post**: left for when the check-in screen lands (the first screen
that is worth a video).

## W2a — desk data: customers, packages, settings, staff, subscriptions, check-in (`src/desksync/`, no UI yet)

Pure TypeScript on top of `DeskStore` (every write is one transaction through
`store.write`, so the rules, outbox and chain apply). The UI (boards 3/4/5/11)
comes in W2b. Rules and derived values: docs/designs/gym_desk.md §6.3.

| Module | What it does |
|---|---|
| `errors.ts` | `DeskError(code, field?)`; the message is the code, user text is never echoed |
| `ctx.ts` | `DeskCtx` (store, clock, newId), `Actor` (`staff`, `ownerApproved`), `requirePermission`, `requireOwner`, `ownerStaffId`. `ownerApproved` is set by the UI only after `StaffSession.ownerApprove()` returned true (that call logs `owner_pin_used`) |
| `text.ts` | `cleanText`, `cleanInt`, `cleanPhone`, `normalizeBarcode`, `searchKey`, `toLatinDigits` |
| `days.ts` | `YYYY-MM-DD` arithmetic in UTC, `localDate`, `businessDate` (gym time zone) |
| `settings.ts` | the `settings` row (`id = 'gym'`): load with defaults, owner-only save |
| `packages.ts` | list / get / owner-only save |
| `staffAdmin.ts` | owner-only staff rows, permissions, PIN setting through Rust |
| `derive.ts` | pure views: end date, days left, sessions left, status, debt |
| `queries.ts` | bulk loaders (5 queries per 500 customers), used by lists and check-in |
| `customers.ts` | create (barcode), edit, archive, anonymize, find, list with tabs, overview |
| `subscriptions.ts` | quote, sell (+ payment, one tx), freeze, unfreeze, extend, void |
| `checkin.ts` | check-in by barcode, override, void, today's list |

**Derived values** (never stored): end date = start + package days − 1 + extended
days + closed freeze spans (freeze date up to the unfreeze date − 1); an open
freeze hides the end date and counts days left at the freeze date; sessions left
= package sessions − non-voided `ok`/`override` check-ins (null = unlimited);
status, first match: `voided`, `frozen`, `not_started`, `expired` (today > end;
the end date itself is still active), `no_sessions`, `active`; debt = non-voided
subscriptions + non-voided credit sales − payments + refunds allocated to them.

**Permissions per action** (the owner role passes all; `ownerApproved` = the owner
PIN was entered for this one action):

| Action | Needs |
|---|---|
| create / edit / archive customer, check in | any active staff |
| anonymize customer, save settings, save package, save staff, extend | owner (or owner PIN) |
| sell, freeze, unfreeze | `subscribe` |
| discount above the limit | `discount_over_limit` (else `discount_limit`); `discount_approved_by` is the actor, or the owner row for a PIN approval |
| freeze past `max_freeze_days` | owner (else `freeze_limit`) |
| void subscription, void check-in | `void` |
| override check-in | `check_in_override` |

**Barcode rule**: `A` + 8 digits. The next number is the larger of meta
`next_barcode` and 1 + the highest existing `A########` (a restore without a
snapshot has no counter); the counter is written in the same transaction as the
customer. Past `A99999999` the create fails (`out_of_range`, field `barcode`).
Imported barcodes that do not match the pattern are kept and ignored for the count.

**Settings defaults**: time zone `Africa/Cairo`, discount limit 10 %, cash
difference alert 5000 piastres (50 EGP), empty receipt header and templates.
Until W3 (cash sessions) the business date is the local date in that zone and
`cash_session_id` is null.

**Double scans**: check-ins (and overrides) run one at a time per desk, so a
scanner that reads the same card twice in a few ms lets the customer in once.

**Read-only guard**: `store.write` refuses with `DeskRuleError('read_only')` when
the trial is over or the desk is revoked; no W2a function writes around it.

**Analytics**: none on the desk. Migration `0004_desk_indexes.sql` adds the
lookup indexes (customer subscriptions, payments, check-ins by customer/date).

## W2b-1 — Today, Check-in, Members (boards Main, 3 CheckIn, 4 Customer)

Built on the W2a logic; no business rule lives in the screens. Files:
`src/desk/` `TodayPage/View`, `CheckInPage/View`, `MembersPage/View`,
`MemberPanelView`, `MemberFormPage/View`, `ActionDialog` (reason / confirm),
`errorText`, `memberText`, `pageEnv` (what the shell gives each page), and
`ShellPage` (route state, shortcuts, notices). Strings are `dk.*` (ar + en).

| Screen | What it shows | States |
|---|---|---|
| Today | header + "N checked in so far", buttons New member (F3) / Check in (F2), tiles Check-ins, Active subscriptions, Ending this week (dark tile), the last 8 check-ins (refusals too; "All check-ins" opens Check-in), the live Subscriptions card (donut: active / frozen / ended / no sessions left) | loading, error with retry, no members yet ("Add your first member" + F3), no check-ins today |
| Check-in | scan field (autofocus, F2), scanner-ready line, result card for each outcome, today's list with tabs All / Override / Refused (counts), void per row | loading and error with retry (the list), empty list, read-only (field and buttons off) |
| Members | total, search (name with Arabic letter folding, phone digits, card number; "N results"), tabs All / Active / Ending soon / Ended / Owes money with counts, table (name + card, package, status chip, debt), member panel (avatar, phone · card, status line, stats: package, visits this month, debt; Edit / Archive / Delete; tabs Subscriptions / Payments / Attendance / Notes; the anonymize note) | loading, error with retry (list and panel), no members yet, no match, empty tab, deleted member (read-only panel), read-only |
| Member form | dialog (`ui/Dialog.tsx`): name (required), phone, gender (none / male / female), birth year, notes; Enter saves, Esc cancels; field errors under the field (`role="alert"`) | create shows the new card number (`A0000xxxx`) in the notice and opens the member page; edit |

**Result card outcomes** (`CheckInOutcome` of `checkin.ts`): allowed, already in
("Already in at 5:02", no session used), let in by override, refused (ended /
frozen / no sessions left / no subscription / not started yet), unknown card
("New member"). The customer block has name, card, phone, package, end date
and days left (or "12 of 12 sessions", "Frozen since 3 December", "Ended 4
days ago") and a debt tile when the member owes. The scanner types fast and
ends with Enter: card-like text (`A…` / digits, at least one digit) goes to
`checkInByBarcode`; anything else is a name search (max 8 matches to pick
from, then `checkInCustomer`). A card-like number that is unknown but is all
digits (a phone number) shows its owners if any. The field is cleared and
refocused after every result, and a second Enter while one check-in runs is
ignored (one write per scan). The field takes at most 100 characters.

**Shortcuts**: F2 Check-in (cursor in the scan field, also from another field),
F1 help, F3 new member, Ctrl K member search (Enter opens Members with the query, Esc
clears), F4 member page of the card, F8 let in on a refused card, F12 staff
switch (W1b). Every one is off behind a dialog; F4 / F8 are also off while
typing in another field (the scan field counts as the card, so the scanner
keeps working).

**Permissions and the owner PIN**: let in by override needs
`check_in_override`, void needs `void`; without it the button still shows and
the owner PIN is asked once for that action (`useOwnerGate`, logged as
`owner_pin_used`), then the reason dialog (required, up to 200 characters)
runs the action with `ownerApproved`. Deleting a member (`anonymizeCustomer`)
always asks the owner PIN unless the owner is signed in, then a confirmation
with the board's note ("deleting hides name, phone and photo; the money stays
in the accounts"). Adding and editing a member needs no permission. Archive
shows a notice with Undo (there is no archive list yet, so Undo is the way
back). Errors are mapped to short sentences (`errorText.ts`); codes,
messages and stacks are never shown.

**Read-only** (trial over, revoked): the scan field, New member, Edit, Archive,
Delete, Let in and Void are disabled (F3 says why); lists and search work. The
store refuses the writes anyway.

**Logic added in `src/desksync/`**: `customerCheckIns(store, id, limit)` (newest
first, voided flagged); `todayStats(ctx)` (one bulk pass; live customers only;
each counted once by `pickForCheckIn ?? latest`; also `members`, the number of
live customers, for the empty state); `customerOverview` subscriptions now carry
`pkgSessions`.

**Left out on purpose** (no dead buttons): the income tile, "the till is open"
text, the packages card and the alerts card (W3 / later / W4); "Collect",
"Renew", "Unfreeze", Freeze (W2b-2 / W3); print card (now W2c-1, below); Azm link code (W6);
WhatsApp reminder (later); member photos. Money shows as `200 EGP` /
`200 ج.م` and digits are 0-9 in both languages, like the rest of the app.

**Tests**: Vitest `test/desk-today.test.tsx`, `desk-checkin.test.tsx`,
`desk-members.test.tsx`, `desk-format.test.ts`, `test/desksync/customers.test.ts`
(`todayStats`) and `checkin.test.ts` (`customerCheckIns`); Playwright
`e2e/desk-checkin.spec.ts` (add a member, scan, scan again, override with the
owner PIN, void), `desk-members.spec.ts` (search, tabs, edit, archive, delete),
and every new screen and state in `desk-a11y.spec.ts` (ar + en, light + dark,
1366x768). The fake Tauri bridge has test-only `member()` / `sellTo()` helpers
standing in for the sale screen (W2b-2).

## W2b-2 — Subscriptions and Settings (boards 5 and 11)

**Subscription / sale screen** (`SubscriptionPage` + `SubscriptionView`, pure math in
`sale.ts`). Opened with "Renew" / "New subscription" (F5) from a member's panel or
from the check-in result of a refused member; the rail keeps Members lit. It shows
the active packages (the last package of the member is pre-selected), the start date
(a renewal starts after the current one ends), coach, discount in EGP, payment
method (cash, card, wallet), the amount paid now (default: all) and a dark summary
with the debt. Money is typed in pounds and stored in piastres (`parseMoney`, no
float maths). Confirm is Ctrl+Enter, Esc goes back to the member. The side card
freezes, unfreezes, extends (owner PIN) and voids (reason required) the current
subscription. Archived or deleted members open as "not available".

**Owner PIN**: a discount over the limit, a freeze past the package limit, extend
days and a subscribe by a person without the permission each ask the owner PIN
(`env.requestOwner`); the owner never gets asked. A plain confirmation dialog starts
with focus on Cancel (the dialog's safe default); a dialog with a field starts in it.

**Settings** (`SettingsPage` + `SettingsView`, `PackageFormView`, `StaffFormView`):
left navigation, then Packages (add, edit, activate or deactivate), Staff and
permissions (nine permissions, active flag, PIN set and change), discount limit and
alerts (time zone list), receipt header and footer, and appearance. Every save by a
non-owner goes through the owner PIN; a new staff row is approved by verifying the
owner PIN typed in the dialog first. The staff list of the switcher reloads after a
change. PINs are never logged or shown.

**Appearance**: "reduce effects" is kept on this PC only (`localStorage`
`azm.desk.reduceEffects`, read and written by `core/prefs.ts`, class `dk-reduce` on `<html>`); it is not synced.

Not yet: products, WhatsApp, receipt printing (W3). No analytics events.

## Member cards (W2c-1) — print card dialog and the A4 sheet (boards CardPrint, CardSheet)

**What prints.** A4 portrait, 2 columns x 4 rows of cards 85.6 x 54 mm (bank card
size) with 4 mm gaps, centred, a header line (gym, "Member cards", "Cut along the dashed
line", the date) and a footer ("85.6 x 54 mm (bank card size) - 8 per sheet"). A card:
dark top band (gym name + "Member card"), a 17 mm photo box (the member's photo, or the
initial when there is none, W2c-2), the name (`dir="auto"`, one line, ellipsis), a Code 128 barcode
with its text (`dir="ltr"`, letter-spaced) and a QR of the same value on the end side,
and "Show the card at the door - or the card in the Azm app". Dashed 1 px cut line, black
on white; the band prints with `print-color-adjust: exact`. Empty slots print nothing.

**Print card dialog** (`CardPrintDialog.tsx`, opened from the member panel's "Print card"
button; deleted members have no actions at all): the card at real size on one side, "Place
on the sheet" on the other: 8 slot buttons (`aria-pressed`) numbered 1-8 in reading order,
for finishing a sheet printed before. Picking slot N greys out 1..N-1 (line-through,
`aria-disabled`, still focusable; clicking one selects it instead) and the hint adds "The
first N-1 are used." The chosen slot is remembered for this computer session in module
memory (no storage): the next dialog opens on the slot after the last printed card, 8
wraps to 1. **Ctrl+P** while the dialog is open is Print (the browser's own print is
prevented); **Esc** cancels. The dialog closes after printing and the status line says
how many cards were sent.

**Batch.** Members rows have a checkbox ("Select <name>") and the table head a select-all
for the visible rows (half-ticked when some are). With at least one ticked, a bar shows
"N selected - M A4 sheets" with "Print N cards" and "Clear". Batch printing starts at slot
1, 8 per sheet, in list order. The selection clears when the search or the tab changes.

**How it prints.** The sheet (`CardSheet`, root class `dk-print`) is rendered into a
`div.dk-print-host` on `document.body` only while printing: set the data, wait one frame,
call `deps.print()` (`window.print()` in the app, injected so tests can spy on it), then
remove the sheet (also on `afterprint`). On screen `.dk-print` is hidden; in `@media print`
everything else in `body` is hidden, and `@page` is A4 with margin 0. The print window
should be used at A4, actual size (100%), no printer margins. The Code 128 encoder
(`code128.ts`, subset B, printable ASCII 32-126, up to 40 characters) and the QR path
(`qrSvg.ts`, `qrcode-generator`, level M) are pure and drawn as SVG, so nothing is
fetched and no HTML is injected.

**Tests**: Vitest `desk-code128.test.ts` (table, checksum, round trip through a test
decoder, refusals), `desk-qr.test.ts`, `desk-card.test.tsx` (dialog, slots, Ctrl+P, Esc,
slot memory, batch, sheet, hostile names); Playwright `e2e/desk-card.spec.ts` (ar + en: one
card from slot 3 with print media emulated, Ctrl+P, 9 members on 2 sheets) and the two new
screens in `desk-a11y.spec.ts`. No analytics events.

### Card as a picture on WhatsApp

Next to Print the card dialog has "Send on WhatsApp" and "Save as picture"
(`cardImage.ts`, `MembersPage.tsx`). The card is drawn as a 1712 x 1080 px PNG (85.6 x 54 mm
at 20 px/mm) on a 2D canvas, the same layout as `MemberCard` (band, photo or initial, name,
Code 128 bars, code, QR, door note), mirrored in Arabic. WhatsApp chat links carry text only,
so: the PNG is copied to the clipboard (`navigator.clipboard.write`), the member's chat opens
with a short text (`open_whatsapp`, Windows only), and the notice says to press Ctrl+V in the
chat and Send. If the copy fails WhatsApp is not opened (the notice says to save the picture
and attach it). The button is disabled, with the reason shown, when the member has no number
`waNumber` accepts. "Save as picture" calls the Rust command `save_card_image`
(`src-tauri/src/card_image.rs`): it checks the PNG signature and 5 MiB, names the file
`azm-card-<barcode>.png` (barcode reduced to `A-Za-z0-9-`, 32 characters; `-2`, `-3` ... up to
99, never overwriting), writes it with `create_new` into the OS Downloads folder only (no path
comes from the webview) and answers just the file name. Errors are fixed words (`too_large`,
`not_png`, `no_downloads`, `write_failed`); nothing logs a path. One picture action runs at a
time (`busy`). The picture is as sensitive as the printed card (name, member code, QR): it
goes only to the member's own number, and the file stays in the PC's Downloads folder. No
analytics events. Tests: `test/desk-card-image.test.tsx` (geometry, dialog, flows, mocked
canvas), `e2e/desk-card.spec.ts` (real canvas, a11y), Rust unit tests in `card_image.rs`.

## Member photos (W2c-2) — board Photo

**Taking one.** The member panel's avatar shows the photo (or the initial), with
"Photo" / "Remove photo" buttons. "Photo" opens the dialog (`PhotoDialog.tsx`): live
webcam preview with an oval guide, **Space** takes, **Enter** uses, **Esc** cancels,
a camera picker when there are several, "Retake", and "From file..." (JPEG or PNG up to
10 MB). No camera, blocked camera and a camera error each have a message that still
offers Try again and From file. The picture is cropped to the centred square, scaled to
480 x 480 and encoded as JPEG (quality 0.85 down to 0.45 until it is at most 80 KB).
Tracks are stopped when the dialog closes (the camera light goes off). Only owners and
staff who may edit members can change a photo; read-only roles see no buttons.

**Storage and sync.** The file is saved by the Rust commands `photo_save/read/delete/list`
(`src-tauri/src/photo.rs`: lowercase UUID names, JPEG magic check, 1..=200000 bytes,
atomic write). `customers.photo_id` changes through a normal synced op; the bytes go
through the local-only queue `photo_queue` (migration 0005) to the private `desk-photos`
bucket by signed URL (`photo_put_url`, `photo_get_url`). Uploads and downloads run after a
good push and pull; backoff is 1 min, 5 min, 30 min, then 2 h; a 402 stops the run
(Cloud expired); an HTTP 409 counts as sent. A PC downloads the photos it lacks (10 per
run). The Backup page shows "N photos waiting for the internet" (`dk-photos-waiting`).

**Where photos show.** Panel avatar, the member list rows, the check-in result card and
its match rows, and the member card (print dialog and A4 sheet). Object URLs live in a
shared LRU of 200; a photo on screen is never evicted.

**Backups.** Local copies write `<copy>.photos` (container `AZMPH1`, sealed with the copy's
key) next to the copy, in the backups folder and the extra folder; restoring a copy
restores its photos when the companion opens, otherwise the current photos stay. Pruning
a copy removes its `.photos` file. Cloud snapshots carry no photos.

**Deleting.** Removing a photo or anonymising a member deletes the local file and the
queue row at once. The cloud file is deleted by `admin_retention` (daily) once no live
customer uses it and it is older than 24 h; the response adds `photos_deleted`.

**Tests**: Rust (`photo.rs` 7, `backup.rs` 2 more), Deno `handler.test.ts` (6 photo cases),
Vitest `test/desksync/photos.test.ts`, `test/desk-photo.test.tsx`; Playwright
`e2e/desk-photo.spec.ts` (ar + en) and 4 screens in `desk-a11y.spec.ts`. No analytics events.

## W3a — Cash, expenses, debts (boards 6, 7 and the payment dialogs)
- **Code**: `src/desksync/cash.ts` (open and close a shift, the report, past shifts),
  `payments.ts` (collect a debt oldest first, refund, a member's payments),
  `expenses.ts` (record, void, period lists); `src/desk/CashPage.tsx` / `CashView.tsx`,
  `ExpensesPage.tsx` / `ExpensesView.tsx`, `AmountDialog.tsx` (collect, refund and open-shift
  dialogs), `printHost.tsx` (shared by the card sheet and the shift report).
- **Flow**: open a shift with a float; sales, collections and drawer expenses are stamped with it;
  closing counts the drawer, shows the difference live (a note is needed when it is not zero;
  a difference over the alert limit is flagged in past shifts), prints the report, makes a local copy
  and asks for a snapshot. With no shift open, a banner on Today, Check-in and Members offers to open one.
- **Permissions**: `cash`, `expenses`, `void` (refund and void), `subscribe`/`sell` (collect);
  without the permission the owner's PIN is asked once.
- **Not here**: sales of products, the cashier and purchases are W3b.
- **Tests**: Vitest `test/desksync/{cash,payments,expenses}.test.ts`, `test/desk-cash.test.tsx`;
  Playwright `e2e/desk-cash.spec.ts`, `e2e/desk-expenses.spec.ts` (ar + en) and 11 screens in `desk-a11y.spec.ts`.

## W3b — Sales and purchases (boards Sales, Expenses "buy stock", Settings "products")
- **Code**: `src/desksync/products.ts` (add/edit, list with stock, barcode lookup, stock count),
  `sales.ts` (sell, void, last sale, receipt data, a customer's credit sales), `purchases.ts`
  (buy stock); `voidExpense` reverses the stock of a voided purchase; `payments.ts` allocates debt
  payments to credit sales after subscriptions; `src/desk/SalesPage.tsx` / `SalesView.tsx` (the
  cashier and the customer picker), `ReceiptView.tsx` (80 mm receipt), `ProductFormView.tsx`, the
  products section of Settings and the "buy stock" card of Expenses.
- **Flow**: scan or click products into the bill, pick a customer (needed for credit), type a
  discount, press Cash (F9), Card or Credit; the bill clears and a notice offers "Print receipt". The
  last sale of the business day shows with Void sale (needs `void`, with a reason) and Print receipt.
  Stock is the sum of stock moves; Settings → Products has Edit and Count (needs `stock`).
- **Permissions**: `sell` (cashier), `discount_over_limit` (discount past the limit), `void`
  (sale and purchase voids), `stock` (count, buy stock); products themselves are owner only.
  Without the permission the owner's PIN is asked once.
- **Deviations from the board**: only the "All" chip (no category column); selling more than the stock count
  needs the owner PIN (one PIN for the whole sale; the basket shows the exact shortfall per product,
  stock below zero shows as "n short", never a minus); the English rail label is "Sales" (the Arabic one is "الكاشير").
- **Drawer rule**: a drawer expense larger than the open shift's expected cash shows "The drawer has only X — Y short" under the amount and needs the owner PIN (`expense_over_drawer`); the Cash page shows a negative expected amount with its minus and a warning.
- **UI notes (2026-12-17)**: money is rendered by `src/desk/Money.tsx` (number isolated left-to-right, unit in the page direction; never inside `.num`); numeric table columns align to the start like their headers; count strings use `src/i18n/plural.ts` (Arabic one/two/few); the WhatsApp editor inserts chips with `execCommand` (native undo) plus an Undo button.
- **Keys**: F9 cash, Esc clears the search, Delete removes the line in focus.
- **Tests**: Vitest `test/desksync/{products,sales,purchases}.test.ts`, `test/desk-sales.test.tsx`;
  Playwright `e2e/desk-sales.spec.ts` (ar + en) and 7 screens in `desk-a11y.spec.ts`.

## Owner web: Desk page and reports permission (W4a)

- **Page**: `/g/:gymId/desk` in the web dashboard, owner only (nav link "Front desk"; a captain,
  even with every permission, gets the not-found page). It shows the paired PC (name, Working or
  not, relative last sync, held transactions only when above 0), "Move to a new PC" / "Set up the
  front desk" (makes a pairing code through `desk_pairing_create`, shown as `XXXX-XXXX` with a
  10:00 countdown that starts when the code arrives; copy button; "make a new code" after expiry)
  and "Lock this PC (stolen / lost)" behind a confirm dialog (`desk_revoke`). Loading, error with
  retry, offline (buttons disabled) and no-desk states. Code: `dashboard/src/desk-owner/`.
- **Left out**: "last backup" and "waiting to upload" — `gym_desk_status` returns neither.
- **Permission `desk_reports`** (migration `0036_desk_reports.sql`): the 5th captain permission,
  off by default and not part of any preset (`presetOf` ignores it; presets keep the owner's
  choice). Staff access panel: separate "Money and reports" checkbox. `private.can_reports(gym)`.
  The web Today and Alerts pages read it (W4b); the desk and the app do not.
- **RPCs** (all `security definer`, `search_path = ''`, anon revoked, `forbidden` 42501 without
  the permission): `report_today(gym)` (money in/out by method, refunds, cash session, check-ins
  by hour, new subscriptions and renewals, expiring this week, debts, up to 3 attention items),
  `gym_alerts_list(gym, before, limit)` (keyset pagination, limit 1..100) and
  `gym_alert_seen(gym, ids[])` (max 200). Business day and subscription end follow
  `desk_settings.time_zone`. For captains there is no customer name/phone/photo, and alert refs
  lose `customer_id`, `member_id` and `membership_id`; `held` is 0.
- **Activity**: new kinds `desk_pairing_created` and `desk_revoked` (group "Front desk").
- **Analytics**: the dashboard has no analytics layer, so no events were added.
- **Tests**: `supabase/tests/desk_reports.test.sql` (124), `staff_permissions.test.sql`;
  dashboard `test/desk-owner-api.test.ts`, `desk-owner-ui.test.tsx`, `staff-access-ui.test.tsx`;
  Playwright `e2e/owner-desk.spec.ts` (en, ar, axe) and a case in `e2e/staff-access.spec.ts`.

## Owner web: Today and Alerts (W4b)

- **Who sees what**: `/g/:gymId/today` and `/g/:gymId/alerts` open for the owner and for a captain
  with `desk_reports` (`canReports`); any other captain gets the not-found page and no nav items.
  The two nav items come first in the menu. A captain with only `desk_reports` now lands on Today
  (landing order: Members, Exercises, Today, "no access yet"); the owner still lands on Members.
  The Desk page, the "set up the desk" link on Today and the held records stay owner only.
- **Today** (`TodayPage.tsx`, `report_today`): gym name and business date, the desk line
  ("Front desk connected - 2 minutes ago", "never synced", or "No front desk PC yet"), "as of the
  last sync", the money-in card (total, subscriptions, sales, debt payments only above 0, money out
  as a negative, refunds only above 0, a row per method above 0), four KPI tiles (check-ins with the
  change from yesterday, new subscriptions with renewals and new, expiring this week, debts), the
  cash card (expected in the drawer and who opened it, or "No shift open"), 24 CSS bars of check-ins
  by hour (`role="img"` with the busiest hour in its label, no chart library) and "Needs your
  attention" (up to 3 alerts and a link to the Alerts page). Refresh button (disabled offline or
  while loading); the page also reloads when the tab becomes visible again, at most every 30 s, and
  keeps the last good numbers on screen while it refreshes.
- **Alerts** (`AlertsPage.tsx`, `gym_alerts_list`, `gym_alert_seen`): "Needs a decision - N" (unseen
  alerts, plus one when there are held records), chips "Unseen" (default) and "All" (a client-side
  filter of the loaded pages), newest first, "Load more" while the server has more, a "Seen" button
  per alert and "Mark all seen" (the loaded unseen ids, in chunks of 200). A failed mark shows a
  notice and keeps the alert unseen.
- **Held records** ("Records from the old PC", owner only; `desk_held_txs`, `desk_held_decide`):
  one card per PC name with the number of records, the payment total, the table counts
  (subscriptions, sales, expenses, payments, check-ins, other) and the time range. "Add them" and
  "Reject them" each open a confirm dialog with the count and the amount. Confirming decides each
  batch one at a time, oldest first, with progress "3 / 12" and the buttons disabled; the first
  failure stops it, reloads both lists and says how many batches were done. A `late_ops` alert has a
  "Review" button that scrolls to and focuses the held card. A captain's page never calls
  `desk_held_txs`.
- **Alert texts** (`alertText.ts`): English and Egyptian Arabic titles for all 20 kinds; a cash
  difference reads "Drawer is short" for a negative amount and "Drawer is over" for a positive one.
  Staff names and reasons are plain text inside `<bdi>`, cut to 120 characters; the `refs` ids are
  never shown. Money: piastres / 100 through `desk-owner/money.ts` (the desk's formatter).
- **Failures**: `not_deployed` (the RPCs are missing) shows "Reports aren't set up yet" or "Alerts
  aren't set up yet"; `core/failure.ts` now keeps that reason for the typed server failure.
- **Left out**: an unseen badge in the nav and any polling from the shell (Web Push in W7); the
  same pages inside the desk app (`reports` permission), a later phase.
- **Analytics**: none (the dashboard has no analytics layer).
- **Tests**: `test/desk-owner-money.test.ts`, `desk-owner-alert-text.test.ts`,
  `desk-owner-reports-ui.test.tsx`, cases in `router`, `permissions`, `ui` (nav) and `failure`
  tests; Playwright `e2e/owner-reports.spec.ts` (owner flows, held records, captain, phone width,
  ar, axe).

## W5 - Import from the old program and Go live (`src/importer/`, `src/desk/Import*.tsx`)

The owner moves members, subscriptions and payments from the old Access
program, checks the numbers, then presses "Start working". Reached from the
Backup page (owner PIN), not from the rail. Imported rows are normal desk
transactions (`DeskStore.write`, the shared rules, the sync chain): no SQL or
server change.

- **Reader.** `mdb-reader@3.2.2` + `buffer@6.0.3` (exact, checked 2026-12-14, OSV clean) run in a same-origin module Worker (`worker.ts`); the desk CSP's `default-src 'self'` covers it, so the CSP is unchanged. The importer and its two dependencies load only on the desk through a dynamic `import()` (`ImportLoader`): the web dashboard build is byte-identical. A small `bufferShim.ts` gives the worker `Buffer` and a minimal `process`.
- **Files.** `.accdb` / `.mdb`, at most 200 MB (checked before reading), magic bytes checked, text cleaned (`tidy`: control and bidi characters removed, capped). Typed errors: `too_big`, `empty`, `password`, `corrupt`, `not_access`. A file with a password is refused with a message to remove it in Access first.
- **Mapping.** The generic mapper guesses the members, subscriptions and payments tables and columns from names (Arabic and English synonyms) and shows them under "Columns" so the owner can change any. A pilot-specific mapper becomes a second entry in `MAPPERS` once Q3 is answered.
- **Plan.** `buildPlan(db, mapping, existing, today)` is pure and fast (5,000 members and 20,000 subscriptions in under 2 s). Members get `source = 'import'`, `source_id = 'm:<key>'`; the old card number becomes the barcode when it is free, else a new desk number. Packages are reused by name or created hidden (`active = 0`, `private = 0`, "Old package" for rows without one). Subscription length: end - start + 1, else the days column, else the package days (1 to 3650); sessions left become the session count, zero sessions left ends yesterday. Payments come from the payments table (oldest subscription first, the rest on the newest) or, without one, from paid / price - remaining. The debt check compares the desk's debts with the file's "remaining" column.
- **Run.** `runImport`: packages in one transaction, then one transaction per member, owner actor, progress "N of M". Re-import is idempotent: `import_index` (meta) keeps a hash per member; a changed member is voided (`import_replaced`) and rewritten; a member missing from the file is archived only if the desk has no rows of its own for them; desk-made members are never touched. The report in `import_last` has counts and a time only.
- **Go live.** Step 4 needs the owner PIN and a confirmation, sets `go_live_at` and closes the import (`ImportError('live')`). Before it, the shell shows a "Parallel run" chip and the Backup page an import card; after it, "Live since <date>" and the last report.
- **Tests.** `test/importer/*` (values, guessing, plan, run, reader on `test/fixtures/import/`), `test/desk-import.test.tsx`, `e2e/desk-import.spec.ts` (ar + en) and two import screens in `e2e/desk-a11y.spec.ts`.

## Owner web: Money by date range (N3a)

Spec: [`docs/designs/money_reports.md`](../designs/money_reports.md). Migrations `0037_desk_lookup_indexes.sql`
(14 named indexes) and `0038_report_range.sql` (`report_range`). Docs checked 2026-12-14 (PostgreSQL 16
`EXPLAIN` and `statement_timeout` behaviour, Playwright, WCAG 2.1 AA).

- **Who**: `/g/:gymId/money` (nav "Money", between Today and Alerts) for the owner and a captain with
  `desk_reports` (`canReports`); anyone else gets the not-found page and no nav item.
- **Ranges**: chips Today, Yesterday, This week (starts Saturday), Last week, This month, Last month and
  Custom (two dates, at most 366 days, not before 2020-01-01, not after tomorrow). The range is in the address
  (`?from=&to=`); a bad or too long one falls back to "This month". The comparison is the same number of days just
  before (`previous`; none when there is no room before 2020).
- **Page**: money card (net, in, refunds, money out, stock purchases, by method) with the change from the previous
  period (good/bad colours reversed for money out and refunds), a CSS bar chart (`role="img"`, left to right in
  Arabic, weekly bars above 62 days), a per-day table (a list on a phone), categories of money out (owner only),
  subscriptions sold (new/renewals, top packages), top products, cash sessions (flagged difference, notes owner only,
  "showing the newest 200" note).
- **CSV** (owner only): one file per table (days with a total row, categories, packages, products, sessions) named
  `azm-money-<table>-<from>-<to>.csv`; UTF-8 BOM, CRLF, amounts in EGP with 2 decimals. A text cell starting with
  `=`, `+`, `-`, `@`, tab or CR/LF (after skipping invisible and bidi characters) gets a leading `'`. Notes are never
  exported.
- **States**: loading, empty, error with retry, `not_deployed` ("Reports aren't set up yet"), offline (the numbers stay,
  refresh is off). An in-memory cache (5 entries, 5 minutes) per page; Refresh clears it.
- **Analytics**: none.
- **Tests**: `test/money-ranges.test.ts`, `money-api-csv.test.ts` (also checks the fixture JSON equals the one embedded
  in the pgTAP file), `money-ui.test.tsx`; Playwright `e2e/owner-reports-range.spec.ts` (desktop and phone, en and ar,
  axe); `supabase/tests/report_range.test.sql` (84 tests); `scripts/perf_reports.sh` (CI step "Money report performance").

## W6a - Gym card links and check-in from the app (migration 0039)

Server, desk and owner web only; the Azm app side is W6b (done: [gym_card.md](gym_card.md), flag `gym_card`). Design: `docs/designs/gym_desk.md` §6.14.

- **Server** (`supabase/migrations/0039_gym_card_links.sql`, pgTAP `supabase/tests/gym_card_links.test.sql`):
  tables `desk_customer_links`, `gym_checkin_codes`, `checkin_requests` (server-owned, RLS on, read-only
  for `authenticated`; the trainee reads own rows, the owner the gym's), `desk_link_codes` and
  `gym_card_attempts` (no policies, no grants). `check_ins` gains `source` and `request_id`. RPCs:
  `desk_link_code_create` (service role, via `desk_api` route `link_code`), `link_gym_card`,
  `unlink_gym_card`, `my_gym_card`, `checkin_request`, `checkin_code_rotate`, `checkin_code_print`,
  `checkin_far_alert_set`. `desk_pull` also returns links and requests; `desk_apply_tx` marks the request
  `recorded` when a check-in with its `request_id` is applied; the silent-desk cron expires old
  requests and raises `app_checkin_pending` and `app_checkin_far`.
- **Desk** (`dashboard/src/desksync/`): `applyPulled` stores the two server-owned tables (local
  migration `0006_checkin_source.sql`, allow-listed columns, never the outbox); `recordPendingRequests`
  (`appCheckin.ts`) runs after each pull and turns each pending request into the official check-in with
  the same decision as a scan, the request's own time and day, as the owner staff row; once per request
  (unique `request_id`), "already in" and archived customers are marked, an unknown customer stays pending;
  the new rows are pushed at once. `links.ts` asks `desk_api` for a link code. Member page: "Link to Azm app"
  (any active staff, not read-only) shows the code once (24 hours, single use) and says why when offline,
  not synced, throttled or the PC is not the active desk; a "Linked to Azm" badge when pulled. Today and
  Check-in lists show "From the app", the photo, and a flag when the app's hint differed from the desk's result.
- **Owner web**: Desk page card "Self check-in QR" (confirm, new code, QR shown once and printed with
  English and Arabic text, last print date, far-alert switch); member page shows "Gym desk card" with
  Unlink (confirm) when the member is linked; the `app_checkin_pending` alert shows a count.
- **Analytics events**: none (the dashboard and desk have no analytics layer).
- **Tests**: `test/desksync/appCheckin.test.ts`, `test/desk-applink.test.tsx`,
  `test/desk-link-repo.test.ts`, owner QR cases in `test/desk-owner-ui.test.tsx`, link cases in
  `test/members-ui.test.tsx`; Playwright `e2e/desk-applink.spec.ts`, `e2e/owner-desk.spec.ts`; Deno
  `desk_api` and `_shared/desk` tests.

## Desk reports (N3b)

Spec: [`docs/designs/money_reports.md`](../designs/money_reports.md) §6.4. SQLite migration `0008_report_indexes.sql`
(`payments`, `expenses`, `sales` by `business_date`, `subscriptions` by `created_at`; non-unique, so MIN_BINARY does
not move). Checked 2026-12-15 (SQLite `CREATE INDEX IF NOT EXISTS`, the migration lint of `scripts/check_migrations.mjs`).

- **What**: the owner web's Money report on the desk, read from the local database (`src/desksync/reports.ts`,
  `reportRange(ctx, from, to, prev, owner)`), the same numbers as the server's `report_range` (migration 0038).
  The presentation is `src/desk-owner/MoneyView.tsx` (data and callbacks only), shared with the web page
  (`MoneyPage.tsx` keeps loading, cache and the address); the desk page is `src/desk/ReportsPage.tsx`. One rule
  set, one fixture: `supabase/tests/fixtures/money_cases.json` runs on the server (pgTAP) and on the desk
  (`test/desksync/reports.test.ts`). Payments are told apart with `paymentKind(…, subsByTx, salesByTx)`; the cash
  sessions use the rules of `pastShifts` (`shiftDifference` in `cash.ts`, current `cash_diff_alert`, null counted
  is 0, business date of the opening, at most 200 then `cashSessionsTruncated`); a bad range is
  `DeskError('invalid', 'range')` (same limits: 366 days, not before 2020-01-01, not after tomorrow, the previous
  period must end before `from`).
- **Gate**: the rail item "Reports" (nav `dk.nav.reports`) opens the page at once for staff with `reports` (and the
  owner); anyone else is asked for the owner PIN (`reports_open`, "Viewing money reports"). A refused PIN leaves
  the person on the page they were on. The PIN opens it for that person only until another person signs in
  (`reportsFor` in `ShellPage.tsx`, like Follow-up).
- **Shape**: expense categories and cash-session notes only for the signed-in desk owner (`role = owner`); the owner
  PIN opens the page for someone else but does not make them the owner (the "captain" shape: `byCategory` is null,
  notes are absent). **No CSV on the desk** (Q3; `showExport` is off) and no "synced from the desk" line.
- **Offline**: always works, local data only; Refresh re-reads SQLite (no network, never disabled). The page
  re-reads when the sync pulls or a write happens (`env.refresh`). Range, presets (gym zone from Settings) and
  the custom form live in component state (no address).
- **States**: loading and error with retry (the desk's own state views), empty range ("Nothing in this range"),
  results. Names never go to a log; money is integer piastres.
- **Analytics**: none.
- **Tests**: `test/desksync/reports.test.ts` (the shared November and March cases, captain shape, range rules,
  the 23:30/00:30 Cairo edge, DST day starts, the 200-session cap, category grouping), `test/desk-reports.test.tsx`
  (page), `test/desk-shell.test.tsx` (rail); Playwright `e2e/desk-reports.spec.ts` (staff with and without
  `reports`, owner PIN, no Export, custom range, offline, ar/en, dark, axe) and the two Reports screens in
  `e2e/desk-a11y.spec.ts`; Rust: the migration list test (`cargo test migrations db`).

## N2a: Follow-up with WhatsApp (renewals; spec [designs/renewals_followup.md](../designs/renewals_followup.md))

The desk page **Follow-up** (menu, after Members) lists who to contact, in three lists on one shared definition (`src/desksync/followup.ts`; the same JSON cases in `supabase/tests/fixtures/` will run against the server function in N2b):

- **Ending soon**: the subscription a check-in would use ends today or in the next 6 days, and no other live subscription renews it (a not-started, frozen or later-ending active one does; a session pack never does).
- **Ended, not renewed**: nothing covers the member now and the last subscription ended in the last 30 days (a session pack: the date of its last counted check-in).
- **Owes money**: debt above zero, over every member (archived and deleted too). The debt rule is the server's (a payment belongs to the customer of the subscription or credit sale it pays, never to `payments.customer_id`); `loadCustomerData` was changed to match (F10), and `debt_cases.json` runs on it.

**Buttons.** *WhatsApp* builds the message from the template, calls the Rust command `open_whatsapp(digits, text)` and only when it worked writes a `reminders` row (channel `whatsapp`). *Mark contacted* writes channel `other` (a call, a word at the counter). A mark moves the row to **Contacted**: for the two renewal lists it is tied to that subscription (a new subscription starts a fresh row); for debt it lasts 6 days. Marks are append-only and never edited. Keys: arrows, `W`, `M`. A read-only desk can still open the chat but writes no mark.

**Permission `remind`** (10th permission, off by default, listed in the staff editor). Staff without it see no menu item; the Today tile "Open Follow-up" asks the owner PIN and unlocks the page for that person until they switch away. The owner has it.

**Today tile.** "Ending this week" shows how many of those are contacted and a link to the page. The Members tab "Ending soon" uses the same definition (7 days).

**Templates.** Settings -> "Receipt and WhatsApp": one text per list, placeholders `{name}` `{package}` `{end_date}` `{amount}` (one pass, so a member named `{amount}` stays as typed), 500 code points and 15 lines, no control characters, bidi and zero-width characters removed. The live preview shows one normal name ("Mohamed Abdelrahman" / "محمد عبد الرحمن"); the counter and the "will be shortened" note use the longest possible name (80 characters), so the limit warning stays honest. The counter shows the encoded link length against 1,800; "Reset to default" removes the saved text. Defaults in English and Arabic.

**Link rules** (`src/desksync/whatsapp.ts`, mirrored in `src-tauri/src/whatsapp.rs`): `waNumber` accepts Egyptian mobiles (`01[0125]`, `+20`, `0020`) and other countries' numbers with `+` or `00` (8-15 digits), and refuses a country-20 landline; the text is percent-encoded with the RFC 3986 unreserved set only, capped at 1,800 encoded characters and 1,000 code points, cut on whole characters (an emoji with its joiners is one) back to a space, then " ...". Rust validates again, builds the URL itself (only `https://wa.me/<digits>?text=<encoded>`), opens it with `ShellExecuteW` (`windows-sys` pinned `=0.101.0`, only on Windows, `unsupported` elsewhere) and logs nothing. No plugin; the capability stays `core:default`.

**Data.** SQLite migration `0007_reminders.sql` (6 is reserved for W6a); server migration `0040_desk_reminders.sql` (`desk_reminders`, composite FKs, `private.desk_tables()` entry with `ord` 4, index `desk_reminders_customer_idx`, RLS on, no grants). `rules.ts` checks shapes only (closed sets, subscription set for the renewal lists and null for debt, one op per tx); the desk store checks the 1,000 marks a business day, that the customer and subscription exist and belong together, and `remind`. Deploy order: server migration and Edge Function first, then the desk release.

**Analytics events.** None (desk).

**Tests.** `test/desksync/followup.test.ts` (shared fixtures), `whatsapp.test.ts` (hostile input), `reminders.test.ts`, settings template caps, `test/desk-followup.test.tsx`, the settings editor and Today tile tests, `e2e/desk-followup.spec.ts` (ar + en, axe), three screens in `e2e/desk-a11y.spec.ts`, Rust `whatsapp.rs` tests, `supabase/tests/desk_reminders_rls.test.sql`, `gym_desk.test.sql` (reminders block), `_shared/desk/rules.test.ts`, `test/security/desk_test.dart` (windows-sys pinned, no opener plugin).

Not in N2a: the web page (N2b), a WhatsApp button on the member panel, CSV.

## N2b: Follow-up lists on the owner web (spec [designs/renewals_followup.md](../designs/renewals_followup.md))

The dashboard page **Follow-up** (`/g/:gymId/followup`, route name `followup`, nav item after Today) shows the same three lists as the desk, read only, from the server mirrors.

- **Server** (migration `0042_followup.sql`): `private.desk_followup(gym, today, customer)` is the set-based definition (end dates, open freezes, used sessions and status from grouped CTEs; the freeze state machine of `derive.ts` done with window functions; debt copied from `report_today`, so the debt count equals `report_today.debts.customers`). Granted to nobody. `public.followup_list(p_gym_id, p_list)` is `security definer`, `stable`, `search_path = ''`, granted to `authenticated`: `forbidden` (42501) unless owner or captain with `desk_reports`, then `invalid_list` (22023). It always returns `date`, `as_of`, `list`, `counts` and `contacted`; the **owner** also gets `rows` (at most 500, in the list's order), `total`, `truncated` and `templates` (the string values of the three template keys, cut at 1,000); a **captain** gets none of those keys, so no name or phone. No function-level `statement_timeout` (the role's 8 s applies). The lookup indexes came with 0037 and 0040; nothing new.
- **Owner page**: list chips with counts, "n of m contacted", the note "Contacts from here aren't marked yet. Mark them on the desk.", a Contacted filter (All / Not contacted / Contacted, on the loaded rows), a table on a wide screen and cards on a phone. WhatsApp builds the link with the desk's `whatsapp.ts` (number rules, one-pass template, 1,800 cap), checks `new URL()` is `https://wa.me`, and calls `window.open(url, '_blank', 'noopener,noreferrer')`. No mark is written (deferred, design 11). A landline or missing number shows "No mobile number"; a deleted member shows "Deleted member" with no button.
- **Captain with `desk_reports`**: three count cards with "n contacted" and "Only the owner sees members' names and phones." The page asks the server for a list, but a captain's reply has no rows.
- **CSV** (owner): Export asks first ("This file has members' names and numbers. Keep it private."), then downloads `azm-followup-<list>-<date>.csv` made in the browser from the rows on screen (after the Contacted filter). Columns: name, WhatsApp link `https://wa.me/<digits>` (no text), package, end date, days, debt (EGP, 2 decimals), last visit, contacted at, contacted by. UTF-8 BOM, CRLF, a `'` before any text cell that starts with `=`, `+`, `-`, `@`, tab, CR or LF (the Money CSV helpers in `reportCsv.ts`). When the list was cut the button says "Export the first 500" and the first line is `# First 500 of 742 rows`.
- **Today**: the "Ending this week" tile has a "See the list" link (its number stays `report_today.expiring_week`, F11).
- **States**: loading, empty per list, error with retry, `not_deployed` (function missing), offline (refresh disabled), "the desk hasn't synced yet" when there is no desk data.
- **Privacy**: `website/privacy.html` and `terms.html` (EN + AR) each got one paragraph (follow-up lists and WhatsApp).
- **Analytics events.** None.
- **Tests.** `supabase/tests/followup_list.test.sql` (both JSON fixtures embedded and run on the SQL, roles, cap, key scan, indexes, timeout), `test/followup-web.test.ts` (parsing, link, CSV, fixture copy equals the JSON), `test/followup-ui.test.tsx`, `test/router.test.ts`, `test/permissions.test.ts`, `e2e/owner-followup.spec.ts` (desktop + phone, en + ar, axe).
## D2a: the "Stopped coming" follow-up list (spec [designs/retention_insights.md](../designs/retention_insights.md) K1-K4)

A fourth Follow-up list, `inactive` ("Stopped coming" / "بطّلوا ييجوا"): a live member whose running subscription (the active one ending first) has had no visit for **10 days or more**. `days = today - greatest(coalesce(last_visit, start_date), start_date)`, so a visit from before a renewal does not count against the new subscription; included when `days >= 10`. A member already in "Ending soon" is left out. A member whose ending subscription is already renewed can be here: they paid but stopped coming. The threshold is a constant in v1.

- **Server** (migration `0046_followup_inactive.sql`): `private.desk_followup` and `followup_list` accept `inactive` (counts, contacted, templates, same 500 cap, owner and captain shapes); rows ordered `days desc, name, customer_id`. `desk_reminders_list_check` allows the fourth list. `_shared/desk/rules.ts` accepts `list = 'inactive'` (subscription id required, null only for `debt`).
- **Contacted marks**: a mark names the row's subscription and counts while `business_date > today - 7` (6 days back and today), like a debt mark.
- **Desk** (SQLite `0009_reminders_inactive.sql`): `reminders` is rebuilt with the wider list CHECK (same columns and index; `MIN_BINARY` not raised, the old binary ignores `inactive` marks). Follow-up page: 4th tab; the "Away" column shows "N days since last visit". Today tile: "N stopped coming". Settings: a fourth WhatsApp template (`inactive`; placeholders `{name}`, `{package}`, `{end_date}`).
- **Owner web**: the 4th list on the Follow-up page, the same CSV, a fourth card for a captain.
- **Analytics**: none added.
- **Tests.** The 11 `inactive_*` cases of `supabase/tests/fixtures/followup_cases.json` run in `followup_list.test.sql` (also the mark window and the p_list for owner and captain) and in `test/desksync/followup.test.ts`; `test/desksync/remindersMigration.test.ts`, `scripts/check_migrations.test.mjs`, `e2e/desk-followup.spec.ts`, `e2e/owner-followup.spec.ts` (axe).

## D2b: the owner's weekly summary (migration 0047; spec [designs/retention_insights.md](../designs/retention_insights.md) K5-K10)

Every Saturday from 09:00 in the gym's time zone, the server makes one summary of the week that just ended (Saturday to Friday) for each gym with an active desk, and the owner and the `desk_reports` captains get it as a push, as an info row on Alerts and as the "Last week" card on Today. Numbers only: no name, phone or id of a person. Money is whole integer piastres.

- **When** (`private.weekly_summary_run(p_now)`, called by the hourly `private.desk_silent_check()`; no new cron job, and it works before Web Push is set up). It runs for a gym on Saturday from 09:00, Sunday and Monday (the catch-up ends Monday 23:59 local time); `week_start` is the Saturday that started the week just ended. Other days, and older weeks, are never made. A row per `(gym, week)` is inserted with `on conflict do nothing`; the alert is added only when the row was new, so two runs make one summary and one alert. An error in one gym is logged (`raise warning`, gym id only) and the run goes on. A gym with no active desk, or a deleted gym, gets nothing.
- **Payload** (`gym_weekly_summaries.payload`, `private.weekly_summary_build`): `{v:1, week_start, week_end, as_of, money_in, prev_money_in, change_pct, net, new, renewals, inactive, flagged}`. `change_pct = round(100 * (in - prev) / prev)`, null when the week before had no money in. `net = in - refunds - out` (as `report_range`). `new` / `renewals` use the `report_range` renewal rule. `flagged` counts closed cash sessions over the alert setting now, with no 200 limit. `inactive` is the size of the "Stopped coming" list when the summary is made; `as_of` is the desk's `last_seen_at`. The table has RLS on, no policies and no grants (`gym_weekly_summaries_rls.test.sql`); a purge deletes rows older than a year (`desk_purge`).
- **Totals**: `private.report_range_core(gym, from, to)` holds the money, sold-subscription and flagged queries without an auth check and is granted to nobody. `report_range` (0038) keeps its own body, so its reply is unchanged; `weekly_summary.test.sql` proves the core and `report_range` agree on a week (money in, refunds, money out, net, new, renewals, flagged).
- **Alert**: a `gym_alerts` row of kind `weekly_summary` (the kind check is re-created with it): `amount = money_in`, `refs = {week_start, change_pct, new, inactive}`, no staff name or reason, `seen_at` set so it does not raise the unseen badge.
- **Push**: `public.push_claim` has a new `summary jsonb` column, the alert's refs for `weekly_summary` only (null for every other kind; every other kind still gets no refs). Text (`_shared/push_text.ts`): "Last week at {gym}" / "الأسبوع اللي فات في {gym}", body "{in} EGP in (+12%) · {new} new · {inactive} stopped coming" / "{in} ج.م دخل (+12%) · {new} جديد · {inactive} بطّلوا ييجوا"; whole pounds with a thousands separator and Western digits; the "(±pct%)" part is left out when `change_pct` is null. A tap opens `/g/<gym>` (the owner's Today); other kinds still open `/g/<gym>/alerts` (`desk_api/push.ts` `payloadOf`).
- **Opt-out**: `push_subscriptions.weekly boolean not null default true`; `push_set_weekly(p_endpoint, p_on)` (definer, the caller's own subscriptions with that endpoint, like `push_unsubscribe`); re-subscribing keeps the value; `push_claim` skips the summary for a subscription with `weekly = false`. The Alerts-page panel "Alerts on this phone" shows a "Weekly summary" switch while alerts are on, read through the existing select policy of the caller's own row and changed with `push_set_weekly`.
- **Today card "Last week"** (`src/desk-owner/LastWeekCard.tsx`, from `weekly_summary_latest(gym)`; owner, or a captain with `desk_reports`; the newest summary made in the last 14 days, else null and the card is hidden, as it is when the call fails): money in with the change against the week before, net, new subscriptions, renewals, stopped coming, flagged cash differences. Links: Money with `from`/`to` set to the week, and Follow-up on the Stopped coming list (`/g/<gym>/followup?list=inactive`; the Follow-up route now takes an optional `?list=expiring|expired|debt|inactive`, anything else is dropped). Alerts shows a `weekly_summary` alert as an info row with the `chart` icon and the same numbers.
- **Analytics**: none added.
- **Tests.** pgTAP `supabase/tests/weekly_summary.test.sql` (not due at 08:59, due at 09:00, two runs one summary and one alert, no active desk or deleted gym, Sunday and Monday catch-up, Tuesday skip, payload numbers and exact key list, null `change_pct`, no name or phone, core equals `report_range`, `weekly_summary_latest` for owner / captain / others / older than 14 days, the opt-out in `push_claim`, `push_set_weekly` scope, purge) and `gym_weekly_summaries_rls.test.sql`; Deno `desk_api/push_text.test.ts` and `push.test.ts` (EN/AR text, null and negative change, 0 new, hostile numbers, the URL per kind); Vitest `desk-owner-api`, `desk-owner-alert-text`, `desk-owner-reports-ui`, `desk-owner-push`, `desk-owner-push-ui`, `followup-ui`, `router`; Playwright `e2e/owner-reports.spec.ts` and `e2e/owner-push.spec.ts` (card, links, Alerts row, switch, ar, phone width, axe).

## Owner alerts on the phone (W7, Web Push; migration 0043)

The owner, and a captain with `desk_reports`, can get the alerts of Appendix C as notifications on their phone, even when Azm is closed.
Design: [designs/gym_desk.md](../designs/gym_desk.md) §6.15 and "W7 decisions (Web Push)".

**Panel "Alerts on this phone"** (top of the Alerts page; `src/desk-owner/PushPanel.tsx`, logic in `push.ts`). States:

| State | What is shown |
|---|---|
| no `VITE_VAPID_PUBLIC_KEY` | nothing |
| unsupported browser | one line: use Chrome, Edge, Firefox or Safari on a recent iPhone |
| iPhone / iPad, not from the Home Screen | "Add Azm to the Home Screen first" with three steps (Safari: Share, Add to Home Screen, open Azm from there); no button |
| notifications blocked | how to allow them in the browser or phone settings; no button |
| off | button "Turn on alerts on this phone". **The permission is asked only when it is pressed** |
| working | "One moment…", buttons disabled |
| on | "On for this phone" and "Turn off" |
| error | the reason in one line and "Try again" (a failed turn-off stays "on") |

Turn on = register `/sw.js`, ask the permission, `pushManager.subscribe({userVisibleOnly: true, applicationServerKey})`, then the RPC
`push_subscribe(gym, endpoint, p256dh, auth, language)`. Turn off = `push_unsubscribe(endpoint)` and then the browser's own unsubscribe.
On sign-out the same is done first (best effort, 3 s at most), so a phone that signed out gets nothing. The push address is personal data:
it is never shown, logged or stored by the page.

**iOS.** Web Push on iPhone and iPad works only for a web app added to the Home Screen (iOS 16.4 or newer); the web build therefore
links a web app manifest (`public/manifest.webmanifest`, standalone, icons 192 and 512). The desk (Tauri) build has neither the manifest nor the service worker.

**What a notification shows.** Title: the gym's name. Body: the kind and, when it has one, the amount ("A sale was voided — 150 EGP"),
the days ("A subscription was extended — 3 days") or a count ("App check-ins are waiting — 2 waiting"), in the language the owner had
when turning alerts on. Never a customer, a staff name, a phone or a reason. A tap opens that gym's Alerts page (the weekly summary opens its start page and a member request its Requests page; the service worker allows `/g/<id>`, `/alerts`, `/requests`, `/week` and `/members`). A coach gets the `checkins_waiting` alert ("Check-ins are waiting for your reply — 2 waiting", once a local day, tap opens This week) on the same panel, shown on This week. A `coach_message` alert ("New message from a client", no name, at most one per client per 5 minutes; a tap opens the Clients list, `/g/<id>/members`) comes the same way (C3a). Several alerts in one
run: the newest 5, then "N more alerts".

**How it is sent.** `desk_api` sends after a `push` batch is applied (same request, after the commit; the desk's answer never changes).
The alerts the cron jobs make are sent by the workflow **Desk push alerts** (every 10 minutes, `admin_push`). A subscription that
answers 404 or 410 is deleted. Delivery is at most once (see the design).

**Owner setup (once; the same steps are in [release.md](../release.md) → "Web Push (owner alerts)").**
1. `node dashboard/tools/vapid-keys/gen.mjs ~/azm-secrets/vapid.json` (outside the repository; it prints only the public key).
2. `gh secret set VAPID_PRIVATE_KEY < ~/azm-secrets/vapid.json`, then delete the file.
3. Repository variable `VAPID_PUBLIC_KEY` = the printed key; Cloudflare Pages variable `VITE_VAPID_PUBLIC_KEY` = the same key; optional variable `VAPID_SUBJECT`.
4. Re-run **Supabase deploy** (it sets the function secrets), then redeploy the dashboard.
Until then the panel is hidden and nothing is claimed or sent.

**Analytics events.** None.

**Tests.** `supabase/tests/push_subscriptions_rls.test.sql` (RLS, forbidden roles, hostile input, the shared browser, the 10-row cap, `push_claim`
and `push_result`), `supabase/tests/push_claim_limits.test.sql` (0071: the four push queues keep their limit when the table's statistics are old), `supabase/functions/desk_api/{webpush,push_text,push,handler}.test.ts` (RFC 8291 Appendix A byte for byte, the JWT, every
kind in both languages, the drain with a fake `fetch`, `admin_push`), `dashboard/test/desk-owner-push*.test.ts(x)`, `dashboard/scripts/sw.test.mjs`,
`dashboard/tools/vapid-keys/gen.test.mjs`, `dashboard/e2e/owner-push.spec.ts` (en and ar, desktop and phone, axe), `test/security/web_push_test.dart`.

**Demo & post (W7).**
- **Hook:** "The drawer is short? Your phone tells you before you ask."
- **Scenario** (`e2e/owner-push.spec.ts`, first test): open Alerts, press "Turn on alerts on this phone", allow, see "On for this phone".
- **Caption (en):** Alerts on the owner's phone, with the amount and never a member's name. #GymOwner #Azm #BuildInPublic
- **Caption (ar, Egyptian):** تنبيهات على موبايل المالك بالمبلغ ومن غير اسم أي عضو. #جيم #عزم

## Owner web: Announcements (W8a, migration 0044; spec [designs/gym_announcements.md](../designs/gym_announcements.md))

- **Page**: `/g/:gymId/announcements` (`desk-owner/AnnouncementsPage.tsx` and `AnnouncementsView.tsx`),
  owner only (a captain gets "not found"; the nav item is hidden for captains). Nav item after
  Alerts.
- **Server**: `announce_reach` (how many members each audience reaches, plus the gym's time zone),
  `gym_announce` (title 1-60, body 1-500 code points; audience `all`, `running` or `ended`; 2 per
  gym per rolling 24 hours, `too_many` returns `retry_at`; at most 5000 recipients) and
  `gym_announcements_list` (keyset paging).
- **Text rules**: one definition in SQL (`private.announce_clean`) and TS (`announceText.ts`),
  shared test vectors in `supabase/tests/fixtures/announce_text_cases.json` (pgTAP and Vitest read
  the same file).
- **Page behaviour**: the audience radios show the reach, a preview card shows the text as the
  member will see it, a confirm dialog names the audience and the count, and a blocked button says
  when the owner can send again. Text is always drawn as plain text.
- **Tests**: `test/announcements.test.ts`, `announcements-ui.test.tsx`, cases in `router`,
  `permissions` and `ui` tests; Playwright `e2e/owner-announcements.spec.ts` (send, limit,
  captain, phone width, ar, axe).

## Member requests (D1a, migration 0048; spec [designs/member_requests.md](../designs/member_requests.md))

- **Feature page**: [member_requests.md](member_requests.md).
- **Desk**: new permission `requests` (staff, off by default; the owner row has it). Today shows a tile with the open count;
  the Requests page (`src/desk/RequestsPage.tsx`, `RequestsView.tsx`) lists open and closed requests with Accept, Decline,
  Checking, WhatsApp and Open member. Answering needs internet; reading and WhatsApp do not. Without the permission the
  owner PIN asks (code `requests`).
- **Sync**: `member_requests` is server-owned (pull only). The desk's own columns `handled_at`, `outcome` and `apply_fail`
  are never overwritten by a pull. After each pull `recordAcceptedRequests` applies accepted rows (guard, one transaction,
  discount approved by the owner row, payment source `app`) and reports failures with `request_failed`.
  Local migration `0010_member_requests.sql` adds the table and `subscription_events.request_id`.
- **Owner web**: Requests page and the "Pay by transfer" card on the Desk page, see [member_requests.md](member_requests.md).
- **Alerts**: new kind `member_request` (21 -> 22 kinds), with the request kind and "still waiting" in its detail line.

## Analytics events
None (the sync server adds none; the desk sync adds none).

## Tests
`dashboard/test/deskCsp.test.ts`, `test/config.test.ts` (desk shell),
`test/desk-ui.test.tsx`, `test/desksync/*` (store, chain, api, pairing, sync,
ids, and the W2a modules: text, days, derive, settings, packages, staffAdmin,
customers, subscriptions, checkin, queries); Rust unit tests (migrations, db commands, secret allow-list, chain
vectors, smoke);
`supabase/tests/gym_desk.test.sql` (behaviour) plus one small
`supabase/tests/<table>_rls.test.sql` per table (the repo's per-table pgTAP rule),
`supabase/functions/desk_api/*.test.ts`,
`supabase/functions/_shared/desk/*.test.ts` (W1a-1);
`test/security/desk_test.dart`; CI smoke run of the installer's binary.

**Real-backend test** (`dashboard/test-real/desk-real.test.ts`, config
`vitest.real.config.ts`, CI job `desk-real`). The desk tests above use a fake
server, so a desk and a server that disagree would pass them. This one runs the
real desk client code (`DeskApi`, `completePairing`, `Syncer`, the store on
`node:sqlite`; only the Tauri parts are the same in-memory fakes) against the
real local Supabase stack and the real `desk_api` Edge Function: owner signs in
and asks for a pairing code, desk 1 pairs and syncs a member, a subscription, a
sale and a check-in (rows checked in the server tables, the sale in
`report_today`), a second PC pairs with a new code and restores the data (desk 1
becomes retired), then the refusals: `code_used`, `code_unknown`, a retired desk
refused on `pull`, a revoked desk refused everywhere, and a desk of one gym
unable to read another gym's data. It uses only the local stack's public dev
keys, never a real project. Without the three variables the file is skipped.
To run it by hand (Docker, Supabase CLI 2.120.0):
```bash
supabase start -x studio,imgproxy,mailpit,logflare,vector,supavisor,realtime,postgres-meta
supabase functions serve --no-verify-jwt          # leave running
eval "$(supabase status -o env | sed -n 's/^API_URL=/export SUPABASE_URL=/p;s/^ANON_KEY=/export SUPABASE_ANON_KEY=/p;s/^SERVICE_ROLE_KEY=/export SUPABASE_LOCAL_ADMIN_KEY=/p')"
cd dashboard && npm run test:real
```
CI runs it when a PR touches `supabase/`, `dashboard/src/desksync/` or
`dashboard/test-real/`, and on every push to `main`.

Screenshots of every desk screen for a visual review: `npm run desk:shots`
(docs/release.md → "Desk releases").

## Door check-in QR

The check-in screen can show the gym's door QR (button "Show check-in QR"), and Settings -> "QR الحضور"
gives the desk the code (typed, or a new one). Design, storage (`desk_meta` `door_code`), server
functions and tests: [docs/designs/desk_door_code.md](../designs/desk_door_code.md). The owner is told
with the alert `door_code_changed` when the desk makes a new code. No analytics events.
