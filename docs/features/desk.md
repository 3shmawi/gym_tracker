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
| W1a-2 and later | Front desk screens, local data, the desk's sync client, signing | not started (spec §8) |

## Design
No screens yet: W0 shows one centred card ("عزم — الريسبشن" and one line,
Arabic and English strings in the dashboard's i18n files). Real screens come
with W1a and need their own boards (docs/design.md).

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
  lists the SQL files in `migrations/`; the SQL plugin applies them to
  `azm_desk.db` at start. `capabilities/default.json` allows
  `core:default`, `sql:default`, `sql:allow-execute` for the main window only.
- **Smoke**: `azm-desk --smoke` opens a throw-away SQLite file in the temp
  folder, applies every migration, writes and reads one row, and exits 0 (1 on
  any error). No window, no real data. CI runs it on the release binary.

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
  src/desk/            main.tsx (start), DeskApp.tsx (placeholder)
  src/app/webMain.tsx  the web dashboard's entry
  build/deskCsp.ts     the desk CSP
  src-tauri/           Tauri project: Cargo.toml, tauri.conf.json,
                       capabilities/, migrations/, src/, icons/
```

## CI
Job **Desk (Windows)** in `.github/workflows/ci.yml` (runs when a PR touches
`dashboard/` or `ci.yml`): `npm ci`, `cargo test --locked`, `npm run desk:build`,
the smoke test, `check_dist.mjs --desk`, and uploads the unsigned installer as
the artifact `azm-desk-nsis-unsigned` (14 days). The `dashboard` job also builds
the desk bundle and runs `check_dist.mjs --desk`. Placeholder config, no
secrets. Dependabot watches the crates (`cargo`, `/dashboard/src-tauri`).

## Versions checked (2026-12-09)
`@tauri-apps/cli` 2.13.0, `tauri` 2.13.0, `tauri-build` 2.8.0,
`tauri-plugin-sql` 2.7.0 (sqlite, uses `sqlx` 0.9.1, pinned to the same
version; MSRV 1.94), Rust 1.97.0.
- https://v2.tauri.app/plugin/sql/
- https://v2.tauri.app/distribute/windows-installer/
- https://v2.tauri.app/security/csp/

## Decisions & edge cases
- Approved spec: [designs/gym_desk.md](../designs/gym_desk.md).
- `tauri build` needs `src-tauri/desk.gen.conf.json`, so run
  `vite build --mode desk` first (`npm run desk:build` does both).
- Only the SQL plugin is added; no shell, updater or http plugin
  (`test/security/desk_test.dart`).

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

## Analytics events
None (the sync server adds none).

## Tests
`dashboard/test/deskCsp.test.ts`, `test/config.test.ts` (desk shell),
`test/desk-ui.test.tsx`; Rust unit tests (migrations, smoke);
`supabase/tests/gym_desk.test.sql` (behaviour) plus one small
`supabase/tests/<table>_rls.test.sql` per table (the repo's per-table pgTAP rule),
`supabase/functions/desk_api/*.test.ts`,
`supabase/functions/_shared/desk/*.test.ts` (W1a-1);
`test/security/desk_test.dart`; CI smoke run of the installer's binary.
