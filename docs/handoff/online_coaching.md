# Handoff: online coaching (as of 2026-12-20, after C3a)

For the next person or Claude session picking up online coaching. Read
`CLAUDE.md` first, then this page, then the design
[`../designs/online_coaching.md`](../designs/online_coaching.md) (approved
2026-12-18, every recommended answer in §14 accepted) and the feature doc
[`../features/online_coaching.md`](../features/online_coaching.md) (what is
built, step by step).

## Where it stands

| Step | What | State |
|---|---|---|
| C1a | Server: coaching spaces, coach link, join requests, clients (migration 0054) | merged #259 |
| C1b | Coach web pages: clients, requests, link, this week | merged #260 |
| C1c | App: join by coach link, my coaches, coach card, leave, sharing (0056) | merged #262 |
| C1d | Push "Coach <name> accepted you" (0057) | merged #264 |
| C2a | Check-ins server (0058) | merged #266 |
| C2b | Check-ins on the coach's web | merged #267 |
| C2c | Check-in screen in the app | merged #268 |
| C2d | Coach reads the saved check-in days; coach's daily Web Push "check-ins waiting" (0059) | merged #273 |
| C2 photos | Photos in check-ins (app side) | waits for body progress photos (PR 4 of `docs/designs/body_progress.md`) |
| C3a | Messages server: threads, messages, reports, limits, purge, push claim (0060) | merged #274 |
| C3a2 | Daily GitHub issue when messages are reported (owner decision 2026-12-20) | next |
| C3b | Messages on the coach's web (thread, unread badges, mute, Web Push tap) | not started |
| C3c | Messages in the app (thread, offline queue, report, FCM tap) + privacy/terms/delete-account texts | not started |
| C4a | Fees recorded by the coach (no payment in the app) | not started (design §6.4) |

Everything is behind the feature flag `online_coaching`, **off**. Coaching
spaces exist only when the developer runs `admin_create_coach_space(email,
name)` with the secret key.

## Owner decisions still open
- **Message reports** reach the developer as a daily GitHub issue (decided
  2026-12-20; C3a2). The repo is public for now; if it goes private, check
  Actions minutes and branch protection first.
- **Legal review** of body photos and health data under Egyptian law
  151/2020 (design Q13): must happen before `online_coaching` is turned on.
- **When to turn the flag on** for pilot coaches.
- **Re-read Google Play's Payments policy** before C4 (only search results
  were reachable when the design was written; Apple's rules were read on
  2026-12-18).
- **Age 18+ (Q12):** the terms say 18+ for coaching. Check that the join
  screen asks it once, as Q12 says; add it if it doesn't.

