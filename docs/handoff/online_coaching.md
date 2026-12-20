# Handoff: online coaching (as of 2026-12-20, after C1d)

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
| C2 photos | Photos in check-ins (app side), spec [`c2e.md`](online_coaching_specs/c2e.md) | merged #281 |
| C3a | Messages server: threads, messages, reports, limits, purge, push claim (0060) | merged #274 |
| C3a2 | Daily GitHub issue when messages are reported (owner decision 2026-12-20; 0061, `content-reports.yml`) | merged #275 |
| C3b | Messages on the coach's web (thread, unread badges, mute, Web Push tap) | merged #280 |
| C3c | Messages in the app (thread, offline queue, report, FCM tap) + privacy/terms/delete-account texts | merged #283 |
| C4a1 | Fees, the server: `coach_fees`, `coach_payments`, record / void / page / summary / `my_coach_fee` RPCs, purge (0062), spec [`c4a1.md`](online_coaching_specs/c4a1.md) | merged #282 |
| C4a2 | Fees on the coach's web: Payments tab, "Due to renew" on This week, monthly total, Due chips on Clients, privacy text; spec [`c4a2.md`](online_coaching_specs/c4a2.md) | merged #284 |
| C4a3 | Fee status line in the app (a date only), behind flag `coach_fee_status`, spec [`c4a3.md`](online_coaching_specs/c4a3.md) | merged #285 |
| C1d | The 18+ question on the join screen (Q12), spec [`c1d_age.md`](online_coaching_specs/c1d_age.md) | this PR |

Everything is behind the feature flag `online_coaching`. **The owner turned
`online_coaching` and `coach_fee_status` on in PostHog (staging and prod) on
2026-12-20 for their own testing** (the only user so far). The decisions
below still come before anyone else uses it. Coaching spaces exist only when
the developer runs `admin_create_coach_space(email, name)` with the secret
key (Supabase SQL editor); the coach's web pages show only inside such a
space, and the PostHog flags don't affect the web.

## Owner decisions still open
- **Message reports** reach the developer as a daily GitHub issue (decided
  2026-12-20; C3a2). The repo is public for now; if it goes private, check
  Actions minutes and branch protection first.
- **Legal review** of body photos and health data under Egyptian law
  151/2020 (design Q13): must happen before `online_coaching` is turned on.
- **When to turn the flag on** for pilot coaches.
- **Google Play's Payments policy** was re-read on 2026-12-20 for C4a (design
  §11.1); **C4b** (payments in the app) needs its own read.
- **Privacy text**: C4a2 added "payments the coach records" to
  `website/privacy.html` (EN + AR; the date stayed 2026-12-20, same day as the
  last change, so no new consent is asked). The Play data safety / App Store
  forms still need it when C4a3 shows the date in the app.
- **Age 18+ (Q12):** done in C1d: a coach link on the join screen needs
  "I'm 18 or older" ticked before Join (not stored, not sent).

## Next steps, in order
1. **Owner decisions before the flags go on**: legal review (Q13), the pilot
   coaches, bump `ConsentStore.current` and the privacy /
   terms dates to that day (the messages and fees texts were added on
   2026-12-20, the same day as the last consent date), before anyone but the
   owner uses coaching (both flags are already on for the owner's own testing).
2. **C4b** (payments in the app) has its own spec and needs owner Q9 first.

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

- C3c: the policy date and `ConsentStore.current` stay `2026-12-20` (C2e set
  the same day), so the messages text does not ask members to agree again.
  Bump both to a new date if the owner wants that.
- C3c: `azm.db` (with the cached messages) is not excluded from iCloud /
  Android backups; only `body_photos/` is. Decide if that is acceptable
  (`docs/security.md`).
- C3c: no pull-to-refresh on a thread that has messages (the list is
  reversed); the live signal and reopening refresh it.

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
