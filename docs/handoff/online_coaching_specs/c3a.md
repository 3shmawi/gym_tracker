# C3a build spec: coach ↔ client messages, the server

Repo 3shmawi/gym_tracker, worktree `/home/user/wt-c3a`, branch `c3a-work` (has C1a–C2d: migrations up to 0059). Tools: `export PATH=/opt/flutter/bin:/opt/deno:$PATH`. Read `CLAUDE.md`, `docs/handoff/online_coaching.md`, the design `docs/designs/online_coaching.md` §6.3, §7 (the access table), §8, §9.1, §11.3, D8, D9 and D14, and the previous specs `docs/handoff/online_coaching_specs/c2a.md` and `c2d.md`. Do **not** commit or push. Report at the end.

Patterns to copy: 0054 (`coach_spaces`, `private.i_own_coach`, `private.coach_can_read`, `public.realtime_signal`, composite FKs `(gym_id, membership_id)`), 0057 (`coach_join_claim` / `coach_join_result` = a push claim), 0058 (`checkin_text_ok`, RPC style `{ok, error?}`, `checkin_reminder_due` with a time parameter for pgTAP, the reminder sender `notify_members/checkin_reminders.ts`), 0059 (the latest `schedule_maintenance` body and `gym_alerts_kind_check` list).

The app (C3c) and the web (C3b) are **not** in this PR. Nothing user-facing changes; the `online_coaching` flag stays off.

## Migration `supabase/migrations/0060_coach_messages.sql`
Use the next free number if 0060 is taken and say so. A header comment like 0058/0059, with a docs-read line dated 2026-12-20 (PostgreSQL 16 row security, `FOR UPDATE SKIP LOCKED`; FCM HTTP v1 message format is unchanged from 0057).

