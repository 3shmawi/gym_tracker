# C1d build spec: "Coach <name> accepted you" push

Repo: 3shmawi/gym_tracker. Worktree: `/home/user/wt-c1d`, branch `claude/coach-c1d-push`, made from the latest `origin/main` (it already has C1a–C1c: migrations 0054, 0055 body progress, 0056 coaching app). Read `CLAUDE.md` first and follow its rules: no hard-coded strings, ARB in en and ar, `guard`/`Result`, Conventional Commits. Do **not** commit or push. Report at the end.

Spec: `docs/designs/online_coaching.md` §6.1 ("Push (FCM): "Coach <name> accepted you" (type `coach_joined`), opens the space") and §13 (no personal data in pushes or analytics).

Copy the existing **member request push** (migration `0048_member_requests.sql` §7 `member_request_claim` / `member_request_result`, `supabase/functions/notify_members/requests.ts`, `handler.ts` `request_id` body + `ownsRequest`, `index.ts`, `desk_api` `admin_push` sweep calling `drainMemberRequests`, app `lib/core/push/push_service.dart` `PushTapKind` + `lib/features/announcements/presentation/news_push_host.dart`). Same shapes, same logging rules (counts only), same tests style. Build on these files; don't make a second sender.

## 1. Server: migration `supabase/migrations/0057_coach_joined_push.sql`
(If 0057 is taken on main when you start, use the next free number and say so.)
- `alter table public.coach_join_requests add column notify_pending boolean not null default false, add column notify_claimed_at timestamptz;` No grant change for anon/authenticated on these columns (check how `coach_join_requests` grants are written in 0054 and keep these two columns unreadable/unwritable by clients; if the table has a column-list select grant, don't add them; if it has a table-wide select, that's acceptable for reading but they must not be writable).
- Re-create `public.coach_join_request_decide` (copy the body from 0054 exactly, `create or replace`): when it **accepts** (including the reactivate-ended-row path), set `notify_pending = true, notify_claimed_at = null` on that request row. Decline sets nothing. Keep every existing answer and check identical.
- `public.coach_join_claim(p_limit int default 20)` returns table `(id uuid, gym_id uuid, coach_name text, tokens jsonb)`; `security definer`, `set search_path = ''`, volatile; same algorithm as `member_request_claim`: first drop from the queue rows decided more than 1 day ago or not `accepted` (use the request's own decided/updated time column, read 0054 for its name); claim with `for update skip locked`, 10-minute re-claim, limit clamp 1..100, gym not deleted, `kind = 'coach'`; tokens = person's `push_tokens` (token, lang) only while that person has an **active trainee** membership in that gym. `coach_name` = `gyms.name` of the coach space.
- `public.coach_join_result(p_id uuid, p_dead_tokens text[])`: `notify_pending = false` for that row; delete the dead tokens (same as member_request_result).
- Grants: revoke all from public, anon, authenticated; grant execute to service_role only.
- A helper for the handler's owner check is not needed if index.ts can query with the admin client like `ownsRequest` does.
- pgTAP: add to `supabase/tests/online_coaching.test.sql` or a new `supabase/tests/coach_joined_push.test.sql` (plan count right): anon and authenticated can't call claim/result (42501); accept sets pending, decline doesn't; claim returns the row once with the client's tokens and lang and the coach space name; a second claim returns nothing; after 10 min (update notify_claimed_at back) it is claimed again; result clears it and deletes dead tokens only; a client who left (membership ended) before the claim gets `tokens = []`; a row older than a day is dropped; a person's tokens never appear in another person's row; the payload has no phone, email or person name. Run with `REPO=/home/user/wt-c1d /opt/azm-pg/run.sh supabase/tests/<file>` (local stand-in Postgres; `followup_list` #145 and `report_range` #83 fail there on main too, ignore those two only).

## 2. Edge functions
- `supabase/functions/notify_members/coach_joins.ts` (new; mirror `requests.ts`): `drainCoachJoins(deps)`; message: title = `cut(coach_name, 60)` prefixed in the token's language: en `Coach <name>`, ar `الكوتش <name>`; body en `accepted you as a client. Tap to open.`, ar `قبلك كعميل. دوس عشان تفتح.`; data `{ type: "coach_joined", id, gym_id }`; apns alert + sound, `thread-id` `gym_news`; android `channel_id` `gym_news`, visibility PRIVATE, priority NORMAL. UUID checks like requests.ts. Log counts only: `coach_joins joins=.. sent=.. dead=.. failed=..`.
- `handler.ts`: accept a third body shape, exactly `{ "coach_request_id": "<uuid>" }`. The caller must be the active **owner of the coach space** of that request (`ownsCoachRequest` dep; same 403 for unknown id / not owner / anonymous; same 202 + waitUntil; same `push:"off"` 200 when not configured). Whatever the body, the drain sends everything waiting (announcements, member requests, coach joins); follow how `request_id` triggers the drain now.
- `index.ts`: wire `ownsCoachRequest` (admin client: request → gym_id; person by auth_user_id; active owner membership of that gym) and the coach drain (rpc `coach_join_claim` / `coach_join_result`).
- `desk_api`: the `admin_push` sweep also calls `drainCoachJoins` (optional dep like `drainMemberRequests`).
- Deno tests: `coach_joins.test.ts` (text per language, unknown lang → en, cut name, bad ids skipped, dead tokens, not configured skips without claiming, counts-only log has no name/token), handler tests for the new body (owner ok 202, non-owner 403, unknown 403, anonymous 403, extra keys 400 like the others, not configured 200 off), desk_api sweep test. Deno is at the path the previous builder used (look in `/tmp/claude-0/s/220616256687/scratchpad` for a `deno` binary, else download the GitHub release zip of deno 2.x into the scratchpad); run `deno test` in `supabase/functions/notify_members` and `desk_api` (use the same flags CI uses — read `.github/workflows/*.yml` for the deno step).

## 3. Dashboard (`dashboard/`)
- After a successful **accept** in `src/coaching/coaching.ts` (`decide`), fire and forget `this.supabase.functions.invoke('notify_members', { body: { coach_request_id: requestId } })`, exactly like `desk-owner/api.ts` does for announcements (never awaits, never fails the accept, swallow errors). Not on decline.
- vitest: invoke called once with that body on accept, not on decline, an invoke rejection doesn't change the result. Run `npm run typecheck`, `npm run lint`, `npx vitest run` in `dashboard/`.

## 4. App
- `push_service.dart`: `PushTapKind.coachJoined` with wire type `coach_joined` (parse + `wireType`); unit tests in its test file.
- `news_push_host.dart`: on a `coachJoined` tap, first refresh memberships (the acceptance is newer than the cached list — find the gym controller's refresh method), then switch to the membership in `tap.gymId` (`GymWorkspace(id)`) and go to the home/today route of that workspace (find the route used after a successful join; `AppRoutes`). If the membership isn't there (left, or not active), go to Profile. Keep the announcement and member-request paths unchanged. Widget/unit tests for: coach tap switches and opens home; missing membership → profile.
- A push that arrives while the app is open uses the existing foreground path; make sure it isn't dropped for the new type (check how the foreground message is shown and tapped).
- The C1c code sends the `coach_joined` analytics when a refresh sees the acceptance; keep that, don't send it twice from the tap.
- No new strings are needed in the app unless the foreground path needs one; if so, add to both ARB files.

## 5. Docs
- `docs/features/online_coaching.md`: C1d row → done; describe the push (text, when, who, data, opens what); the trigger (dashboard accept + `admin_push` sweep).
- `docs/decisions/push_notifications.md`: add `coach_joined` to the content list.
- `docs/security.md` online coaching section: the push has the coach space name and a fixed sentence only; claim/result service_role only; the handler's owner check.
- `docs/features/gym_accounts_backend.md`: the migration.

## Done when
- `flutter analyze` clean, `dart format .` no diff, `flutter test` for the files you touched pass (`export PATH=/opt/flutter/bin:$PATH`); run `flutter test test/security test/core/push test/features/announcements` too.
- pgTAP file passes; Deno tests pass; dashboard typecheck/lint/vitest pass.
- Report: files changed, test counts, any deviation and why.
