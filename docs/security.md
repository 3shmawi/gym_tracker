# Security

Security is tested, not assumed. Three layers run on every pull request.

## 1. App tests (`flutter test`, folder `test/security/`)
| Test | Guards against |
|---|---|
| `secrets_test.dart` | private keys, Supabase secret/service-role keys, AWS/Stripe/GitHub/Google keys or hard-coded keystore passwords in `lib/`, `android/`, `ios/`, `website/`, `supabase/`, `env/`; non-empty `env/example.json`; `.gitignore` missing env/signing entries |
| `platform_config_test.dart` | camera permission without `required=false`, any other sensor/storage/location permission, a missing or untranslated `NSCameraUsageDescription`, `ar` missing from the iOS regions, cleartext HTTP, debuggable releases, the `azm://` scheme and an https App Link that is not exactly `azmm.pages.dev/join/` (Android + iOS entitlements, both flavors), extra exported Android activities, disabled iOS App Transport Security; notifications: `SCHEDULE_EXACT_ALARM` and `VIBRATE` (no `USE_EXACT_ALARM`, full-screen intent or boot receiver), the receiver not exported, the icon kept from R8, the iOS delegate set |
| `workflow_secrets_test.dart` | secrets pasted into CI scripts, a key written to a file without `scripts/mask_secrets.sh`, `set -x`, actions not pinned to a commit |
| `well_known_test.dart` | `.well-known` files holding anything but app ids, package names and SHA-256 fingerprints (no secrets); wrong paths (only `/join/*`) or hosts; missing `application/json` headers; website, store texts, docs and app pointing to a host other than `azmm.pages.dev` (or still to the old one) |
| `join_page_test.dart` | `website/join.html` using `innerHTML`/`document.write`/`eval`/navigation from the address, inline script or style, a third party or tracker, a store link different from the home page, a missing `/join/*` rewrite or `no-store` header, a `?c=` link |
| `supabase_backend_test.dart` | a table without RLS or without its pgTAP file, a table that keeps `anon`/`authenticated` grants, a `security definer` function without a fixed `search_path` or open to `anon`, a literal (non-random) Vault secret in a migration, a plain `code` column on `invites`, the Edge Function logging request data / reading secrets / losing JWT verification or pinned dependencies, invite PDFs or function `.env` files not git-ignored |
| `exercise_image_library_test.dart` | the picture table losing RLS or gaining a write policy or a licence outside the commercial list (no NC/ND), a seed row without its reviewed commit, author or attribution, SQL smuggled into the seed data, the upload script printing or hard-coding the Cloudinary secret, reading the unreviewed source folders, or accepting a crafted public id, a banned licence, a duplicate, a missing file or a cloud name that is not a plain name; the workflow's upload job not manual or not in the `cloudinary` environment |
| `deep_link_test.dart` | crafted/unknown deep links crashing the app or reaching unexpected screens; open redirects via query parameters; a tapped notification opens only `/workout` (its payload is never read); the gym account screens: flag off → home, signed out → `/welcome`, a link never joins, signs out or deletes, `/join/joined` cannot be faked, `scan`/`joined` are never codes |
| `gym_account_app_test.dart` | the session outside secure storage, a secret besides the session and install id, a `print` in gym code, an analytics event or property beyond the agreed ones (codes, names, ids, emails), the scanner opening a URL or returning the camera image, `signInAnonymously` outside redeem (never at launch), the router joining/signing out/deleting |
| `agent_driver_test.dart` | the Flutter Driver extension (agents tapping the app, `test_driver/agent_app.dart`) reaching a store build: nothing under `lib/` may import `flutter_driver` |

### Join page (`website/join.html`, `/join/<code>`)
It is shown to people who scan an invite QR without the app, and its address
holds a one-time code, so it only **displays** it:
- Only the path is read (never query, hash or referrer), checked with
  `^[A-HJKMNP-Z2-9]{6}$` after an ASCII-only check, written with `textContent`.
  `join-code.js` is pure and tested in Node (`test/website/join_code.test.js`,
  run in CI) against hostile addresses; `join_page_test.dart` bans
  `innerHTML`, `document.write`, `eval`, `location =`, `fetch` and trackers.
- No third-party request: Inter and Cairo are served from the site, so the CSP
  `font-src` is `'self'` plus the existing Google Fonts host (other pages). The
  page sends no referrer (`<meta name="referrer">`, `rel="noopener noreferrer"`
  on store links), is `no-store` and `noindex`.
- The app side: a link only pre-fills the field; joining needs the member's tap
  (`joinSubmitProvider`), and the whole route is behind the `gym_join` flag.

### Links that open the app
- `azm://` is a custom scheme: **any app can register it**, so treat every
  link as untrusted input. Routes only open screens; nothing in a link's
  path or query changes data (`deep_link_test.dart`, incl. `/join/<code>`,
  where the code only fills the enter-code screen and never joins).
- **Links that cannot be decoded are dropped** (`lib/core/router/link_guard.dart`,
  docs read 2026-11-03 in go_router 18.1.2 and Flutter 3.47.8 sources). A link
  with broken percent-encoding (`?day=%FF`, `/plan/%FF`) makes go_router, and
  Flutter's default `WidgetsBindingObserver.didPushRouteInformation`, throw a
  `FormatException`: no route can catch it. `LinkGuard.install()` (first thing
  in `bootstrap`, before any observer) adds an observer that sees every link
  first and consumes an unsafe one, so the app stays where it is and nothing
  else sees it; the link that starts the app goes through
  `LinkGuard.initialLocation` (unsafe: home). Every other
  `WidgetsBindingObserver` in `lib/` mixes in `IgnoresLinks` (a test fails
  otherwise). Tests: `test/core/router/link_guard_test.dart`.
- https links are verified by Apple/Google against
  `https://azmm.pages.dev/.well-known/` (HTTPS, no redirect, JSON) and only
  `/join/*` is claimed. Whoever can change `website/` on `main` controls
  which apps may open them, so `main` stays protected (PR + green checks)
  and the Cloudflare project has no other deploy path. The Android file
  lists *public* certificate fingerprints only.
- Staging bundle ids are listed next to prod in the same files; the staging
  apps are signed by the same team and are never public.
- `website/_headers` sets a strict CSP (no inline script/style, no framing,
  no third parties besides Google Fonts), nosniff and HSTS on every page.

## 2. CI `security` job
- **gitleaks** — scans the whole git history for committed secrets.
- **OSV-Scanner** — checks `pubspec.lock`, `console/package-lock.json`, `dashboard/package-lock.json` and `dashboard/src-tauri/Cargo.lock`
  against known vulnerabilities (accepted advisories: `dashboard/osv-scanner.toml`,
  section "Captain dashboard" → "Accepted advisories").
- **zizmor** — audits `.github/workflows/`: actions pinned to a commit,
  read-only tokens unless a job needs more, no credentials left after
  checkout, no untrusted text run as shell code, no risky triggers.
- **Supabase RLS tests** — `supabase test db` runs `supabase/tests/*.sql`
  (pgTAP) against a local database built from the migrations. Enable once:
  `supabase init` (creates `supabase/config.toml`), commit it.
- **Edge Function tests** (Deno, `denoland/deno:2.9.6`) and **invite tooling
  tests** (Python, hash-pinned packages) run when a PR touches
  `supabase/functions/` or `scripts/make_invites/`, and on every push to
  `main`.

## 3. Rules for new code (also in CLAUDE.md)
- New route → add hostile paths to `deep_link_test.dart`.
- New table → RLS + `supabase/tests/<table>_rls.test.sql`.
- New input → tests for empty, huge, injection-like and malformed values.
- Auth → signed-out redirect tests + "user A can't touch user B's rows" RLS tests.
- Notifications are local only (no push token, nothing sent). Ask for a
  permission at the moment it is needed, never at launch; declare the
  least Android permission that works and test it in
  `platform_config_test.dart`. The rest notification uses
  `SCHEDULE_EXACT_ALARM` (user-granted) and `VIBRATE` (normal, no prompt;
  also the in-app rest chime). Never route on a notification's payload.
- Only publishable keys in the app. Server secrets live in Supabase
  (Edge Function secrets / Vault).

## 4. CI and secrets
Treat every CI log and artifact as public: in a public repo they are.
The Dart obfuscation map (`build/app/obfuscation.map.json`) goes to Sentry
only and is never kept as an artifact: it would undo the obfuscation. The
`symbols-*` artifacts hold only `build/symbols` (split debug info).
GitHub hides a secret only where its **exact stored text** appears; a key
decoded from base64 or read out of a JSON secret is different text and
would be printed in full by any tool that echoes it in an error.

- Secrets reach scripts through `env:` only, never `${{ secrets.X }}` inside
  `run:`.
- A key written to a file (`.p8`, `.pem`, a service-account `.json`) is
  passed to `./scripts/mask_secrets.sh` right after it's written, before any
  tool reads it.
- Never `set -x`, `curl -v` or "print the config to debug" in CI.
- Env files are checked by `./scripts/check_env.sh`, which prints key
  **names** only (empty / wrong kind), never values.
- `POSTHOG_PERSONAL_API_KEY` (scope `project:read`) stays in
  `~/.app-secrets/shared.env` on your Mac; it is never uploaded to CI or put
  in `env/*.json`. Only the project key (`phc_…`, publishable) goes there.
