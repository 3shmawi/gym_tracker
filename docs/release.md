# Release & CI/CD (GitHub Actions)

**You never build by hand.** Open a PR → checks run. Merge to `main` → a new
version is built and uploaded to Google Play and App Store Connect.

## How the version is chosen
`scripts/next_version.sh` reads the Conventional Commit messages merged since
the last `v*` tag (squash-merge PRs so the PR title is the commit):

| Commits | Result |
|---|---|
| `feat: …` | minor — 1.4.2 → 1.5.0 |
| `fix:` / `perf:` / `refactor:` / anything else | patch — 1.4.2 → 1.4.3 |
| `feat!: …` or `BREAKING CHANGE:` in the body | major — 1.4.2 → 2.0.0 |
| only `docs:` `chore:` `ci:` `test:` `style:` | no release |

The build number is the CI run number (plus the optional `BUILD_NUMBER_OFFSET`
repository variable). The first release uses the version in `pubspec.yaml`.
A manual run (Actions → Release → Run workflow) can force patch/minor/major.

## Pipeline
1. **Checks** — format, analyze, unit/widget tests. PRs also run every
   integration test on an iPhone simulator (macOS runner, full Liquid Glass)
   and build a debug Android APK. Android flows aren't run in CI: the
   GitHub-hosted emulator has no GPU and went offline at the end of every
   app run, losing the results. Run them on a phone or local emulator when
   a change is Android-specific.
   The iOS integration job is the slow one, so it runs only when the PR
   changes something the app is built from (`lib/`, `ios/`,
   `integration_test/`, `assets/`, `env/`, pubspec, `.fvmrc`, `ci.yml`,
   `.github/actions/`);
   otherwise it is skipped (a skipped job counts as passed). It caches Swift
   packages and `build/ios`, not DerivedData (several GB: saving and restoring cost about what it saves) (`actions/cache` v6.1.0, checked
   2026-11-01; saved after green runs only), so later builds are
   incremental.
   Scroll performance is **not** measured on every PR (it is a second
   macOS run): add the **`perf`** label or run
   Actions → **Performance** (`.github/workflows/perf.yml`,
   `docs/performance.md`).
   Every job sets up Flutter through one shared action,
   `.github/actions/setup-flutter`: the version from `.fvmrc`, the SDK and
   pub packages cached (`subosito/flutter-action` v2.23.0), and for Android
   Java 17. PR builds also cache Gradle (`actions/setup-java` v6.1.0
   `cache: gradle`, checked 2026-11-01). Release and staging builds don't
   (see `docs/security.md` → "CI and secrets"). Change caching or versions in
   that one file; it reaches other projects through `kit_sync.sh`.
2. **Android** — signed release AAB (prod) → Play track `PLAY_TRACK`
   (default `internal`), rolled out to testers at once (like TestFlight).
3. **iOS** — signing files fetched from App Store Connect with the API key
   (`scripts/fetch_signing_files.sh`: 3 attempts of at most 3 minutes each,
   exact bundle id) → IPA → App Store Connect / TestFlight.
4. **GitHub release** — tag `vX.Y.Z` with generated notes.

## After the stores approve
**Optional updates announce themselves.** Every day **Announce update**
checks the stores (`scripts/store_live.sh`): once a version is fully live
on Google Play (production track, status *completed* — a staged rollout
doesn't count) **and** on the App Store (Apple's public lookup), it writes
it to `app_versions` as an optional update, with the store "What's new"
texts of that release (`store/android/<locale>/changelogs/default.txt`;
English falls back to the commits, Arabic to the English text). Only a
version newer than what the app already announces is written, so a notice
you made by hand is never overwritten. It needs `PLAY_SERVICE_ACCOUNT_JSON`
(Codemagic apps: add it to the GitHub secrets too) plus the backend
credentials; without them the run only warns. Repository variables:
`AUTO_ANNOUNCE=false` turns it off, `APP_STORE_COUNTRY` (default `us`) is
the storefront to look the app up in, `ENABLE_ANDROID` / `ENABLE_IOS=false`
leave a store out. Apple's lookup can lag a few hours, so the notice may
come a day after the release.

**By hand / forced:** Actions → **Announce update** → type `optional` or
`force`. A forced update is never automatic. It writes the version +
"What's new" (your text, else the store texts of that release, else its
commits) to `app_versions`; the app shows an optional update as a sheet
("Update" / "Later") and a forced one as a full screen with "Update" only.
Credentials: [backend.md](backend.md) → "CI credentials".

## Message reports
The daily **Message reports** workflow (06:17 UTC) opens or updates one GitHub issue
"New message reports to review" (label `content-reports`) when clients reported
messages; it holds numbers only, because the repository is public. It uses the same
secrets as the retention workflow (`ENV_PROD_JSON`, `DESK_ADMIN_TOKEN`) and only warns
without them. GitHub e-mails the issue to whoever watches the repository. To get it at
a specific address, use GitHub → Settings → Notifications → Custom routing (GitHub's
notification docs checked 2026-12-20: they say a repository's notifications can go to a
chosen verified address, but that page does not use the words "Custom routing", so
check the label in the settings). Reading and closing a report:
docs/features/online_coaching.md → "Message reports". If the repository becomes private,
nothing changes.

## Social posts
`.github/workflows/social.yml` announces updates on LinkedIn, the Facebook
Page, Instagram, YouTube and TikTok — and, once you add them to
`SOCIAL_PLATFORMS`, Threads, Bluesky, Telegram and X — through
[3shmawi/social-publisher](https://github.com/3shmawi/social-publisher)
(pinned to v1.6.0; its `docs/` have the step-by-step setup per platform). A version is
written per platform in English and Arabic, you approve, then each platform
posts on its own; one failing doesn't stop the others.

- **Who writes:** Claude, on your Claude Pro/Max plan, when the
  `CLAUDE_CODE_OAUTH_TOKEN` secret is set (run `claude setup-token` once a
  year; no API credit needed). Without it, fixed templates write the posts
  from `store/android/<lang>/changelogs/default.txt` (keep it filled in for
  each release, in both languages) and the `SOCIAL_HASHTAGS` variable
  (default `Flutter,MobileApps`).

- **When:** after every store release (GitHub Actions: `release.yml` starts
  it, since a release created by the workflow's token starts no other
  workflow; Codemagic: the `v*` tag it pushes), when you publish a GitHub
  Release by hand, every two weeks with the changes since the last post, or
  Actions → **Social posts** → Run workflow.
- **Turn it on:** create the environment **`social`** (Settings →
  Environments) with yourself as required reviewer, add the secrets (table
  below), set the repo variable `SOCIAL_ENABLED=true`, then run it by hand
  with `dry_run` ticked and read the posts in the job summary.
- **Go live:** set `SOCIAL_LIVE=true`. Release and schedule runs then stop at
  **Approve posts**; approve once the version is live in the stores
  (approval waits up to 30 days). Until then they're dry runs.
- **Never twice:** posted updates are tagged `social/posted/<tag>/<platform>`;
  `force` posts again. Internal-only updates (chore, ci, refactor…) and notes
  containing `[skip social]` are skipped.
- **Video:** a `*.mp4` release asset or `marketing/videos/v<version>.mp4`
  (e.g. the Demo video output) goes to YouTube, Facebook, LinkedIn, Instagram
  (a Reel) and TikTok; none → Instagram, YouTube and TikTok are skipped. YouTube keeps API uploads private until the Google Cloud project
  passes YouTube's audit; then set `SOCIAL_YOUTUBE_AUDITED=true` and
  `SOCIAL_YOUTUBE_PRIVACY=public`.
- **Optional variables:** `APP_STORE_URL` (once the app is on the App
  Store), `PLAY_STORE_URL`, `SOCIAL_WEBSITE_URL`, `SOCIAL_LANGUAGES`
  (default `en,ar`), `SOCIAL_LINKEDIN_AS` (`person`, `organization`,
  default `both`), `SOCIAL_PLATFORMS` (default `facebook,instagram,linkedin,youtube,tiktok`),
  `SOCIAL_TIKTOK_TOKEN_REPOS` (below), `SOCIAL_X_LINKS` (`false` leaves
  the link out of X posts — X bills a post with a link much more),
  `SOCIAL_POST_AT` + `SOCIAL_POST_TIMEZONE` (post at e.g. `18:00`
  `Africa/Cairo` after approval; `SOCIAL_POST_AT_OVERRIDES` like
  `linkedin=09:00`), `APP_STORE_PROVIDER_TOKEN` (App Analytics campaign
  tags on App Store links; other links get `utm_source=<platform>`
  automatically), `SOCIAL_THREADS_TOKEN_REPOS`, `SOCIAL_X_INSIGHTS`.
- **More platforms (opt-in):** Threads, Bluesky, Telegram (your channel,
  through a bot) and X (pay-per-use API). Put their secrets in
  `shared.env` (`tool/setup_secrets.sh` uploads them) and add the names to
  `SOCIAL_PLATFORMS`, e.g. `facebook,instagram,linkedin,youtube,tiktok,threads,bluesky`.
- **No video?** Release images (`*.png`/`*.jpg` assets, up to 10, or
  `marketing/images/v<version>/`) become an Instagram image or carousel and
  a LinkedIn image post; each image's alt text is its asset label (or a
  `.txt` next to it). A video that a platform wouldn't take (HEVC, 120 fps,
  odd size) is re-encoded automatically. YouTube also takes a `*thumb*`
  image as the thumbnail and `*.en.srt` / `*.ar.srt` as captions.
- **Weekly credential check:** `social-health.yml` checks every platform's
  token on Mondays and keeps an issue (label `social-credentials`) open while
  one would fail — fix it before the next release. It also refreshes the
  Threads token.
- **Insights:** `social-insights.yml` reports each post's views, likes,
  comments and shares 7 days after it went out (Actions → Social insights →
  the run summary). Instagram needs `instagram_manage_insights` on the Page
  token; YouTube captions need a token made with the current
  `get-youtube-token.ts`.
