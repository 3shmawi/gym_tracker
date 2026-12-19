# Handoff: online coaching (as of 2026-12-19)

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
| C2c | Check-in screen in the app | **PR #268 open** — see below |
| C2d | Coach's daily Web Push count + coach can read the saved check-in day | not started |
| C2 photos | Photos in check-ins (app side) | waits for body progress photos (PR 4 of `docs/designs/body_progress.md`) |
| C3 | Messages | not started (design §6.3) |
| C4a | Fees recorded by the coach (no payment in the app) | not started (design §6.4) |

Everything is behind the feature flag `online_coaching`, **off**. Coaching
spaces exist only when the developer runs `admin_create_coach_space(email,
name)` with the secret key.

### PR #268 (C2c) — finish first
Branch `claude/coach-c2c-app`. All checks were green except **Integration
tests (iOS simulator)**, which failed on the demo flows (tests only, not the
app). Fixed so far: `coach_join_flow.dart` scrolls to `coach_share_solo`
before tapping it (the new check-in row pushed it down);
`coach_checkin_flow.dart` turns on `Flags.gymJoin` (the welcome screen only
shows with it) and opens Profile with `appRouter.go(AppRoutes.profile)`
(a fresh install without a plan lands on the plan picker, which has no home
menu), then brings `coach_checkin_row` above the tab bar with
`ensureVisible` before tapping it. The later steps of `coach_checkin_flow` (form, add a measurement on
the body page, send, the reply) had not run on a simulator yet when this was
written. If the PR is still open: read the job log (Actions → the run →
"Integration tests (iOS simulator)"; the failing line is under "EXCEPTION
CAUGHT"), fix, push. When every check on the head is green, squash-merge
(`.claude/skills/ship/`).

## Owner decisions still open
- **Legal review** of body photos and health data under Egyptian law
  151/2020 (design Q13): must happen before `online_coaching` is turned on.
- **When to turn the flag on** for pilot coaches.
- **Re-read Google Play's Payments policy** before C4 (only search results
  were reachable when the design was written; Apple's rules were read on
  2026-12-18).
- **Age 18+ (Q12):** the terms say 18+ for coaching. Check that the join
  screen asks it once, as Q12 says; add it if it doesn't.

## Next steps, in order
1. Merge #268.
2. **C2d.** (a) A coach-only read of `memberships.checkin_weekday` and
   `coach_spaces.checkin_day` (they are in no grant today, so the web's day
   selects start empty — add a definer RPC like `my_coaching`, or include
   the day in `coach_week_checkins`). (b) The coach's daily Web Push
   "N check-ins waiting": the owner-alert Web Push (`docs/features/desk.md`
   → "Owner alerts on the phone", migration 0043) is tied to desks; design
   how a coach space (no desk) gets a subscription and one alert a day.
3. **Photos in check-ins** once body progress photos land: the app sends
   `photo_ids` (≤ 3, the client's own live photos) in `submit_checkin`; the
   server (0058) and the coach web (signed URLs, 60 s) already handle them.
4. **C3 messages**, then **C4a fees**, per the design. Each is a "big
   feature" by `CLAUDE.md`: check the design section, write a build spec,
   build, test, ship.

## Known small issues (not bugs that block anything)
- Check-in form: the "Skip" chip wraps onto its own line under 1–5.
- A client who leaves and rejoins keeps their old `checkin_weekday`.
- The reminder claim updates `memberships`, so each reminder also fires a
  harmless `members` real-time signal.
- Signed photo URLs have no per-hour cap (design §7.3 mentioned 300/hour).

## How the work was done (keep doing it this way)
- **Master + builder** (`.claude/skills/master-builder/`): the main session
  writes an exact build spec, a cheaper model builds, the main session
  reviews the diff, re-runs the checks and ships. The specs used so far are
  in [`online_coaching_specs/`](online_coaching_specs/) — copy their shape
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
- App: `flutter analyze`, `dart format .`, `flutter test` (full run ~20 min).
- Dashboard: `cd dashboard && npm run typecheck && npm run lint && npm test`
  and `npx playwright test e2e/<spec>.ts --trace off` for the specs you touched
  (if Playwright asks for another Chromium build, use the preinstalled one:
  `PW_CHROMIUM=$(ls -d /opt/pw-browsers/chromium-*/chrome-linux64/chrome | head -1)`).
- Database: `scripts/local_pgtap/run.sh supabase/tests/<file>.test.sql`
  (fast, no Docker; two known stand-in failures, see the script's header).
  CI runs the real Supabase stack.
- Edge Functions: in `supabase/functions/<name>`: `deno lint && deno fmt
  --check && deno test --frozen --no-prompt`.
