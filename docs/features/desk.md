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
| W1a-3 and later | Snapshots and photos, front desk screens, signing | not started (spec §8) |

## Design
No real screens yet: the desk shows one centred card, the **sync debug
screen** (W1a-2, below). Real screens come with W1a-3+ and need their own
boards (docs/design.md).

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
Placeholder values are enough:

```bash
cd dashboard
export VITE_SUPABASE_URL=https://abcdefghijklmnopqrst.supabase.co
export VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_dev_placeholder_key
npm ci
npm run desk:dev      # tauri dev: Vite on :5173 in desk mode + the window
npm run desk:build    # Vite desk bundle + NSIS installer (Windows)
cargo test --locked --manifest-path src-tauri/Cargo.toml
src-tauri/target/release/azm-desk.exe --smoke   # after desk:build
```

The installer lands in `src-tauri/target/release/bundle/nsis/`. It is unsigned.

## Layout
```
dashboard/
  src/desk/            main.tsx (start, wiring), DeskApp.tsx (debug screen)
  src/desksync/        db, store, api, pairing, sync, secrets, ids, debug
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

## Versions checked (2026-12-09)
`@tauri-apps/cli` 2.13.0, `tauri` 2.13.0, `tauri-build` 2.8.0,
`sqlx` 0.9.1 (direct dependency; `tauri-plugin-sql` was dropped in W1a-2),
`keyring-core` 1.1.0 + `windows-native-keyring-store` 1.1.0 (Windows only),
`sha2` 0.11.3, `@tauri-apps/api` 2.13.0, Rust 1.97.0.
- https://docs.rs/keyring-core/1.1.0/
- https://docs.rs/windows-native-keyring-store/1.1.0/
- https://v2.tauri.app/distribute/windows-installer/
- https://v2.tauri.app/security/csp/

## Decisions & edge cases
- Approved spec: [designs/gym_desk.md](../designs/gym_desk.md).
- `tauri build` needs `src-tauri/desk.gen.conf.json`, so run
  `vite build --mode desk` first (`npm run desk:build` does both).
- No Tauri plugin at all (W1a-2 dropped the SQL plugin:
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
60 s, on the window's `online` event and on "Sync now"; one run at a time.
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

**Run it**: `cd dashboard && npm run desk:dev` (needs the Linux/macOS/Windows
WebView and a real Supabase project in `VITE_SUPABASE_URL`; the desk bundle
CSP only allows that project). Tests: `npm test`, `cargo test --locked
--manifest-path src-tauri/Cargo.toml`.

**Not in W1a-2**: snapshots, photos, `status` keys merge, unpair, "no longer
the desk" screen, banners, PINs, front desk screens.

## Analytics events
None (the sync server adds none; the desk sync adds none).

## Tests
`dashboard/test/deskCsp.test.ts`, `test/config.test.ts` (desk shell),
`test/desk-ui.test.tsx`, `test/desksync/*` (store, chain, api, pairing, sync,
ids); Rust unit tests (migrations, db commands, secret allow-list, chain
vectors, smoke);
`supabase/tests/gym_desk.test.sql` (behaviour) plus one small
`supabase/tests/<table>_rls.test.sql` per table (the repo's per-table pgTAP rule),
`supabase/functions/desk_api/*.test.ts`,
`supabase/functions/_shared/desk/*.test.ts` (W1a-1);
`test/security/desk_test.dart`; CI smoke run of the installer's binary.
