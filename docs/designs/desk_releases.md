# Design: Azm Desk releases and auto-update

Status: **Draft r2** (2026-12-14), waiting for the owner's approval. Owner:
Mohamed. Builds on [gym_desk.md](gym_desk.md) (§6.1 Builds, §6.7 Backup,
§6.12 Distribution, §6.13 Security, §8 Phases).

- **r1** first draft.
- **r2** resolves the EGM review of r1 (3 blockers, 13 majors, 12 minors;
  one reviewer pass, see §15). Scope is cut to two PRs: R1 releases, R2
  the feed and the updater. Rings, auto-promotion, contract enforcement,
  the fingerprint, idle installs, the rescue install and R3 are gone
  (§14 "Deferred").

The owner asked to accept the recommended answers (§13).

## 0. Glossary

| Term | Meaning |
|---|---|
| **Desk release** | One published version of Azm Desk: the GitHub Release `desk-vX.Y.Z` with a signed NSIS installer. |
| **Updater key** | The minisign key pair of the Tauri updater. The private half signs installers. The public half is in `tauri.conf.json`. |
| **Feed** | The `desk_api` route `update`, which tells a desk which release to install, if any. |
| **Pause** | Stop every update offer at once (the kill switch). |
| **Block** | Mark one release as bad. It is never offered again. Desks on it may be offered one named older release (`rollback_to`). |
| **`MIN_BINARY`** | The lowest desk version that can safely use a database this build has migrated. Stored in `desk_meta.min_binary`. |
| **Pre-update copy** | A local copy (gym_desk.md §6.7 format) made right before an install. |

## 1. Problem

- Desk builds are a CI artifact only: unsigned, with placeholder Supabase
  values, kept 14 days (`desk.yml`, docs/release.md → "Desk builds").
- Nothing is released. Every update means a visit to the gym.
- The counter PC holds the money records. A broken update stops sales. A
  broken *updater* needs a visit to every gym.

## 2. Goals

- G1. Every merge to `main` that changes the desk makes a versioned,
  signed desk release with the real (publishable) config. No hand steps.
- G2. Installed desks download updates by themselves and install them
  only when a person presses "Restart" at a safe moment.
- G3. A broken build, or a build whose updater is broken, never gets
  published: CI proves that a release installs, starts, migrates, and can
  update itself.
- G4. The owner can pause updates, block a release and point desks to one
  earlier release, without a new build.
- G5. The signing key never reaches a log, an artifact, the app or git.
  The desk key never goes anywhere but our server.

## 3. Non-goals

- Authenticode signing, the Microsoft Store or MSIX (gym_desk.md Q2).
- Rings, canary desks, staged rollouts and auto-promotion (§14).
- Enforcing a sync contract version between desk and server (§14).
- Installing without a person pressing the button (§14).
- Release notes inside the desk.

## 4. What exists today (checked 2026-12-14)

- `.github/workflows/desk.yml`: PRs touching `dashboard/**` or
  `supabase/functions/_shared/desk/**`, on `windows-2025`: `npm ci`,
  `cargo test --locked`, `npm run desk:build`, `--smoke`,
  `check_dist.mjs --desk`, artifact `azm-desk-nsis-unsigned`. Placeholder
  `VITE_` values. No secrets.
- `npm run desk:build` = `vite build --mode desk` + `tauri build --bundles
  nsis --config src-tauri/desk.gen.conf.json -- --locked`. The Vite plugin
  `deskConfig` writes `desk.gen.conf.json` (git-ignored) with the CSP.
- `tauri.conf.json`: version `0.1.0`, NSIS only, `installMode:
  currentUser`, no `plugins` key. `main.rs` sets `windows_subsystem =
  "windows"`, so a release exe prints nothing to a console.
- `Cargo.toml`: `tauri =2.13.0`, every crate pinned with `=`, no Tauri
  plugin. Capability: exactly `core:default`.
- `test/security/desk_test.dart` forbids `tauri-plugin-updater` (l.71), a
  `plugins` key in `tauri.conf.json` (l.115) and `tauri_plugin_` in
  `lib.rs` (l.102). This spec changes those checks (§9).
- `db::migrate` (`db.rs` l.204-247) applies missing migrations and ignores
  `_migrations` rows it does not know. So an older binary opens a newer
  database, as long as the new schema does not break its writes (§6.9).
- The desk key is already in the webview: `main.tsx` reads it and
  `desksync/api.ts` sends it as `x-desk-key` for sync. This spec does not
  change that. The update check is made from Rust (§6.7).
- `desk_api` (`handler.ts` l.215-253): POST only (405 otherwise), JSON
  only (415), CORS preflight allows `content-type, x-desk-key`. Retired
  desks get 403 `not_active` outside `RETIRED_ROUTES`.
- `sync.ts`: sync every 60 s (`RUN_EVERY_MS`), `status` every 10 min
  (`STATUS_EVERY_MS`).
- Backups: `backup_local_make` writes `<13 digits>.azmbak` into
  `backups/`, keeps 7 (`KEEP_LOCAL`).
- Dependabot (`.github/dependabot.yml`): weekly `chore(deps)` groups for
  `/dashboard` (npm) and `/dashboard/src-tauri` (cargo).
  `dependabot-automerge.yml` merges every non-major update.
- **The repo is public** and **has immutable releases on**: `v0.76.0`–
  `v0.78.0` report `immutable: true`, and "latest" is `v0.78.0` (GitHub
  API, 2026-12-14). Published assets cannot change; a tag cannot move or
  be reused.
- `announce-update.yml` writes `public.app_versions` through PostgREST
  with `SUPABASE_SECRET_KEY` (repo secret), masked with `::add-mask::`.

## 5. Decision summary

| # | Decision |
|---|---|
| U1 | **Own version line**: tags `desk-vX.Y.Z`, bumped from Conventional Commits that touch desk paths since the last `desk-v*` tag. First release = `tauri.conf.json` (0.1.0). CI injects the version. |
| U2 | **R1 = signed releases only.** `desk-release.yml` on push to `main`: build (Windows, no secrets) → sign and verify (environment `desk-release`) → publish a prerelease with `--latest=false`. No feed, no updater in the app yet. |
| U3 | **The signing job installs almost nothing**: a dedicated lockfile with only `@tauri-apps/cli`, `npm ci --ignore-scripts`. The signature is checked by a zero-dependency Node script against the committed public key. |
| U4 | **R2 = feed + updater + UX, one PR.** The feed is a `desk_api` POST route reading `desk_releases`. The desk asks it **from Rust with its own HTTP call**; the plugin is then given the answer through `restore_update` and has **no headers**, so the installer download from GitHub never carries the desk key. |
| U5 | **Install only on a button press**, only with no open cash shift and nothing busy, only after a pre-update copy. |
| U6 | **Pause and block in Supabase**, changed by a `workflow_dispatch` that needs the owner's approval (environment `desk-control`). |
| U7 | **Downgrades only to the one release the server names** (`rollback_to`), and only if it is at or above `desk_meta.min_binary` and the compiled `MIN_ROLLBACK`. Rust decides; the server alone cannot downgrade a desk. |
| U8 | **CI proves self-update** on Windows with a throwaway key per run: build A, build B, A finds, downloads, verifies and installs B, B starts. |
| U9 | **Updater-path packages never auto-merge**: `tauri*`, `@tauri-apps/*`, `tauri-plugin-updater`, `reqwest`, `rustls*`, `minisign*`. Plus a 7-day Dependabot cooldown for the desk. |
| U10 | **Migrations stay usable by the previous binary** unless the PR raises `MIN_BINARY`. A lint and a downgrade test check it. |
| U11 | **Unsigned for now** (gym_desk.md Q2). Updates are protected by the minisign signature bound to the version, HTTPS, and immutable, attested releases. |