### Access rule (one place)
- `private.thread_role(p_membership uuid) returns text` (stable, definer): `'client'` when the membership is the caller's own (`person_id = private.current_person_id()`), `role = 'trainee'`, a coach gym, and `status = 'active'` **or** (`status = 'ended'` and `ended_at > now() - interval '30 days'`); `'coach'` when `private.i_own_coach(gym)` and `private.coach_can_read(p_membership)`; else null.
- A side may **write** (send, delete, mute) only while the membership is `active`. A left client reads for 30 days (D9), the coach not at all.
- Both sides see only messages with `created_at >= memberships.joined_at` (the current stay; a client who comes back doesn't bring old messages back, and neither side sees them).

### Tables (RLS on, `revoke all from anon, authenticated`, **no grants, no policies**: every read and write goes through the definer functions below, as in 0054's tables)
1. `public.coach_threads`:
   `membership_id uuid primary key`, `gym_id uuid not null`, `last_message_at timestamptz`, `client_last_read_at timestamptz`, `coach_last_read_at timestamptz`, `muted_at timestamptz` (the coach muted the client), `client_push_claimed_at timestamptz`, `foreign key (gym_id, membership_id) references public.memberships (gym_id, id) on delete cascade`, index `(gym_id)`. A row is made on the first message (`insert … on conflict do nothing`).
2. `public.coach_messages`:
   `id uuid pk default gen_random_uuid()`, `gym_id uuid not null`, `membership_id uuid not null references public.coach_threads (membership_id) on delete cascade`, `sender text not null check (sender in ('coach','client'))`, `client_id uuid not null` (the app's idempotency key), `body text`, `created_at timestamptz not null default now()`, `deleted_at timestamptz`, `unique (membership_id, client_id)`, `foreign key (gym_id, membership_id) references public.memberships (gym_id, id) on delete cascade`, `check ((deleted_at is null and private.message_text_ok(body)) or (deleted_at is not null and body is null))`, index `(membership_id, created_at desc, id desc)` and `(gym_id, created_at)`.
   `private.message_text_ok(text)`: like `private.checkin_text_ok` but 1–2000 characters (no control characters except `\n`, no bidi controls `[\u200e\u200f\u202a-\u202e\u2066-\u2069]`). Stored as typed after trimming; HTML is plain text.
3. `public.content_reports` (developer only):
   `id uuid pk default gen_random_uuid()`, `message_id uuid references public.coach_messages (id) on delete set null`, `gym_id uuid references public.gyms (id) on delete set null`, `reporter_person_id uuid references public.people (id) on delete set null`, `reason text not null check (reason in ('spam','abuse','sexual','danger','other'))`, `note text check (note is null or (char_length(note) between 1 and 500 and <same char rule>))`, `body_copy text not null` (the message text at report time), `sender text not null`, `message_created_at timestamptz not null`, `created_at timestamptz not null default now()`, `handled_at timestamptz`, `unique (message_id, reporter_person_id)`. No API role reads it; the developer reads it with SQL (Supabase dashboard).

### RPCs (security definer, `set search_path = ''`, `revoke all … from public, anon`, `grant execute … to authenticated`; answers `jsonb {ok, error?}` with error words; `not_found` for anyone `thread_role` doesn't allow, so the answer never tells whether a membership exists)
- `send_coach_message(p_membership uuid, p_client_id uuid, p_body text)`:
  - role null, or the membership isn't `active` → `not_found`; `p_client_id` null → `invalid`; trimmed body fails `message_text_ok` → `invalid`.
  - Idempotent: a row with the same `(membership_id, client_id)` already exists → `{ok:true, id, created_at, duplicate:true}` (the other checks and limits are not run again; a different body for the same key still answers the stored row).
  - Client and `muted_at is not null` → `muted`.
  - Limits: 60 messages per sender per thread in the last hour → `rate_limited`; 500 messages per space in the last 24 hours (both senders) → `rate_limited`.
  - Insert; thread `last_message_at = now()`; the sender's own `*_last_read_at = now()`.
  - Client sends → `realtime_signal('gym:' || gym, 'messages')`, plus a `gym_alerts` row `(gym_id, kind 'coach_message', refs {membership_id}, seen_at now())` **unless** one with the same `refs->>'membership_id'` was made in the last 5 minutes (5-minute grouping; read `push_claim` (0048): it sends any alert to the gym's active owner).
  - Coach sends → `realtime_signal('person:' || <the client's person_id>, 'messages')` (check how 0058's `reply_checkin` builds the person topic). The FCM push is claimed later (below).
  - Answer `{ok:true, id, created_at}`.
- `coach_messages_page(p_membership uuid, p_before_at timestamptz default null, p_before_id uuid default null, p_limit int default 50)`:
  - role null → `not_found`. Limit clamped 1..50.
  - Keyset newest first on `(created_at, id)` strictly before the cursor when given; only `created_at >= joined_at`.
  - Answer `{ok, role, can_send, muted, other_read_at, messages:[{id, sender, body (null when deleted), deleted (bool), created_at, mine (bool), client_id (only on the caller's own messages)}], more (bool)}`.
  - `can_send` = active, and not (client and muted). `other_read_at` = the other side's last read time (for "Seen" in C3b/C3c).
- `mark_thread_read(p_membership uuid)`: role null → `not_found`; set the caller's side's `*_last_read_at = now()` (no row yet → `{ok:true}` and nothing made). The coach reading → `realtime_signal('gym:' || gym, 'messages')` so other tabs drop the unread badge.
- `delete_my_message(p_message uuid)`:
  - Only the sender's side on an active membership; within 24 hours of `created_at`; else `not_found` or `too_late`.
  - Sets `deleted_at = now()`, `body = null`. Already deleted → `{ok:true}`.
  - Signals the other side like send.
- `set_thread_muted(p_membership uuid, p_muted boolean)`: coach only (role `coach`), else `not_found`; null → `invalid`. Makes the thread row if missing and sets `muted_at = now()` or null.
- `report_message(p_message uuid, p_reason text, p_note text default null)`:
  - The **client** of that thread (role `client`, also within the 30 read-only days), on a message the **coach** sent, not deleted; else `not_found`.
  - `p_reason` outside the list, or a bad note (trimmed; empty → null) → `invalid`.
  - Insert the copy; a second report of the same message by the same person → `{ok:true, duplicate:true}`.
  - Answer `{ok:true}`. Also `raise log 'content_report %', <report id>` (ids only) so the developer can find it in the Postgres logs.
- `coach_threads_summary(p_gym uuid) returns table (membership_id uuid, unread int, last_message_at timestamptz, muted boolean)`:
  - For the Clients list badges (C3b). Owner of the space only (`i_own_coach`); others get no rows.
  - Active trainees with a thread. `unread` = client messages, not deleted, after `coach_last_read_at` (null = all) and `>= joined_at`.
- `my_thread_unread(p_membership uuid) returns jsonb` `{ok, unread}`: for the coach card badge (C3c). Role `client`, else `not_found`.

### Push to the client (FCM, sent by `notify_members` like the check-in reminder)
- `private.coach_message_due(p_at timestamptz, p_limit int default 50) returns table (membership_id uuid, gym_id uuid, coach_name text, tokens jsonb)`, plus `public.coach_message_claim(p_limit int default 50)`, which calls it with `now()` (service_role only).
- A thread is due when:
  - the membership is active, the gym is a non-deleted coach gym, and the person has push tokens;
  - the newest non-deleted coach message is after `coalesce(client_last_read_at, '-infinity')` and after `coalesce(client_push_claimed_at, '-infinity')`;
  - `client_push_claimed_at` is null or older than 5 minutes (at most one push per thread per 5 minutes).
- The claim sets `client_push_claimed_at = p_at` (`for update skip locked`, limit clamped 1..200). A failed send is not retried.
- Tokens are the person's own, as in `checkin_reminder_due`.
- `public.coach_message_result(p_dead_tokens text[])` deletes dead tokens. service_role only (copy `checkin_reminder_result`).

### Retention
- `private.purge_coach_threads() returns bigint` (revoked from every API role):
  - deletes `coach_threads` (and their messages, by cascade) whose membership is not active and `ended_at < now() - interval '30 days'`;
  - deletes messages of an active membership created before its `joined_at` (an old stay);
  - deletes `content_reports` older than 90 days.
- `public.schedule_maintenance()`: the **0059 body exactly** plus `perform cron.schedule('purge-coach-threads', '7 4 * * *', 'select private.purge_coach_threads()');`.
- Account deletion: the client's deletion cascades (person → membership → thread → messages). `content_reports` keep their copy (`set null`). Check that `account_deletion_blockers` needs nothing.

### Alert kind
Re-create `gym_alerts_kind_check` with the 0059 list plus `'coach_message'`. `push_claim` needs no change: the alert's refs are not sent, only the kind and the gym name.

### Real-time
Check whether the topics or kinds have an allow-list (0052/0054 `realtime_signal`, `docs/designs/realtime.md`, the dashboard's `useAutoRefresh` kinds type, the app's realtime parsing). Add `messages` where a list exists, so it is accepted and ignored until C3b/C3c.

## Edge Functions
- `supabase/functions/notify_members/coach_messages.ts` (+ `coach_messages.test.ts`), copied from `checkin_reminders.ts`:
  - title `Coach <name>` / `الكوتش <name>` (cut to 60);
  - body en `New message from your coach`, ar `رسالة جديدة من الكوتش` (**never the message text**);
  - data `{type: "coach_message", gym_id}`; same apns/android blocks; the log has counts only.
  - Wire it into `notify_members/index.ts` (its own try block, after the check-in reminders) and into `desk_api`'s `admin_push` sweep as an optional dep `drainCoachMessages` (see `handler.ts`: the deps type, the `not_configured` check, the answer's counts, and `index.ts` wiring like `drainCheckinReminders`). Add tests in `handler.test.ts` like the check-in reminder ones.
- `supabase/functions/_shared/push_text.ts`: EN `coach_message: "New message from a client"`, AR `"رسالة جديدة من عميل"` (D14: no name, unlike D8's "<first name>"; say so in the design's "As built"). `desk_api/push.ts` `payloadOf`: `coach_message` → page `/members` (the coach's Clients list). `dashboard/public/sw.js` `TAP_PATH` also allows `members`: `^\/g\/[0-9a-f-]{36}(\/(alerts|requests|week|members))?$`. Update `dashboard/scripts/sw.test.mjs` and `test/security/web_push_test.dart` to the new regex text.
- The app ignores a `coach_message` push until C3c: verify that `PushNewsTap.tryParse` returns null for an unknown type, and say so in the doc.
- Deno, in each function you touched: `deno lint && deno fmt --check && deno test --frozen --no-prompt` (read `.github/workflows` for the exact flags).

## Tests (pgTAP)
Personas (design §8): anon; client A and client B of coach 1; client C of coach 1 **and** coach 2; coach 1; coach 2; a normal gym's owner; a captain of a normal gym where A also trains; A after leaving (ended 1 day ago, and 31 days ago); coach 1 on an anonymous session (`is_anonymous` true: `i_own_coach` needs a permanent session; check).

`supabase/tests/coach_threads_rls.test.sql`, `supabase/tests/coach_messages_rls.test.sql`, `supabase/tests/content_reports_rls.test.sql` (`test/security/supabase_backend_test.dart` wants one `<table>_rls.test.sql` per table):
- RLS is enabled.
- `anon` and `authenticated` can't select, insert, update or delete (privilege errors, `42501`).
- `has_table_privilege` is false for every role but the owner.

`supabase/tests/coach_messages.test.sql`, the RPCs:
- **Send:** A ↔ coach 1 works both ways. Coach 2 → `not_found` on A and on C's coach-1 thread. The gym captain → `not_found`. B on A's thread → `not_found`. Left A can't send (`not_found`).
- **Hostile bodies:** empty, spaces only, 2001 characters, `\u0007`, `\u202e`, a null client_id → `invalid`. `<script>`, SQL-looking text, Arabic and emoji are stored exactly (trimmed).
- **Idempotency:** the same client_id gives the same id and `duplicate:true`, and the row count stays the same.
- **Limits:** the 61st message in an hour → `rate_limited`. Insert rows with old `created_at` directly to test the window. The 501st message in a space in a day → `rate_limited`.
- **Mute:** client gets `muted`, the coach can still send, unmute restores it.
- **Page:** keyset paging (3 pages), `more`, `mine`, `client_id` only on own messages, the left client reads for 30 days and not after, the coach never after leaving.
- **Current stay:** messages before `joined_at` are hidden from both after a rejoin (set `joined_at` forward).
- **`mark_thread_read` and unread:** `coach_threads_summary` (unread counts, other spaces' rows absent, a non-owner gets no rows) and `my_thread_unread`.
- **Delete:** within 24h → stub (body null, deleted true); after 24h → `too_late`; the other side's message → `not_found`.
- **Report:** the client reports a coach message (copy saved, `duplicate` the second time); reporting their own message, or the coach reporting → `not_found`; a bad reason or note → `invalid`; the report survives the message's deletion (`message_id` null) and the reporter's deletion.
- **Alerts:** a client message makes one `coach_message` alert; a second within 5 minutes makes none; after 5 minutes (move the first alert's `at` back) one more. The coach's own message makes none.
- **Claim:** `coach_message_due` at fixed times. Due after a coach message; not again within 5 minutes; again after 5 minutes with a newer message; not once the client has read; not for a left client; not without tokens. `anon` and `authenticated` can't run the public claim or result (`42501`).
- **Purge:** 31-day-old ended thread gone, a 29-day one kept, old-stay messages gone, a 91-day report gone. `schedule_maintenance` contains `purge-coach-threads`.
- **Real-time:** use the in-transaction replacement of `public.realtime_signal` from `online_coaching.test.sql`. A client send signals `gym:` with `messages`; a coach send signals `person:` with `messages`.
- **Grants:** `has_function_privilege` for every new function.

Run with `scripts/local_pgtap/run.sh` on the new files, then once on `supabase/tests/*.test.sql`. Only the known stand-in gaps in the script's header may fail. Also run `flutter test test/security/` (tables have RLS and a `_rls` test, web push).

## Docs (same change)
- `docs/designs/online_coaching.md` §6.3: an "As built (C3a, migration 0060)" block with:
  - access by `thread_role`, and the 30-day read-only window;
  - a muted client gets `muted` (the client is told; nothing hidden is stored);
  - `closed_at` is not a column: it is derived from the membership;
  - the coach Web Push says "New message from a client", with no name (D14 over D8);
  - reports are read by the developer with SQL, plus a log line. How the developer is **told** within 24 hours is an owner decision, left open.
- `docs/features/online_coaching.md`: a C3a status row and the RPC list; the flag stays off.
- `docs/security.md` online coaching part: messages (who reads, limits, plain text, no text in push, reports, retention).
- `docs/features/gym_accounts_backend.md`: migration 0060.
- `docs/designs/realtime.md`: kind `messages` on `gym:` and `person:`.
- `docs/decisions/push_notifications.md`: `coach_message` (FCM to the client; Web Push alert to the coach).
- `docs/features/desk.md` → "Owner alerts on the phone": the `coach_message` kind and the `/members` tap path.
- Don't touch `website/` (the privacy, terms and delete-account texts come with C3c, before the flag goes on) or `docs/handoff/online_coaching.md` (the master does).

## Done when
- The new pgTAP files pass and the full suite shows only the known gaps.
- Deno `notify_members` and `desk_api` pass (lint, fmt, test).
- `node --test scripts/sw.test.mjs` passes (from `dashboard/`).
- `flutter test test/security/` passes; `flutter analyze` is clean; `dart format --set-exit-if-changed .` is clean.
- The dashboard: `npm run typecheck && npm run lint && npx vitest run` (if you touched a kinds type).

Report: files changed, each command with its counts, and deviations from this spec and why.