- **TikTok:** the video lands in your TikTok **inbox as a draft**; open
  TikTok, add a sound and the suggested caption (in the run summary), post.
  TikTok replaces the refresh token on every run, and the workflow saves the
  new one back to `TIKTOK_REFRESH_TOKEN` with `SOCIAL_SECRETS_TOKEN` (without
  it the TikTok job is skipped). So put `TIKTOK_REFRESH_TOKEN` in
  `shared.env` only for the first `tool/setup_secrets.sh`, then delete its
  value there (an empty value doesn't overwrite the secret). Several apps on
  one TikTok account: set `SOCIAL_TIKTOK_TOKEN_REPOS` to all of them
  (`owner/app1,owner/app2`) in each, and give `SOCIAL_SECRETS_TOKEN` access to
  all of them. Setup: social-publisher README → "3b. TikTok".

## Social posts
`.github/workflows/social.yml` announces updates on LinkedIn, the Facebook
Page, Instagram, YouTube and TikTok through
[3shmawi/social-publisher](https://github.com/3shmawi/social-publisher)
(its README has the step-by-step setup for each platform). A version is
written per platform in English and Arabic, you approve, then each platform
posts on its own; one failing doesn't stop the others.

- **Who writes:** Claude, on your Claude Pro/Max plan, when the
  `CLAUDE_CODE_OAUTH_TOKEN` secret is set (run `claude setup-token` once a
  year; no API credit needed). Without it, fixed templates write the posts
  from `store/android/<lang>/changelogs/default.txt` (keep it filled in for
  each release, in both languages) and the `SOCIAL_HASHTAGS` variable
  (default `Flutter,MobileApps`).

- **When:** after every store release (GitHub Actions: `release.yml` starts
  it, since a release created by the workflow's token starts no other
  workflow; Codemagic: the `v*` tag it pushes), when you publish a GitHub
  Release by hand, every two weeks with the changes since the last post, or
  Actions → **Social posts** → Run workflow.
- **Turn it on:** create the environment **`social`** (Settings →
  Environments) with yourself as required reviewer, add the secrets (table
  below), set the repo variable `SOCIAL_ENABLED=true`, then run it by hand
  with `dry_run` ticked and read the posts in the job summary.
- **Go live:** set `SOCIAL_LIVE=true`. Release and schedule runs then stop at
  **Approve posts**; approve once the version is live in the stores
  (approval waits up to 30 days). Until then they're dry runs.
- **Never twice:** posted updates are tagged `social/posted/<tag>/<platform>`;
  `force` posts again. Internal-only updates (chore, ci, refactor…) and notes
  containing `[skip social]` are skipped.
- **Video:** a `*.mp4` release asset or `marketing/videos/v<version>.mp4`
  (e.g. the Demo video output) goes to YouTube, Facebook, LinkedIn, Instagram
  (a Reel) and TikTok; none → Instagram, YouTube and TikTok are skipped. YouTube keeps API uploads private until the Google Cloud project
  passes YouTube's audit; then set `SOCIAL_YOUTUBE_AUDITED=true` and
  `SOCIAL_YOUTUBE_PRIVACY=public`.
- **Optional variables:** `APP_STORE_URL` (once the app is on the App
  Store), `PLAY_STORE_URL`, `SOCIAL_WEBSITE_URL`, `SOCIAL_LANGUAGES`
  (default `en,ar`), `SOCIAL_LINKEDIN_AS` (`person`, `organization`,
  default `both`), `SOCIAL_PLATFORMS` (default `facebook,instagram,linkedin,youtube,tiktok`),
  `SOCIAL_TIKTOK_TOKEN_REPOS` (below).
- **TikTok:** the video lands in your TikTok **inbox as a draft**; open
  TikTok, add a sound and the suggested caption (in the run summary), post.
  TikTok replaces the refresh token on every run, and the workflow saves the
  new one back to `TIKTOK_REFRESH_TOKEN` with `SOCIAL_SECRETS_TOKEN` (without
  it the TikTok job is skipped). So put `TIKTOK_REFRESH_TOKEN` in
  `shared.env` only for the first `tool/setup_secrets.sh`, then delete its
  value there (an empty value doesn't overwrite the secret). Several apps on
  one TikTok account: set `SOCIAL_TIKTOK_TOKEN_REPOS` to all of them
  (`owner/app1,owner/app2`) in each, and give `SOCIAL_SECRETS_TOKEN` access to
  all of them. Setup: social-publisher README → "3b. TikTok".

## Staging builds
Push to `develop` → `staging.yml`:
- **Android** — signed APK attached to a `staging-…` pre-release (last 3
  kept), and a signed AAB uploaded to the Play track `PLAY_STAGING_TRACK`
  (default `internal`) of the separate staging app `com.mohager.azm.stg`
  ("Azm Stg", installs next to the store app).
- **iOS** — TestFlight of `com.mohager.azm.stg`.

Uses `ENV_STAGING_JSON` and the same keystore and `PLAY_SERVICE_ACCOUNT_JSON`
as prod. One-time setup for the Play upload:
1. Play Console → **Create app** with package `com.mohager.azm.stg`.
2. Play Console → **Users and permissions** → give the Play service account
   release access to that app too.
3. Upload its first AAB by hand (Google only accepts API uploads after
   that): the first run fails and keeps it as the
   `play-staging-aab-for-manual-upload` artifact → Test and release →
   Internal testing → create release → upload it → roll out. Add your
   testers to the internal testing list.

Without `PLAY_SERVICE_ACCOUNT_JSON` the Play step is skipped (APK only).
`ENABLE_PLAY_STAGING=false` turns it off.

## Member requests: the owner sets how members pay (D1)
Migration `0048_member_requests.sql` deploys with the backend like any other. Each gym's owner then opens the dashboard ->
**Desk** -> **Pay by transfer** and fills the InstaPay address (or an `https://ipn.eg/` link), a wallet number
(`01xxxxxxxxx`) and a note, and turns on "Members can ask to renew" and/or "freeze". Both switches are off until then, so
nothing shows to members. Staff who answer at the desk need the new `requests` permission (in the desk's staff settings).
Ship the server and the desk release before any app build that sends requests (D1b).

## Backend deploys
Changes under `supabase/` merged to `main` are deployed by the backend's
workflow; PRs touching it run the access-rules tests first. What is
deployed and the secrets it needs: [backend.md](backend.md) → "Deploys".

**A new optional plan key ships server first.** `private.plan_problem`
refuses keys it doesn't know, and only `main` deploys the migration (to the
project in `ENV_PROD_JSON`), so the migration and the dashboard's reading of
the key merge to `main` in their own PR **before** any app build that writes
the key, staging included. If the staging app (`ENV_STAGING_JSON`) uses a
separate Supabase project, apply the migration there by hand too. First
used for rep ranges (0024, `top`; `docs/designs/rep_ranges.md`).

**Coach note and target weight** (0066, `coach_note` and `target_weight`;
[`designs/coach_exercise_notes.md`](designs/coach_exercise_notes.md)) ship in
three PRs, in this order:
1. **Server and the dashboard's "read and keep"**: nothing can write the fields
   yet, and no dashboard refuses them.
2. **App.**
3. **The web editor**, after the app is in the stores.

**Set effort and warm-ups** (0069, `rir`, `warmup` and `target_rir`;
[`designs/set_effort.md`](designs/set_effort.md)) follow the same order. The
server refuses unknown set keys, so an app that writes them merges only after
the Supabase deploy of 0069 to prod has succeeded.

### Gym accounts (migrations 0005–0011, Edge Functions `redeem_invite` and `delete-account`)
Facts checked 2026-11-02 against the Supabase docs on GitHub
(`supabase/supabase` → `apps/docs/content/guides/functions/` and
`database/`) and the `@supabase/server` 1.9.2 package docs; supabase.com itself
was not reachable from the build environment, so re-read the pages marked ★
before the first production deploy.

Do once, **before** merging (the deploy runs on merge):
1. **Auth → Sign In / Providers → Anonymous sign-ins: on.** Local dev has it
   on in `config.toml`; the hosted project needs the switch. ★
2. **API keys and JWT signing keys.** `@supabase/server` (used by the
   function) accepts only the new `sb_publishable_…` / `sb_secret_…` keys and
   asymmetric JWT signing keys; legacy HS256 user tokens are rejected. In the
   dashboard: Settings → API Keys (new keys in use) and Settings → JWT Keys
   (signing keys migrated). If the project is still on the legacy secret, do
   the migration first or the function answers 401. ★
3. **Vault** is on by default; migration `0006` creates the pepper
   (`invite_pepper`) itself. Check after the deploy:
   `select count(*) from vault.secrets where name = 'invite_pepper';` → 1.
   Never create or print it by hand.
4. **Captcha (later):** Authentication → Attack Protection → Turnstile, when
   the app step ships `signInAnonymously()`.

What the deploy does: `supabase db push` applies the four migrations (all new
tables are empty, nothing the live app uses changes, so it is backward
compatible with the store version), then `supabase functions deploy` publishes
`redeem_invite` with `verify_jwt = true` (`supabase/config.toml`). The function
needs no secret from us: the platform provides the URL and keys.

After the deploy:
- Smoke test without any real code:
  `curl -s -o /dev/null -w '%{http_code}\n' -X POST "$SUPABASE_URL/functions/v1/redeem_invite"`
  → `401` (no session); with an anonymous user's token and a made-up code →
  `404 not_found`.
- Create a pilot gym row (the developer does this; no self-service in v1):
  Table editor → `gyms` → insert `name`. Then make cards with
  `scripts/make_invites/run.sh` (see `docs/features/gym_accounts_backend.md`).
- **Schedule the clean-up** (once `pg_cron` is confirmed on the plan ★):
  `select cron.schedule('purge-invite-attempts', '17 3 * * *', 'select public.purge_invite_attempts()');`
  Until then run `select public.purge_invite_attempts();` from the SQL editor
  now and then (30-day retention promised in the privacy policy).
- Rolling back: migrations are never edited once applied; a fix is a new
  migration. Revoke leaked invites instead of dropping rows.

#### Gym accounts in the app (`gym_join` flag)
Everything in the app is behind the PostHog flag `gym_join` (off by default):
shipping the build changes nothing for users until it is turned on. Turn it on
for staging first (PostHog → Feature flags → `gym_join`, filter
`app = gym_tracker`, `environment = staging`).
Before the flag goes on in production:
1. **Turnstile (built; needs your keys).** The app asks Turnstile for a token
   before every anonymous sign-in (`lib/core/captcha/turnstile_captcha.dart`,
   package `webview_flutter` 4.14.1: a 1-pixel web view that loads Cloudflare's script and may open only `challenges.cloudflare.com` and its own page, `https://azmm.pages.dev/`; iOS reports loading that page as a navigation, and blocking it left the join waiting for the 20 s timeout).
   - Cloudflare → Turnstile → the widget's **Domains** must include
     `azmm.pages.dev` (the app uses it as the widget's origin).
   - Put the **site key** (publishable) in every env file the build uses
     (`TURNSTILE_SITE_KEY` in `env/staging.json`, `env/prod.json`, and the
     `ENV_*_JSON` secrets). Put the **secret** only in Supabase → Authentication →
     Attack Protection (Captcha provider: Turnstile). Never in an env file.
   - **Order matters:** with captcha protection on in Supabase, a build without
     `TURNSTILE_SITE_KEY` cannot sign in anonymously (joining fails). With the
     key set and protection off, tokens are simply ignored.
   - Invisible mode requires the privacy policy to reference Cloudflare's
     Turnstile Privacy Addendum: done in `website/privacy.html` (EN + AR),
     pinned by `store_pages_test.dart`. Keep it if you change the page.
   - The widget should be an *invisible* (or non-interactive) type: it runs
     without UI, so a Managed widget that decides to show a challenge cannot be
     completed and the join fails after 20 seconds. Check on the first staging
     build; if it happens, change the widget's mode in Cloudflare.
   - Without captcha, anonymous sign-in is open to scripts (Supabase limits it
     to 30 per hour per IP by default).
2. **Camera strings.** `ios/Runner/{en,ar}.lproj/InfoPlist.strings` and
   `Info.plist` (`NSCameraUsageDescription`) hold the text App Review sees
   (decision doc §8). Edit all three together; `platform_config_test.dart`
   pins them.
3. **Store forms** (full answers: `store/privacy_forms.md`, 2026-11-04). Apple App Privacy: Name, User ID, Health & Fitness, Diagnostics,
   none used for tracking; Google Data safety: Personal info (name), Health and
   fitness, App activity, Device or other IDs (the install id), encrypted in
   transit, deletion URL `https://azmm.pages.dev/delete-account.html`
   (updated in PR C). The camera is used on the device only.
   Gym-chosen exercise pictures (2026-11-03): the app downloads them from
   Cloudinary, which sees the device's IP address while serving the file, as
   any CDN does. Nothing is sent by us and nothing personal is stored. Apple:
   not "collected" (served in real time, not kept by us); Google: "ephemeral
   processing" (in the form, not shown on the listing). Owner's call whether
   to declare it anyway; the privacy policy names Cloudinary.
   How-to videos (2026-11-03): the card loads the title (oEmbed) and the
   thumbnail from YouTube when an exercise opens, so Google sees the device's
   IP address; playing happens in YouTube's own player. We collect nothing
   from it and send nothing personal. Same reading as above for both forms
   (served in real time, not kept by us). The privacy policy and the terms
   name YouTube with the links YouTube's Developer Policies require.
4. **App size.** `mobile_scanner` bundles the ML Kit barcode model on Android
   (about +3–10 MB); the unbundled variant is a one-line
   `android/gradle.properties` change (`dev.steenbakker.mobile_scanner.useUnbundled=true`)
   at the cost of a Play-services download on first scan.
5. **First CI build.** `flutter_secure_storage` 11 raises Android `minSdk` to 24
   (ours is 26) and asks for `compileSdk` 37; open the Runner target once in
   Xcode and check `InfoPlist.strings` is listed under Resources.
6. A real phone: scan a card from `scripts/make_invites` (staging), join, see
   Today, switch, sign out, delete the throwaway account.

#### Website texts that must match the app (PR C)
`website/privacy.html`, `terms.html` and `delete-account.html` (English and
Arabic, "Last updated" 2026-11-02) describe gym accounts: no-email sign-in, the
camera, hashed codes, hashed attempt logs kept 30 days, leaving a gym, deletion,
minors, Cloudflare and **Turnstile**. The policy says Turnstile protects joining,
so **turn Turnstile on before the `gym_join` flag** (step 1 above).
`test/security/store_pages_test.dart` pins the promises. Cloudflare Pages deploys
`website/` when this merges, so the texts are live before the flag: they describe
a feature users cannot see yet, which is the safe order (never the reverse).

#### App Review accounts (prod, set up 2026-12-22)
Three aliases of the developer inbox (one Gmail inbox, three separate
accounts). Never use the owner's personal or real coaching email for any of
them, and never one email for two roles: the review code gives full use of
the review account, and "New code" signs it out everywhere.

| Email | Role | Used where |
|---|---|---|
| `mohager.dev+azmgym@gmail.com` | owner of **Azm Demo Gym** (`cca690c9-4a05-4b0b-a2d7-2732480637fd`, `is_demo`) | captain dashboard: Settings → Review sign-in → **New code** |
| `mohager.dev+azmcoach@gmail.com` | coach of **Azm Demo Coach** (`ac6105dc-de21-4f5c-afb3-5fb804703610`, `kind = coach`, `is_demo`) | coach web: reads and answers the reviewer's messages and check-ins |
| `mohager.dev+azmreview@gmail.com` | the review account: trainee of Azm Demo Gym, the `review_sign_in` row | the app only (Back up my training); never the dashboard |

Per submission:
1. `scripts/make_invites/run.sh --review-notes --gym cca690c9-4a05-4b0b-a2d7-2732480637fd --coach ac6105dc-de21-4f5c-afb3-5fb804703610`
   (your computer, `SUPABASE_URL` + `SUPABASE_SECRET_KEY` in the environment).
2. Dashboard as `mohager.dev+azmgym@gmail.com` → Review sign-in → New code.
3. After **Store listing**: App Store Connect → App Review notes (the two
   lines at the end, the email and code in place of `<REVIEW_EMAIL>` /
   `<REVIEW_CODE>`) and Play Console → App content → App access. Delete the
   file. The codes never go in the repo, a PR, a chat or a log; one that does
   is rotated at once.

#### Demo gym for App Review
Apple (2.1) and Google need a way into the gym features without a real captain.
The demo code is a **secret-like value that never goes in the repo, a chat or a
log**: it lives only in App Store Connect → App Review → Notes, and in Play
Console → App content → App access (checked 2026-11-02 against the decision
doc §8; re-read both consoles' pages before submitting).
1. Once: Table editor → `gyms` → insert a gym named `Azm Demo Gym` with
   `is_demo = true` (nothing else); copy its `id`.
2. For each submission, on your computer, one command rotates this code and
   the demo coach code (below):
   `scripts/make_invites/run.sh --review-notes --gym <demo-gym-id> --coach <demo-coach-gym-id>`.
   It checks that both are demo spaces of the right kind, stops the previous
   codes working, and writes two lines (`DEMO GYM CODE: …`,
   `DEMO COACH CODE: …`) to `~/azm-invites/review-notes-<date>.txt`, outside
   the repo, mode 0600, and to the clipboard when there is a clipboard tool.
   It prints no code. If it says only the gym code was rotated, run it again.
   (A card with a QR, for this code alone:
   `scripts/make_invites/run.sh --demo --gym <demo-gym-id>`.)
3. Paste the file's two lines at the end of App Store Connect → App Review →
   Notes and into Play Console → App content → App access, with: "Open Azm →
   Join your gym → type the code. Solo mode needs no account." Then delete the
   file and copy something else over the clipboard. The review sign-in code
   (below) is not in the file: it still comes from the dashboard.
   The demo code is a *reusable* code (kind `demo`): it needs the same attempt
   throttling as every code and must never be pasted into a PR, an issue, a chat,
   a log or the repo; if it leaks, run the script again (it rotates).
4. The demo member is a trainee with all three permissions; its sessions and
   plans are wiped every night (`wipe_demo_data()`), so keep nothing real there.
5. Schedule the nightly jobs once `pg_cron` is on (Database → Extensions →
   `pg_cron`, or `create extension pg_cron with schema pg_catalog;`, Supabase
   Cron guide read 2026-11-02): run `select public.schedule_maintenance();` in
   the SQL editor as the project owner. It returns `scheduled`, or says that
   `pg_cron` is not enabled and does nothing. This also schedules the purge of
   invite attempts older than 30 days. After migration 0031 (the activity log)
   deploys, run `select public.schedule_maintenance();` once more: it adds the
   `purge-gym-activity` job (rows older than 365 days). A job with the same name
   is replaced, so running it again is safe. Migration 0035 (Azm Desk sync)
   itself ends with `select public.schedule_maintenance();`, so after it
   deploys (and `pg_cron` is on) the `desk-silent-check` (hourly) and
   `desk-purge` (daily) jobs exist without a manual step; the deploy workflow
   needs no change.

#### Demo coach space for App Review
Gives the reviewer online coaching (Messages, Weekly check-in, the coach card)
without a real coach accepting a request (migration 0065). The `online_coaching`
flag must be on for the reviewer.
This by-hand step stays for the demo space. Other gyms and coaches are added from the owner console once a terms version is
published (`docs/features/owner_console.md`, PR 7); accepting a coaching invite then needs the two boxes on the coach web.
1. Once: SQL editor, as the project owner:
   `select public.admin_create_coach_space('<email>', 'Azm Demo Coach');`
   There is no button for this, and a row added by hand in `gyms` is not a
   coaching space. Use an email that is not your real coaching one (one email
   coaches one space); copy `gym_id` from the answer. Accepting the invite on
   the coach web is only needed to reply to the reviewer.
2. Table editor → `gyms` → that row → `is_demo = true`.
3. For each submission: the one `--review-notes` command above, with this
   `gym_id` as `--coach`. The reviewer types the 6-letter code (no 18+ tick, no
   request to accept).
4. Paste the file's two lines in App Store Connect → App Review → Notes and
   Play Console → App content → App access, then delete the file (the review
   sign-in code still comes from the dashboard). The same secrets rules as the
   demo gym code above: never in the repo, a PR, a chat or a log; run the
   script again if it leaks.
5. The nightly `wipe_demo_data()` removes its messages, reports, check-ins,
   pending requests and fee records; the membership stays. The weekly check-in
   is open every day in a demo space.

#### Review sign-in for App Review (migration 0034, `review_sign_in`)
Play and Apple also test **Back up my training**, which signs in with an
emailed code they cannot read. The review account has a reusable code instead
(design: `docs/designs/review_sign_in.md`; how it is protected:
`docs/security.md` → "Review sign-in"). The code is a secret: it lives only in
Play Console → App content → App access and App Store Connect → App Review
notes (re-read both pages before submitting), never in the repo, a PR, a chat
or a log.
1. **Once per environment (staging, then prod):**
   - Authentication → Users → *Add user* with a real-looking email (for
     example the address the store notes will show), *Auto Confirm User* on.
   - Make it a **trainee** of `Azm Demo Gym` (join with the demo code once,
     or add the membership); never an owner or captain.
   - In the SQL editor insert the row (the code stays off, `code_hmac` null):
     `insert into public.review_sign_in (user_id, gym_id, email) values
     ('<auth user id>', '<demo gym id>', lower('<email>'));`
2. **Each submission:** sign in to the dashboard as the demo gym's owner →
   Settings → *Review sign-in* → **New code** (copy it once; the old code, the
   review account's sessions and its backup data are gone). Paste the email and
   the code in the two consoles. Test it on a fresh install first.
3. **When no review is pending:** *Turn off* in the same section (or
   `select public.admin_disable_review_code('<demo gym id>');` as the owner).
   With no code set the app sends the normal email code for every address.

#### App Review notes and screen recording (Guideline 2.1)
The first submission (Nov 2026) came back with **Guideline 2.1 – Information
Needed**: Apple wants six answers in App Review → Notes.
`store/ios/review_information/notes.txt` holds five of them (purpose and
audience, how to use, external services, regions, regulated content) and
describes the recording. Keep it accurate when a feature, service or menu
label changes. Before each submission:
1. Record the screen on a **physical iPhone on the latest iOS**, starting
   from launching the app: solo plan → workout → log → finish, library and a
   video, a Move game, join the demo gym with its code, *My account* →
   *Delete account*. Account deletion must be in it: joining creates an
   account.
2. Run **Store listing** (it uploads the notes only when the `APP_REVIEW_*`
   secrets are set; without them it logs a warning and leaves the Notes as
   they are, so paste `notes.txt` by hand). Then in App Store Connect →
   App Review Information:
   - **Recording:** the notes start with its YouTube link (the 2026-11-19
     recording: iPhone 13, iOS 27). Keep that video online (unlisted or
     public) until the app is approved. For a new recording, update the
     link, phone and iOS version in `notes.txt` (the iOS version must be the
     latest release), and also attach the file here. Never put the video
     in the repo.
   - **Notes:** add the `DEMO GYM CODE:` and `DEMO COACH CODE:` lines (Demo
     gym for App Review, step 3) at the end.
   A later Store listing run overwrites the Notes, so add the code again
   after it.
3. No tester screen may show in the store build (Guideline 2.2). The pose
   check (Settings → *Pose check (testing)*) is already hidden in prod builds
   by code (`moveCheckAllowed` checks the flavor), whatever
   `move_games_debug` says. The flag's prod condition is at 0 % anyway
   (2026-11-18), so neither safeguard depends on the other.

#### Account deletion (store requirement)
`delete-account` is the server half of Profile → Delete account (app step).
It hard-deletes the auth user (`auth.admin.deleteUser(id, false)`,
`@supabase/auth-js` 2.118.0 docs, read 2026-11-02) and everything of that
person cascades. A sole owner of a gym with members gets `409 last_owner` and
must hand over or empty the gym first. After the deploy, smoke test with a
throwaway anonymous user: `POST` without a token → `401`.

## Store listing
Texts and images in `store/`, uploaded by Actions → **Store listing**
(fastlane supply/deliver) — see `store/README.md`.
- **iOS:** the job writes a `Deliverfile` before `fastlane deliver`.
  Without one (and without a `./metadata` folder) deliver asks "Do you want
  to setup deliver?" and crashes in CI. It also passes
  `--ignore_language_directory_validation`, because `store/ios/` holds the
  `screenshots/` folder next to the locale folders.
  `store/ios/review_information/notes.txt` (App Review notes) must be
  filled: deliver reads the version's App Review Information while
  uploading and crashes with "No data" when the version has none; with the
  notes it creates it. Once a version has App Review Information, Apple
  refuses an update without the contact (name, email, phone), so the
  `Deliverfile` sends it from the `APP_REVIEW_*` secrets (read from the
  environment, never written to disk). Without those secrets the notes are
  skipped with a warning and the contact stays as set in App Store Connect.
- **Android:** the edit is saved with `--changes_not_sent_for_review true`
  (changes wait in Play Console → **Publishing overview** → **Send changes
  for review**), so the service account needs no production permission.
  The Play images (feature graphic, icon, tablet screenshots) are uploaded
  when `featureGraphic.png` exists.
- **What's new:** `store/ios/<locale>/release_notes.txt` and
  `store/android/<locale>/changelogs/default.txt` are uploaded too; on Play
  they go on the latest release of `PLAY_TRACK` (default `internal`). A
  track can hold several releases ("More than one release found"), so the
  job first reads the newest version code there
  (`google_play_track_version_codes`) and passes it to supply; it fails with
  a clear error when the track is empty. Run Store listing after the release
  build is on Play. On the App Store, What's new is skipped for the app's
  first version (Apple has no field for it on 1.0).
- **Play service account permissions** (Play Console → Users and
  permissions → the service account → App permissions, for the app and the
  `.stg` app), found with Azm's Store listing on 2026-11-15:
  - Release apps to testing tracks; Manage testing tracks and edit tester
    lists (the release and staging uploads).
  - **Manage store presence** (texts, images).
  - **Edit and delete draft apps**: needed while the app is still a draft
    (never published to production); without it the listing commit fails
    with "The caller does not have permission". It can't publish anything.
    After the first production release, check whether Store presence alone
    is enough and drop it.
  - Not needed: Admin, Release to production, financial data.
- **"Changes cannot be sent for review automatically"** (Play, seen on
  2026-12-08 while a review was pending): while Play reviews, or has rejected,
  an earlier change, it won't send a new edit for review itself. Release and
  Staging then upload again with `changesNotSentForReview: true` (Google's
  `edits.commit` parameter; r0adkll/upload-google-play v1.1.5 input, both read
  2026-12-08). The release then waits in Play Console → **Publishing
  overview**: press **Send changes for review**. The run shows a warning when
  this happened.

## Store requirements (check each year)
| Store | Requirement | Where it's handled |
|---|---|---|
| App Store | Built with **Xcode 26+** / iOS 26 SDK (since 28 Apr 2026) | iOS jobs pick the newest Xcode on the runner, or fail with a clear message |
| Google Play | New apps and updates target **Android 16 (API 36)** (since 31 Aug 2026) | `targetSdk = flutter.targetSdkVersion` (36 in Flutter 3.47) |
| App Store | **Privacy manifest** for the app and every SDK that collects data or uses a required-reason API | `ios/Runner/PrivacyInfo.xcprivacy` (in Runner's Resources; generated from the app's options — update it with App Store Connect → App Privacy when the app collects something new); SDKs ship their own. Check the merged report: Xcode → Archive → Generate Privacy Report |

Both stores raise these every year (Apple in spring, Google in August).
When a deadline is announced, update this table and the workflows in the
kit, then `scripts/kit_sync.sh` in each app.

## Kit sync
`.github/workflows/kit-sync.yml` runs every Monday (or Actions → Kit sync →
Run workflow) and compares this app with the latest flutter-project-kit
using `scripts/kit_sync.sh` (3-way merge, your changes are kept).

- **With `KIT_SYNC_TOKEN`**: it opens a `chore/kit-sync-…` PR with the
  kit's changes; if some files conflict it is a draft with `<<<<<<<`
  markers to resolve. A newer sync closes an older unmerged one. A kit
  version you closed on purpose is not re-opened.
- **Without it**: it opens (and keeps updating) a "Kit update available"
  issue, and you run `scripts/kit_sync.sh` by hand.

Why a token: GitHub's built-in token cannot change files in
`.github/workflows`, and PRs it opens do not start CI. Create a fine-grained
token for this repo only (Contents, Pull requests, Workflows: read & write),
put it in `KIT_SYNC_TOKEN` in `~/.app-secrets/shared.env` (or
`apps/<repo>/app.env`) and run `tool/setup_secrets.sh`, or
`gh secret set KIT_SYNC_TOKEN`. Also allow Actions to open PRs: repo
Settings → Actions → General → "Allow GitHub Actions to create and approve
pull requests".

Always review the PR: kit changes can add packages or change workflows.

## Crash symbols (Sentry)
Release builds are obfuscated; `scripts/upload_symbols.sh` sends the symbols
to Sentry after the store upload so stack traces stay readable. It never
fails the release: if Sentry rejects the upload, the run shows a **Sentry
symbols** warning with Sentry's error, and the tag and GitHub release still
happen. Commit linking is off (`commits: false` under `sentry:` in
`pubspec.yaml`); turn it on only after connecting the Sentry GitHub
integration.

- **Release name.** The app reports `<package or bundle id>@<version>+<build>`
  (sentry_flutter's `LoadReleaseIntegration`), e.g. `com.mohager.azm@0.16.0+33`.
  The upload uses the same name: `release.yml` passes `SENTRY_APP_ID` with
  `VERSION` and `BUILD`, and the script sets `SENTRY_RELEASE` / `SENTRY_DIST`.
  Before 2026-11-03 the plugin fell back to the pubspec (`gym_tracker@0.1.0+1`),
  a release that never received an event (Sentry's Releases page and release
  health). Debug files are found by their debug id, so symbolication itself was
  likely not affected.
- **Readable issue titles.** Obfuscated builds also write
  `build/app/obfuscation.map.json` (`--extra-gen-snapshot-options=--save-obfuscation-map`).
  The plugin uploads it (`dart_symbol_map_path`, plugin ≥ 3.2.0), so exception
  class names in issue titles are readable. The map is **not** kept in the
  `symbols-*` artifact: it undoes the obfuscation.
- Docs read 2026-11-03: Sentry "Dart Plugin" (Flutter debug symbols) and
  "Releases & Health"; Flutter "Obfuscate Dart code"; the plugin's source
  (3.4.0) and sentry_flutter 10.2.0 (`load_release_integration.dart`).

## iOS signing hangs
Release run 33 (2026-11-03) found the profiles and then waited on App Store
Connect with no output until the 60-minute job timeout; the run before took
6 seconds with the same code. `scripts/fetch_signing_files.sh` now stops an
attempt after `SIGNING_TIMEOUT_SECONDS` (180) and the whole process group with
it, retries up to `SIGNING_TRIES` (3), and the step has `timeout-minutes: 12`.
It also passes `--strict-match-identifier`: without it `com.mohager.azm` also
matched `com.mohager.azm.stg` and fetched the staging profile too
(codemagic-cli-tools 0.70.2, latest on PyPI 2026-10-29, `fetch-signing-files`
docs read 2026-11-03). If all attempts fail, re-run the job; check App Store
Connect's status page and the API key's role.

## Pinned tools
Actions are pinned to commits and kept current by Dependabot. These tools
are pinned by hand — bump them here and in the kit together:

| Tool | Where | Version |
|---|---|---|
| Codemagic CLI (`codemagic-cli-tools`) | iOS release/staging jobs | 0.70.2 |
| fastlane | Store listing | 2.241.2 |
| zizmor | CI `security` job | 1.31.1 |
| gitleaks | CI `security` job | v8.30.1 |
| OSV-Scanner | CI `security` job | v2.7.0 |
| Supabase CLI | Supabase workflows | 2.120.0 |
| Deno (`denoland/deno` image) | CI Edge Function tests | 2.9.6 |
| `@supabase/server`, `@std/assert` | `supabase/functions/redeem_invite/deno.json` + `deno.lock` | 1.9.2, 1.0.19 |
| Python packages for `scripts/make_invites` | `scripts/make_invites/requirements.txt` (hashes) | qrcode 8.2, pillow 13.0.0, reportlab 5.0.1, zxing-cpp 3.1.1, charset-normalizer 3.5.2 |
| EGM plugin (`google/elephant-goldfish-model`) | `.claude/settings.json` (`ref`), design reviews | v0.1.1 |
| `camera`, `google_mlkit_pose_detection` (native code, ML Kit models) | `pubspec.yaml` (exact), Move games; bump by hand, re-check app size, the merged Android manifest and OSV for the Android libraries (`docs/security.md` → Move games) | 0.12.2, 1.0.2 |
| `flutter_tts` (native speech on Android and iOS) | `pubspec.yaml` (exact), Move games' spoken count; bump by hand, then check on a phone that a count is spoken in Arabic and English, music keeps playing, and the manifest still only queries `TTS_SERVICE` | 4.2.5 |
| ML Kit iOS model bundles (`ios/Runner/MLKit/`, Google's `MLKitPoseDetection` 1.0.0-beta16 files) | `scripts/ios_mlkit_bundles.sh` (pinned SHA-256); bump with `google_mlkit_pose_detection` when its `google-mlkit-swiftpm` version changes: update `VERSION`, the archive paths (podspecs on cdn.cocoapods.org) and the pins in the script and `platform_config_test.dart`, then `--fetch` | 1.0.0-beta16 |
| `flame`, `flame_audio` (brings `audioplayers` and its native code) | `pubspec.yaml` (exact), the Move games' Stack game and its sounds; bump by hand, then run the Move tests (the engine must still pause itself when idle) and check that the sounds still mix with music (`FlameMoveSounds.context`) | 1.38.2, 2.12.2 |

## One-time setup
- Create the app in Play Console and App Store Connect (bundle id
  `com.mohager.azm`).
- Google Play only accepts API uploads after the **first AAB is uploaded
  manually**. Build it once: `flutter build appbundle --flavor prod --dart-define-from-file=env/prod.json`.
- Roll that first release out by hand (Test and release → Internal testing →
  Roll out). From then on every release reaches internal testers on its own,
  like TestFlight: no draft, nothing to click. If Play still treats the app
  as a draft, `release.yml` uploads that build as a draft and says so in the
  run summary; rolling it out once ends that.
- **Foreground service declaration (Play Console, Android "Rest over"):**
  Play Console → the app → Policy and programs → **App content** →
  **Foreground service permissions** → declare type **Special use**
  (`FOREGROUND_SERVICE_SPECIAL_USE`). Description: "Workout rest timer that
  rings when the rest between sets ends while the phone is locked." Add a
  short screen recording (start a rest, lock the phone, the countdown on the
  lock screen, "Rest over" rings). Texts are in
  `store/play_app_content.json` (`foreground_service`, copy from
  `store/tools/app_content.html`). Do this before the release with
  `RestTimerService` goes to review (docs/designs/rest_timer_service.md §6).
  If Play rejects `specialUse`, plan B is the `health` type (design §3).
- **Export compliance (iOS):** `ios/Runner/Info.plist` sets
  `ITSAppUsesNonExemptEncryption` to `NO`, so App Store Connect no longer
  asks "App Encryption Documentation" for each build (staging and prod share
  the plist). The app only uses HTTPS/TLS, which Apple treats as exempt
  ("Complying with Encryption Export Regulations", checked 2026-11-01). If
  the app ever adds its own encryption (e.g. end-to-end encrypted data), set
  it to `YES` and follow Apple's documentation steps. Apple notes that exempt
  encryption may still need the yearly U.S. self-classification report.
  `test/security/platform_config_test.dart` keeps the key in place.
- **Time Sensitive Notifications (iOS, "Rest over"):** Apple Developer →
  Certificates, Identifiers & Profiles → Identifiers → `com.mohager.azm`
  and `com.mohager.azm.stg` → tick **Time Sensitive Notifications** → Save.
  `ios/Runner/Runner.entitlements` asks for it; without the capability,
  signing fails with "profile doesn't include the
  com.apple.developer.usernotifications.time-sensitive entitlement".
  Changing a capability makes the App ID's profiles invalid (Apple, "Enable
  app capabilities", checked 2026-12-06); `fetch_signing_files.sh`
  (`--create`) makes new ones on the next build. If a build still picks an
  old profile, delete it under Profiles and run the build again.
- Secrets: see the section for your CI below.

### GitHub Actions secrets
On your Mac, inside the clone: `tool/setup_secrets.sh` (`--dry-run` first to
preview). Shared values come from `~/.app-secrets/shared.env`; this app's
Android upload keystore is generated once into
`~/.app-secrets/apps/gym_tracker/` with a random password and the
alias `<repo>-upload` (not a common word: GitHub stars out a secret's text
in every log) — **back that folder up**, Play needs the same key for every
update. Each upload to GitHub is tried up to 4 times, so a network blip
doesn't stop the run halfway; re-running the script is always safe.

| Secret | Content |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | this app's upload keystore, base64 |
| `ANDROID_KEY_ALIAS`, `ANDROID_STORE_PASSWORD`, `ANDROID_KEY_PASSWORD` | keystore credentials |
| `PLAY_SERVICE_ACCOUNT_JSON` | Google Play service-account JSON |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` | App Store Connect API key |
| `IOS_CERTIFICATE_P12_BASE64`, `IOS_CERTIFICATE_PASSWORD` | your Apple Distribution certificate (.p12) |
| `APPLE_TEAM_ID` | Team ID |
| `ENV_PROD_JSON` | contents of `env/prod.json` (re-upload after changing a key; the release run warns about empty keys — `scripts/check_env.sh`) |
| `KIT_SYNC_TOKEN` | optional, see "Kit sync" below |
| `VAPID_PRIVATE_KEY` | Owner alerts on the phone (Web Push, W7): the private half of a P-256 key pair, one-line JWK. Make it with `node dashboard/tools/vapid-keys/gen.mjs <file outside the repo>` (prints only the public key), then `gh secret set VAPID_PRIVATE_KEY < <file>` and delete the file. **Supabase deploy** sets it as the `desk_api` function secret (masked, `umask 077` file, deleted). Without it alerts are simply not pushed |
| `DESK_ADMIN_TOKEN` | Azm Desk snapshot retention: `openssl rand -hex 32 \| gh secret set DESK_ADMIN_TOKEN`, then re-run **Supabase deploy**, which sets it as the `desk_api` function secret (a file under `umask 077`, masked, deleted); the daily **Desk snapshot retention** workflow sends it. Without it both only warn |
| `OWNER_MAIL_KEY`, `OWNER_MAIL_FROM` | Owner console alert emails (docs/features/owner_console.md): a Brevo API key and a sender address verified in Brevo. **Supabase deploy** sets them as `owner_api` function secrets (masked, `umask 077` file, deleted), with the switch `OWNER_API_ENABLED` from the repository variable of the same name (`true` turns the console on; anything else turns it off). **Owner console mail** (`owner-mail.yml`, hourly) sends the daily email with `DESK_ADMIN_TOKEN`. Without the two secrets no email is sent and the deploy only warns. While the variable is `true`, that workflow **fails** when the console can't send alerts (missing secret, 404, mail not set up, unsent email) |
| `GEMINI_API_KEY` | In-app guide (docs/features/in_app_guide.md): a Google AI Studio key in a project with **no billing linked** (free tier). `gh secret set GEMINI_API_KEY`, then re-run **Supabase deploy**, which sets it as the `guide` function secret (a file under `umask 077`, masked, deleted). Optional non-secret function env `GUIDE_MODEL` (a `gemini-…` id) overrides the default model. Rotate: new key in AI Studio, `gh secret set`, re-run deploy, delete the old key. Without it the function answers `not_configured` and the deploy only warns |
| `APP_REVIEW_FIRST_NAME`, `APP_REVIEW_LAST_NAME`, `APP_REVIEW_EMAIL`, `APP_REVIEW_PHONE` | App Review contact for Store listing (phone as `+<country> …`); without them the review notes aren't uploaded |
| `CLAUDE_CODE_OAUTH_TOKEN` | Social posts: Claude writes them on your Pro/Max plan (`claude setup-token`, valid a year); without it, templates write them |
| `FB_PAGE_ID`, `FB_PAGE_TOKEN` | Social posts: Facebook Page (long-lived Page token; for Instagram it also needs `instagram_basic` and `instagram_content_publish`) |
| `IG_USER_ID` | Social posts: Instagram professional account linked to the Page (Reels) |
| `LINKEDIN_TOKEN`, `LINKEDIN_AUTHOR_URN`, `LINKEDIN_ORG_URN` | Social posts: LinkedIn as you and/or the company page |
| `LINKEDIN_CLIENT_ID`, `LINKEDIN_CLIENT_SECRET`, `LINKEDIN_REFRESH_TOKEN` | Social posts: LinkedIn token expiry check and automatic refresh (optional) |
| `YT_CLIENT_ID`, `YT_CLIENT_SECRET`, `YT_REFRESH_TOKEN` | Social posts: YouTube upload |
| `TIKTOK_CLIENT_KEY`, `TIKTOK_CLIENT_SECRET`, `TIKTOK_REFRESH_TOKEN` | Social posts: TikTok inbox draft (the workflow keeps the refresh token current) |
| `SOCIAL_SECRETS_TOKEN` | Social posts: fine-grained GitHub token (app repos, *Secrets: read and write*) that saves TikTok's rotated refresh token |

A store whose secrets are missing is skipped (with a warning), not failed.
iOS signing imports your .p12 and lets App Store Connect create/refresh the
provisioning profile with the API key — no new certificate is created.

Repository variables: `PLAY_TRACK` (default `internal`), `PLAY_RELEASE_STATUS`
(default `completed`; `draft` is ignored on testing tracks and only holds
back the `production` track), optional
`ENABLE_ANDROID=false` / `ENABLE_IOS=false`, `BUILD_NUMBER_OFFSET`.
Staging (Play): `PLAY_STAGING_TRACK` (default `internal`),
`PLAY_STAGING_RELEASE_STATUS` (default `completed`), `ENABLE_PLAY_STAGING=false`
to skip it.

### Codemagic
Fully automated through the Codemagic API — nothing to click in the UI:
1. Once: connect GitHub to your **personal** Codemagic account and put
   `CODEMAGIC_API_TOKEN` (Settings → Integrations → Codemagic API) in
   `~/.app-secrets/shared.env`. Leave `CODEMAGIC_TEAM_ID` empty: the free
   plan (500 macOS M2 minutes/month) only covers personal accounts.
   Budget: a release (Android + iOS) is roughly 20–35 minutes, a PR check
   5–10, so about 10–15 releases a month fit in the free minutes.
2. Per app: `tool/setup_secrets.sh` adds the repo to Codemagic (if needed) and
   writes the same secrets as above as **secure variables** in the group
   `gym_tracker_secrets`. Re-running replaces the values.
3. `codemagic.yaml` signs Android from `ANDROID_KEYSTORE_BASE64` and iOS from
   your `.p12` + App Store Connect key (same commands as GitHub Actions),
   uploads to Play (`submit_as_draft: false`: testers get it at once) and to
   App Store Connect, and tags the release with `RELEASE_TOKEN`.

## Website (Cloudflare Pages)
**Azm Desk download** (`website/desk.html`, https://azmm.pages.dev/desk, linked
from "For gyms & coaches" and the footer): `assets/desk-release.js` reads
GitHub's public release list in the visitor's browser (no key; 60 requests an
hour per address) and points the button at the newest `desk-v*` installer. If
that fails, the button opens the release list. Nothing to do per release.
**When you block a Desk release** (Desk control), also add its version to
`SKIP` in `assets/desk-release.js`: GitHub's list doesn't know about blocks.
The page's own rule in `_headers` allows `https://api.github.com`; every other
page keeps `connect-src 'none'`. Tests: `test/website/desk_release.test.js`,
`test/security/dashboard_test.dart`. Docs read 2026-12-29: Cloudflare Pages
custom headers (detach with `!`), checked with `wrangler pages dev`.

`website/` is deployed by Cloudflare Pages' own Git integration (project
`azmm`, production branch `main`, build output directory `website/`, no
build command): https://azmm.pages.dev. There is no GitHub workflow and no
API token in this repo. Every PR gets a preview URL from Cloudflare.
`website/_headers` sets the JSON content type for the `.well-known` files.
Pages redirects `/privacy.html` to `/privacy` (308), so store listings use
the clean URLs (`/privacy`, `/terms`, `/delete-account`).

### Landing page (`website/index.html`)
Dark, bilingual (EN/AR, the `data-lang` switch in `assets/i18n.js`), styled by
`assets/home.css`; `assets/home.js` only adds the reveal-on-scroll class (the
page is fully readable without JS and without motion). Sections: hero (store
buttons + phone), features (8 cards), how it works (3 steps), screenshots
strip, "For gyms & coaches" (contact link = the footer email), private by
design, final CTA. The copy comes from the store texts in `store/ios/` and
`store/android/`: describe only what those texts describe (what is live in
prod). The screenshots are the store ones (`store/ios/screenshots/<locale>/
N_iphone69.png`) resized to 600 px wide WebP (each under 120 KB) in
`website/assets/shots/` (`en-N.webp`, `ar-N.webp`, `og.jpg` for social
previews); redo them when the store screenshots change. The store links must
stay real: App Store `https://apps.apple.com/app/id6829371666`, Google Play
`...id=com.mohager.azm` (also in `join.html` and the iOS row of
`public.app_versions`, migration 0027); `test/security/store_pages_test.dart`
fails on any `YOUR_APP_ID`. No inline script or style (the CSP forbids it).

## Captain dashboard (Cloudflare Pages)
`dashboard/` (a Vite + Preact web app, [feature doc](features/dashboard.md))
is deployed by Cloudflare Pages' own Git integration, like the website:
project `azmm-dash` (https://azmm-dash.pages.dev), production branch `main`,
build command `npm run build`, output directory `dist`, **root directory
`dashboard`**, Build watch paths include `dashboard/*`. Environment variables
for Production and Preview (publishable values only): `VITE_SUPABASE_URL`,
`VITE_SUPABASE_PUBLISHABLE_KEY`; the build fails if they are missing or the
key looks secret. Node comes from `dashboard/.node-version` (22). No GitHub
workflow, no Cloudflare API token, **no GitHub secret**. Supabase side: the
Magic Link email template must contain `{{ .Token }}` (not
`{{ .ConfirmationURL }}`), Email OTP expiry 3600 and length 6, and custom SMTP
before real use (built-in: 2 emails per hour). Click-by-click steps (read from
the docs on 2026-11-04) and the first-owner SQL runbook are in the feature doc.
Commits that change only `dashboard/` do not make a store release
(`scripts/next_version.sh`).
**D1 (members and invite codes) needs nothing new from you:** no new
environment variable, secret, migration or Cloudflare setting (it uses
migrations 0005, 0006 and 0008 that are already applied). The one step that is
yours: trainees can only join with the cards once the app's PostHog flag
`gym_join` is on, so turn it on when D1 is live, staging first, after the
checklist in [Gym accounts in the app](#gym-accounts-in-the-app-gym_join-flag)
(see also [features/gym_join.md](features/gym_join.md)). Until then the cards
open the join page, but the app does not show the join screens.
**Turnstile:** when CAPTCHA protection is on in Supabase it covers the
dashboard's sign-in too. Before turning it on, add `azmm-dash.pages.dev` to the
Turnstile widget's Domains and set `VITE_TURNSTILE_SITE_KEY` (site key,
publishable) in the Pages project, then redeploy (feature doc → Deploy → C).

### Web Push (owner alerts, W7)
Docs checked 2026-12-15 (RFC 8291, RFC 8292, Apple, MDN). Your steps, once:
1. `node dashboard/tools/vapid-keys/gen.mjs ~/vapid.jwk` (the path must be outside any git repo). It prints the public key only.
2. `gh secret set VAPID_PRIVATE_KEY < ~/vapid.jwk`, then delete the file.
3. Repo variable `VAPID_PUBLIC_KEY` = the printed public key (not secret). Optional repo variable `VAPID_SUBJECT` (default `https://azmm.pages.dev`).
4. Cloudflare Pages project `azmm-dash`, Production and Preview: add `VITE_VAPID_PUBLIC_KEY` with the same public key, then redeploy.
5. Re-run **Supabase deploy** (applies migration 0043, sets the function secret).
The **Storage sweeps** workflow (`body-photos-sweep.yml`, every day 03:47 UTC) calls `desk_api/admin_body_photo_sweep` with `DESK_ADMIN_TOKEN` and removes the photo files of people who no longer exist, and files older than a day with no live photo row (docs/security.md → Body progress). Without the key it only warns; a failed call opens or updates the issue "Body photo sweep failed".

The **Desk push alerts** workflow (`desk-push.yml`, every 10 minutes) calls `desk_api/admin_push` with `DESK_ADMIN_TOKEN`; the function also drains right after a desk sync. Without the key it does nothing. Do not rotate the key casually: every phone must turn alerts on again.

### Gym news push (W8b): owner steps (one time)
Docs checked 2026-12-15 (FCM HTTP v1, Firebase Android setup, `firebase_messaging` 17.2.0); iOS checked 2026-12-17 (`firebase_messaging` 17.2.0 iOS source, FCM v1 discovery doc revision 20261211).
1. Create a Firebase project (no Analytics needed). Add an Android app `com.mohager.azm` and a second one for staging, `com.mohager.azm.stg` (flavors: `android/app/flavorizr.gradle.kts`). Do not download or commit `google-services.json`.
2. From the project settings copy the four values (project ID, sender ID, Android API key, the app ID of each Android app) into `ENV_PROD_JSON` and `ENV_STAGING_JSON` as `FIREBASE_PROJECT_ID`, `FIREBASE_MESSAGING_SENDER_ID`, `FIREBASE_ANDROID_API_KEY`, `FIREBASE_ANDROID_APP_ID`. `scripts/check_env.sh` warns if one is empty.
3. Google Cloud -> Credentials: restrict the Android API key (see docs/security.md).
4. Create a service account with the "Firebase Cloud Messaging API Admin" role, make a JSON key, and on your computer run `supabase secrets set FCM_SERVICE_ACCOUNT="$(cat key.json)"` (never in a workflow), then delete the file.
5. Re-run **Supabase deploy** (migration 0045 and the `notify_members` function).
6. Turn on the `gym_push` flag in PostHog (staging first). Without it, or without the four values, the app shows no offer.
iPhone (W8c), all done: Push Notifications capability on both App IDs, an APNs auth key uploaded in Firebase for both iOS apps, and `FIREBASE_IOS_API_KEY` / `FIREBASE_IOS_APP_ID` in `ENV_PROD_JSON` and `ENV_STAGING_JSON`. Provisioning profiles are re-created by `fetch_signing_files.sh --create`, so they pick up the capability.
Check: turn notifications on in a staging build, send an announcement from the dashboard, the phone shows it.

### Desk follow-up (N2a) deploy order
Server first: migration `0040_desk_reminders.sql` (and the `desk_api` / `_shared/desk/rules.ts` change that accepts `reminders`), then the desk release. A desk that sends `reminders` ops before the server knows the table gets them refused. Ship check on the pilot PC: press WhatsApp on a member with a mobile; the default browser opens `wa.me` with the text and hands over to WhatsApp; try a message near 1,800 encoded characters (if it does not open, lower the cap in `whatsapp.ts` and `whatsapp.rs` together).

## Owner console (Cloudflare Pages)
`console/` ([feature doc](features/owner_console.md)) is deployed by Cloudflare Pages' Git integration: project `azm-owner`
(https://azm-owner.pages.dev), production branch `main`, build command `npm run build`, output `dist`, root directory
`console`, watch path `console/*`, preview deployments **None**. One variable, public: `VITE_SUPABASE_URL`. No GitHub secret.
The one-time setup is in the feature doc. **Never rename or delete the project.** Commits that change only `console/` and/or
`dashboard/` do not make a store release (`scripts/next_version.sh`).

## Desk releases
Azm Desk ([features/desk.md](features/desk.md)) has two pipelines. Spec:
[designs/desk_releases.md](designs/desk_releases.md) (R1 = signed releases;
the feed and the in-app updater are R2).

**Visual review before a desk release:** in `dashboard/`, run `npm run desk:shots`.
It runs the desk accessibility e2e (`e2e/desk-a11y.spec.ts`) and also saves every
desk screen, in Arabic and English, light and dark, to
`dashboard/desk-shots/<lang>-<theme>/NNN-<screen>.png` (git-ignored). Look at
every picture: numbers on the right in Arabic, nothing cut off, empty states,
dark mode. A new screen or state added to that spec is photographed too.

**Pull requests** (`.github/workflows/desk.yml`, job **Desk (Windows)**): tests,
build, smoke test and an UNSIGNED installer with placeholder Supabase values as
the CI artifact `azm-desk-nsis-unsigned` (14 days). Not a release.

**Releases** (`.github/workflows/desk-release.yml`, **Desk release**): every
push to `main` that changes the desk, or Actions → **Desk release** → Run
workflow (`bump`: auto, patch, minor, major).
- **Version line** `desk-vX.Y.Z`, separate from the app's `vX.Y.Z`
  (`scripts/next_desk_version.sh`, tests in `test/scripts/`). Only commits that
  touch `dashboard/**` (not `e2e/`, `test/`, `*.md`) or
  `supabase/functions/_shared/desk/**` (not `*.test.ts`) count. `feat` = minor,
  `fix` and anything else = patch, `!` / `BREAKING CHANGE` = major,
  `chore(deps)` = patch (dependencies ship in the binary), other
  `docs/chore/ci/test/style` = no release. The first release is the version in
  `dashboard/src-tauri/tauri.conf.json` (0.1.0); a higher version set there by
  hand wins. Go live (1.0.0): run the workflow with `bump: major`.
- **Dry run on pull requests** that touch the workflow, the release scripts,
  `dashboard/src-tauri/**` or `dashboard/tools/desk-signer/**`: the same
  `version` (as a patch bump, never tagged) and `build` with CI placeholder
  config and every gate (installer smoke, upgrade and downgrade when a previous
  release exists), so the Windows steps are proven before a merge. `sign` and
  `publish` run only for a push to `main`; no secret or environment is used.
- **Jobs**: `version` (no secrets) → `build` (Windows, no secrets: real
  publishable config from the repository variables, `cargo test`, build,
  `--smoke`, CSP check, `--release-info`, no-shrink and migration lint
  (`dashboard/scripts/check_migrations.mjs`), silent install + smoke +
  uninstall, and from the second release upgrade-then-downgrade with the
  previous installer after `gh release verify-asset`) → `sign` (environment
  `desk-release`: the only place the updater key exists; installs only the
  Tauri CLI from `dashboard/tools/desk-signer/` with `npm ci --ignore-scripts`,
  signs with `--app-version`, then `scripts/desk_verify_sig.mjs` checks the
  signature against the committed public key without any secret) → `publish`
  (`contents: write`: waits for the Supabase deploy if the release touched
  `supabase/`, then creates a draft, uploads, publishes: immutable).
- **Result**: GitHub Release `desk-vX.Y.Z`, a **prerelease** with
  `--latest=false` ("Latest" stays the app's release), assets
  `azm-desk_X.Y.Z_x64-setup.exe`, `.sig`, `desk-release.json`,
  `SHA256SUMS.txt`. Check one with
  `gh release verify-asset desk-vX.Y.Z azm-desk_X.Y.Z_x64-setup.exe`. In R1 a
  gym PC is updated by hand from the release page (the installer is unsigned
  for Windows: SmartScreen warns; Smart App Control must be off).
- **Until the owner steps below are done the workflow stays green.** The
  `version` job says what is missing (a `::notice::` and the run summary),
  `build` still builds with CI placeholders and runs every gate, and `sign` /
  `publish` do not run (or, if only the key secrets are missing, `sign` says
  so and `publish` is skipped). Nothing is signed or published.
- Pinned: `ubuntu-24.04`, `windows-2025`, actions by commit SHA, no caches.
- Dependabot: desk npm and cargo updates wait 7 days (`cooldown`); updates of
  `tauri*`, `@tauri-apps/*`, `reqwest`, `rustls*`, `minisign*` never
  auto-merge (`dependabot-automerge.yml`). Keep
  `dashboard/tools/desk-signer/` on the same `@tauri-apps/cli` version as
  `dashboard/package.json` (`test/security/desk_release_test.dart`).
- **Migrations** must stay usable by the previous desk binary (new tables,
  nullable or constant-default columns, non-unique indexes). Anything else
  needs `MIN_BINARY` (`src-tauri/src/migrations.rs`) raised, or a reviewed
  `-- migration-lint: allow <rule> <reason>` comment (spec 6.9). Shipped
  migrations are never edited.

### Desk updates (R2): control, rollback, acceptance
Each desk asks the update feed 2 minutes after start and then hourly
(`desk_api` route `update`). The release workflow registers every release in
`desk_releases` (its `publish` job, with the service key as secret
`SUPABASE_SECRET_KEY` and the variable `DESK_SUPABASE_URL`; missing is a
notice, not a failure: the release then has to be registered with the control
workflow's `register` path or by hand).
- **Environment** `desk-control` (main only, like step 4 below; add yourself as
  a required reviewer) holds the secret `SUPABASE_SECRET_KEY`. The workflow
  **Desk control** (Actions, manual; for a block, also update `SKIP` in
  `website/assets/desk-release.js`) runs `scripts/desk_control.sh`:
  - `pause` / `resume`: no desk is offered anything while paused ("Updates are
    paused by Azm" in Settings).
  - `block` (version, reason, optional `rollback_to` lower than it): the release
    is never offered; desks already on it are sent to `rollback_to` if set (a
    desk never goes below its own database's `min_binary` or `MIN_ROLLBACK`),
    else they stay until a fix-forward release.
  - `unblock` (version).
- **Rollback runbook**: 1) `pause` at once if the release is dangerous; 2)
  `block` it with `rollback_to` = the last good version; 3) `resume`; 4) watch
  `select app_version, count(*) from gym_desks group by 1`; 5) ship the fix as a
  new release and `unblock` nothing: blocked stays blocked.
- **Raising `MIN_BINARY`** (a migration the previous binary cannot use): the
  migration lint accepts it with a warning. Before merging, run the printed
  query; it must answer 0 (every active desk already runs a build with the
  downgrade checks). Put that in the PR description.
- **Acceptance on a real PC** (once, with the first real key; never skipped):
  1) install release N-1 on a Windows PC and pair it; 2) publish N, wait for
  the registration; 3) Settings → Updates → Check now; 4) the **Restart to
  update** chip appears; close the shift first, press it, confirm; 5) the desk
  restarts as N, the sales are there, Backup lists "Before update N"; 6) `block`
  N with `rollback_to` N-1 and check the desk offers the rollback; 7) `pause`
  and check the Settings text. SmartScreen/antivirus may warn on an unsigned
  (Authenticode) installer: tell the gym owner.

### Desk releases: owner steps (one time)
Do them in this order, in your clone on your Mac. The private key only goes
from its file into `gh secret set`. Do step 4 before the first run: GitHub
creates an environment with no rules the first time a workflow names it.
```bash
# 1. A folder only you can read.
mkdir -p ~/.app-secrets/apps/gym_tracker && chmod 700 ~/.app-secrets/apps/gym_tracker
umask 077

# 2. Make a long random password in your password manager, save it there as
#    "Azm Desk updater key", then save it to a file too (no newline):
printf '%s' 'PASTE-THE-PASSWORD-HERE' > ~/.app-secrets/apps/gym_tracker/azm-desk-updater.password

# 3. The key pair. Type the same password at both prompts.
#    --ignore-scripts: no package script runs on the Mac that holds your keys.
(cd dashboard && npm ci --ignore-scripts && \
  npm exec --no -- tauri signer generate -w ~/.app-secrets/apps/gym_tracker/azm-desk-updater.key)

# 4. The environment. desk-release: main only, ships by itself.
gh api -X PUT repos/3shmawi/gym_tracker/environments/desk-release --input - <<'EOF'
{"deployment_branch_policy":{"protected_branches":true,"custom_branch_policies":false}}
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

# 6b. Error reports (optional, recommended). In Sentry create a project for the
#     desk (platform: Browser JavaScript, name: azm-desk), copy its DSN
#     (publishable: it only lets a client send events) and set it as a
#     repository VARIABLE (Settings -> Secrets and variables -> Actions ->
#     Variables). Without it the desk builds without error reports.
gh variable set DESK_SENTRY_DSN --body "https://<public key>@oN.ingest.sentry.io/<project id>"

# 7. The PUBLIC key goes into tauri.conf.json (it is public), then open a PR.
git switch -c chore/desk-updater-pubkey
KEY="$(tr -d '\n' < ~/.app-secrets/apps/gym_tracker/azm-desk-updater.key.pub)" node -e "
  const fs = require('fs'); const f = 'dashboard/src-tauri/tauri.conf.json';
  fs.writeFileSync(f, fs.readFileSync(f, 'utf8').replace(/(\"pubkey\": \")[^\"]*(\")/, (_, a, b) => a + process.env.KEY + b));"
node scripts/desk_verify_sig.mjs --check-pubkey      # must print: ok
git commit -am "chore(desk): updater public key" && gh pr create --fill
```
- **Back up** `~/.app-secrets/apps/gym_tracker/` (with the Android keystore).
  Losing the updater key means a manual reinstall at every gym.
- `desk-control` (pause and block) comes with R2, not now.
- `SUPABASE_SECRET_KEY` already exists (Announce update); R1 does not use it.
- After step 7 merges, the next desk change makes `desk-v0.1.0`: watch the run
  (Actions → Desk release) and check the release page.
- The updater key leaked: pause nothing (R1 has no updater), but treat it as
  any key: [security.md → If a key leaks](security.md#if-a-key-leaks-log-chat-commit).

## Universal Links / App Links (manual store steps)
Host `azmm.pages.dev`, path `/join/*` (see `docs/deep_links.md`). Do once,
after the first Play upload and before relying on the links:
1. **Play app-signing SHA-256** — done for `com.mohager.azm` and
   `com.mohager.azm.stg` (public fingerprints in
   `website/.well-known/assetlinks.json`). Redo it if the app-signing key
   changes: Play Console → the app → Test and release → App integrity →
   App signing → "App signing key certificate" → SHA-256. Add the *upload*
   key fingerprint too if you want links to open sideloaded APK builds.
   After a merge, check `adb shell pm get-app-links com.mohager.azm` shows
   `verified`.
2. **Associated Domains capability** — Apple Developer → Certificates,
   Identifiers & Profiles → Identifiers → `com.mohager.azm` and
   `com.mohager.azm.stg` → tick **Associated Domains** → Save. Without it the
   entitlement in `Runner.entitlements` makes signing fail with "profile
   doesn't include the Associated Domains entitlement"; the CI profile is
   regenerated by the next build.
3. Apple caches the AASA file on its CDN; after a change allow some time, or
   test with `applinks:azmm.pages.dev?mode=developer` on a device in
   Developer Mode.
4. The site must keep serving both files with status 200 and no redirect
   (`curl -sI https://azmm.pages.dev/.well-known/apple-app-site-association`).

## Android signing locally (optional)
Create `android/key.properties` (git-ignored):
```
storeFile=/absolute/path/upload-keystore.jks
storePassword=…
keyAlias=<the ANDROID_KEY_ALIAS in ~/.app-secrets/apps/gym_tracker/app.env>
keyPassword=…
```
Without it, release builds fall back to debug signing.

### iOS build: `Unable to write file: build/app/obfuscation.map.json`
The release passes `--save-obfuscation-map=build/app/obfuscation.map.json`.
`build/app/` is made by the Android (Gradle) build only, so on the macOS
runner the folder is missing and the AOT snapshot fails (seen 2026-11-04,
release after #40; Android shipped, iOS didn't, no tag). `release.yml`
creates the folder before `flutter build ipa`.

## Backup flag (`training_backup`)
Backing up a member's training (docs/features/backup.md) ships dark: the PostHog
flag `training_backup` is **off**. Before turning it on, the Supabase settings
in "Before the flag goes on" of that page must be done (sign-up by email, the
`{{ .Token }}` templates, SMTP, CAPTCHA). Migration 0022 deploys on merge and
is safe before the app versions that use it.


## Gym logos flag (`gym_logos`)
Gym logos in the app (docs/designs/gym_logo.md) ship dark: the PostHog flag
**`gym_logos`** is off, and the tiles show letters.
- **Order.** Migration 0023 (`logo_updated_at`) must be deployed (**Supabase
  deploy** green) **before** the app PR merges: the app selects that column,
  and an older database refuses the select. Old app versions are not
  affected.
- **Turn on for staging.** PostHog → Feature flags → New, key `gym_logos`,
  condition `app = gym_tracker` **and** `environment = staging`, 100 %. Upload
  a logo in the staging dashboard, then bring the app back to the front: the
  tiles show it.
- **Then prod:** the same condition with `environment = prod`.

## Gym history restore flag (`gym_history_restore`)
After a recovery code, the member's workouts on the server come back onto
the phone (docs/designs/gym_history_restore.md).
- It is off by default.
- It needs the fix in 3shmawi/gym_tracker#113 (the restore asks by person),
  which ships with or before it.
- No backend change.
- **Turn on for staging:** PostHog → Feature flags → New, key
  `gym_history_restore`, condition `app = gym_tracker` **and**
  `environment = staging`, 100 %. Try it: log a workout in a gym, delete
  the app, install it again, use a recovery code from the dashboard, then
  check the toast and the history.
- **Then prod:** the same condition with `environment = prod`.

## Move games flags (`move_games`, `move_games_debug`)
Move games (docs/features/move_games.md) ship dark: every screen, the Today
card and the menu row are behind the PostHog flag **`move_games`** (off).
The pose check for testers is behind **`move_games_debug`**, and a prod build
never shows it whatever the flag says.

**Turn on for staging** (PostHog → Feature flags → New, for each of the two
keys): release condition `app = gym_tracker` **and** `environment = staging`,
100 %. Nothing in prod changes. Testers then see the Move card on Today and
*Pose check (testing)* in Settings → About.

**Before `move_games` goes on in prod** (in this order):
1. The website with the updated **privacy policy and terms** (2026-11-13:
   Move games, Google ML Kit, training safely) is live at
   `https://azmm.pages.dev/privacy.html`. It deploys with the merge; the app
   then asks every member to agree again (`ConsentStore.current`).
2. **Store forms** updated as in `store/privacy_forms.md` → "Move games and
   Google ML Kit": App Store Connect → App Privacy (add *Other Diagnostic
   Data*, add *Analytics* to *Performance Data*, ML Kit as a source of
   *Device ID*); Play Console → Data safety (no new type; check that
   *Diagnostics* and *Device or other IDs* are still declared). Submit them
   with the next release, before the flag.
3. **Speed measured** on the cheapest Android at hand and a mid-range one
   with the pose check (`docs/performance.md` → Move games → frames per
   second). Below 8 frames/s a phone gets the manual counter.
4. **Real recordings** (decision 9 of the spec) replayed by the tests.
5. **iOS:** the model is in the app (2026-11-13), but it has only been built
   in CI, never run on an iPhone. Check it with the pose check on a real
   iPhone (`docs/features/move_games.md` → Platforms) and measure the IPA
   growth (`docs/performance.md`); until then add the release condition
   `$os = Android` to the prod rollout.
6. Roll out in steps (for example 10 % → 50 % → 100 %) and watch
   `move_unsupported` (`too_slow`, `model_failed`) and Sentry.

Turning it off again hides everything at once; saved rounds stay in history
as ordinary workouts.