## 6. Design

### 6.1 Version scheme (R1)

- **Tag** `desk-vX.Y.Z`. App tags stay `vX.Y.Z`; `next_version.sh`
  matches only `v[0-9]*`, so the lines never see each other.
- **New script** `scripts/next_desk_version.sh [auto|patch|minor|major]`,
  the same rules as `next_version.sh`, but:
  1. commits since the last `desk-v*` tag;
  2. only commits that touch a **desk path**: `dashboard/**` except
     `dashboard/e2e/**`, `dashboard/test/**`, `*.md`; and
     `supabase/functions/_shared/desk/**` except `*.test.ts`;
  3. `chore(deps)` counts as **patch**: dependencies ship inside the
     binary. Other `docs/chore/ci/test/style` only → `skip`.
  - No `desk-v*` tag yet → the version in `tauri.conf.json`. A higher
    hand-set version there wins (as with pubspec).
- A web-only commit under `dashboard/src/` may make a desk release with
  no real change. That costs a release, not a risk; it is accepted
  (the r1 fingerprint is dropped).
- **Injection**: the release job sets `AZM_DESK_VERSION`. `deskConfig`
  writes it as `version` into `desk.gen.conf.json` (`^\d+\.\d+\.\d+$` or
  the build fails). PR builds keep the base version. `Cargo.toml`'s
  version is not used by the bundle and is not bumped.
- Go live (W5) is `1.0.0`: Actions → Desk release → bump `major`.
- Tests: `test/scripts/next_desk_version.test.mjs` (node --test), run in
  the CI `security` job next to the `next_version` tests.

### 6.2 The release workflow (R1, `.github/workflows/desk-release.yml`)

```
on:
  push:
    branches: [main]
    paths: [dashboard/**, supabase/functions/_shared/desk/**,
            .github/workflows/desk-release.yml, scripts/next_desk_version.sh,
            scripts/desk_verify_sig.mjs]
  workflow_dispatch: { inputs: { bump: auto|patch|minor|major } }
permissions: { contents: read }
concurrency: { group: desk-release, cancel-in-progress: false }
```

| Job | Runner | Secrets | Does |
|---|---|---|---|
| `version` | `ubuntu-24.04` | none | `next_desk_version.sh`; `skip` → the run ends green. |
| `build` | `windows-2025` | none | Real-config build and gates (§6.3); unsigned installer as an artifact. |
| `sign` | `ubuntu-24.04`, `environment: desk-release` | updater key + password | Sign, then verify in a step without secrets (§6.4). |
| `publish` | `ubuntu-24.04`, `permissions: contents: write, actions: read` | none in R1; `SUPABASE_SECRET_KEY` in R2 | Server-deploy gate, GitHub Release (§6.5); in R2 also registers the release. |

- Pinned images (`ubuntu-24.04`, `windows-2025`), actions pinned to a
  commit SHA with `# vX.Y.Z`, `persist-credentials: false`, no
  `actions/cache` in any job (a cache written by a PR must not change
  what ships).
- GitHub keeps one pending run per concurrency group: a third merge while
  one runs replaces the queued second. Harmless: the newest run covers
  every commit since the last tag.
- Not re-run here: Vitest, lint and Playwright. `main` takes only PRs with
  green checks, and `ci.yml` (`dashboard`) and `desk.yml` run them.
  `cargo test` is re-run (cheap, and the binary is what ships).

### 6.3 The `build` job (Windows, no secrets)

1. Checkout, `setup-node` (`dashboard/.node-version`), `npm ci
   --no-audit --no-fund`, `rustup show`.
2. **Real config** from repository variables: `DESK_SUPABASE_URL`,
   `DESK_SUPABASE_PUBLISHABLE_KEY` → `VITE_SUPABASE_URL`,
   `VITE_SUPABASE_PUBLISHABLE_KEY`. The step fails unless the URL is
   `https://<20 lowercase letters>.supabase.co` and the key starts with
   `sb_publishable_`. (`parseConfig` and `check_dist --desk` also refuse
   secret-looking keys.)
3. `cargo test --locked`.
4. `npm run desk:build` with `AZM_DESK_VERSION`. `createUpdaterArtifacts`
   stays `false`: on Windows the updater installs the NSIS installer
   itself (§6.7), and signing is the next job.
5. **Gates**:
   - `azm-desk.exe --smoke` (as today).
   - `check_dist.mjs --desk`.
   - `azm-desk.exe --release-info <file>` writes `{version, min_binary,
     migrations:[{version, sha256}]}` to a file (the release exe has no
     console). The version must equal `AZM_DESK_VERSION`.
   - **No shrink**: every migration of the previous release (its
     `desk-release.json` asset) is still there with the same SHA-256.
   - **Migration lint** (`dashboard/scripts/check_migrations.mjs`, §6.9)
     on migrations that are new since the previous release.
   - **Installer smoke**: install silently (`/S`), run the installed exe
     with `--smoke`, uninstall silently.
   - **Upgrade and downgrade** (once a previous release has the smoke
     modes, i.e. from the second R1 release): download the previous
     installer, `gh release verify-asset` it, install it, `--smoke-keep
     <dir>` (a database with one sale), install the new build over it,
     `--smoke-upgrade <dir>` (migrate, verify the chain, one more sale),
     then reinstall the previous build and run its `--smoke-upgrade <dir>`
     on the newer database, unless this build raised `MIN_BINARY`.
   - **Self-update test** (R2, §6.10).
6. Rename the installer to `azm-desk_X.Y.Z_x64-setup.exe`. Write
   `desk-release.json` (the release info plus the commit SHA) and
   `SHA256SUMS.txt`.
7. Upload as artifact `desk-release-unsigned` (retention 1 day).

### 6.4 The `sign` job (the only place the key exists)

- `environment: desk-release`: deployment branches "protected branches
  only", **no required reviewer** (releases ship by themselves). A PR or
  another branch never gets its secrets.