- A secret's value must not be a common word: GitHub stars out that text
  everywhere in every log. That's why new Android keystores use the alias
  `<repo>-upload`, not `upload` (which turned "Keep the AAB for a manual
  upload" into "… manual ***").
- Pass passwords through environment variables the tool reads, not as
  command-line arguments.
- Workflows start with `permissions: contents: read`; a job that must write
  asks for exactly that. `actions/checkout` uses
  `persist-credentials: false`.
- Third-party actions are pinned to a full commit SHA with a `# vX.Y.Z`
  comment (Dependabot updates both). Tools installed in CI are pinned to a
  version: Codemagic CLI, fastlane, zizmor, gitleaks, OSV-Scanner (see
  `docs/release.md` → "Pinned tools").
- Caches: release and staging builds (signed, uploaded to the stores) don't
  restore a Gradle cache, so a cache written by a PR run can't change what
  ships. Only PR / check jobs use `gradle-cache: 'true'` in
  `.github/actions/setup-flutter`. The repo's composite actions follow the
  same rules as workflows (pinned SHAs, zizmor, `workflow_secrets_test`).
- **Azm Desk releases** (`desk-release.yml`, docs/release.md → "Desk
  releases"): the updater private key (`TAURI_SIGNING_PRIVATE_KEY` + password)
  is an environment secret of `desk-release` (main only), read only by the
  `sign` job, only through `env:`; never `-k/-f/-p/--verbose`, never a file.
  That job installs only the Tauri CLI from its own lockfile
  (`dashboard/tools/desk-signer/`, `npm ci --ignore-scripts`, `npm exec --no`),
  and a zero-dependency script verifies the signature against the committed
  public key in a step with no secrets. `build` has no secrets; `publish` is
  the only job with `contents: write`, makes immutable prereleases with
  `--latest=false`. No `actions/cache` in these jobs. Dependabot never
  auto-merges `tauri*`, `@tauri-apps/*`, `reqwest`, `rustls*`, `minisign*`.
  Tests: `test/security/desk_release_test.dart`. Secrets map: updater key and
  password (secret: owner's Mac `~/.app-secrets/apps/gym_tracker/`, backed up,
  and the `desk-release` secrets; never git, artifacts, logs, the app);
  updater public key and the Supabase URL/publishable key (public).
- No `pull_request_target`. Anything a PR can control (titles, branch or
  file names, step outputs) goes through `env:` and is quoted.

## 5. Gym accounts: invites, secrets and where they live
Design: [`decisions/gym_accounts.md`](decisions/gym_accounts.md); feature:
[`features/gym_accounts_backend.md`](features/gym_accounts_backend.md).

| Secret / sensitive value | Where it lives | Where it must never be |
|---|---|---|
| **Invite pepper** (HMAC key for codes and address hashes) | Supabase **Vault**, secret `invite_pepper`, generated *inside Postgres* by migration `0006` (`gen_random_bytes`). Nobody types or sees it. | repo, env files, CI, app, logs. Read only by `security definer` functions in the unexposed `private` schema. |
| **Secret key** (`sb_secret_…`) for `scripts/make_invites` | your password manager → the shell environment of your own computer for that one command (`SUPABASE_SECRET_KEY`, with `SUPABASE_URL`) | `env/*.json`, any workflow, the app, a flag on the command line, shell history, the repo. The script refuses to run when `CI` / `GITHUB_ACTIONS` is set. |
| **Secret key inside the Edge Function** | injected by the Supabase platform (`@supabase/server` reads it); our code never reads an env var | our source (a test fails if the function touches `Deno.env`) |
| **Invite codes** | printed on the cards only (and in the owner's hands). The database keeps `HMAC-SHA256(pepper, code)` and shows a code once, to whoever created it. | logs, analytics, the invites table, the PDF's file name, chat. A PDF of live cards is not written inside the repo and is created with mode 0600. |
| Addresses of failed attempts | `invite_attempts.ip_hash` = HMAC with the pepper, purged after 30 days | plain text anywhere |

How the invite path is protected (each item has a test):
- **Single use, 7 days, revocable, bound to the first install id**; a replay
  from another phone gets `used`; the same phone retrying gets the same
  success. Expired and revoked codes are refused. All checks and the update
  happen in one transaction with the invite row locked.
- **Brute force:** ≤ 10 failed attempts / hour / user, ≤ 30 / hour / address,
  and a global pause above 200 failures in 10 minutes. Residual risk: a valid
  code is ≈ 1 in 9 × 10⁸ per guess (29.7 bits) — fine with this throttling, and
  the *link* can carry a longer token later without UI change.
- **Who may call what:** `redeem_invite_core` and `admin_create_invites` are
  executable by `service_role` only; the Edge Function passes the user id it
  verified from the JWT, so a client can neither forge identity nor address.
  `create_invite`, `revoke_invite`, `save_plan`, `leave_gym` check the caller
  themselves and are closed to `anon`.
- **Anonymous Supabase users have the `authenticated` role**, so no policy
  relies on the role alone; managers additionally need a permanent session.
- **The function** accepts only POST + JSON ≤ 1 KB, exactly
  `{code, install_id}`, ASCII-only codes from the 31-letter alphabet; adds no
  CORS header; answers with fixed bodies; logs no request data.
- **Hostile input:** wrong types, huge strings, unicode look-alikes
  (`ſ`, `ß`, full-width), SQL/HTML-like text, newline-padded codes, a
  `__proto__` key, replay, expiry, revocation and 40-guess brute force are in
  the Deno and pgTAP tests.
- **Known, accepted risks** (decision doc §5/§12): a *recover* code lets
  the gym's captain move a trainee's identity to a phone they hold, so only
  captains you trust should hold the role, and it is refused while the person
  is active in another gym. The throttle's address comes from
  `cf-connecting-ip`, else the last `x-forwarded-for` hop; I could not verify
  which header the Supabase gateway sets, so treat the per-address limit as
  best-effort (the per-user limit, Supabase's own 30 anonymous sign-ins/hour
  per IP and the global pause still apply). The dependency trees of the Edge
  Function were not checked against OSV (not reachable from the build
  environment); the Python packages were (`pip-audit`, clean).
- `scripts/make_invites` never follows HTTP redirects (urllib would re-send
  the secret key to the redirect target); tested.
- **Needs the project to use the new API keys and JWT signing keys:**
  `@supabase/server` rejects legacy `anon`/`service_role` keys and legacy
  HS256 user JWTs (its docs, read 2026-11-02). Check before the first deploy
  (docs/release.md).

Part 2 (sessions, solo import, demo, deletion):
- **History is the person's:** staff read a member's gym sessions only while the
  membership is active, only for members they may manage, never solo sessions
  or another gym's (`workout_sessions` RLS, pgTAP). `locked` hides, never deletes.
- **`import_solo_data`** validates every session and the plan on the server
  (same limits as the app), is atomic per call, idempotent and capped; imported
  sessions are solo, so no captain ever sees them.
- **The demo code** is reusable by design, so it is limited: only a gym marked
  `is_demo`, trainee role, wiped nightly, rotated per submission, stored only as
  an HMAC, shown once to the owner's script. It is the one code that can be
  guessed more than once, so it stays under the same attempt throttling.
- **`delete-account`** deletes only the verified caller (the id never comes from
  the body, which is exactly `{"confirm":"delete"}`); it logs no id, token or
  gym name; a sole owner is refused (and the database refuses too).
- Known, accepted: a deleted user's access token keeps passing JWT checks until
  it expires (Auth does not check the database), but every row policy keys on
  `people.auth_user_id`, which is gone, so it can read and write nothing.

### Gym accounts in the app (join, switch, profile)
Design: [`features/gym_account_app.md`](features/gym_account_app.md).
- **The session** (refresh token) is in the Keychain / Keystore through
  `SecureLocalStorage`, never in `shared_preferences`. iOS items are
  `first_unlock_this_device`; a Keychain session left by an earlier install is
  dropped on a fresh install. An unreadable store means "no session".
- **Anonymous sign-in happens only when a code is redeemed**, never at launch
  (solo users make no account), and with a Cloudflare Turnstile token when
  `TURNSTILE_SITE_KEY` is set (`lib/core/captcha/`). The site key is publishable
  and lives in the env files; the **secret** is only in Supabase's Auth settings
  (`gym_account_app_test.dart` fails on a `0x4…` key in `lib/` and keeps the
  widget's origin to the website host without opening the site's CSP). A widget
  that does not answer within 20 s fails the join (never a silent skip).
- **A QR is untrusted input.** The scanner takes text only through
  `InviteCode.fromScan`: `https://azmm.pages.dev/join/<code>`,
  `azm://join/<code>` or the bare code; another host, a port, user info, a query,
  a fragment, extra path pieces or text over 200 characters is "invalid" and is
  never sent. It never opens a URL, never returns the camera image
  (`returnImage` off) and the camera is asked for only when the scanner opens.
- **A link never joins; a scan joins at once** (the person deliberately scanned).
  Double taps and repeated camera frames start one try. Errors say what to do
  next and nothing about whether a code ever existed.
- **What is stored on the phone** (shared preferences, not secret): the active
  workspace, gym names/roles/permission flags, "first screen answered". What is
  in secure storage: the Supabase session and the random install id.
- **Analytics** carries only `via`, `reason` and `to`: never a code, name, id or
  email. Sign out and delete reset the analytics identity.
- **Sign out** is one-way for an anonymous account (the dialog says so);
  **Delete account** sends exactly `{"confirm":"delete"}`, an owner types the
  gym's name first, and a sole owner is refused with the gym names.
- **Add email** checks the address shape on the phone (ASCII, ≤ 254) and leaves
  the rest to Auth; the account keeps its id, so RLS and history are unchanged.
- **Solo import** sends only workouts and the plan, in chunks of 50, with a
  `client_id` that is a hash of the workout's own content (no device or account
  id). The server validates everything again; imported workouts are solo, so no
  captain sees them. The phone keeps its data; the import marks `done` only when
  the server's total covers what was sent. `test/security/store_pages_test.dart`
  checks the privacy/terms/delete pages keep promising what the app does.
- Known, accepted: gym logos are initials only (no image request); the captain's
  name is not shown (RLS); `mobile_scanner` bundles the ML Kit model.

Running `scripts/make_invites` follows the CI rules above even though it is
local: secrets only through the environment, no `set -x` / verbose flags, no
key written to a file (so there is nothing for `scripts/mask_secrets.sh` to
mask; if you ever run it where logs are collected, mask the key first), tools
pinned (Python packages with hashes, `requirements.txt`).

### Exercise library (app)
New routes `/library` and `/library/<id>` take an exercise id and a day id from
the link: both are only compared with known ids (the bundled catalog and the
member's own plan), encoded when built (`AppRoutes.libraryFor` /
`libraryExercise`), and a link can read but never add
(`test/security/deep_link_test.dart`). The search box text is cleaned, cut to
60 characters and only compared; hostile text is covered by tests. The library
has no network, storage or secret access and sends fixed words to analytics
(`test/security/exercise_library_test.dart`). Finding (go_router 18.1.2): a link
whose query has invalid percent-encoding made go_router throw before our code
ran, for every route. Solved by `LinkGuard` (`lib/core/router/link_guard.dart`):
such links are dropped before go_router and Flutter see them.

### Exercise picture library (migrations 0013/0014, Cloudinary)
Docs read 2026-11-03: Cloudinary "Signed uploads / authentication signatures",
"Upload images", "Transformation URL structure" and "Pricing"
(`docs/features/exercise_image_library.md`). Map of what is secret:
- `CLOUDINARY_API_SECRET` (signs uploads) and `CLOUDINARY_API_KEY`: GitHub
  secrets of the `cloudinary` environment, read by `tool/exercise_images/upload.py`
  through `env:` only, masked, never printed or put in a URL, an artifact, the
  database, the app or the web page. If one leaks: rotate it in the Cloudinary
  console first (see "If a key leaks").
- `CLOUDINARY_CLOUD_NAME`: not secret (it is in every public picture URL).
- The table `exercise_images` is public to read and writable only by the
  service role; the pictures are public CC BY-SA files.
No personal data is stored or sent. The package is built from one reviewed
commit of `everkinetic/data` (`SOURCE_COMMIT`); the unreviewed folders
(`images-png-unknown`, `images-ai`) are never read.

### Gym-uploaded exercise pictures (migration 0064, Edge Function `gym_pictures`)
Design: `docs/designs/gym_uploaded_pictures.md` (Cloudinary docs read
2026-12-21). Map of what is secret and where it goes:
- `CLOUDINARY_UPLOAD_API_KEY` / `CLOUDINARY_UPLOAD_API_SECRET`: a **separate**
  Cloudinary API key made only for this function (revocable alone), kept as
  GitHub **repository** secrets and pushed by `supabase.yml` ("Set the gym
  pictures key": `env:` only, `umask 077` env file, `mask_secrets.sh`,
  `supabase secrets set --env-file`). Read only by the Edge Function
  `gym_pictures` and the `desk_api` route `admin_gym_picture_sweep`; never in
  the dashboard, the app, a log or the database. Missing → uploads are off
  (503 `uploads_off`). If one leaks: rotate it in the Cloudinary console first.
- The key reaches the whole cloud (the library too), so every `destroy` checks
  `^gym-pictures/<uuid>$` first (Deno tests).
- The function accepts only JPEG/WebP (by bytes, never SVG/HTML), ≤ 2 MB,
  ≤ 1600 px, removes JPEG APPn/COM segments and WebP EXIF/XMP before upload,
  and sends Cloudinary fixed fields only. Logs: route, status, size.
- Who: `private.can(gym, 'templates_exercises')`; limits in the database (100
  per gym, 50 uploads per gym per day from an append-only count).
- Files are public to anyone with the link (random uuid ids). Orphans and the
  pictures of gyms closed for 30 days are removed by the daily sweep
  (`body-photos-sweep.yml` → "Storage sweeps").

### Gym-chosen exercise pictures (migration 0015)
Docs read 2026-11-03 (Supabase RLS, PostgreSQL 17 constraints/policies,
PostgREST errors; read from their repositories, the sites were unreachable):
`docs/features/gym_exercise_images.md`. `gym_exercise_images` is readable by
the gym's active members only and writable by its owner/captain with a
permanent session (since 0028: owner, or a captain with `templates_exercises`, `private.can(gym_id, 'templates_exercises')`); never by `anon`, an ended
member or another gym. `exercise_id` is format-checked and never used for
authorization. Limits live in the database: 6 pictures per exercise, 1200 per
gym, `public_id` must be a library picture (FK), `updated_by` is stamped by a
trigger. `public.set_gym_exercise_images` is `security invoker` (RLS applies)
and closed to `anon`. No secrets, no personal data beyond `people.id`.
`supabase/tests/gym_exercise_images_rls.test.sql` proves each rule.

### Gym-written exercise steps (migration 0029)
Design `docs/designs/gym_exercise_steps.md`; patterns of 0015/0017 and 0028.
`gym_exercise_steps` is readable by the gym's active members only and writable
by its owner or a captain with `templates_exercises` (`private.can`); never by
`anon`, an ended member or another gym. RLS is on, `anon` and `authenticated`
lose the default grants, and `authenticated` gets select, delete and insert of
five columns only (no update; `updated_by` cannot be forged). `exercise_id` is
format-checked and never used for authorization. Limits live in the database:
8 steps per exercise (position 1-8 in the primary key), 300 characters per
text, trimmed, no control characters, one language at least, 4000 rows per gym
(guard trigger, which stamps `updated_by`). `public.set_gym_exercise_steps` is
`security invoker` (RLS applies), pins `search_path` and is closed to `anon`.
The text is coaching content, not personal data, and is never logged; the
dashboard shows it only as text. `supabase/tests/gym_exercise_steps_rls.test.sql`
proves each rule.

### Gym sections and gym exercises (migration 0032)
Design `docs/designs/exercise_sections.md`. Three tables, `gym_exercise_sections`,
`gym_exercises` and `gym_exercise_placement`, all with RLS on and the default
grants of `anon` and `authenticated` removed. Read: the gym's active members and
staff (`private.my_role_in`); write: the owner or a captain with
`templates_exercises` (`private.can`); never `anon`, an ended member or another
gym. Column-level grants: no update of `id`, `gym_id` or `parent_id`; `updated_by`
and `archived_at` are stamped by guard triggers (security definer, empty
`search_path`, a per-gym advisory lock for the counts). Limits in the database:
50 sections (two levels), 500 gym exercises (archived count), 1000 placements per
gym; names 1-40 characters, trimmed, no control characters. Gym exercises are
archived or, since 0033, deleted by the same staff (delete grant + policy
`private.can(gym_id, 'templates_exercises')`); a security-definer trigger then
deletes that exercise's pictures, video and steps (activity log kept quiet).
New `gx_` ids carry the time, so a deleted id is not handed out again. Deleting
a section deletes its archived exercises first, and is refused while live
exercises, sub-sections or placements are in it (`on delete restrict`); deleting
a gym cascades. Placement refuses `gx_` ids. The names are shown as text only. No
personal data beyond `people.id`. pgTAP: `gym_exercise_sections_rls`,
`gym_exercises_rls`, `gym_exercise_placement_rls`.

### Gym-chosen pictures in the app
`CLOUDINARY_CLOUD_NAME` is publishable (it is in every picture URL) and goes
in `env/<flavor>.json` like the other public keys; empty turns the feature
off. Picture URLs are built only from a library public id
(`exercises/[a-z0-9-]`) and a checked cloud name, with fixed transformation
words; anything else is refused before a request is made
(`test/core/media/cloudinary_url_test.dart`: `../`, URLs, `javascript:`,
upper case, look-alike letters, percent-encoding, long ids). The cache fetches
only https on `res.cloudinary.com` (no port, no user info), keeps files only
(no personal data, at most 400 × 2 MB). Cloudinary sees the device's IP when a
picture loads; the privacy policy says so (EN + AR).

### How-to videos (YouTube)
Only an 11-character id is ever stored or used; links are parsed by
`YouTubeLink` (55 shared hostile vectors) and every URL the app loads or
opens is built from the id: the player (privacy-enhanced, origin
`https://com.mohager.azm`), the thumbnail (`i.ytimg.com`, allowed in
`MediaCache`), oEmbed and "Open in YouTube"
(`https://www.youtube.com/watch?v=<id>`). Text from YouTube is shown as plain
text, cleaned of control and bidi characters and capped.
`test/security/exercise_video_test.dart`.

### Trainee dashboard views (migration 0012)
Docs read 2026-11-03: Supabase "Row Level Security" and Postgres 15+
`security_invoker` views. The four `member_*` views run **as the person
asking**, so `workout_sessions`, `plans` and `memberships` policies decide who
sees what: the trainee their own gym rows; an owner everyone's, a captain
trainees', only while the membership is active; never solo sessions, another
gym, an ended member or `anon` (grants are `select` to `authenticated` only).
`supabase/tests/trainee_dashboard_views.test.sql` proves each of these.
Anything new that reads these views must stay `security_invoker`.

### Plan templates (migration 0019)
Docs read 2026-11-10: PostgreSQL 17 "CREATE TABLE" and Supabase "Row Level
Security". `plan_templates` follows the same rules as the other gym tables:
RLS on, default grants revoked, column grants (`insert (gym_id, name, body)`,
`update (name, body)`), every policy `private.can(gym_id, 'templates_exercises')` (0028; before it `i_manage`; permanent
session; members and `anon` see nothing). The body and name are checked in the
table (`plan_problem`, `plan_name_ok`), so a hostile client can't store what
the app would refuse; stamps (`created_by`, `updated_by`, `version`) come from
a `security definer` trigger with a pinned `search_path` that is not callable
by clients. `apply_plan_template` is `security definer`, pinned, `execute` for
`authenticated` only, refuses with the same `forbidden` whatever was wrong
(no probing of other gyms' ids), and writes the plan only through `save_plan`.
Templates hold no personal data beyond the plan content and membership ids.
`supabase/tests/plan_templates_rls.test.sql`.

### Coach note and target weight (migration 0066)
Design: [`designs/coach_exercise_notes.md`](designs/coach_exercise_notes.md).
Two optional keys on an exercise in `plans.body`: `coach_note` (plain text, may
hold health details) and `target_weight`.
- **Who writes them:** only a manager of that client (`save_plan`,
  `can_for('members_plans')`). `private.plan_problem` checks both: 1–200
  characters, trimmed, no control characters but a new line, no direction
  controls; the weight in the exercise's unit.
- **Who reads them:** whoever can read the plan (`private.can_read_plan`): the
  client while active, the coach or gym owner, and staff who may view that
  client. No new table, grant or policy.
- **A client's save:** the server drops what was sent and puts the stored
  values back, matched by day and exercise id (`keep_coach_fields`), so a
  client can't write them and an older app doesn't lose them. The target goes
  when the unit changes.
- **Endings:** a membership that becomes `ended` loses both
  (`plans_end_coach_fields`), and a manager's save after that is stored
  without them.
- **Templates** never keep them (`plan_templates_guard`).
- **Copies to other clients** are stripped by the **dashboard only**
  (`PlansRepository.replace`): the server can't tell a copy from an edit.
- `import_solo_data` and the personal backup write only the caller's own
  `personal_plans` row.
- The note never goes to logs, errors, push or the activity log.
- **On the phone:** the two values are part of the gym plan copy
  (`gym.plan.<membership id>` in shared preferences), in plain text. The copies
  are cleared on sign-out, account deletion and when a membership ends (at the
  next membership refresh while signed in). A session that ends by itself keeps
  them, so an unsent edit is not lost. A phone backup (iCloud / Android Auto
  Backup) may include them.
- **In the app:** hostile values (too long, control or direction characters,
  out of range) read as none; analytics gets counts only
  (`test/features/workout/domain/entities/coach_fields_test.dart`).
- pgTAP: `supabase/tests/coach_exercise_notes.test.sql`.

### Cardio in plans and sets (migration 0067)
Design: [`designs/cardio_logging.md`](designs/cardio_logging.md). No new
table, grant or policy. The app checks typed times and distances against the
same limits (typed, restored and imported values: `cardio_entry_test.dart`,
`restore_rows_test.dart`), and analytics carry only a count of rounds.
- `plan_problem` checks the cardio keys (`secs` 1–36000, `meters` 1–300000,
  `dist` only `"m"`, `reps` 1, refused on other units) and `sets_problem` the
  same limits on a set, with weight 0 and reps 1. Each type is checked before
  any cast.
- A save from an app that doesn't know cardio can't drop a target
  (`keep_cardio`, not callable by `anon` or `authenticated`); the rights check
  and the size limit run on the merged body.
- `member_exercise_progress` stays `security_invoker`.
- pgTAP: `supabase/tests/cardio.test.sql`.

### Set effort, warm-ups and the effort target (migration 0069)
Design: [`designs/set_effort.md`](designs/set_effort.md). No new table, grant
or policy; both views stay `security_invoker`.
- `sets_problem` checks `rir` (whole, 0–5) and `warmup` (only `true`), never
  both and never on cardio; `plan_problem` checks `target_rir` (whole, 0–5,
  not for holds or cardio). Each type is checked before any cast.
- Only a manager writes `target_rir`: a client's value is replaced by the
  stored one (`keep_coach_fields`), and templates and ended memberships drop it.
- In the app and the dashboard a hostile value reads as none.
- pgTAP: `supabase/tests/set_effort.test.sql`.

### Gym settings and logo upload (dashboard D5)
The dashboard writes `gyms` (`name`, `logo_path`, `history_after_end`) and
`gym-logos/<gym_id>/logo.png|jpg` through the existing grants and policies
(migrations 0005, 0008; since 0020 only the owner may write: `private.i_own`,
active owner on a permanent session). Before any request a logo is
checked by size (≤ 512 KB) and by its first bytes (PNG/JPEG signatures, so a
renamed SVG or script is refused), then decoded and redrawn on a canvas so only
pixels are uploaded (EXIF such as GPS place never leaves the computer). The
object path is built from the gym id and the checked type, never the file name.
Previews are canvases, so the CSP keeps `img-src` without `blob:`/`data:`.
Only the owner sees the forms; a captain gets the page read-only, and the
server agrees (migration 0020: "owners update their gym" and "owners
upload / replace / delete their gym logo"). pgTAP:
`supabase/tests/gym_settings_owner_only.test.sql` (a captain, an owner on an
anonymous session, an ended owner and another gym's owner write nothing; no
write policy on `gyms` or `gym-logos` still uses the old `private.i_manage`, which 0028 drops after re-pointing everything else; the logo policies were already owner-only).

**Gym logos in the app** (migration 0023, `docs/designs/gym_logo.md`). A logo
comes from a server row and a file someone uploaded, so nothing in either is
trusted.
- **The path.** It is kept only if it is exactly `<this gym's
  id>/logo.png|jpg|jpeg`, so it can't point at another gym's folder or contain
  `..`. It is checked again before the download URL is built.
- **The bytes.** They are checked before any decode (`GymLogoCheck`):
  - 1 B–512 KB;
  - a PNG or JPEG signature;
  - the width and height read from the header, 16–2048 px a side, so a small
    file that claims a huge picture is refused;
  - not an animated PNG.

  The tile then decodes at its own size only (`ResizeImage`).
- **The file name.** On the phone it is built only from a checked UUID and an
  integer version. Files are deleted on sign-out, session end and account
  deletion.
- **Who can read and write.** Members download with their own session from
  the private bucket (0008 policies). `logo_updated_at` is written only by a
  trigger: it is not in the update grant.
- **Tests:** `test/security/gym_logo_test.dart`,
  `test/features/gym/domain/gym_logo_test.dart`,
  `test/features/gym/data/gym_logo_data_test.dart`, pgTAP
  `supabase/tests/gym_logo_version.test.sql`.

**Gym brand colour** (migration 0021): `gyms.brand_color` holds one
`#rrggbb` value or null. The table refuses anything else (`private.brand_color_ok`:
the exact format in lower case, and channels at least 40 apart), so no markup,
script or oversized text can be stored there. Only the owner writes it (the
same policy and a column grant); members read it; `anon` nothing. The app
does not trust the stored value either: it parses it again and makes its own
colours with a guaranteed contrast, so a bad value can only mean Azm's
colours (`docs/designs/gym_brand_colours.md`). pgTAP:
`supabase/tests/gym_brand_color.test.sql`.

### Azm Desk (Windows, `dashboard/src-tauri/`)
Docs read 2026-12-09: Tauri CSP (https://v2.tauri.app/security/csp/),
`keyring-core` 1.1.0 (https://docs.rs/keyring-core/1.1.0/) +
`windows-native-keyring-store` 1.1.0. Feature doc:
[features/desk.md](features/desk.md).
- **CSP** is in `tauri.conf.json` (base: only the Tauri bridge, for dev) and is
  generated per build by `dashboard/build/deskCsp.ts` into
  `src-tauri/desk.gen.conf.json`: `default-src 'self'`, no `unsafe-`, no
  wildcard, `connect-src` only `ipc:`, `http://ipc.localhost` and our Supabase
  project's `/functions/v1/` and `/storage/v1/object/` paths. `freezePrototype`
  is on and `withGlobalTauri` is off.
- **Capabilities**: one file, window `main`, permissions exactly
  `core:default`. No remote URLs. No SQL, shell, updater or http plugin: the
  database and the secrets are our own Tauri commands.
- **Database commands** (`src/db.rs`): `db_query` accepts only a statement that
  starts with `SELECT` or `WITH` (anything else is `read_only`) and runs it
  with `PRAGMA query_only = ON`, so a write hidden in a `WITH` or a second
  statement is refused by SQLite itself; every write
  goes through `db_tx`, which runs all statements of a tx in one transaction.
  Values are always bound parameters, never pasted into SQL by the app
  (`DeskStore` quotes only column and table names from the rules' allow-list).
  Errors to the webview are short codes (`unique`, `check`, `foreign_key`,
  `bad_param`...) and never carry parameter values or rows.
- **Secrets** (`src/secrets.rs`): the desk key and the backup keyring are kept
  in Windows Credential Manager (service `com.mohager.azm.desk`) through
  `keyring-core` + `windows-native-keyring-store` (Windows only, no `zbus`). Only the names `desk_key` and `backup_keys` are allowed
  (`unknown_secret` for any other); values are never logged, never put in the
  database, never in an error. The pairing code is never stored.
- **Pinned crates**: every dependency in `Cargo.toml` is `=x.y.z`;
  `Cargo.lock` is committed, builds use `--locked`, OSV-Scanner scans it and
  Dependabot updates it. Accepted advisories (reason + expiry date, ~30 days
  at most) are in `dashboard/src-tauri/osv-scanner.toml`; today only
  RUSTSEC-2026-0543 (chrono unmaintained, locked but never compiled).
- **No secrets**: the desk bundle holds the publishable Supabase values only
  (`check_dist.mjs --desk` walks it for secret shapes). W0's installer is built
  with placeholders and is unsigned (docs/release.md → "Desk releases"); a
  release build uses the repository variables `DESK_SUPABASE_URL` and
  `DESK_SUPABASE_PUBLISHABLE_KEY` (publishable, in the binary anyway). The optional
  `DESK_SENTRY_DSN` (repository variable, publishable: a DSN without a secret
  part only lets a client send events) is built in as `VITE_SENTRY_DSN`; the
  desk CSP then also allows `connect-src` to that project's one envelope URL
  (`https://oN.ingest.sentry.io/api/<project>/envelope/`), nothing else of Sentry.
- **Smoke test**: `azm-desk --smoke` (CI, on the built binary) applies the
  migrations to a throw-away SQLite file, writes one sale tx with its hash
  chain, verifies the chain from GENESIS and checks that a bad tx rolls back.
- **Tests**: `test/security/desk_test.dart` (config, capabilities, pins, no
  `tauri-plugin-sql`, the read-only guard and the secret allow-list),
  `dashboard/test/desksync/` (hostile text stored verbatim, unknown column or
  table names refused), Rust tests in `src/db.rs` and `src/secrets.rs`,
  `dashboard/test/deskCsp.test.ts`, `check_dist.mjs --desk`.
- **Desk input and owner-only actions (W2a, `src/desksync/text.ts`, `ctx.ts`)**:
  every typed value is cleaned before any write: control characters and bidi
  overrides (U+202A-202E, U+2066-2069) are stripped, whitespace collapsed,
  lengths capped in code points, numbers must be real integers in range, wrong
  types are `invalid`. Text is otherwise stored as typed (injection-like
  strings are data: every query is parameterized and `DeskStore` quotes only
  allow-listed names). Settings, packages, staff, extend and anonymize are
  owner-only (the owner role, or the owner PIN for that one action, which
  records `owner_pin_used`). Tests: `dashboard/test/desksync/` (hostile input,
  permissions, read-only desk).

#### Desk sync server (W1a-1, migration 0035, `desk_api`)
Docs read 2026-12-09: Supabase Edge Functions and Storage signed URLs.
- **Desk key**: 32 random bytes (43 base64url characters) made **on the desk**
  and never sent during pairing, only its SHA-256 (`key_hash`;
  [designs/desk_safe_pairing.md](designs/desk_safe_pairing.md)). Older desks
  got a key made by `pair`. It is sent in the header `x-desk-key`. The database stores only its SHA-256 (hex) in
  `gym_desks.key_hash`; the key is never stored, logged or echoed (tests
  check responses and logs). On the PC it lives in Windows Credential Manager
  (W1a-2). A revoked key dies at once; a retired one may only `push` (held)
  and `status`, for 30 days.
- **`verify_jwt = false`** for `desk_api`: the desk has no Supabase session.
  The function checks the key on every route but `pair`, which is protected
  by the single-use 10-minute code (HMAC with the invite pepper) and the
  throttle: 10 failures per IP hash per hour and 500 in total
  (`desk_pairing_attempts`, a throttled call records nothing).
- **Functions**: everything `desk_api` calls (`desk_pair`, `desk_auth`,
  `desk_status`, `desk_rate_check`, `desk_apply_batch`, `desk_pull`,
  `desk_backup_keys`) is executable by `service_role` only. The five owner
  RPCs check `private.i_own` inside. All set `search_path = ''`.
- **Tables**: RLS on, no policies, nothing granted to `anon` or
  `authenticated`, including the 16 mirror tables; pgTAP proves it.
  The desk key can never read members, plans or another gym.
- **Backup keys** (`private.gym_backup_keys`): a trigger refuses deletes while
  the gym exists; they rotate when a desk is retired or revoked. Only the
  active desk is sent the keyring.
- **Buckets** `desk-snapshots` and `desk-photos`: private, no storage
  policies; only signed URLs (upload: one path, 50 MB / 5 MB bucket limits;
  download: 10 minutes) made by the function with the secret key.
- **CORS**: only `http://tauri.localhost` and `tauri://localhost`; headers
  `content-type, x-desk-key`.
- **Limits**: bodies 1 MB for `push`, 4 KB elsewhere (413); `push` 30 calls a
  minute per desk (429 + `Retry-After`); at most 500 txs and 5000 ops per tx.
- **Hostile input**: `_shared/desk/rules.ts` and `validate.ts` tests cover
  empty, huge, injection-like, wrongly typed, extra-column and negative-money
  input; SQL only ever uses table names that match `private.desk_tables()`.
- **Alerts and logs**: alerts hold ids and counters only; a failed apply logs
  the SQLSTATE only, never row data.

#### Desk backups (W1a-3)
- **Crypto**: every snapshot and local copy is zstd, then XChaCha20-Poly1305
  (`chacha20poly1305` 0.11.0) with a random 24-byte nonce; the **header is the
  associated data**, so changing the key id, version or nonce fails to open.
  Decompression is bounded (512 MiB). The keyring is read inside Rust from
  Credential Manager and never crosses into the webview; commands return
  sealed bytes and short codes only (never paths with user names, keys or
  row data). Honest limit: this protects copies outside the PC and our
  bucket, not against our own service role; the live database is not encrypted.
- **Names**: `backup_local_restore` takes a file name that must match
  `^\d{13}\.azmbak$` (tests: `..\x`, `/etc/passwd`, `a.azmbak`); the webview
  never sends a path. Temp files are in an app folder and always deleted; the
  old database is kept as `broken-*.db`.
- **Admin route** `desk_api/admin_retention`: header `x-desk-admin` vs the
  function secret `DESK_ADMIN_TOKEN` (constant time over SHA-256 of both); the
  route is 404 when the secret is unset or under 32 characters; any request
  with an `Origin` is 403 and no CORS header is ever sent. It deletes only
  files named `<gym>/<desk>/<ms>.bin` under the listed gym and returns counts.
- **Workflow** `desk-retention.yml`: `permissions: contents: read`; the issue
  job alone has `issues: write`; no checkout; the token comes only through
  `env:`, is masked, and goes in a header read from a pipe (never on a
  command line). `supabase.yml` writes the token to a `umask 077` file, runs
  `scripts/mask_secrets.sh`, calls `supabase secrets set --env-file` and
  deletes the file.
- **Admin route** `desk_api/admin_reports` and **workflow** `content-reports.yml`
  (message reports): same token rules as `admin_retention`. The database function
  `content_reports_summary` is `service_role` only and answers numbers. The workflow:
  `permissions: contents: read`; the issue job alone has `issues: write`; no
  checkout, no third-party action; the token only through `env:`, masked, header
  read from a pipe. It never prints a message text, a gym, a person, a report id
  or a reason note (the repository is public): the issue body is built from
  digits-only values and one `YYYY-MM-DDTHH` date. On failure the run is red and
  nothing else is written.

#### Desk staff PINs (W1b)
- **Storage**: `staff_pins` holds an Argon2id PHC string (`argon2` 0.6.0,
  m = 19456 KiB, t = 2, p = 1, random salt per PIN), the failed count, the
  lock time and the lock level. It is local only and never synced. PINs deter;
  the real control is the server's rules (gym_desk §6.6).
- **The webview never touches it**: `db_query` and `db_tx` refuse any SQL
  naming `staff_pins` (any case, quoted or not) with `forbidden_table`, so a
  hash cannot be read or written from the page; only `pin_*` commands in Rust
  can, and they return a verdict, never a hash.
- **No file or settings statements from the webview**: the same guard refuses
  any statement using `ATTACH`, `DETACH`, `VACUUM`, `PRAGMA` or
  `load_extension` (`forbidden_table`), so the page cannot copy the database
  to a file, open another one or turn off `foreign_keys`. Backups and the
  integrity check are Rust commands.
- **Input**: a PIN is exactly 6 ASCII digits (`bad_pin` otherwise; the UI maps
  Arabic digits first); ids and tried PINs are cut at 64 characters before any
  work. Wrong tries lock the PIN for 1 / 5 / 30 minutes; a try on a locked PIN
  is not checked or counted. Errors are short codes and nothing logs a PIN, a
  hash or a key. Changing or clearing a PIN needs the owner's PIN, and a wrong
  one counts as a failed owner try.
- **Restore**: a snapshot restore keeps the snapshot's PINs but puts this PC's
  `owner` row over the snapshot's, so the PIN set at pairing wins.
- **Read-only desk**: `DeskStore.write` refuses writes when the desk is revoked
  or the 14-day trial is over, in the store and not only in the UI.

### Azm Desk gym card links and app check-in (W6a, migration 0039)
- **New tables** (all RLS on; pgTAP `gym_card_links.test.sql`): `desk_customer_links` and
  `checkin_requests` (select for `authenticated` only through a policy: the linked trainee's own rows or
  the gym owner's; no insert/update/delete grants), `gym_checkin_codes` (nothing granted: owner RPCs only),
  `desk_link_codes` and `gym_card_attempts` (no policies, nothing granted). `anon` can do nothing.
- **Codes**: link codes (6 characters, 24 hours, single use) and gym check-in codes (16 characters) are
  stored only as an HMAC (`private.hash_invite_code`, vault pepper); never logged. The owner
  gets a check-in code once, in the `checkin_code_rotate` answer; the dashboard keeps it in memory and draws
  the QR (`azm-checkin:<code>`, not a link).
- **Functions**: all `security definer`, `search_path = ''`, revoked from `public` and `anon`.
  `desk_link_code_create` is `service_role` only (called by `desk_api` after the desk key check);
  the trainee RPCs need an active trainee membership; the owner RPCs check `private.i_own`.
- **Throttles**: link and check-in attempts per account (failures are returned, so they are recorded);
  20 link codes an hour per gym.
- **Privacy**: no location; `app_checkin_pending` and `app_checkin_far` alerts hold ids and counters only.
- **Hostile input**: the desk and web parse every reply defensively (a wrong-shape code is refused, nothing
  is drawn); tests cover injection-like, over-long and bidi input.

### Gym card in the app (W6b, flag `gym_card`)
- **What the phone keeps**: the last card the server sent, per gym, in
  shared preferences (`gym_card.card.<gymId>`: name, card number, package, end
  date, sessions, status, time saved; at most 4096 characters; a damaged or
  oversized copy reads as nothing), and a "reminders asked" marker. It is
  cleared on unlink, on sign-out, when the session ends and on account
  deletion (`PrefsGymLocalRepository.clear` calls the cache's `clearAll`,
  which also cancels the reminders), and when the server says "not linked".
  It is not backed up.
- **What never leaves the phone**: the card, the name and the card number are
  never sent to analytics, Sentry or logs (`toString` of the entities is
  masked; events carry only `via`, `offline` and `result`). The link code and
  the check-in code are never logged or kept after use. Reminder text has no
  name or gym; the schedule is made on the phone.
- **Input**: codes are parsed strictly (ASCII alphabet, exact length and
  prefix; a scan that is not a code is never sent). Server replies are
  validated (barcode length and characters, dates, enums); a wrong shape is a
  failure, not a crash. Name and package have control and bidi characters
  removed and are length-capped.
- **Accounts**: the four RPCs refuse anonymous accounts (42501); the app
  shows "Secure your account first" instead of calling them.
- **Packages** `barcode_widget` and `screen_brightness`: run on the phone,
  no network, no extra permission (checked 2026-12-14).
- **Tests**: `test/features/gym_card/`, `test/security/deep_link_test.dart`.

### Member requests in the app (D1b, flag `gym_requests`)
- **Data**: the payer name and the transfer reference a member types are
  financial info. They go only to the RPC `member_request_create` (payload
  validated again by the server: payer 1 to 60, reference 0 to 40 of
  `[A-Za-z0-9-]`, control and bidi characters stripped) and are shown back
  only to that member. They are nulled 90 days after the request closes and
  the row is deleted after 1 year (D1a purge).
- **Never logged**: `test/security/gym_requests_test.dart` reads
  `lib/features/gym_requests` and fails on any print or log call, on an
  analytics event other than the three agreed (property `kind` only) and on a
  monitoring call that carries payer, reference or reason.
- **Links**: only `https://ipn.eg/...` opens (exact host, https, no user info,
  visible ASCII, port 443 or none), in the external browser, from one
  function (`ipnLink`, re-checked before `launchUrl`). No `tel:`, `wa.me` or
  `mailto:` is built from a member's text. The route `/profile/card/requests`
  reads no query values and sits behind the flag.
- **Push**: a `member_request` tap is accepted only with a UUID gym and id; it
  opens My requests for a gym the member belongs to, otherwise Profile.
- **Tests**: `test/features/gym_requests/`, `test/core/push/`,
  `test/security/deep_link_test.dart`, `test/security/gym_requests_test.dart`.

### Gym announcements (W8a, migration 0044)
- **Who can send**: only the gym's owner with a permanent account
  (`private.i_own` and `private.is_permanent`); `gym_announce`, `announce_reach` and
  `gym_announcements_list` raise 42501 for anyone else. Members read through `my_announcements`,
  which returns only their own active trainee memberships' news. Both tables have RLS on and no
  policy, and all privileges are revoked from `anon` and `authenticated`.
- **Text rules**: control and bidi characters (`U+0000-0008`, `000B-001F`, `007F-009F`, `061C`,
  `200B-200F`, `202A-202E`, `2060`, `2066-2069`, `FEFF`) are removed by the server
  (`private.announce_clean`) and by the dashboard (`announceText.ts`) with shared test vectors;
  title 1-60 and body 1-500 code points. Text is drawn as plain text in the web page and the app:
  no HTML, no markdown, no link detection.
- **Limits**: 2 per gym in a rolling 24 hours (counted after `lock_gym`), 5000 recipients.
- **Retention**: `private.desk_purge()` deletes announcements after 90 days, and at once for
  soft-deleted gyms; the app asks for the last 30 days, at most 50.
- **What the phone keeps**: only `announcements_seen_<gymId>` (a time stamp) in shared
  preferences, and the last list in memory for the run. Analytics: `announcements_viewed` with a
  count bucket only; no text, no ids.
- **Tests**: `supabase/tests/gym_announcements.test.sql`, `test/features/announcements/`,
  `test/security/deep_link_test.dart` (`/profile/news`), the dashboard Vitest and Playwright files.

### Member requests (D1a, migration 0048)
- **Tables**: `gym_pay_options` and `member_requests` have RLS on, no policy, and every privilege revoked from `anon` and
  `authenticated`; everything goes through `security definer` functions with `search_path = ''`. pgTAP:
  `member_requests_rls.test.sql`, `gym_pay_options_rls.test.sql` and the two behaviour files.
- **Who**: owner RPCs need `private.i_own` and a permanent account (42501 otherwise). Desk answers go through `desk_api`
  (`request_decide`, `request_failed`) with the desk's signed request and the staff's `requests` permission.
- **Payer and reference are personal financial data.** They live in the database, on the owner web page, in the desk's
  SQLite and its backups. They are shown as plain text inside `<bdi>`, never put in links, alerts, push texts, analytics,
  logs or error messages. The server nulls them 90 days after a request closes (`private.desk_purge`, the update bumps
  `server_seq` so the desk copy is nulled at the next pull) and deletes the row a year after closing; the desk deletes its
  copies in the same `afterPull` pass. Desk backups keep them for the backup retention.
- **Links**: `tel:` and `wa.me` are built from the desk's own phone number for that customer, never from what the member
  typed (`waNumber`, `waText`; the owner web checks the finished link is `https://wa.me/...`). Only `https://ipn.eg/` pay
  links are meant to be clickable (D1b).
- **Input**: decline, checking and close texts are 1 to 200 characters, control and bidi characters removed on both sides
  (`requestText.ts`, the SQL function); the pay fields are checked by the same patterns in SQL and in `PayOptionsCard.tsx`.
- **Tests**: hostile-input cases in `dashboard/test/requests-ui.test.tsx` and `test/desksync/requests.test.ts`.
- **Privacy policy and Play data-safety** are updated with D1b (the member side); nothing in the app collects it yet.

### Gym news push (W8b, migration 0045, Android)
- **Secret**: `FCM_SERVICE_ACCOUNT` (the Firebase service-account JSON) lives only as a Supabase function secret. The owner sets it locally with `supabase secrets set`; never in the repo, GitHub, CI logs or the app. If it leaks: delete the key in Google Cloud -> IAM -> Service accounts -> Keys, create a new one, set it again. Code never logs it, a token or a message text (counts only).
- **Public values**: the four `FIREBASE_*` env values are publishable. Restrict the Android API key in Google Cloud (Credentials -> API restrictions: only "Firebase Installations API" and "FCM Registration API"; Application restrictions: Android apps with the package and the release SHA-1).
- **No config files**: no `google-services.json`, no `GoogleService-Info.plist`, no Gradle plugin; `test/security/push_config_test.dart` checks it and allows only `firebase_core` and `firebase_messaging`. `secrets_test.dart` allows the Google API key pattern only in git-ignored `env/*.json` under `FIREBASE_*_API_KEY`; every tracked file is still scanned.
- **Registration IDs** (`push_tokens`): RLS on, no policy, no table privileges for `anon` or `authenticated`; they save or delete only their own through definer RPCs; `announce_claim` and `announce_result` are for `service_role` only. A person keeps 5 IDs at most; unused IDs are purged after 60 days; sign-out, account deletion and turning off delete them.
- **`notify_members`**: needs a signed-in, non-anonymous owner of the announcement's gym (checked server side); with no secret set it answers `push: off` and sends nothing.
- **Payload**: "gym name: title", the start of the message, and `{type, gym_id, id}`; shown private on the lock screen. A tap is accepted only when the type is `announcement` and both ids are UUIDs (`PushNewsTap.tryParse`).
- **Tests**: `supabase/tests/push_tokens.test.sql`, `push_tokens_rls.test.sql`, `notify_members/*.test.ts` (test RSA key made at test time), `test/security/push_config_test.dart`.

### Captain dashboard (`dashboard/`, azmm-dash.pages.dev)
Docs read 2026-11-04: Supabase email OTP
(https://supabase.com/docs/guides/auth/auth-email-passwordless), Cloudflare
Pages headers and Git integration. Feature doc:
[features/dashboard.md](features/dashboard.md).
- **Separate origin.** The dashboard is its own Pages project, so the
  website's CSP (`connect-src 'none'`, `website/_headers`) is unchanged and
  `join.html` never shares an origin with code that talks to Supabase.
- **Headers** are written to `dist/_headers` by `dashboard/build/headers.ts`
  at build time, for every path (`/*`). The CSP, with the real project ref in
  place of `<project-ref>`:
  `default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' https://<project-ref>.supabase.co/storage/v1/object/sign/body-photos/; font-src 'self'; connect-src 'self' https://<project-ref>.supabase.co wss://<project-ref>.supabase.co; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'; frame-src 'none'; worker-src 'self'; manifest-src 'self'; upgrade-insecure-requests`.
  With `VITE_TURNSTILE_SITE_KEY` set, the build adds
  `https://challenges.cloudflare.com` to `script-src` and replaces
  `frame-src 'none'` with `frame-src https://challenges.cloudflare.com`
  (Cloudflare's Turnstile CSP guidance, read 2026-11-04); nothing else
  changes. The site key is publishable; the Turnstile secret lives only in
  Supabase → Authentication → Attack Protection.
  With `VITE_CLOUDINARY_CLOUD_NAME` set (D2, exercise pictures), the build
  adds **one path prefix** to `img-src`
  (next to the body-photos one below):
  `https://res.cloudinary.com/<cloud>/image/upload/` (never the whole host,
  never `connect-src`). Picture URLs are built only from a library
  `public_id` and fixed transformations (`src/exercises/pictures.ts`), images
  load with `referrerpolicy="no-referrer"`, and the dashboard makes **no**
  request to YouTube: a gym video is stored as its 11-character id, and
  "Open on YouTube" is a plain link (`rel="noopener noreferrer"`) that only
  the captain's click follows. `scripts/check_dist.mjs` checks `img-src`.
  `img-src` also has **one path prefix** for body photos (body progress, owner
  web): `https://<project-ref>.supabase.co/storage/v1/object/sign/body-photos/`,
  the signed-URL path of the private bucket and nothing else of Storage. A
  member's photo shows only after the owner or captain with `members_body`
  taps "Show photos"; the 120-second signed URL lives in memory only, is used
  as an `<img src>` (never a link, never logged, never in the address bar or
  storage), and no download button is offered.
  Also: `Strict-Transport-Security: max-age=31536000; includeSubDomains`,
  `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`,
  `Referrer-Policy: no-referrer`, `Cross-Origin-Opener-Policy: same-origin`,
  `Cross-Origin-Resource-Policy: same-origin`, `Permissions-Policy` with
  camera, microphone, geolocation, payment, usb and interest-cohort off,
  `X-Robots-Tag: noindex, nofollow`, and Pages' default
  `Access-Control-Allow-Origin: *` removed. `index.html` and `/` are
  `no-store`; `/assets/*` is immutable.
- **No inline script or style, no `data:` URIs**: the CSP has no
  `'unsafe-inline'`; Vite builds with `assetsInlineLimit: 0` and no module
  preload polyfill.
- **Publishable keys only.** The build reads `VITE_SUPABASE_URL` and
  `VITE_SUPABASE_PUBLISHABLE_KEY` and **fails** if the URL is not
  `https://<ref>.supabase.co` or the key is `sb_secret_…`, mentions
  `service_role`, or is not `sb_publishable_…`. The error never prints the
  value. No secret exists in GitHub or Cloudflare for D0.
- **Session.** supabase-js keeps the session in `localStorage`
  (`sb-<project-ref>-auth-token`) with auto refresh and
  `detectSessionInUrl: false`, so an address can't plant a session. Sign-out is
  `scope: 'local'`. The only other stored values are
  `azm.dashboard.prefs.v1` (language, theme) and, on the desk,
  `azm.desk.reduceEffects` (`1`/`0`); both are written only by
  `src/core/prefs.ts`. The CSP and the no-third-party
  rule are what protect the stored token: any script injection would read it,
  which is why there is no inline script and no HTML injection (text is always
  rendered as text).
- **Sign-in leaks nothing.** `signInWithOtp` uses `shouldCreateUser: true`
  (migration 0030: a captain invited by email has no account yet). The answer
  is the same for every address (an HTTP 422 `otp_disabled` shows the same
  "check your email" screen), the Turnstile CAPTCHA limits sign-ups, and an
  account with no membership and no invite sees "No gym" and reaches no gym
  data (RLS). Invite emails are hidden by column grants (no role can select
  `invited_email`); only the owner reads them through `captain_invites`. The
  invitee is proven by `auth.users.email_confirmed_at` on a permanent session
  (`my_captain_invites`, `answer_captain_invite`), never by a claim or a
  parameter, and every wrong answer is `invite_not_found`. Limits: 20 pending
  invites per gym and 30 sends a day. Codes are 6 digits, one request per address per
  60 s, valid 1 hour (Supabase defaults). Supabase's built-in email service
  allows 2 emails per hour: use custom SMTP before real use.
- **Anonymous sessions never manage.** `private.is_staff` (behind `can` / `can_for`) requires a permanent
  JWT. If the dashboard finds an anonymous session it signs it out locally.
  RLS (migration 0005) stays the real gate: the dashboard hides nothing the
  server would allow, and allows nothing the server refuses.
- **Untrusted text.** Names from the database are cleaned of bidi and control
  characters (`cleanName`) and shown as text.
- **Invite codes (D1).** A code is shown once and lives only in component
  memory: never in the URL, `localStorage`, `sessionStorage`, a cookie, a log or
  an event (`e2e/members-security.spec.ts` checks storage and the URL after
  making codes). Leaving the page, the tab or the browser's Back while codes are
  shown asks first. The server keeps only an HMAC; the dashboard never selects
  `code_hmac` (it has no select grant either). A code is checked against the
  server's alphabet before any QR is drawn.
- **QR re-decode rule.** Every QR is decoded again with `jsQR` before a card can
  be printed; a card that does not read back is never printed. Level H, logo box
  18 % of the symbol (20 % is the hard limit).
- **File import (names).** Browser only, nothing uploaded. 1 MB limit before and
  after reading; `.xlsx` is unzipped through a filter (only the workbook, rels,
  shared strings and sheets) with a 20 MB unzipped cap (zip bomb); OLE files
  (old `.xls`, password-protected workbooks) are detected by magic bytes and
  refused; XML goes through `DOMParser` as data only (no entity loading, parser
  errors refuse the file); first sheet only, 5000 rows, 26 columns. Every cell is
  cleaned (`cleanName`) and rendered as text.
- **Logo drawn from a bitmap.** The gym logo (private bucket `gym-logos`,
  512 KB, PNG or JPEG) is decoded with `createImageBitmap` and drawn on a
  canvas, as is the QR. No `blob:` or `data:` URL is ever put in the page, so the
  CSP (`img-src 'self'`) is unchanged.
- **RLS refusals are messages.** A write that RLS or a guard refuses (no row
  came back, `42501`, the last-owner `23514`, `person_in_other_gym`) shows a fixed
  message; nothing is retried blindly and the server's text is never shown. The UI
  hides what the server would refuse (captains cannot change captains or owners,
  only owners invite captains, by email) but allows nothing the server refuses.
- **Router.** Only `/`, `/sign-in`, `/gyms`, `/g/<uuid>/members`,
  `/g/<uuid>/members/<uuid>`, `/g/<uuid>/members/add` and `/add-captain` exist; ids
  must match the UUID pattern, anything else is "not found".
- **Previews** (`*.azmm-dash.pages.dev`) are `noindex` but public unless
  Cloudflare Access is on, and use the same Supabase project.
- **First owner** is created by hand in the Supabase SQL Editor (runbook in the
  feature doc); that SQL runs with the editor's privileges and is never run
  from CI.
- **Tests:** `dashboard/test/` (config rejects secret/odd keys, failure
  mapping, text cleaning, hostile router paths, no-enumeration sign-in,
  anonymous refused, exact CSP and `_headers` limits, QR round trip, hostile
  files) and the Playwright run with axe (`members-security.spec.ts`: hostile
  names render as text, no request leaves the site, no code in storage); `test/security/dashboard_test.dart` (static guards: no secrets in
  `dashboard/`, no inline script/style, no third-party hosts).
- **Dependencies.** The CI `security` job's OSV-Scanner scans
  `dashboard/package-lock.json` next to `pubspec.lock`, and the `dashboard` job
  runs `node scripts/audit.mjs` (`npm audit` at low and above). Vulnerable
  packages are fixed or upgraded (e.g. vitest 4.1.12, `minimatch` overridden
  to 11.0.25, `cross-spawn` to 7.1.2, `css-what` to 8.1.0 for three
  advisories on 2026-12-10; it is pulled in at build time by
  `@preact/preset-vite` → `vite-prerender-plugin` → `node-html-parser` →
  `css-select@5`, which still asks for `css-what@^6`, and both builds and
  the prerender pass with 8.1.0; `domutils`, pulled in by the same chain, to
  4.1.2 for five advisories on 2026-12-22, checked with both builds), not
  ignored.
- **Accepted advisories** (only when no fixed release exists). An advisory
  can be accepted for a short time in `dashboard/osv-scanner.toml`
  (`[[IgnoredVulns]]` with an `id`, a `reason` and an `ignoreUntil` date
  about 30 days ahead). OSV-Scanner reads it because it sits next to the
  lockfile (OSV-Scanner 2.7.0 docs, "Configuration", checked 2026-11-18), and
  `scripts/audit.mjs` reads the same file, so both checks agree. The audit
  script fails on any other advisory, on an entry with no reason or date, and
  on the date itself; it also says when an entry no longer matches anything,
  so it can be removed. `dashboard/test/audit.test.ts` covers these rules.
  On the date: if a fix shipped, upgrade and remove the entry; if not,
  re-read the advisory and renew it with a new reason and date.
  Current entries: none (`GHSA-fc5q-39xc-vjpf`, picomatch, was removed on
  2026-12-10 once neither `npm audit` nor OSV-Scanner reported it).

### Move games: camera and on-device pose model (PR 1, 2026-11-12)
Spec: `docs/designs/move_games.md` §11. Checked in the built release APK
(Android, `aapt2 dump`), not only in the source manifest.
- **Frames never leave the phone.** `MlKitPoseSource` turns each camera
  frame into 13 joints in memory and drops the image; joints are drawn once
  and dropped. Nothing is written to disk, logged, sent to analytics or put
  in Sentry breadcrumbs. Errors go to Sentry with no frame data.
- **The camera starts only on a tap** ("Start camera"), never when a screen
  or a link opens, and is released when the app leaves the foreground, on
  Stop and when the screen closes (`deep_link_test.dart` → `/move/check`,
  `move_check_view_test.dart`).
- **Testers only for now:** `/move/check` needs a non-prod build **and**
  the `move_games_debug` flag (`moveCheckAllowed()`); a prod build never
  opens it, whatever the flag says.
- **Permissions (merged manifest):** the camera plugin (CameraX) declares
  `RECORD_AUDIO`, `WRITE_EXTERNAL_STORAGE` (≤ API 28, which also implies
  `READ_EXTERNAL_STORAGE`) and a *required* `camera.any`; ML Kit brings
  WorkManager (`androidx.work` 2.7.0) with `WAKE_LOCK`,
  `RECEIVE_BOOT_COMPLETED` and `FOREGROUND_SERVICE`. The app removes the
  microphone, both storage permissions and the boot permission
  (`tools:node="remove"`) and makes `camera.any` optional
  (`tools:replace`). `WAKE_LOCK` and `FOREGROUND_SERVICE` stay, and since
  2026-12-07 the app declares and uses them itself (rest timer service,
  below), next to `FOREGROUND_SERVICE_SPECIAL_USE`. WorkManager adds two exported components, both
  callable by the system only: `SystemJobService`
  (`BIND_JOB_SERVICE`) and `DiagnosticsReceiver` (`DUMP`).
  `platform_config_test.dart` pins the removals.
- **Rest timer service (2026-12-07, `docs/designs/rest_timer_service.md`):**
  `RestTimerService` is a foreground service of type `specialUse`
  (`FOREGROUND_SERVICE_SPECIAL_USE`, install-time, no prompt), declared with
  `android:exported="false"` and the Play subtype property: only
  `MainActivity` starts it, from `onStop`. It holds a partial wake lock until
  the rest ends (timeout = rest + 10 s) and posts "Rest over"; all its text
  comes from Dart, nothing leaves the phone. The notification tap puts one
  boolean extra (`azm.rest_over`) on the launch intent and `MainActivity`
  reads only that, so a notification can't steer the app anywhere but
  `/workout`. `platform_config_test.dart` pins: not exported, type
  `specialUse`, the subtype, no other `FOREGROUND_SERVICE_*` permission
  or service type, and the boolean-only intent reading. Play Console needs
  the foreground service declaration (docs/release.md → One-time setup).
- **ML Kit sends usage metrics to Google** (device model and OS, app
  version, a per-install id, latency, image size and format, error codes;
  never the image or the result; ML Kit terms, 2025-05-14). This already
  happens today through the QR scanner (`mobile_scanner` uses ML Kit
  barcode scanning and the same `datatransport` telemetry), and is **not
  yet in the privacy policy or store forms**: to fix (spec §11 has the text).
- **Supply chain:** `camera` 0.12.2 and `google_mlkit_pose_detection` 1.0.2
  are pinned exactly; OSV (2026-11-12) has no advisory for them or for the
  29 Android libraries they add (CameraX 1.6.2, ML Kit pose 18.0.0-beta5,
  WorkManager 2.7.0, …). The CI OSV scan reads `pubspec.lock` only, not
  Gradle: re-check the Android libraries when either package is bumped.
  On iOS the plugin pulls ML Kit through a third-party SwiftPM mirror
  (`d-date/google-mlkit-swiftpm` 9.0.2, pinned by the plugin); the model
  bundles it needs are **not** set up yet, and the iOS source refuses to
  run the model until they are (pinned by checksum when added).

- **Release builds keep Room's constructors** (`android/app/proguard-rules.pro`):
  ML Kit's WorkManager 2.7.0 opens its Room 2.2.5 database at launch with
  `Class.newInstance()`; R8 full mode kept `WorkDatabase_Impl` but dropped
  its constructor, and 0.48.0–0.51.x crashed on start before Sentry was up
  ("Failed to create an instance of androidx.work.impl.WorkDatabase").
  `platform_config_test.dart` checks the rule. A crash this early never
  reaches Sentry: read it with `adb logcat -b crash -d` or Play Console's
  pre-launch report.

### Move games screens (PR 2, behind `move_games`)
- **A link never opens the camera:** `/move/<exercise>/play` needs a
  `MoveLaunch` object only the app creates after the member's tap on
  *Start camera*; from a link it lands on the tip / "why the camera" screen
  (`deep_link_test.dart` → `/move (Move games)`: no camera source is ever
  made from a link, hostile exercises and rounds, extra segments).
- **The camera stops** on End, on the results, on background and when the
  screen closes; the round's end never waits on anything else (a test
  caught the end hanging on a platform channel).
- **Saved reps** are clamped to 0..999 like a logged set, a 0-rep round
  can't be saved, and best scores read back only 1..999 (a corrupt or
  edited preferences file is ignored).
- **Screen awake** (`azm/screen_awake`): one boolean in, nothing out;
  failures are ignored (the phone just locks as usual).
- The camera permission text now names Move games (English and Arabic,
  `platform_config_test.dart`). The privacy page and store forms change
  in PR 4, before the flag is turned on for anyone.

### Move games: the Stack game and sounds (PR 3, behind `move_games`)
- New packages, pinned: `flame` 1.38.2, `flame_audio` 2.12.2 (brings
  `audioplayers` 6.8.1 and its platform packages); OSV clean on
  2026-11-12. `audioplayers_android` adds **no permission** (its manifest
  is empty); the merged-manifest checks in `platform_config_test.dart`
  still pass.
- The sounds are two WAVs in the app (`assets/audio/`), made by our own
  script; nothing is downloaded. `audioplayers` copies an asset to the
  app's temporary folder before playing it, nothing else.
- Sounds never take audio focus (Android) and use the ambient session
  (iOS); a failure is reported once to monitoring with the error only.
- The game reads only `RepEvent`s (no images, no joints); the sound
  setting is one boolean in shared preferences (`move.sound_on`; any odd
  stored value means on, tested).

### Move games: privacy policy and store forms (PR 4)
- `website/privacy.html` (2026-11-13) says what Move games do with the
  camera and names Google ML Kit and the data it sends Google;
  `test/security/store_pages_test.dart` checks the key sentences in both
  languages, the new allowed link host (`developers.google.com`, a plain
  link) and that `ConsentStore.current` equals the policy date (members agree
  again).
- `store/privacy_forms.md` lists ML Kit's metrics in the inventory and in
  both store forms. Camera images and body positions are "never leaves the
  phone".

### Move games: recordings from real videos
- `tool/pose_record/record.py` runs on the owner's computer: it reads a
  video locally and writes only 13 joints, times and confidences
  (`PoseRecording` format). Nothing is uploaded; the video is never copied.
- Pinned: `mediapipe==1.2.3` (`tool/pose_record/requirements.txt`, OSV
  clean 2026-11-13) and the model by URL and SHA-256 (a mismatch deletes
  the file and stops).
- Videos can't be committed by mistake: `.gitignore` refuses
  `*.mp4 *.mov *.m4v *.avi *.webm *.mkv`, and `recordings_test.dart`
  fails on any non-JSON file in `test/fixtures/move/` or any key other
  than joints and times.

### Move games: the spoken count (PR 5)
- `flutter_tts` 4.2.5 (pinned, OSV clean 2026-11-13). Android: no
  permission, one `<queries>` intent for `TTS_SERVICE` (package visibility
  for the speech engine), checked by `platform_config_test.dart`.
- Only offline voices: `pickVoice` refuses voices with
  `network_required = 1` or `notInstalled`, so the spoken text never leaves
  the phone. The text is only ever a number from 0 to 999.
- Android: `speak` without `focus`, so no audio focus is taken. iOS: the
  ambient audio category, like the game's tones.

### Move games on iOS: the ML Kit model files (2026-11-13)
- iOS gets ML Kit through `d-date/google-mlkit-swiftpm` 9.0.2, a
  third-party Swift package that repackages Google's binaries (pinned
  `exact` by the plugin, checksums in its `Package.swift`).
- The model **bundles** can't come through the package, so they are
  committed in `ios/Runner/MLKit/`. They were taken from **Google's own
  CocoaPods archives** on dl.google.com (`MLKitPoseDetection`,
  `MLKitPoseDetectionCommon`, `MLKitXenoCommon` 1.0.0-beta16, the versions
  the package wraps) and are byte for byte the same as the package's
  release bundles (compared 2026-11-13). They are data only (TFLite models
  and MediaPipe graphs), no code.
- `scripts/ios_mlkit_bundles.sh` and `platform_config_test.dart` pin every
  file's SHA-256 and fail on any extra file; the accurate model is not
  shipped.
- `-ObjC -all_load` (`ios/Flutter/MLKit.xcconfig`) loads every member of the
  static libraries linked into the app; a duplicate-symbol clash would fail
  the build (CI's iOS job), not run silently.

### Restoring workouts asks by person (2026-11-14)
`workout_sessions` has two read policies, own rows and "staff read their
gym's sessions", and Postgres combines them with OR. Any download of "my
workouts" therefore names the person: `SupabaseBackupRemote.fetchSessions`
filters on `person_id`, read from `people` (own row only). It asks for
nothing when there is no person yet. Without the filter, a captain's
restore brought their trainees' workouts into the captain's history
(3shmawi/gym_tracker#113). The backup restore and the gym history restore
(`docs/designs/gym_history_restore.md`) both use it.
- **The saved position** goes into the server's filter, so it is checked:
  an ISO time with no comma, and an id of letters, digits, `-` and `_`.
  Anything else starts from the beginning.
- **Tests:** `restore_rows_test.dart` (the request carries the person) and
  `restore_gym_history_test.dart` (hostile stored positions).

### Google's test devices and outages (2026-11-15)
- **The channel.** `azm/device` (`MainActivity`) answers one question,
  `isTestLab`, from the system setting `firebase.test.lab`. It reads no
  other data and takes no input.
- **On a Google test device:** no Sentry (and so no native crash reports),
  no analytics, and plain surfaces.
- **Outages.** `Monitoring.captureException` and Sentry's `beforeSend`
  drop network, timeout and 502/503/504 errors (`isOutage`), so the errors
  that reach Sentry are real bugs.
- **Tests:** `test/core/device/test_device_test.dart`,
  `test/core/network/app_failure_test.dart` ("isOutage"),
  `test/core/network/outage_test.dart` and
  `test/core/monitoring/before_send_test.dart` (`Monitoring.dropOutages`).

### Notes (migration 0026, 2026-12-03)
Free text the member writes; it may hold health details ("knee hurt").
- **On the phone** (`notes` table in `azm.db`): a database error becomes
  `NotesStoreError(step)` before it reaches `guard`/Sentry, because sqflite's
  message quotes the SQL arguments (the note). `Note.toString()` never prints
  the text. Analytics carry no text, exercise or id
  (`docs/features/notes.md`).
- **On the server** (`personal_notes`, only with backup on, PR 4): RLS on,
  `anon` and `authenticated` lose every grant except `select` for
  `authenticated`, one policy (own rows, `private.current_person_id()`).
  **No staff policy**: captains, owners and the dashboard never read notes;
  pgTAP proves it for the captain of the member's own gym.
- Writes only through `save_personal_notes(p_notes)` (security definer,
  `search_path = ''`, not for `anon`): at most 100 items, no repeated ids,
  per-person advisory lock 3, the same body rules as the phone
  (`private.note_body_ok`: 1–1000 characters, ≤ 20 lines, no control
  characters but the new line), ids and dates checked (from 2020 to a day
  ahead, edited not before written). A refused item doesn't fail the others.
  Cap: 10,000 notes per person.
- `delete_my_backup()` also deletes the notes (`notes_deleted`); account
  deletion removes them by cascade from `people`.
- Tests: `supabase/tests/personal_notes_rls.test.sql` (anon, no person,
  own rows only, the captain, hostile and broken items, 1000/1001
  characters, 21 lines, control characters, injection-like text, the cap,
  erase, cascade) and `account_deletion.test.sql`.

### Captain permissions and scope (migration 0028)
Docs read 2026-12-06 (Supabase RLS and column privileges). Design:
`docs/designs/gym_staff_roles.md`. Feature doc: `docs/features/dashboard.md`.

- **One model for every staff check.** `private.is_staff(gym)` (an active owner
  or captain on a permanent session; anonymous sessions never count),
  `private.can(gym, permission)` (owner: always; captain: the permission is in
  `staff_permissions`), `private.can_for(permission, membership)` (adds the
  target: a captain only acts on trainees, and with a list only on those in
  `captain_trainees`) and `private.visible_trainees(gym, permission)`. All
  are security definer with `search_path = ''`, executable by `authenticated`
  and `service_role` only. An unknown permission name raises `22023`, so a
  typo in a policy fails loudly. `i_manage`, `i_manage_role` and
  `i_manage_membership` are gone; pgTAP proves no policy or function still
  mentions them.
- **Who can change it.** Only owners: `set_staff_access` (owner check inside,
  permissions validated and put in canonical order) and the `captain_trainees`
  policies. `staff_permissions` and `all_trainees` are readable columns but
  never writable by `authenticated` (column grants; `memberships` select is a
  column grant list, so a new column is not exposed by accident). A BEFORE
  trigger fills defaults when a row becomes a captain, nulls them for other
  roles, and clears a captain's list when they stop being a captain. A check
  constraint (`memberships_staff_shape_ok`) keeps the shape valid; existing
  captains were backfilled to all four, all trainees.
- **Composite keys keep lists in one gym.** `captain_trainees` rows carry
  `gym_id` with composite FKs to `memberships (gym_id, id)`, and a trigger
  checks the roles (captain, trainee), so a list can't cross gyms or point at
  an owner.
- **The recover rule.** `create_invite(kind = 'recover')` is allowed only for a
  trainee row whose auth user is anonymous. An email account raises
  `has_email` (`22023`): a staff member with the right could otherwise take
  over a signed-in person's account by minting a recovery code. A non-trainee
  row raises `invalid_membership`.
- **Re-pointed policies and RPCs:** memberships (select, insert owner only,
  update), invites, `can_read_plan`, `save_plan`, `apply_plan_template`,
  `can_read_member_sessions` (and so the progress views), `plan_templates`,
  `gym_exercise_images`, `gym_exercise_videos`, `set_gym_exercise_images`. (`gym_exercise_steps`, 0029, is built on `private.can` from the start.)
  New: `add_trainee` (needs `members_manage`; a scoped captain's new trainee
  joins their list) and `gym_custom_exercises` (needs `templates_exercises`;
  returns only ids matching `^ex-...` and the two names, at most 200).
- **`select *` on `memberships`** is refused since migration 0030 (the invite
  columns are not granted); clients name their columns, as the dashboard does.
- pgTAP: `supabase/tests/staff_permissions.test.sql` (shape, grants, helpers,
  a matrix over every re-pointed row, role changes, the recover rule),
  `supabase/tests/captain_trainees_rls.test.sql` (the table for anon, trainee,
  captain, another gym's owner and the owner; `set_staff_access`). Three older
  files changed where the new rules intentionally change an outcome:
  `demo_invites`, `invites_rls`, `memberships_rls`.

### Activity log (migration 0031)
Docs read 2026-12-06 (PostgreSQL 16 CREATE TRIGGER, Supabase Cron). Design:
`docs/designs/gym_staff_roles.md`, PR 3.

- **Owner-only read.** `gym_activity` has RLS with one select policy,
  `private.i_own(gym_id)`; `authenticated` has select only (no insert, update,
  delete or truncate), `anon` nothing. Captains and trainees read zero rows.
- **Nobody writes directly.** Rows come from `private.log_activity`, which no
  role can execute, called by security definer functions and triggers.
- **Ids and counts only.** `details` holds no names, emails or codes (the
  dashboard looks names up in the members list). A check caps it at 2 KB.
- **Not tamper-proof against the service role** (it bypasses RLS and can run
  SQL); it is against owners and captains using the dashboard.
- **Kept 365 days:** `purge_gym_activity()` runs daily from
  `schedule_maintenance()` (service role only). The privacy policy says so.
- Tests: `supabase/tests/gym_activity_rls.test.sql`.

### Review sign-in (migration 0034, `review_sign_in` Edge Function)
Store reviewers cannot read an emailed code, and Supabase cannot pin a fixed
code for an email (docs read 2026-12-08: "Test auth flows", fixed codes are for
test phone numbers only). So one **review account** has a reusable code that
the app sends to the `review_sign_in` Edge Function instead of Supabase Auth.
Design: `docs/designs/review_sign_in.md`.
- **Endpoint:** `POST /functions/v1/review_sign_in`, `verify_jwt = false`
  (it runs before any session exists, so it is public on purpose). The body is
  at most 1 KiB, email at most 254 and code at most 64 characters; anything
  else is `400 invalid` before any database call. Answers: `200` with
  `review: true|false` (`start`), `200` with the two tokens, `401 wrong`,
  `401 off`, `429 throttled` (with `retry-after: 600`), `400 invalid`,
  `500 error`.
- **Where the check lives:** `public.review_sign_in_check` (security definer,
  `service_role` only). The code is compared as an HMAC keyed with the
  database-side pepper (`private.hash_invite_code`); the pepper never leaves
  the database. Only after a match does the function look the user up **by id**
  and mint a session (`getUserById` → `generateLink` → `verifyOtp`). No path
  reaches the minting without a match (Deno test and
  `test/security/supabase_backend_test.dart`).
- **Throttle (SQL, same transaction as the check):** 5 wrong codes per hour per
  IP hash and 100 wrong codes per hour in total. Only failures count, and a
  throttled call records nothing, so the real reviewer is never locked out. A
  set code with somebody else's email counts as a failure. Rows in
  `review_sign_in_attempts` are purged after 30 days by
  `purge_invite_attempts()` (the same nightly job as the invite attempts).
- **Tables:** `review_sign_in` (one row: user, demo gym, email, code HMAC) and
  `review_sign_in_attempts`; RLS on, no policies, no grants for `anon` or
  `authenticated`. Rotate / turn off / status are `admin_rotate_review_code`,
  `admin_disable_review_code`, `review_sign_in_status`: only the **owner** of
  the demo gym (never a captain, never the review account itself). Rotate and
  turn off also delete the review user's `auth.sessions` and
  `auth.refresh_tokens` and its personal backup data. If that ever fails on
  Supabase, the fallback is `auth.admin.signOut(user_id, 'global')` in the
  function.
- **Secrets map:**

| Item | Lives in | Never in |
|---|---|---|
| Review code (plain) | the dashboard screen once, Play Console, App Store Connect | repo, logs, analytics, Sentry, chat, PRs |
| Code HMAC and pepper | the database only | the function, the app, logs |
| Review email | `review_sign_in`, the two store consoles | the app binary |
| Session tokens | the response → the app's session storage | logs, analytics, Sentry |
| Service role key | Edge Function env, set by Supabase | app, repo, CI logs |
| IP | `review_sign_in_attempts` as a hash, 30 days | anywhere in plain form |

- The function logs one word per call: `ok`, `wrong`, `off`, `throttled`,
  `invalid` or `error`. A weekly look at the Supabase function logs for a rise
  in `throttled` is the alarm.
- pgTAP: `supabase/tests/review_sign_in_rls.test.sql` and
  `review_sign_in_attempts_rls.test.sql`; Deno: `handler.test.ts`,
  `validate.test.ts`.

## Azm Desk member photos (W2c-2)

- A photo is personal data. It lives in the PC's data folder
  (`photos/<uuid>.jpg`), in the private `desk-photos` bucket (no public URL; only
  short-lived signed URLs from `desk_api`, scoped to the paired gym's folder), and in
  local copies' `.photos` companion, which is encrypted with the backup key. Cloud
  snapshots contain no photos.
- Rust accepts only lowercase UUID names, JPEG bytes, 1..=200000 bytes; the UI accepts
  JPEG/PNG files up to 10 MB and re-encodes every picture, so nothing the user picked is
  stored or shown as is.
- Never logged: photo bytes, photo ids with names, signed URLs (they carry tokens).
- Deleting a member removes the local file at once; `admin_retention` removes the cloud
  file within about a day (24 h grace so a photo not yet referenced by a synced row is
  not lost). It deletes only files named `<uuid>.jpg` under the gym's folder.

## Azm Desk reports permission (W4a)

- `desk_reports` is a 5th value of `memberships.staff_permissions` (constraint
  `memberships_staff_shape_ok`: at most 5, from the allowed set). Only the owner sets it
  (`set_staff_access`). It is off for new captains and not part of any preset.
- `report_today`, `gym_alerts_list` and `gym_alert_seen` are `security definer` with
  `search_path = ''`; execute is revoked from `public` and `anon`, granted to `authenticated`,
  and each checks `private.can_reports(gym)` (owner, or captain with `desk_reports`) before
  reading; otherwise `forbidden` (42501). A trainee, a captain without it, or another gym's
  owner gets nothing. `gym_alert_seen` only touches the caller's gym and takes at most 200 ids.
- Captains never receive a customer's name, phone or photo from these RPCs, and alert `refs`
  lose `customer_id`, `member_id` and `membership_id` for them (checked by a regex over the JSON
  in `supabase/tests/desk_reports.test.sql`). `gym_alerts` itself stays closed (RLS, no policies).
- The owner Desk page (`/g/:gymId/desk`) is owner only; a pairing code is never logged or stored
  in the browser, and a reply with a code of the wrong shape is refused.

## Azm Desk updates (R2, docs/designs/desk_releases.md 6.13)
- **Secrets**: the updater private key lives only in the `sign` job (environment
  `desk-release`). The Supabase service key (`SUPABASE_SECRET_KEY`) is read only
  by the `publish` job's register step and by `desk-control.yml` (environment
  `desk-control`), only through `env:`, masked with `::add-mask::`, and sent to
  `curl` on stdin (never on a command line). The self-update test makes a
  throwaway key per run and never touches a real secret. Nothing secret is in
  the app: the committed updater public key is public.
- **Data**: the feed call sends the desk key (header) and `{current, target,
  arch}`; the server records `gym_desks.app_version` and
  `last_update_check_at`. `desk_releases` and `desk_update_control` have RLS on,
  no policy and no grant to `anon` or `authenticated` (pgTAP proves it); only the
  Edge Function (service role) reads them. The route is not behind Cloud and has
  no CORS.
- **Trust**: the webview never sees the feed answer, a URL or a signature (only
  short codes). Rust accepts an installer only from this repository's
  release URL, signed by the committed key for the same version
  (`requireSignedVersion`); redirects are off on the feed call. The desk key is
  never given to the plugin, so it cannot reach the GitHub download (the
  self-update test checks the log). The server can name a rollback but cannot
  push a desk below `desk_meta.min_binary` or `MIN_ROLLBACK` (Rust decides). The
  `update-selftest` feature (http on 127.0.0.1) is never on by default; a test
  guards that. The capability stays `core:default`; `tauri-plugin-updater` is
  pinned and never auto-merged by Dependabot.
- **Closing fence**: before an install, `Db::close_for_update` waits for calls in
  flight and refuses new ones, so the installer never meets an open database.
- Never logged: the desk key, the feed body, the signature.

## Azm Desk import file (W5)

The old program's Access file is read on this PC only: a Worker parses it, it is never uploaded, and no import events go to analytics. The size is capped (200 MB, checked before reading), the magic bytes are checked, every text is cleaned and length-capped, and failures are typed codes, never raw errors. Imported rows go through the same shared rules as desk-made ones. Tests cover hostile and corrupt bytes, SQL-like text, a password file and an oversize file; `test/importer/read.test.ts` also proves the importer source has no network, storage or HTML-injection calls. The import report kept in `meta` has counts only.

## Money report by date range (N3a)

- `report_range` (migration 0038) is `security definer`, `search_path = ''`, `stable`; execute is revoked from
  `public` and `anon` and granted to `authenticated`. It raises `forbidden` (42501) unless `private.can_reports(gym)`
  (owner, or captain with `desk_reports`), and `invalid_range` (22023) for null or reversed dates, more than 366 days,
  before 2020-01-01, after tomorrow or a bad previous range. It runs under the role's statement timeout (`authenticated`: 8 s); the 366-day cap and the indexes keep it fast.
- The reply has no customer name, phone or photo. Expense categories (`money_out.by_category`) and cash session notes
  are sent only to the owner; for a captain the keys are absent (pgTAP checks both and a key scan).
- The CSV export is owner only and runs in the browser from the reply already loaded; nothing is uploaded. Text cells
  that start with a formula character get a `'` prefix (invisible and bidi characters are skipped when checking),
  notes are never exported. Tests: `test/money-api-csv.test.ts`, `e2e/owner-reports-range.spec.ts`.
- The new route has a not-found result for anyone without `canReports` (`test/ui.test.tsx`, `e2e`); the address
  `from`/`to` are parsed as `YYYY-MM-DD` only and never rendered raw.

## Owner alerts on the phone (W7, Web Push, migration 0043)
- **Secret**: `VAPID_PRIVATE_KEY` is a Supabase function secret only, read only in `desk_api/web_push_admin.ts` (used by `desk_api` and by `notify_members` for a client's message); `supabase.yml` writes it to a `umask 077` file, masks it, runs `mask_secrets.sh`. The public key (`VITE_VAPID_PUBLIC_KEY`) is public by design.
- **Personal data**: a push endpoint identifies one browser of one person. The table `push_subscriptions` is readable and deletable only by its owner's memberships; writes go through `push_subscribe`; `push_claim` and `push_result` are `service_role` only. Rows are deleted on turn-off, sign-out, lost access or a 404/410 from the push service.
- **Endpoint allowlist** (SQL, dashboard and function): `https`, at most 1000 characters, hosts `fcm.googleapis.com`, `updates.push.services.mozilla.com`, `*.push.apple.com`, `*.notify.windows.com`; no userinfo, port or whitespace; redirects are not followed.
- **Content**: a notification carries kind, amount, count and gym name only; never a member name, phone, staff name or reason.
- **CSP**: `worker-src 'self'` (was `'none'`) and `manifest-src 'self'` for `sw.js`; the service worker has no imports, no fetch handler and opens only `/` or `/g/<uuid>/alerts`. Tests: `test/security/web_push_test.dart`, `dashboard/scripts/check_dist.mjs`.

## Azm Desk follow-up and WhatsApp (N2a)

- `open_whatsapp(digits, text)` (`dashboard/src-tauri/src/whatsapp.rs`) is our own command, no plugin; the webview capability stays `core:default`. It accepts 8-15 ASCII digits and a text of at most 1,000 code points without control characters (a newline is fine), percent-encodes it itself (only `A-Za-z0-9-._~` stay as they are), refuses a link over 1,800 characters, and opens only `https://wa.me/<digits>?text=<encoded>` with `ShellExecuteW` (`windows-sys` pinned `=0.101.0`, Windows only). Errors are short codes that never hold the input; nothing is logged. `test/security/desk_test.dart` checks the pin, that no opener or shell plugin exists and that the source has no logging.
- The message holds a name, a package, a date and an amount. When staff press WhatsApp the link goes to the default browser and so into its **history**; a browser signed in to sync uploads that history to Google or Microsoft. Install guide: do not sign the counter PC's browser in to sync. Documented, accepted.
- `remind` is off by default; the lists are counter work. A desk in read-only mode can open a chat but writes no mark. `reminders` rows hold ids, a list, a channel and a date only (no phone, no text).
- Templates are plain text owned by the gym; values are filled in one pass, cleaned of control, bidi and zero-width characters and cut at 80 code points. The web page and CSV come in N2b.

## Follow-up lists on the owner web (N2b)

- `followup_list` (migration 0042) is `security definer`, `stable`, `search_path = ''`; execute is revoked from `public` and `anon` and granted to `authenticated`. `private.desk_followup` is granted to nobody. Order of checks: `forbidden` (owner or captain with `desk_reports`, null gym, other gym), then `invalid_list`, so a stranger learns nothing about list names. No function-level statement timeout (the role's 8 s applies); at most 500 rows.
- **Captains never get names or phones**: their reply has only `date`, `as_of`, `list`, `counts` and `contacted`; pgTAP scans the reply's keys. A deleted member has no name or phone in the owner's rows either.
- The web WhatsApp button only opens a link built from the stored template, after a `new URL()` check that the host is `wa.me` and the scheme `https`, with `noopener,noreferrer`. The link lands in the browser history of the owner's device (and, if that browser syncs, in Google's or Microsoft's account): accepted and documented here and in the privacy policy.
- The CSV is built in the browser from the rows on screen, after a notice, and never stored on the server. Every text cell that starts with `=`, `+`, `-`, `@`, tab, CR or LF (invisible and bidi characters skipped when checking) gets a `'` prefix; money is a plain number; the WhatsApp cell is a plain `https://wa.me/<digits>` link. Tests: `test/followup-web.test.ts`, `e2e/owner-followup.spec.ts`.
- Names are rendered as text (`<bdi>`), never as markup (`test/followup-ui.test.tsx`).

## Real-time signals (migration 0052)
- Realtime Broadcast signals carry only a `kind` (`{"kind":"desk"}`): no ids, names, amounts or other personal data. The client reloads through its normal, permission-checked RPC.
- Listening is checked by `public.realtime_can_listen` in an RLS policy on `realtime.messages` (private channels only; `gym:` owner/captain, `members:` active members, `person:` the person). Malformed topics are `false`, never an error.
- Clients cannot send: no insert policy. `public.realtime_signal` is executable by no client role, and never breaks the write that triggered it.
- Owner step: Supabase, Realtime, Settings, turn off "Allow public access". Tests: `supabase/tests/realtime_signals.test.sql`.

## Online coaching (migration 0054, C1a)
- **Isolation**: a coaching space is a gym with `kind = 'coach'`, so every existing gym rule keeps one coach out of
  another coach's clients. New tables `coach_spaces` and `coach_join_requests`: RLS on, no policy, every privilege
  revoked from `anon` and `authenticated`; definer functions only (`coach_spaces_rls`, `coach_join_requests_rls`).
- **A coach reads a client only while the client is active** (`private.coach_can_read`; `can_for` alone does not check
  the target's status) and only workouts of the current stay (a restrictive policy on `workout_sessions`). Solo
  workouts only after the client turns sharing on. pgTAP: `online_coaching.test.sql` (two coaches, a client of both,
  a gym whose staff train the same client, a client who leaves and comes back).
- **Coach link**: an 8-letter reusable code, stored as an HMAC like every invite, shown once, rotatable and pausable.
  A code only creates a join request (≤ 50 open per space, ≤ 3 a day per person); failed guesses count in the same
  `invite_attempts` throttles and breaker. The `redeem_invite` function whitelists the `202` answer's fields.
- **The client's phone** (`memberships.contact_phone`) is in no grant; only the coach's `coach_clients` returns it.
  Activity rows say `client_phone_set` and never hold the number.
- **Real-time fix**: `realtime_signal`'s dedupe setting name could start with a digit after `azm.rt.`, which Postgres
  refuses, so many signals were dropped silently; now `azm.rt.k<md5>`.

### Online coaching, the app (C1c)
The phone treats an 8-letter coach code like a gym code (never joins by
itself, same throttles) and only with the `online_coaching` flag on. The
name typed on a request is cleaned (length, control and direction
characters) before it leaves, and a phone read from `my_coaching` is shown
only if it looks like one. No code, name or phone goes to analytics or
monitoring (`test/security/deep_link_test.dart`, `store_pages_test.dart`).
Migration 0056 keeps a client's role fixed inside a coach space.

### Online coaching check-ins, the app (C2c)
- The phone checks a check-in with the server's rules before sending (mood required; 1–5 and 0–100 step 10 ranges; a note of 1–1000 characters, no control characters except a new line, no direction controls) so a hostile or pasted text is stopped with a message; the server still refuses it. `toString` of the entities never prints notes or numbers.
- The payload holds only known keys; `entry_id` must be a UUID and is the person's own newest live entry from the last 10 days. A reply from the coach is cleaned of control and direction characters before it is shown.
- **Photos (C2e)**: `photo_ids` goes only with an `entry_id` (≤ 3, distinct UUIDs, checked on the phone; the server also checks they are the person's own live photos of the account, else `invalid_photos`). Sending a check-in that shares a measurement uploads that one entry and the picked photos (row, then file) even with backup and shares off (`UploadForCheckin`); nothing else leaves the phone. The coach opens only the photo ids listed in the check-in, through a 60-second signed URL while the client is active; the other photos stay private to the person. Stop sharing takes the photos out with `p_what = all`. A tombstoned photo leaves every check-in by trigger. No id, file or path is logged or sent to analytics (`photos` is a count). Privacy policy 2026-12-20.
- `/coach/checkin/<id>` opens only for the person's own active coach memberships; anything else is Profile (`test/security/deep_link_test.dart`). The route is behind the account gate and the `online_coaching` flag.
- No note, number, name or id goes to analytics, logs or monitoring (`test/security/gym_account_app_test.dart` lists the four events). The `checkin_due` push carries no answers. Privacy policy: "Weekly check-ins", 2026-12-19 (`ConsentStore.current` bumped, so members agree again).

### Online coaching push (C1d, migration 0057)
- The "Coach <name> accepted you" push carries the coach space name and a fixed sentence only: no phone, e-mail or
  person name, and nothing in analytics. Logs are counts only (`coach_joins joins=.. sent=.. dead=.. failed=..`).
- `coach_join_claim` and `coach_join_result` are `service_role` only (pgTAP: `coach_joined_push.test.sql`);
  `notify_pending` and `notify_claimed_at` are on a table no client can read or write.
- The `notify_members` handler accepts `{ message_id }` from the message's own sender only: the client of its thread (guest sessions allowed) or the active owner of its coaching space for a coach-sent one, the message undeleted and at most 10 minutes old; anyone else gets the same 403, and it only sends what is already waiting. It accepts `{ coach_message_id }` only from the active owner of the coaching space of an existing, undeleted coach-sent message (same 403 otherwise), and `{ coach_request_id }` only from the active owner of that coaching space;
  an unknown id, a non-owner and a guest get the same 403, and extra keys are a 400.

### Online coaching check-ins (C2a, migration 0058)
Docs read 2026-12-19 (PostgreSQL 16, Supabase Storage access control).
- **Who reads**: `coach_checkins` has RLS, `select` for `authenticated` only and no write policy. The client reads their own rows (also after
  leaving); the owner of the coaching space reads those of an *active* client (`private.coach_can_read`). A gym owner never reads a coach check-in of a
  person who is also their trainee; coach B never reads coach A's (pgTAP `coach_checkins_rls.test.sql`).
- **Writes** are the definer RPCs only (empty `search_path`). Input rules: unknown keys, wrong JSON types, floats, strings for numbers, out-of-range
  values, text over 1000 characters, control characters (a new line is allowed) and bidi controls (U+200E/F, U+202A–E, U+2066–9) are refused; the
  entry and photos must be live and the caller's own; the client never sends body numbers (a server-made snapshot from their own entry).
  A check-in can be sent 20 times at most (`too_many`).
- **Photos**: no new Storage policy and no Edge Function. `private.can_see_body_object` (used by the existing staff select policy, which allows only
  sign / get, never list) is also true for a photo id listed in a check-in the caller may read. The coach sees only those photos, only while the
  client is active; `stop_sharing_checkin`, tombstoning or deleting the photo, and leaving end the access at once. Open limit: a signed URL is a bearer
  link for its lifetime (the privacy policy says so).
- **Stop sharing**: `stop_sharing_checkin` works any time, also after the window closed or the client left. "Delete my body data" (and `delete_my_backup`) also clears the body snapshot, entry and photo ids of every check-in of that person (the answers and replies stay).
- **Reminder push**: `checkin_reminder_claim` and `checkin_reminder_result` are `service_role` only; `memberships.checkin_weekday` and
  `checkin_reminded_week` are in no grant (a client reads their own due date through `my_checkin_state`). The push carries the coach space name and a
  fixed sentence, logs are counts only. Account deletion needs nothing new: check-ins go with the membership or the person (cascade) and
  `account_deletion_blockers` looks at owners only.

## Body progress (migration 0055)
Body weight, body fat, InBody numbers, tape measurements and progress photos are the most sensitive data in the app (health data; photos of a body). Spec: `docs/designs/body_progress.md`. Docs read 2026-12-18: Supabase Storage access-control, permissions, helper-functions, delete-objects; Realtime authorization.
- **Whose data:** the person's (`person_id`), never a gym's. Staff see it only through a share the member made (`body_shares`, one row per own active trainee membership, photos are a separate yes) and only while the membership is active and the staff member has `members_body` on that trainee (owners always; a captain also needs the trainee in scope). Not shared, ended, out of scope, other gym, or no `members_body` (even with `members_view`) = nothing, in the tables, the RPCs and Storage. `private.can_see_body(person, photos)` is the one rule (security definer, null-safe, never raises) used by the select policies and the storage policy.
- **Tables:** `body_entries`, `body_photos`, `body_shares`: RLS on, `anon` and `authenticated` lose every grant except `select` for `authenticated`; no insert, update or delete policy. All writes go through security-definer RPCs (`search_path = ''`, not for `anon`): `save_body_entries`, `save_body_photos`, `set_body_share`, `save_body_entry_for` (staff), `get_body_entries_for` (staff), `delete_my_body_data`. `server_seq` (the phones' pull cursor) is set by a trigger from a private sequence; a client can never send it.
- **Input:** both write RPCs validate the whole item (`private.body_entry_ok`): JSON numbers only (a string such as "NaN" or "80" is refused), finite, in the ranges of the table checks, integers for visceral fat, BMR and score; the note is 1 to 200 characters without control characters; `measured_at` from 2015-01-01 to one day ahead; unknown keys refused (so no `person_id`, `source`, `gym_id` or `server_seq` from a client). Up to 100 items a call, no repeated id, 5,000 live entries and 300 live photo rows per person (advisory lock key 4), 3 photos per entry. A refused item never reveals that an id exists for someone else.
- **Gym entries:** a staff entry has `source = 'gym'`; the member can delete it (tombstone) but not edit it; staff can only change gym entries of their own gym, never the member's. Each staff add, edit or delete writes a `gym_activity` row (`body_entry_added|edited|deleted`) with no numbers.
- **Photos bucket `body-photos`:** private, `image/jpeg` only, 2 MB. Path `<person id>/<photo id>.jpg` only. Policies on `storage.objects`: insert for the person's own folder, with the strict name pattern and a live `body_photos` row with that id and person (so the row is written first); delete for the person's own folder with the strict name pattern (no live row needed, so a retry after the row is tombstoned still removes the file); select for the person's own folder (all operations); select for staff only through `private.can_see_body_object(name)` (photos shared, same rule as above) **and** `storage.allow_any_operation` limited to `sign`, `sign_many` and `get_authenticated`: staff can open a photo they were told about, never list a member's folder. No update policy (no overwrite). Files are removed only through the Storage API (a SQL delete leaves the file orphaned).
- **Signed URLs** last 120 seconds (they skip the policy check until they expire), live in memory only and are never logged or sent to Sentry or analytics (PR 4).
- **Deletion:** `delete_my_body_data()` and `delete_my_backup()` erase entries, photo rows and shares (the app removes the files first). `delete-account` removes the person's `body-photos` folder through the Storage API in pages of 100 **after** the last-owner check and **before** `deleteUser`; if that fails it answers `photos_failed` (500) and deletes nothing, so the member can retry. It logs only fixed texts and an error code. Rows go by cascade from `people`.
- **Tombstones** (deleted rows keep id, times and source; numbers and note are erased) are purged after 180 days by `private.purge_body_tombstones()` in the daily `schedule_maintenance()`; nobody can call it.
- **A share ends with its membership:** when a membership stops being an active trainee (ended, left, role or person changed), a trigger deletes its `body_shares` row; coming back needs a new share.
- **Real-time:** kind `body`, payload only `{kind}` (`docs/designs/realtime.md`).
- **Tests:** `supabase/tests/body_entries_rls.test.sql`, `body_photos_rls.test.sql` (including the storage policies), `body_shares_rls.test.sql`, `body_progress.test.sql` (RPCs, hostile input, caps, purge, permission shape), `account_deletion.test.sql`; `supabase/functions/delete-account/handler.test.ts` (order: blockers, photos, delete).
- **Measurements on the phone:** `private/azm_private.db` under the app support folder (`body_entries`, `body_photos`, unreadable rows in `quarantine`, the pull cursors in `meta`), in plain text. The folder is left out of iCloud and Android cloud backups the same way as the photos, on every start before the file is opened. Apple calls the iOS flag guidance to the system, not a guarantee. Backups made before this change keep their copy until the phone replaces them. Rows still in `azm.db` are copied, checked, then deleted with `secure_delete` and `VACUUM`. Database errors carry a step name only. Design: `docs/designs/private_phone_data.md`.
- **Photo files on the phone (PR 4):** `body_photos/<uuid>.jpg` under the app support folder (names validated as UUIDs, so an id can't walk out of the folder), written atomically. Left out of iCloud backup (`azm/backup_exclusion`, `isExcludedFromBackup`; the channel never logs a path) and of Android cloud backup (`data_extraction_rules.xml`, `backup_rules.xml`; `test/security/platform_config_test.dart` pins them). On Android 12+ a direct phone-to-phone move still carries them. A copy downloaded from the account lives in the temp cache and is cleared on sign-out. `PrivacyInfo.xcprivacy` is unchanged on purpose: photos are linked user content, declared in App Privacy, not a required-reason API.
- **Photo input is hostile input:** every picked image is processed on an isolate before saving (`processBodyPhoto`): size, header-first dimension and pixel limits (no decompression bombs), truncated files refused, orientation applied, **all metadata (EXIF, GPS, ICC, text) removed**, re-encoded as JPEG. Anything downloaded is treated as untrusted and checked the same way before it is shown.
- **What leaves the phone:** photos only with (backup on **and** "Back up progress photos") or a gym share with "Include photos". Row first, then file; a delete removes the file through the Storage API before the tombstone. No path, URL, token or id is logged or sent to analytics or Monitoring.
- **Storage errors carry no URL or path:** a Storage API error's text can quote the URL (a lost connection reads `ClientException: …, uri=https://…/body-photos/<person>/<id>.jpg`). `SupabaseBodyRemote.storageCall` keeps only the kind and the status (`BodyStorageError`): a lost connection is a `NetworkFailure` (retried, not reported), 401/403 `UnauthorizedFailure`, 5xx `ServerFailure`; nothing from the message reaches a failure, Sentry or a log (`supabase_body_remote_test.dart`).
- **Erasing:** turning backup off or erasing the backup removes the member's photo files through the Storage API first and aborts (nothing erased) if that fails.
- **Daily sweep:** the **Storage sweeps** workflow (`.github/workflows/body-photos-sweep.yml`, job `sweep`, every day 03:47 UTC) calls `desk_api/admin_body_photo_sweep` with `DESK_ADMIN_TOKEN` (same gate as `admin_retention`: 404 without a 32+ character token, 401 for a wrong one, 403 with an Origin, JSON body `{}`). It lists the bucket's top-level folders (pages of 100, at most 50 pages), keeps names that are UUIDs, finds those with no `people` row in one `in` query, and removes `<uuid>.jpg` files of those folders through the Storage API (never SQL on `storage.objects`). In the folder of a person who is still here it also removes `<uuid>.jpg` files older than 24 hours that have no live `body_photos` row (a delete or a withdrawal the phone never finished); a file of unknown age stays, and a failed lookup stops the run. The answer has counts only (`folders_checked`, `orphans`, `files_removed`, `leftovers_removed`). Tests: `body_sweep.test.ts`, `handler.test.ts`. Docs read 2026-12-19: Supabase Storage delete objects and list objects.
- **Consent (migration 0080, `docs/designs/body_consent.md`):** `member_consents` records each yes and no for `body` and `body_photos`; rows are only added by the functions, the newest one decides, and they go with the account. Only the person reads them (not the gym, coach or owner console); no API role can write. `give_body_consent`, `my_body_consent` and `withdraw_body_consent` are for `authenticated` only; the server looks up the text's fingerprint itself (`private.consent_texts`, filled by migrations, never changed). Withdrawing deletes the data in the same transaction. The first text is published by migration 0081. Migration 0082 enforces it: `private.body_allowed` is checked by every write (`save_body_entries`, `save_body_photos`, `set_body_share`, `submit_checkin`, `save_body_entry_for`) under the withdrawal's lock, and by every staff read (`can_see_body`, `can_see_body_object`, `get_body_entries_for`, the `coach_checkins` policy). Deletes and the member's own reads never need it. The app asks on its own screen and, without a yes, sends only deletes (a consent that can't be loaded sends nothing); withdrawing deletes the server copy and keeps the phone's (`docs/features/body_progress.md` → Consent). Its phone state (times seen, files still to remove) holds no personal data and is cleared on sign-out. Tests: `member_consents_rls.test.sql`, `body_consent_enforced.test.sql`, `test/features/body/domain/body_consent_gate_test.dart`.

## Nutrition (migrations 0068 and 0070)
Docs read 2026-12-25 (PostgreSQL 16 CREATE POLICY). What someone eats is health
data. Feature: [`features/nutrition.md`](features/nutrition.md).
- **Tables:** `nutrition_plans`, `personal_nutrition`, `nutrition_days`,
  `nutrition_shares`, `nutrition_templates`: RLS on, `select` only for
  `authenticated`, nothing for `anon`, no write policy. Writes go through definer functions with an empty
  `search_path`.
- **The coach** writes the plan of an active client in their own space only, and
  reads days only with that client's share, from its first day on. They never
  read own targets, own-target days or another coach's days. Gym owners and
  captains read nothing.
- **The yes is the client's:** only they can turn sharing on. Off hides past days
  at once; on again starts from today. It ends with the membership, and when
  another account takes the membership over.
- **Templates** are read and written only by the coaching space's owner; at most
  50 per space (a lock makes two saves wait).
- **Check-in result:** `coach_checkins.nutrition` holds day counts only, set by
  the server, only with a share. The client takes it back with
  `stop_sharing_checkin` (`nutrition` or `all`); a re-send doesn't restore it.
  The note of that is in `private.checkin_nutrition_removed` (RLS on, no
  grants), so the coach can't tell. When the share ends, a trigger clears the
  counts from check-ins already sent.
- **Input:** unknown keys, wrong types, dates that don't exist, days outside the
  window and direction controls in the note, meal names and foods are refused.
- **Erasing:** `delete_my_backup` and account deletion remove days, own targets,
  shares and the check-in results; the coach's plan goes when the membership
  ends.
- Real-time signals carry only `{kind}`. No numbers or notes in logs, errors,
  push, analytics or the activity log.
- **Tests:** `nutrition_plans_rls`, `personal_nutrition_rls`,
  `nutrition_days_rls`, `nutrition_shares_rls`, `nutrition_templates_rls`,
  `coach_checkins` (`supabase/tests/`).

## In-app guide: AI backend (migration 0063, PR 2, 2026-12-21)
Spec: `docs/designs/in_app_guide.md` §7, §10.
- **Secret `GEMINI_API_KEY`**: a Google AI Studio key in a project with no
  billing linked. It lives in the GitHub secret of the same name and, after
  **Supabase deploy**, as a Supabase function secret read only in
  `supabase/functions/guide/index.ts` (`Deno.env.get`). `supabase.yml` ("Set the
  guide key") passes it through `env:`, writes it to a `umask 077` file, runs
  `mask_secrets.sh`, deletes the file on exit; no `set -x`. It is never in the
  app, `env/*.json`, the website or a log, and it travels to Google in the
  `x-goog-api-key` header, never in the URL. Who can set it: repository admins
  (GitHub secret) and Supabase Owner/Admin. **If it leaks:** it can spend only
  the free-tier quota of that project and read nothing of ours. Revoke it in
  AI Studio first.
- **Rotate:** AI Studio → create a new key → `gh secret set GEMINI_API_KEY` →
  re-run **Supabase deploy** (a function picks up the new secret without a
  redeploy of the code) → delete the old key in AI Studio.
- **Data sent to Google** (the free tier, terms effective 2026-03-23, read
  2026-12-21): the question (≤ 300 characters), the screen name, the language
  and the list of allowed actions, plus our static system text. `store: false`
  on every call. On unpaid services Google may use content to improve its
  products and **human reviewers may read it**, so the app tells people not to
  type personal or sensitive information (PR 3) and sends nothing else: no
  names, notes, gym text, ids or training data. The training summary (G3) is
  refused (400) until the project is on a paid tier. Unpaid services may not be
  offered in the EEA, Switzerland or the UK: the function answers 451 `region`
  from the `cf-ipcountry` header, and the app checks too (PR 3).
- **Who can call it:** `verify_jwt = true` and the quota RPCs run as the caller,
  so signed-out requests get 401; the body is read with a hard 8 KB cap and
  validated (hostile text, control and bidi characters, unknown or duplicate
  actions, extra keys) before anything else; Deno tests cover each case.
- **Quota** (`guide_usage`, `guide_usage_total`): RLS on, no policy, no grant to
  `anon` or `authenticated`; only `guide_take_quota()` and
  `guide_give_back_quota()` (security definer, `search_path = ''`, `authenticated`
  only) change them. 30 questions a day per user and 200 a day in total (UTC),
  both counters move together under a row lock; only answered questions count.
  Rows hold a user id, a day and a count, no text, and are purged after 7 days
  (`private.purge_guide_usage`, `purge-guide-usage`); a deleted account takes
  its rows with it (`on delete cascade`). pgTAP: `guide_usage_rls.test.sql`,
  `guide_usage_total_rls.test.sql`.
- **Replies:** the function keeps `action` only if it was in the request and
  `exercise_id` only with `howToExercise` and a catalog id, strips control and
  bidi characters and caps the answer at 400 characters; the app shows it as
  plain text (PR 3).
- **Logs:** one line, `{event:"guide", outcome}`; never the question, the
  answer, the key or the request.
- **App side (PR 3).** The AI is off until the person taps **Allow** on a consent sheet (what is sent, to Google Gemini, that people at Google may read it, no personal or health details); the choice is `guide.ai_consent` and can be changed in Settings → Help. The app hides the AI in the EEA, Switzerland and the UK (device locale country; the server's 451 is the real gate). The question is never logged, never put in analytics and never kept after the sheet closes; the answer is plain text (no links) and its action and exercise id are checked again.

## Owner console (migrations 0072 to 0078, `owner_api`)
Spec: `docs/designs/owner_console.md` §4. Tables, functions and routes: `docs/features/owner_console.md`.
- **What is stored:** session tokens, challenges and one-time codes only as SHA-256; passkeys only as public keys; addresses only
  as a keyed hash (one IPv6 /64 counts as one). The one personal item is the owner's email in `private.owner_admins`, added by
  hand in the SQL editor, never in a migration.
- **Secrets:** `OWNER_MAIL_KEY` (Brevo) and `OWNER_MAIL_FROM` are function secrets set by the deploy from a private file;
  `DESK_ADMIN_TOKEN` guards `admin_mail`. None reaches the page, the app or a log.
- **Access:** tables have RLS on, no policy, and no grant to `anon`, `authenticated` or `service_role`. The `owner_console_*`
  functions are for `service_role` only. An Azm account can't become an admin, because the list isn't linked to `auth.users`.
- **The function** (`verify_jwt = false`): off (404) unless `OWNER_API_ENABLED` is `true`; one exact origin; never reads
  `Authorization`; bodies of at most 16 KB (32 KB for `save_note`); passkeys checked with user verification; it logs fixed words only.
- **Throttles, per address only** (a total limit would let a stranger lock the owner out): 10 failed sign-ins or codes in this
  hour and the one before; 30 sign-in challenges in 10 minutes. 200 failures a day sends a warning email.
- **Failures table:** 2,000 rows an hour. Further addresses share one row of zeros, which throttles nobody. Kept 2 days.
- **Sessions:** a refused action is written to the audit log, and the 20th closes the session. A made-up token gets the same 401
  before any signature is checked.
- **Lock order:** every function locks the admin row before any session, passkey or code, so two requests can't deadlock or pass a
  check the other is changing.
- **Alerts:** an outbox with retries (5, 10, 20 minutes, up to a day; 12 tries). The daily email carries the audit hash.
  The Security screen counts an alert as failing after 2 tries, or unsent for 15 minutes (also when no mail key is set).
- **Audit log:** update, delete and truncate are refused for every role by triggers, and each row holds the hash of the one before.
  Someone with full database rights can still turn the triggers off; `private.owner_audit_verify()` then finds the change,
  also rows cut from the end since the last daily email. Someone who rewrites the whole database can hide it: the emails are the last proof.
- **Floods** (0075): old challenges are found by an index; from 60 refusals of one passkey in an hour its sessions close at the first
  one, with one audit row; at most 10 sign-in emails an hour. Review of 2026-12-28: `docs/features/owner_console.md`.
- **Reading the log** (route `audit`, `owner_console_audit`, `service_role` only): needs a full session; 50 rows a page;
  never returns the address hash, the before or after data, or admin, passkey or gym ids. It changes nothing. All text in it
  (gym names, reasons, labels) is rendered as text.
- **Gyms and notes** (0076, routes `gyms`, `gym`, `save_note`; `service_role` only, full session): each answer is built from
  an allowlist of columns, checked by exact key sets in pgTAP. Personal data in it: the owner's name and email, and the
  owner's own notes. Never member names, phones, messages, body data, workouts, device names, customer data or amounts;
  activity is a date and a coarse word, body entries left out. `private.owner_notes` has RLS on, no policy and no grant, so no
  gym can read a note. The audit row of a save holds no text. Saving is blocked during a recovery and limited to 60 an hour.
- **Adding and inviting** (0078, routes `add_place`, `resend_invite`; `service_role` only, full session): each needs a passkey
  confirmation bound to a hash of what was typed. Refused while no terms version is published. At most 20 places a day. The
  invited email is personal data: it is kept on the pending membership, never in the audit log or a function log. No email is sent.
- **Accepting** (`answer_owner_invite`): the confirmed, permanent email session the invite names; one answer (`invite_not_found`)
  for every "not yours". `private.gym_terms` and `private.gym_terms_acceptances` have RLS on, no policy and no grant;
  acceptances are never changed or deleted.
- pgTAP: `supabase/tests/owner_console.test.sql`, `owner_console_sign_in.test.sql`, `owner_console_audit.test.sql`, `owner_console_gyms.test.sql`, `owner_console_limits.test.sql` and `owner_console_add_gym.test.sql`; Deno tests next to the function.

**The page (`console/`, azm-owner.pages.dev)**
- **Its own origin**, and no other build names it (`test/security/console_test.dart`, `dashboard/scripts/check_dist.mjs`).
- **CSP** (`console/build/headers.ts`): `default-src 'none'`; scripts, styles, images and fonts from itself; connections only
  to `<project>/functions/v1/owner_api/`; no frame, worker, manifest or form target; Trusted Types required with no policy.
  HSTS, nosniff, no-referrer, `X-Frame-Options: DENY`, `noindex`, passkeys allowed for itself only.
- **Token in memory only:** never in storage, a cookie, the URL, the title, the DOM or a log. A reload signs out. Only the
  language and theme are stored.
- Requests send no cookie, follow no redirect, are never cached or retried. Every answer's shape is checked before use, and
  an answer that arrives after sign-out is dropped. All text is rendered as text.
- After 15 idle minutes or 8 hours the page removes what it shows, also in a tab that was hidden or asleep.
- A production build opened at any other address shows only the right address and asks nothing.
- No analytics, no Sentry, no third-party script. The only setting is the public `VITE_SUPABASE_URL`.
- The Cloudflare account can replace this code, so it needs MFA like the Supabase login; previews stay off.
- Checked in CI by the `console` job: `npm audit`, `scripts/check_dist.mjs` and Playwright with real passkey ceremonies.

## If a key leaks (log, chat, commit)
1. **Revoke or rotate it first**, then clean up. Logs can be copied in the
   minutes they are public.
2. Delete the logs: Actions → the run → ⋯ → **Delete all logs**.
3. Replace it everywhere it's used (`~/.app-secrets/shared.env` is shared by
   all your apps) and re-run `tool/setup_secrets.sh` in each app.

| Leaked | Do this |
|---|---|
| Apple Distribution certificate / .p12 | Create a new certificate first, export a new `.p12`, update secrets in every app, then revoke the old one (apps already on the store keep working) |
| App Store Connect API key (.p8) | App Store Connect → Users and Access → Integrations → revoke, create a new key |
| Play service-account JSON | Google Cloud → IAM → Service accounts → Keys → delete the key, create a new one |
| Android upload keystore | Play Console → App integrity → request an upload key reset |
| Supabase secret key / DB password / access token | Supabase dashboard → rotate it |
| An invite card (photo, PDF, chat) | Revoke that invite (`revoke_invite`, or dashboard) and issue a new one; a code that was already used is harmless |
| The invite pepper | Replace the Vault secret `invite_pepper` (a new random value). Every unused invite stops working: revoke and re-issue them. Used invites and memberships are unaffected |
| Desk updater key (`TAURI_SIGNING_PRIVATE_KEY`) | Make a new key pair, replace both `desk-release` secrets and the public key in `tauri.conf.json`. Desks that already run an updater build (R2) must first get a build carrying the new public key signed with the old key (spec 6.13), so do not just replace it once R2 ships. If the key is lost, desks cannot update and need a manual reinstall |
| `GEMINI_API_KEY` (in-app guide) | Revoke it in Google AI Studio, create a new key, `gh secret set GEMINI_API_KEY`, re-run **Supabase deploy** |
| Sentry auth token, GitHub token | Revoke in Sentry / GitHub settings, create a new one |

## If a scan fails
- Secret found → **rotate the key first**, then remove it from history.
- Vulnerable package → `flutter pub upgrade <package>`; if no fix exists,
  document the risk in `docs/decisions/`.

### Online coaching messages (migration 0060, C3a)
- **Who reads**: only the two sides of a thread, through definer functions (`coach_threads`, `coach_messages`, `content_reports` have RLS on and no grant or policy; `test/security` and the `_rls` pgTAP files prove it). `private.thread_role` is the one rule: the client's own trainee row (active, or read-only for 30 days after leaving) or the owner of the space for an active client. Others, including another coach, a captain and a coach on an anonymous session, get `not_found`. Both sides see only the current stay.
- **Input**: 1–2000 characters, plain text (HTML is shown as text), no control or bidi characters; a retry key makes sends idempotent; 60 an hour per sender per thread and 500 a day per space; a muted client is told (`muted`).
- **Push**: the text is never in a push (FCM or Web Push); the coach's alert has no client name.
- **Reports**: a client can report a coach message; the copy (`content_reports`) is read by the developer with SQL only and deleted after 90 days; the log line holds the id only.
- **Retention**: threads 30 days after the client leaves, old-stay messages and reports 90 days (`private.purge_coach_threads`); a deleted account takes its thread and messages with it.

### Online coaching fees (migration 0062, C4a1)
- **Tables**: `coach_fees` and `coach_payments` have RLS on and no grant or policy (the `_rls` pgTAP files prove `42501` for `anon` and `authenticated`); every access goes through definer functions. Only the owner of the coaching space reads or writes them, for an active client of the current stay; another coach, a captain, a normal gym owner, the client and an ended client get `not_found`.
- **The client sees a date only** (`my_coach_fee`): no amount, fee, method or note (D10; Google Play's anti-steering rule).
- **Input**: amounts, methods, dates and months are range-checked; the note is plain text up to 200 characters (no control or bidi characters); `client_key` makes a retry idempotent; 200 payments a day per space.
- **Logs**: money amounts are not personal data in themselves, but they are never logged; no push carries them.
- **Retention**: 30 days after the client leaves (`private.purge_coach_fees`); a deleted account takes them with it.

## Messages with the coach in the app (C3c)
- **What is stored on the phone:** the newest 50 messages of each coach thread and the messages waiting to be sent, in `private/azm_private.db` (`coach_message_cache`, `coach_message_outbox`), in plain text. They are cleared on sign-out, when the session ends and on account deletion (`GymLocalRepository.clear()`).
- **Backups:** the `private/` folder is left out of iCloud and Android cloud backups (`docs/designs/private_phone_data.md`), so new backups don't hold messages; Apple calls its flag guidance, not a guarantee. A direct phone-to-phone move on Android 12+ still carries them. Backups made before this change keep their copy. The privacy policy says the newest messages are kept on the phone until sign-out.
- **Never leaves:** message text is not logged, not in analytics (events carry a word or a bool), not in Monitoring (`CoachMessage.toString` has no body, the failures carry no text) and not in a push (`coach_message` says only "New message from your coach").
- **Input:** `MessageText` (1 to 2000 characters, no control characters except a line break, no bidi controls) is checked before queueing and the server checks again; the report note is up to 500 characters. Text is rendered as plain text, links are not clickable.
- **Link:** `/coach/messages/<membership id>` only opens the person's own coach membership; anything else goes to Profile (`test/security/deep_link_test.dart`). A `coach_message` push without an `id` is accepted only for that kind and only with a UUID `gym_id`.
- **Server rules** (RLS, rate limits, reports, retention) are in the C3a section of `docs/features/online_coaching.md`. Messages are not end-to-end encrypted; the policy says so.
