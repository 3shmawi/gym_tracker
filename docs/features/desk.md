# Feature: Azm Desk (Windows front desk app, `dashboard/src-tauri/`)

> Spec: [`../designs/gym_desk.md`](../designs/gym_desk.md) (approved 2026-12-09,
> §6.1 Builds, §8 Phases). Decision: [`../decisions/gym_desk.md`](../decisions/gym_desk.md).
> The same code as the [captain dashboard](dashboard.md): `dashboard/` also
> builds as a Windows app with Tauri 2 (`vite build --mode desk`).

## Scope

| Phase | What | State |
|---|---|---|
| **W0** | The shell only: build flag, a placeholder desk page, the Tauri project with the SQL plugin and one migration, a strict CSP and capabilities, `--smoke`, a Windows CI job that builds an unsigned NSIS installer | **built (this doc)** |
| W1a and later | Front desk screens, local data, sync, signing | not started (spec §8) |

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

## Analytics events
None yet.

## Tests
`dashboard/test/deskCsp.test.ts`, `test/config.test.ts` (desk shell),
`test/desk-ui.test.tsx`; Rust unit tests (migrations, smoke);
`test/security/desk_test.dart`; CI smoke run of the installer's binary.