- Steps:
  1. Checkout, `setup-node`, then in `dashboard/tools/desk-signer/` (a
     `package.json` + lockfile holding only `@tauri-apps/cli`, exact
     version, integrity in the lockfile): `npm ci --ignore-scripts`.
     About 2 packages instead of the dashboard's ~1000; no install script
     runs next to the key.
  2. Download `desk-release-unsigned`; check `SHA256SUMS.txt` (this only
     proves the transfer; the bytes come from our own `build` job).
  3. Sign:
     ```
     env:
       TAURI_SIGNING_PRIVATE_KEY: ${{ secrets.TAURI_SIGNING_PRIVATE_KEY }}
       TAURI_SIGNING_PRIVATE_KEY_PASSWORD: ${{ secrets.TAURI_SIGNING_PRIVATE_KEY_PASSWORD }}
     run: npm exec --no -- tauri signer sign --app-version "$VERSION" "$INSTALLER"
     ```
     - `npm exec --no` never downloads a missing package.
     - The key and password come from `env:` only; the CLI reads both
       from those variables (tauri-cli 2.13.0 `src/signer/sign.rs`
       l.20-36). Never `-k`, `-f`, `-p` or `--verbose`; the key is never
       written to a file.
     - `--app-version` puts `version:X.Y.Z` into the signature's trusted
       comment, which the signature covers (`sign.rs` l.37-46;
       `src/helpers/updater_signature.rs` l.150-171).
     - The CLI prints the *public* signature; that is fine.
  4. **Verify**, in a new step with no secrets: `node
     scripts/desk_verify_sig.mjs <installer> <sig> <version>`. It reads
     the public key from `tauri.conf.json`, checks the minisign signature
     (Ed25519 over the BLAKE2b-512 prehash `ED`, or the raw file for legacy
     `Ed`, plus the global signature over
     the trusted comment, with Node's own `crypto`) and that the trusted
     comment has `version:<VERSION>`. A key-pair mismatch fails here,
     before any desk could get a signature it cannot check. Unit tests
     (node --test) use a throwaway key pair made in the test.
  5. Upload `desk-release-signed` (installer, `.sig`, the JSON files;
     retention 1 day).

### 6.5 The `publish` job

1. **Public repo check**: `gh api repos/{repo} --jq .visibility` must be
   `public` (desks download assets without a token).
2. **Server first**: if the release's commits touched `supabase/`, wait
   (every 30 s, at most 30 min) until the **Supabase deploy** run for
   `GITHUB_SHA` has succeeded (`gh run list --workflow supabase.yml
   --commit "$GITHUB_SHA"`, needs `actions: read`). The server checks
   pushed rows strictly (an unknown column is `rejected:bad_shape`), so a
   desk must never ship before the server knows its columns. Deploy
   failed or timed out → the run fails and says so.
3. **GitHub Release** (immutable, so draft first):
   - `gh release create "desk-v$VERSION" --draft --prerelease
     --latest=false --target "$GITHUB_SHA" --title "Azm Desk $VERSION"
     --notes-file notes.md`
   - Upload the installer, `.sig`, `desk-release.json`, `SHA256SUMS.txt`.
   - `gh release edit "desk-v$VERSION" --draft=false --latest=false` →
     published, immutable, attested.
   - Every `gh release` call that can change "Latest" passes
     `--latest=false`; "Latest" stays the app's release.
   - Notes: the desk commits' subjects, the SHA-256, and "Verify: `gh
     release verify-asset desk-vX.Y.Z <file>`".
4. **R2 only — register**: `POST /rest/v1/desk_releases` with
   `SUPABASE_SECRET_KEY` through `env:` and `::add-mask::` (the
   `announce-update.yml` pattern), body built with `jq`. From that moment
   every desk is offered it (unless paused).
5. A failure after step 3 leaves a release with no row: no desk sees it.
   A re-run skips the create when the release exists and only registers.

In R1 desks are still updated by hand from the release page, but every
installer is real, versioned and signed.

### 6.6 Server (R2)

**Migration `00xx_desk_releases.sql`** (next free number):

```sql
create table public.desk_releases (
  version text primary key check (version ~ '^\d+\.\d+\.\d+$'),
  url text not null,
  signature text not null check (char_length(signature) between 100 and 2000),
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  min_binary text not null check (min_binary ~ '^\d+\.\d+\.\d+$'),
  published_at timestamptz not null default now(),
  blocked boolean not null default false,
  blocked_reason text check (char_length(blocked_reason) <= 200),
  rollback_to text references public.desk_releases (version),
  check (url = 'https://github.com/3shmawi/gym_tracker/releases/download/desk-v'
               || version || '/azm-desk_' || version || '_x64-setup.exe'),
  check (rollback_to is null or blocked)
);
create table public.desk_update_control (
  id boolean primary key default true check (id),
  paused boolean not null default false,
  reason text check (char_length(reason) <= 200),
  updated_at timestamptz not null default now()
);
insert into public.desk_update_control default values;
alter table public.gym_desks
  add column app_version text check (char_length(app_version) <= 32),
  add column last_update_check_at timestamptz;
```

- RLS on both new tables, **no policies**: only `service_role` reads or
  writes. pgTAP proves `anon` and `authenticated` cannot select, insert,
  update or delete them, and that a `url` for another version or repo is
  refused.

**Route `update`** in `desk_api`: **POST**, JSON, header `x-desk-key`,
like every other route. So no router, 415 or CORS change: it is called
from Rust, not from the webview, and adds no header.

- Body `{current, target, arch}`: `current` `X.Y.Z`, `target` `windows`,
  `arch` `x86_64`; anything else → 400 `bad_request`.
- Auth as other routes (401 unknown/revoked; a retired desk gets the
  usual 403 `not_active`, and the desk treats any non-200 as "no update").
  Not behind Cloud: a gym whose Cloud has ended still gets updates (the
  license is one-time).
- Records `gym_desks.app_version = current` and `last_update_check_at`.
- Answer:
  1. `paused` → `{update: null}`.
  2. `latest` = the highest non-blocked row.
  3. If `current` is a blocked row with a `rollback_to` that is not
     blocked → `{update: {version: rollback_to, …, rollback: true}}`.
  4. Else if `latest > current` → `{update: {version: latest, url,
     signature, pub_date, rollback: false}}`.
  5. Else `{update: null}`.
- Deno tests for each case, plus: no CORS headers on success, bad body,
  Cloud expired still answers.

### 6.7 Desk: the updater (R2, Rust `src/update.rs`)

**How the plugin is used** (verified in `tauri-plugin-updater` 2.14.1
source, §12):

- The plugin's own `check()` would copy any header set on the builder
  into the `Update` (`updater.rs` l.738) and send it again with the
  installer download (`Update::download`, l.836-864), which goes to
  GitHub. So the desk key is **never** given to the plugin.
- Instead:
  1. **Our check**: Rust reads the desk key from Credential Manager
     (`secrets.rs`, internal function) and POSTs `update` with `reqwest`
     (a direct dependency, `=` the version the plugin already locks,
     0.13.x, with the same features: no second copy). Timeout 15 s.
     Only `https://<project>.supabase.co/functions/v1/desk_api/update`,
     from the build config.
  2. **Our decision** (§6.8): newer, or an allowed rollback, or nothing.
  3. **Plugin without headers**: `app.updater_builder()` with no
     `header()` call (the builder starts with an empty map, l.233),
     `endpoints` set to the feed URL only because `build()` refuses an
     empty list (l.444-449; it is never requested), and a
     `version_comparator` that accepts exactly the version we decided
     (l.246-250, used at l.712-715).
  4. `updater.restore_update(answer_json)` (l.689-695) builds the
     `Update` from our answer **without a request** and **always**
     requires the signed version to equal the announced one (l.692-693).
  5. Before `download`, `update.rs` asserts `update.headers` is empty
     (a public field, l.805-806). A unit test checks it.
- `download()` verifies the signature (Ed25519 with our `pubkey`, and the
  trusted comment's version, l.1893-1960). `install()` verifies again
  (l.921-924).
- On Windows `install()` runs the NSIS installer with `/P /UPDATE /R
  /ARGS <current args>` for `passive` mode (`config.rs` l.41-58,
  `updater.rs` l.1055-1080): progress bar only, then the new version is
  started. Then it calls `std::process::exit(0)` (l.1050). No Tauri exit
  handler runs; `on_before_exit` (l.1017-1019) is synchronous. So all
  shutdown work happens **before** `install()` (below).

**`tauri.conf.json`** (committed in R1, §8):

```json
"plugins": { "updater": {
  "pubkey": "<the committed public key>",
  "requireSignedVersion": true,
  "windows": { "installMode": "passive" } } }
```

- Keys are camelCase (`config.rs` l.159-174; aliases in kebab-case).
  `installMode` defaults to `passive` (l.21-22) but is written anyway.
- The plugin config has **no `deny_unknown_fields`**, so a misspelt key
  is silently ignored. A Rust unit test deserializes the merged config
  into `tauri_plugin_updater::Config` and asserts `pubkey` is set and
  `require_signed_version` is true.
- No `endpoints` in the committed file (the feed URL is per build, in
  `desk.gen.conf.json`), no `allowDowngrades` (our comparator decides),
  no `dangerous*` key.

**Commands** (return short codes, never a URL, key or path):

| Command | Does |
|---|---|
| `update_check` | Our check + decision → `none`, `paused`, `available{version, rollback}`. |
| `update_download` | Downloads and verifies; keeps the bytes in Rust state. Progress events carry a percent only. |
| `update_install` | §6.11. |

- The webview calls these; it never sees the feed answer, the URL or the
  signature. Capability stays `core:default` (our own commands).

### 6.8 Downgrade rules (R2)

- `MIN_BINARY` is a constant in `migrations.rs`. `db::migrate` stores the
  highest value seen in `desk_meta.min_binary`.
- `MIN_ROLLBACK` is a compiled constant: the first version that has these
  rules (the first R2 release). Older builds lack the checks, so no desk
  is ever sent below it.
- Rust accepts an offer only if:
  - `rollback == false` and `version > current`, or
  - `rollback == true` and `version < current` and `version >=
    desk_meta.min_binary` and `version >= MIN_ROLLBACK`.
  Anything else is dropped and reported as `desk_update_refused`.
- So the server can name a rollback, but it cannot push a desk below what
  its database and its own code allow.
- **Raising `MIN_BINARY`** (a migration the previous binary can't use)
  waits until every active desk runs a build with these checks:
  `select count(*) from gym_desks where status = 'active' and
  (app_version is null or <app_version below MIN_ROLLBACK>)` must be 0.
  The PR description says so; the migration lint (§6.9) asks for it.
- A key rotation (§6.12) also raises `MIN_ROLLBACK` to the rotation
  release: older releases carry the old public key.
- If a blocked release has no valid `rollback_to`, desks on it stay on it
  until a fix-forward release. The owner sees which version each desk runs
  in `gym_desks.app_version` (SQL until the web Desk page shows it).

### 6.9 Migrations across versions

A new desk migration must leave the **previous** binary able to read and
write. Allowed without raising `MIN_BINARY`:

- `CREATE TABLE` for a new table;
- `ALTER TABLE … ADD COLUMN` that is nullable, or has a constant
  `DEFAULT` that passes any `CHECK` on it;
- `CREATE INDEX` that is not `UNIQUE`.

Needs `MIN_BINARY` raised in the same PR (and §6.8's wait):

- `UNIQUE` indexes or constraints, triggers, `NOT NULL` without
  `DEFAULT`, a `CHECK` that old inserts can fail, `DROP`, `RENAME`,
  changing the meaning of a column.

Checked by `dashboard/scripts/check_migrations.mjs` (keyword rules over
new files, with an allow-list comment for a reviewed exception) and by
the downgrade test, which runs a full sale with the **old** binary on the
**new** database (§6.3).

**Desk and server**: the server must know new mirror columns before a desk
sends them (§6.5 step 2). New mirror columns are nullable on the server
(the existing rule in `rules.ts`: required columns break old desks). The
desk already drops unknown columns on pull (`store.applyPulled`). A
breaking sync change needs its own spec (§14).

### 6.10 Self-update test (R2, Windows CI, every release)

Proves the **new** build's updater works before it is published:

1. Make a throwaway key pair for this run (`tauri signer generate --ci -p
   <random> -w $RUNNER_TEMP/selftest.key`; the key is thrown away with
   the runner and never used elsewhere).
2. Build **A** = this commit as `X.Y.Z-selftest.1` and **B** = this
   commit as `X.Y.Z-selftest.2`, both with an extra `--config` that sets
   the throwaway `pubkey` and a feed URL `http://127.0.0.1:<port>/…`, and
   with Cargo feature `update-selftest` (the only build where our check
   accepts plain `http` to `127.0.0.1`). The second build is incremental.
3. Sign B with the throwaway key (`--app-version`).
4. A tiny Node server answers the feed with B and serves B's installer.
5. Install A silently. Run A with `--self-update-test`: it runs the real
   `update_check` → `update_download` → `update_install` path (with a
   pre-update copy of a `--smoke-keep` database). The installer restarts
   the app with the same arguments (`/ARGS`), so B starts with
   `--self-update-test`, sees it is B, writes a marker file and exits.
6. CI waits for the marker (3 min), then runs the installed B `--smoke`.
7. Also: a negative case — a feed answer whose signature is for a
   different version is refused (`SignedVersionMismatch`).

- The production release build never has `update-selftest`;
  `desk_release_test.dart` checks the feature appears only in the test
  step. The release pubkey and the production key are never on Windows.
- This tests this release's updater. Together with "no auto-merge for
  updater packages" (U9), a release that can't update itself does not
  ship.

### 6.11 Install flow and UX (R2)

**Check**: 2 minutes after start, then every hour. (A block or pause
then reaches desks within an hour; a check is one small request.) Owner
"Check now" in Settings.

**Download**: right after an offer, in the background (about 10 MB).
Retries after 5 min, 30 min, then the next hourly check.

**Chip**: when an update is downloaded, the top bar shows "Update ready —
restart" (`dk.update.ready`). For any staff. It is **disabled**, with the
reason as its tooltip and in its dialog, while:

- a cash shift is open ("Close the shift first"); the shift close summary
  shows the same button, enabled once the shift is closed;
- any dialog is open or a form has unsaved input (sale, payment, refund,
  subscription, expense, check-in, member);
- a receipt or card is printing;
- a backup, restore, import, pairing or full upload is running;
- a sync push or pull is in flight.

The desk **never installs by itself**.

**`update_install`** (async command, in order):

1. Re-run the check. Offline, paused, blocked or a different version → do
   not install; the chip goes back to "checking".
2. **Pre-update copy** (below). Fails → no install, `desk_update_failed
   {stage: backup}`.
3. **Fence the database**: set `closing` on `Db` (an `RwLock`): from now
   `db_tx`, `db_query`, `backup_*`, `photo_*` and `pin_*` return
   `closing`. Take the write guard, which waits for calls in flight.
4. `PRAGMA wal_checkpoint(TRUNCATE)`, then `pool.close().await` — inside
   this async command, never in `on_before_exit` (a sync hook; calling
   `block_on` from within the Tokio runtime would panic).
5. Write `update_from`, `update_to` to `update.json` in the app data
   folder.
6. `update.install(bytes)`: the app exits and the installer runs.
7. If `install()` returns an error: `desk_update_failed {stage: install}`
   and `app.restart()` (the pool is closed; a restart reopens cleanly).

On the next start, Rust compares its version with `update.json`: equal to
`update_to` → `desk_update_installed {from, to}`; still `update_from` →
`desk_update_failed {stage: install}` and that version is skipped for
24 hours. Then the file is deleted.

**Pre-update copy**: `backup_local_make` gets a `kind` enum argument,
`daily` (today) or `pre_update`. Pre-update copies go to
`backups/pre-update/`, same format, name pattern and backup key, not to the
extra folder, and are pruned to the newest **3** on their own. The Backup
page lists them under "Before update X.Y.Z"; restoring one is the normal
local restore with `kind: pre_update` and a validated name. A desk with no
backup keys (a broken pairing) cannot make one, so it cannot install: shown
as `stage: backup`.

**Settings → About and updates**: version, last check, "Updates are paused
by Azm" when paused, owner-only "Check now".

**Strings** in Arabic and English (`dk.update.*`), RTL-safe, ≥ 48 px
targets, following the desk Design System. A small board (chip, dialog,
Settings section) before the UI code (gym_desk.md §10).

**Analytics** (PostHog, desk only, when the desk has it; no personal data):
`desk_update_available` (`to`, `rollback`), `desk_update_installed`
(`from`, `to`), `desk_update_failed` (`stage`:
`check|download|signature|backup|install`), `desk_update_refused`
(`reason`). The same failures go to Sentry when the desk has it.

### 6.12 Control: pause, block, rollback (R2)

`.github/workflows/desk-control.yml`, `workflow_dispatch` only:

- Inputs: `action` (`pause | resume | block | unblock`), `version`,
  `rollback_to`, `reason`.
- `environment: desk-control`: **required reviewer = the owner**,
  protected branches only. Every action waits for the owner's approval.
  (The master direction asked for the `desk-release` environment's
  approval; one environment cannot both let releases ship by themselves
  and require approval, so control has its own.)
- Inputs go through `env:` only. `version` and `rollback_to` must match
  `^\d+\.\d+\.\d+$`; `reason` is capped at 200 characters; the JSON body
  is built with `jq`. `SUPABASE_SECRET_KEY` through `env:` and
  `::add-mask::`. `permissions: contents: read`.
- `pause` / `resume`: `desk_update_control.paused`.
- `block`: `blocked = true`, `blocked_reason`, optional `rollback_to`
  (must exist, be lower, and not be blocked).
- `unblock`: `blocked = false`, `rollback_to = null`.
- The GitHub release is not edited (immutable assets; the state lives in
  Supabase).

**Pulling a bad release** (runbook in docs/release.md):

1. Actions → **Desk control** → `pause`, approve. Offers stop at once.
2. `block` the version, with `rollback_to` = the last good release if it
   is at or above the desks' `min_binary` (§6.8).
3. `resume`. Desks on the bad version get the rollback within an hour,
   and install it when someone presses the chip.
4. Fix forward: a `fix:` PR or a revert makes the next patch release.
5. Releases are never deleted (immutable tags can't be reused).

### 6.13 Secrets and data map

| Item | Kind | Lives in | Never in |
|---|---|---|---|
| Updater private key | **secret** | owner's Mac (`~/.app-secrets/apps/gym_tracker/`, backed up); environment secret `TAURI_SIGNING_PRIVATE_KEY` (`desk-release`) | git, artifacts, logs, the app, any job but `sign`, command lines, files on the runner |
| Key password | **secret** | the owner's password manager; `TAURI_SIGNING_PRIVATE_KEY_PASSWORD` (`desk-release`) | same |
| Updater public key | public | `tauri.conf.json` | — |
| `SUPABASE_SECRET_KEY` | **secret** (existing repo secret, unchanged) | `publish` (R2) and `desk-control` jobs, masked | the build and sign jobs, the desk |
| Supabase URL, publishable key | public | repo variables `DESK_SUPABASE_URL`, `DESK_SUPABASE_PUBLISHABLE_KEY`; the binary | — |
| Desk key | **secret** (existing) | Credential Manager; the webview (sync, today); Rust sends it only to `desk_api` | the plugin, GitHub downloads, logs, URLs |
| Self-test key | throwaway | one Windows runner, one run | anywhere else |
| `app_version` | not personal | `gym_desks` | — |

- Repo variables replace gym_desk.md §6.1's "real values from
  `ENV_PROD_JSON`": publishable, in the binary anyway, no masking needed.
- No new personal data: the check sends the desk key, the version and the
  platform. `website/privacy.html` needs no change.
- Residual risk: `SUPABASE_SECRET_KEY` is a repo secret any workflow on a
  pushed branch could read. Someone with write access could block, pause
  or name a rollback — but not push a desk below its `min_binary` or
  `MIN_ROLLBACK` (§6.8), and not serve an unsigned installer. A narrow
  token is deferred (§14).
- **If the updater key leaks** (docs/security.md → "If a key leaks"):
  1. `pause`.
  2. New key pair. Release a build carrying the new public key, signed
     with the **old** key, with `MIN_ROLLBACK` raised to itself.
  3. `resume`; once every active desk reports it, replace the secrets and
     `block` older releases (no `rollback_to`).
- **If the key is lost**: no desk can update any more; each gym needs a
  manual reinstall. The setup steps say to back the key up.

### 6.14 SmartScreen, Smart App Control, antivirus

- First install: a browser download with the Mark of the Web, so
  SmartScreen warns ("Windows protected your PC"). We install it ourselves
  and explain it (gym_desk.md §6.12).
- Updates: the plugin writes the installer itself, normally without the
  Mark of the Web, so SmartScreen may not prompt. The likelier failure is
  antivirus holding back a new unsigned exe. Both are checked on the pilot
  PC (§9 acceptance). The real fix is signing (gym_desk.md Q2).
- **Smart App Control** (Windows 11) blocks unknown unsigned code with no
  per-app exception. The install guide checks it is off (Windows Security
  → App & browser control → Smart App Control).

### 6.15 Dependabot (R1)

- `dependabot-automerge.yml` skips PRs that change any of: `tauri`,
  `tauri-build`, `tauri-plugin-updater`, `@tauri-apps/*`, `reqwest`,
  `rustls*`, `minisign*`. Those need a person, who checks the self-update
  test result on the PR's merge.
- `dependabot.yml`: `cooldown: { default-days: 7 }` on the `/dashboard`
  npm and `/dashboard/src-tauri` cargo entries, so a fresh upstream
  release waits a week before it can ship to gyms.
- Other desk `chore(deps)` merges make a patch release (§6.1).

## 7. Edge cases

- **PC off for weeks**: on start it checks after 2 minutes and goes
  straight to the newest release. Migrations run in order.
- **Offline**: no check, no harm; selling goes on.
- **Shift open all day**: the update waits until the shift closes; the
  close summary offers it.
- **Disk full**: no pre-update copy → no install.
- **Install interrupted** (power cut): NSIS may leave a broken install.
  Running the installer from the release page again repairs it; data and
  backups live in the app data folder, which the installer does not touch.
- **Unpaired desk**: no desk key, no checks. A new PC installs the newest
  release from the release page.
- **Retired or revoked desk**: the route answers 403/401 → no updates.
- **Blocked while downloaded**: step 1 of `update_install` re-checks.
- **GitHub down**: downloads retry. **Supabase down or paused**: no
  offers; nothing breaks.
- **Clock wrong**: only the retry timers use time (monotonic in Rust).

## 8. Phases

| Phase | Content |
|---|---|
| **R1** (one PR) Signed releases | `next_desk_version.sh` + tests; version injection; `desk-release.yml` (version, build with real config and gates, sign, verify, publish prerelease `--latest=false`, server-deploy gate); `--release-info`, `--smoke-keep`, `--smoke-upgrade`; installer smoke; no-shrink and migration lint; the upgrade/downgrade test (active from the second release); `dashboard/tools/desk-signer/`; `scripts/desk_verify_sig.mjs` + tests; the public key in `tauri.conf.json` `plugins.updater` **and the matching `desk_test.dart` change**; Dependabot exclusions and cooldown; `desk_release_test.dart`; docs. Waits for the owner steps (§11). |
| **R2** (one PR) Feed, updater, UX | Migration + pgTAP; `update` route + Deno tests; `desk-control.yml`; `tauri-plugin-updater =2.14.1` and `reqwest` in `update.rs`; downgrade rules; `Db` closing fence; pre-update copies; install flow; chip, dialog, shift-close button, Settings section; the self-update test; `publish` registers releases; analytics; acceptance on a real PC. **The pilot gym installs an R2 build.** Waits for the small board. |

## 9. Tests

**Unit**

- `test/scripts/next_desk_version.test.mjs`: desk-path filter,
  `feat`/`fix`/`!`/`BREAKING CHANGE`, `chore(deps)` → patch, first
  release, hand bump wins, `desk-v*` only.
- `scripts/desk_verify_sig.test.mjs`: good signature, wrong key, wrong
  version in the trusted comment, tampered file, tampered comment.
- `dashboard/scripts/check_migrations.test.mjs`: each forbidden keyword,
  the allow-list comment.
- Rust `update.rs`: the decision table of §6.8 (newer, equal, older
  without `rollback`, rollback below `min_binary`, below `MIN_ROLLBACK`,
  bad version strings); `update.headers` empty before download; plugin
  config deserializes with `pubkey` and `require_signed_version`; the
  check refuses `http` without `update-selftest`; `update.json` handling.
- Rust `db.rs`: after `closing`, `db_tx` and `db_query` return `closing`;
  in-flight calls finish first.
- Rust `backup.rs`: `pre_update` copies pruned to 3 without touching daily
  copies; `kind` is an enum; no keys → `no_keys`.
- Rust: `--release-info` output; `migrate` stores the highest
  `min_binary`.
- Vitest: the chip's enabled/disabled rule for every busy reason; the
  update client against a fake Rust bridge (each state and error).

**Server**

- Deno `update`: auth, 400, paused, newest, nothing newer, blocked with and
  without `rollback_to`, blocked `rollback_to` ignored, Cloud expired still
  answers, records `app_version`, no CORS headers.
- pgTAP `supabase/tests/desk_releases_test.sql`: RLS, `anon` and
  `authenticated` locked out of both tables, `url` and `rollback_to`
  checks.

**End-to-end**

- Playwright on the `sql.js` test build with a fake updater in `deps`: the
  chip appears, is disabled with an open shift and during a sale dialog,
  the shift-close button, the dialog, Settings; axe; Arabic and English.
- Windows CI: installer smoke, upgrade and downgrade, self-update (§6.10).
- Manual acceptance (R2, once, on real Windows 10 and 11 PCs): install N
  from the release page, publish N+1, it downloads, the chip waits for the
  shift close, the restart installs and starts N+1; note SmartScreen and
  antivirus behaviour; restore a pre-update copy; pause and block from
  Actions reach the PC within an hour.

**Security** (`test/security/`)

- `desk_test.dart`:
  - R1: `plugins` may hold only `updater`, with a non-empty `pubkey`,
    `requireSignedVersion: true`, `windows.installMode: passive`, no
    `endpoints`, no `allowDowngrades`, no `dangerous*` key.
  - R2: `tauri-plugin-updater` allowed, pinned with `=`; `lib.rs` may use
    `tauri_plugin_updater` and no other `tauri_plugin_`; capabilities stay
    exactly `core:default` (no `updater:`); `package.json` has no
    `@tauri-apps/plugin-updater`; `update.rs` never calls `.header(` on
    the updater builder.
- `desk_release_test.dart` (new):
  - `desk-release.yml` starts with `permissions: contents: read`; only
    `publish` has `contents: write`.
  - `TAURI_SIGNING_*` appear only in the `sign` job, only under `env:` of
    the sign step; that job has `environment: desk-release` and runs
    `npm ci --ignore-scripts` in `dashboard/tools/desk-signer`.
  - No `-k`, `-f`, `-p`, `--private-key` or `--verbose` with `signer`;
    `npm exec --no`.
  - Every `gh release create`/`edit` has `--latest=false`; create has
    `--draft`.
  - No `actions/cache`; checkout with `persist-credentials: false`; runner
    images pinned (no `-latest`).
  - `update-selftest` only in the self-update step.
  - `desk-control.yml` has `environment: desk-control`, inputs only via
    `env:`, and masks `SUPABASE_SECRET_KEY`.
  - `dependabot-automerge.yml` excludes the U9 packages.
- `workflow_secrets_test.dart`, zizmor and gitleaks cover the new
  workflows as every other.

## 10. CSP, capabilities, docs to update

- **CSP**: unchanged. The check and the download run in Rust.
- **Capabilities**: unchanged, exactly `core:default`.
- gym_desk.md §6.1 "no shell, no updater" → "no shell; the updater plugin
  in Rust only, behind our own commands".
- Docs, in the same PRs:
  - `docs/release.md`: "Desk builds" → "Desk releases" (flow, versioning,
    gates, the control runbook); secrets and environments; repo
    variables; one-time setup (§11); Dependabot exclusions.
  - `docs/security.md`: "Azm Desk" (updater, downgrade rules, closing
    fence), "CI and secrets" (split jobs, both environments), "If a key
    leaks" (§6.13).
  - `docs/features/desk.md`: "Updates", analytics events, pre-update
    copies.
  - `docs/designs/gym_desk.md`: §6.1, §6.12 (points here), §6.13, §8.
  - `docs/decisions/gym_desk.md`: U4 and U7.
  - `docs/README.md`: link this spec. `docs/getting_started.md`: the new
    one-time setup.

## 11. Owner steps (one time, before R1 merges)

On your Mac, in the clone. The private key goes only from its file into
`gh secret set`.

```bash
# 1. A folder only you can read.
mkdir -p ~/.app-secrets/apps/gym_tracker && chmod 700 ~/.app-secrets/apps/gym_tracker
umask 077

# 2. Make a long random password in your password manager, save it there
#    as "Azm Desk updater key", then save it to a file too (no newline):
printf '%s' 'PASTE-THE-PASSWORD-HERE' > ~/.app-secrets/apps/gym_tracker/azm-desk-updater.password
#    (or skip the file and type it at step 5 with: gh secret set … --env desk-release)

# 3. The key pair. Type the same password at both prompts.
#    --ignore-scripts: no package script runs on the Mac that holds your keys.
(cd dashboard && npm ci --ignore-scripts && \
  npm exec --no -- tauri signer generate -w ~/.app-secrets/apps/gym_tracker/azm-desk-updater.key)

# 4. Two environments. desk-release: main only, ships by itself.
gh api -X PUT repos/3shmawi/gym_tracker/environments/desk-release --input - <<'EOF'
{"deployment_branch_policy":{"protected_branches":true,"custom_branch_policies":false}}
EOF
#    desk-control: main only, and you approve every run.
gh api -X PUT repos/3shmawi/gym_tracker/environments/desk-control --input - <<EOF
{"reviewers":[{"type":"User","id":$(gh api user --jq .id)}],
 "deployment_branch_policy":{"protected_branches":true,"custom_branch_policies":false}}
EOF

# 5. The two secrets, read from the files.
gh secret set TAURI_SIGNING_PRIVATE_KEY --env desk-release \
  < ~/.app-secrets/apps/gym_tracker/azm-desk-updater.key
gh secret set TAURI_SIGNING_PRIVATE_KEY_PASSWORD --env desk-release \
  < ~/.app-secrets/apps/gym_tracker/azm-desk-updater.password

# 6. Publishable config (the same values as env/prod.json; check the key
#    names first with: jq keys env/prod.json).
gh variable set DESK_SUPABASE_URL --body "$(jq -r .SUPABASE_URL env/prod.json)"
gh variable set DESK_SUPABASE_PUBLISHABLE_KEY --body "$(jq -r .SUPABASE_PUBLISHABLE_KEY env/prod.json)"

# 7. The public key: public, it goes into tauri.conf.json in the R1 PR.
cat ~/.app-secrets/apps/gym_tracker/azm-desk-updater.key.pub
```

- **Back up** `~/.app-secrets/apps/gym_tracker/` (with the Android
  keystore). Losing the updater key means a manual reinstall at every gym.
- `SUPABASE_SECRET_KEY` already exists (Announce update).
- Smart App Control off on the gym PC (§6.14), checked at install.

## 12. Official docs and sources checked (2026-12-14)

**Source read** (crates downloaded from crates.io, `src/` read):

- `tauri-plugin-updater` **2.14.1** (crates.io, 2026-10-28):
  - `config.rs` l.12-22 (`installMode` values, `passive` default), l.41-58
    (NSIS `/P`, `/S`, `/R`), l.76-91 (`WindowsConfig`, `installMode`),
    l.106-150 and l.159-174 (`pubkey`, `endpoints`,
    `requireSignedVersion`, `allowDowngrades`, camelCase, **no
    `deny_unknown_fields`**), l.136-148 (`allow_downgrades` ignored when a
    custom comparator is set; "removes the only guard").
  - `updater.rs` l.233 (empty headers by default), l.246-250
    (`version_comparator`), l.300-324 (`header`, `headers`,
    `clear_headers`: "sent on the update check **and download**
    requests"), l.403-419 (`on_before_exit`, `restart_after_install`,
    default true), l.444-449 (`build()` refuses empty endpoints),
    l.689-695 (`restore_update`: no request, forces signed version),
    l.712-715 (comparator use), l.738 (headers copied into `Update`),
    l.805-806 (`Update.headers` public), l.836-864 (`download` sends them),
    l.921-924 (`install` verifies), l.1009-1050 (Windows: extract,
    `on_before_exit`, `ShellExecuteW`, `std::process::exit(0)`),
    l.1055-1080 (NSIS args `/UPDATE /R /ARGS`), l.1893-1970 (signature
    and trusted-comment version check).
  - `Cargo.toml`: `rust-version = "1.90"`, `reqwest` 0.13,
    `minisign-verify` 0.3.
- `tauri-cli` **2.13.0** and **2.13.1** (the desk pins 2.13.0):
  `src/signer/sign.rs` l.20-46 (`TAURI_SIGNING_PRIVATE_KEY`, `_PATH`,
  `_PASSWORD`, `--app-version`), l.100-109 (warning without a version);
  `src/helpers/updater_signature.rs` l.150-171 (`version:` in the
  trusted comment, minisign 0.10 `sign`); `src/signer/generate.rs`
  (password only by `-p` or the prompt; `--ci` without a password makes an
  unprotected key — never used for the real key).

**Docs**:

- Tauri updater: https://v2.tauri.app/plugin/updater/ — signing
  mandatory; dynamic server format; the app exits when the Windows
  install starts; `download()` and `install()` separate.
- Tauri CLI reference: https://v2.tauri.app/reference/cli/ — `signer
  sign --app-version`, `build --config` merge order.
- Tauri Windows installer: https://v2.tauri.app/distribute/windows-installer/
  — `currentUser` needs no admin.
- Tauri config schema: https://schema.tauri.app/config/2 —
  `bundle.createUpdaterArtifacts` default `false`,
  `bundle.windows.allowDowngrades` default `true` (NSIS may install an
  older version over a newer one; our comparator decides).
- Versions (2026-12-14): `tauri` 2.13.1, `@tauri-apps/cli` 2.13.1,
  `tauri-plugin-process` 2.4.0 (not used).
- `tauri-apps/tauri-action` releases
  (https://github.com/tauri-apps/tauri-action/releases): latest **v1.0.0**.
  Not used: it signs and publishes in one third-party step with
  `contents: write`, and its `latest.json` assumes GitHub's "latest".
- GitHub immutable releases:
  https://docs.github.com/en/code-security/supply-chain-security/understanding-your-software-supply-chain/immutable-releases
  — draft first; assets and tag locked; notes, prerelease and latest
  editable; attestation; a deleted release's tag can't be reused.
- Verifying a release:
  https://docs.github.com/en/code-security/supply-chain-security/understanding-your-software-supply-chain/verifying-the-integrity-of-a-release
  — `gh release verify`, `gh release verify-asset`.
- Managing releases:
  https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository
  — "latest" by semantic versioning unless set.
- GitHub Actions secure use:
  https://docs.github.com/en/actions/reference/security/secure-use — SHA
  pinning, read-only `GITHUB_TOKEN`, environment secrets after approval.
- SmartScreen (page updated 2026-11-17):
  https://learn.microsoft.com/en-us/windows/security/operating-system-security/virus-and-threat-protection/microsoft-defender-smartscreen/
- Smart App Control:
  https://learn.microsoft.com/windows/apps/develop/smart-app-control/overview,
  FAQ https://support.microsoft.com/windows/smart-app-control-faq-285ea03d-fa88-4d56-882e-6698afdb7003
- This repo (GitHub API, 2026-12-14): public; releases `v0.76.0`–
  `v0.78.0` immutable; "latest" `v0.78.0`.

**Still to check while building**:

- R1: Dependabot `cooldown` syntax in the current Dependabot options
  reference; `npm exec --no` behaviour with npm 10/11.
- R2: that the plugin builds with the desk's `tauri =2.13.0` (or bump
  `tauri`, `@tauri-apps/api` and the CLI together); the exact `reqwest`
  version and features in `Cargo.lock` after adding the plugin.

## 13. Open questions for the owner

Each has a recommended answer; the owner accepts them.

- **Q1. Unsigned for the pilot?** **Recommended: yes**, with Smart App
  Control checked off at install and SmartScreen/antivirus noted in the R2
  acceptance test. Decide gym_desk.md Q2 before the second gym.
- **Q2. First version.** **Recommended: `desk-v0.1.0`**, then `1.0.0` by
  hand at Go live (W5).
- **Q3. How often desks check.** **Recommended: 2 minutes after start,
  then every hour.**
- **Q4. Where the real config comes from.** **Recommended: repository
  variables** `DESK_SUPABASE_URL`, `DESK_SUPABASE_PUBLISHABLE_KEY`.
- **Q5. Updates for a gym whose Cloud has ended?** **Recommended: yes**
  (one-time license; fixes still reach it).
- **Q6. Social posts for desk releases?** **Recommended: no.**
- **Q7. Dependabot updates of the desk.** **Recommended: a patch release
  each**, after a 7-day cooldown; updater-path packages need you (U9).
- **Q8. Who may press "Restart to update"?** **Recommended: any staff**,
  only with no open shift and nothing busy.
- **Q9. Approval for pause and block.** **Recommended: yes, every control
  action waits for your approval** (`desk-control`); you are the one who
  runs it, so it is one extra click.

## 14. Deferred (not in R1 or R2)

- Rings, a canary desk, a soak time and automatic promotion (r1 U5, R3).
  Revisit with the second gym.
- Contract versioning: `x-desk-contract`, the server's accepted range,
  `426 desk_update_required`, per-contract rule sets, the freeze test, an
  owner alert for a desk that must update (review M2, M3, m8). Needed
  before the first breaking sync change; that change gets its own spec.
- Idle auto-install and the rescue auto-install (review M7, m9).
- A start-up guard with a "can't start / Start anyway" screen (M7).
- The "same binary" fingerprint (M5).
- A narrow, insert-only token for registering releases instead of
  `SUPABASE_SECRET_KEY` (B3 part 3), and a signed `desk-release.json`
  checked by the desk.
- `actions/attest-build-provenance` in `build` (M9).
- Keeping the previous installer in the app data folder for an offline
  reinstall (m12).
- Showing each desk's version on the owner's web Desk page (r1 R3).
- In-desk release notes.

## 15. Review log

- r2 resolves the EGM review of r1 (single synthesizer pass; no subagents
  were available, so re-run `/egm:egm-review` before approval if
  possible).
  - **B1** (desk key sent with the download): verified in the source
    (`updater.rs` l.738, l.836-864). Fixed by our own check +
    `restore_update` with no headers (§6.7).
  - **B2** (no proof a release can update itself): the self-update test
    (§6.10) and the Dependabot exclusions (§6.15).
  - **B3** (server-only rollback authority): the client-side rules of §6.8
    and the `MIN_BINARY` wait. The key stays the repo secret (master
    decision); the residual risk is in §6.13.
  - **M4** (router/CORS): the route is a POST called from Rust; no new
    webview header, method or CORS change.
  - **M6** (shutdown): the closing fence in the async command (§6.11).
  - **M8** (additive migrations): the tighter rule, the lint and the
    downgrade sale (§6.9).
  - **M9** (sign job supply chain): the dedicated lockfile, `npm exec
    --no`, the Node verifier, pinned images (§6.4).
  - **M10** (Dependabot): exclusions and cooldown (§6.15).
  - **M11** (control workflow): approval environment, validated inputs,
    `unblock` defined (§6.12).
  - **M12** (unverified keys): read in the source (§12); a Rust config
    test.
  - **M1, M2 (partly: server-deploy gate kept), M3, M5, M7, M13**: scope
    cut (§14).
  - Minors fixed: m1 (test change in R1), m2 (hourly check; `status`
    cadence not relied on), m3 (the webview has the key: §4, §6.13), m4
    (`--release-info <file>`), m5 (anchored `url` tied to `version`), m6
    (`--latest=false` on every call), m7 (no rollback → stay, fix
    forward; key rotation raises `MIN_ROLLBACK`), m9 (re-check before
    install; offline → no install), m10 (`--ignore-scripts`, no
    clipboard), m11 (public repo check), m12 (concurrency text, no PR
    template, SmartScreen/antivirus). m8 deferred.

## R2 decisions (as built)

Deviations and choices made while building R2, none changes a rule above.

- **`paused` in the answer**: the route answers `{ok, update, paused}` (an
  additive field) so Settings can say "Updates are paused by Azm". `update` is
  still `null` while paused.
- **Feed address**: `dashboard/build/deskConfig.ts` writes
  `plugins.updater.endpoints` (`<supabase url>/functions/v1/desk_api/update`)
  into `desk.gen.conf.json`; `tauri.conf.json` keeps the public key and flags
  only. The Rust feed call reads the merged value (https only).
- **Self-update test config**: the plugin rejects http endpoints, so the test
  build (feature `update-selftest`) reads an unknown key
  `plugins.updater.selftestFeed` that the plugin ignores. The feature also
  accepts `X.Y.Z-selftest.N` versions and 127.0.0.1 installer URLs; nothing
  else changes.
- **Progress**: no progress events; Rust keeps a percent and the webview
  polls `update_status` once a second while downloading.
- **Scheduler in the webview** (`desksync/updates.ts`), Rust has commands only
  (`update_check`, `update_download`, `update_status`, `update_install`,
  `update_take_outcome`).
- **Download retries** 5 and 30 minutes, then the next hourly check
  (webview timers).
- **Shift close**: the restart is offered on the Cash page once no shift is open,
  next to the top-bar chip.
- **Every database command** takes the closing fence (`Db::enter`), including
  backup, photo and PIN commands.
- **`MIN_ROLLBACK = 0.1.0`** until the first R2 release is versioned; set it to
  that version then.
- **Analytics**: the dashboard has no analytics layer; no events.
- **Throwaway key**: `tauri signer generate --ci -w` (an unprotected key,
  because the repo's workflow test forbids `-p` on a signer command line) and
  `TAURI_SIGNING_PRIVATE_KEY_PATH`.