## Next steps, in order
1. **Photos in check-ins** once body progress photos land: the app sends
   `photo_ids` (≤ 3, the client's own live photos) in `submit_checkin`; the
   server (0058) and the coach web (signed URLs, 60 s) already handle them.
2. **C3a2** (spec: [`online_coaching_specs/c3a2.md`](online_coaching_specs/c3a2.md): `content_reports_summary`, desk_api `admin_reports`, workflow `content-reports.yml` opening or commenting on the issue "New message reports to review" with numbers only, because the repo is public), then **C3b** web, **C3c** app, then **C4a fees**, per the design. Each is a "big
   feature" by `CLAUDE.md`: check the design section, write a build spec,
   build, test, ship.

## Known small issues (not bugs that block anything)
- C3a: a client who leaves and rejoins keeps the thread row, so an old
  `muted_at` and read times come back with them (old messages stay hidden:
  only `created_at >= joined_at` is shown).
- Check-in form: the "Skip" chip wraps onto its own line under 1–5.
- A client who leaves and rejoins keeps their old `checkin_weekday`.
- The reminder claim updates `memberships`, so each reminder also fires a
  harmless `members` real-time signal.
- Signed photo URLs have no per-hour cap (design §7.3 mentioned 300/hour).
- C2d alert: the "N more alerts" summary of `desk_api` still opens `/alerts`,
  which a coach space doesn't have; a coach gets at most one alert a day, so
  it can't happen today. Revisit when C3 adds `coach_message` alerts.
- C2d: the coach has no per-phone switch for the daily alert (only alerts
  on/off); add one if pilot coaches ask.

## How the work was done (keep doing it this way)
- **Master + builder** (`.claude/skills/master-builder/`): the main session
  writes an exact build spec, a cheaper model builds, the main session
  reviews the diff, re-runs the checks and ships. The specs used so far are
  in [`online_coaching_specs/`](online_coaching_specs/) (C1a … C3a) — copy their shape
  for the next step. (Paths in them like `/home/user/wt-…` and
  `/tmp/claude-0/…` were that session's machine; use your own.)
- **One step = one PR**, squash-merged when every check is green
  (`.claude/skills/ship/`). Migrations are numbered in order; check the
  newest number on `main` before adding one (two sessions collided once:
  body progress took 0055, coaching moved to 0056).
- Server changes: a migration + pgTAP tests (`supabase/tests/`), every new
  table with RLS and a `*_rls.test.sql`; security definer functions with
  `set search_path = ''`; error answers as words (`{ok:false, error}`).
- iOS integration tests only run in CI (no simulator in cloud sessions).
  New flows follow `integration_test/flows/coach_join_flow.dart`: start
  signed out, turn on the flags the screens need (`gymJoin` for the
  welcome screen), skip welcome, then `account.emit(emailSession)`;
  `ensureVisible` before tapping anything that may be below the fold.
  Lessons from #268: the tab bar covers the bottom of a list (a tap there
  lands on the bar, so `ensureVisible` first); pages under the current one
  stay mounted, so scope finders with `find.descendant(of: <the view>)`;
  pull to refresh only starts from the very top of the list (drag far down
  first, then pull); a fresh install without a plan opens the plan picker,
  so go to a screen with `appRouter.go(...)`.

## Setting up a cloud session (any account)
1. The account needs access to `3shmawi/gym_tracker` on GitHub (collaborator
   with write) and the Claude GitHub App on the repo, so it can push and
   open PRs.
2. The cloud environment's network must allow `github.com`,
   `storage.googleapis.com` (Flutter's SDK downloads) and package
   registries (default). Nothing secret is needed to build and test.
3. In the session, from the repo root: `./scripts/cloud_setup.sh` (Flutter
   from `.fvmrc`, dashboard packages, Deno as in CI, local PostgreSQL +
   pgTAP). Takes a few minutes the first time. Then
   `export PATH=/opt/flutter/bin:/opt/deno:$PATH`.
   To have it run automatically, save it as the environment's setup script
   (`./scripts/cloud_setup.sh` from the repo directory).

## Checks to run before a PR
- App: `flutter analyze`, `dart format .`, `flutter test` (full run 13–19 min in CI; the job allows 30 since #270).
- Dashboard: `cd dashboard && npm run typecheck && npm run lint && npm test`
  and `npx playwright test e2e/<spec>.ts --trace off` for the specs you touched
  (if Playwright asks for another Chromium build, use the preinstalled one:
  `PW_CHROMIUM=$(ls -d /opt/pw-browsers/chromium-*/chrome-linux64/chrome | head -1)`).
- Database: `scripts/local_pgtap/run.sh supabase/tests/<file>.test.sql`
  (fast, no Docker; two known stand-in failures, see the script's header).
  It now runs psql like `pg_prove` (no headers) and fails a file whose test
  numbers are out of sequence: a bare `select f()` whose row is `ok` breaks
  CI's `pg_prove` (#274). Wrap such calls in `is(...)` or `perform`.
  CI runs the real Supabase stack.
- Edge Functions: in `supabase/functions/<name>`: `deno lint && deno fmt
  --check && deno test --frozen --no-prompt`.
