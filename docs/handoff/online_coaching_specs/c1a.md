# Build spec: online coaching C1a (server only)

## Goal
A developer can create a coaching space for a coach (by email); the coach accepts, shares a reusable invite link; people who open it create join requests the coach accepts/declines; clients can share solo workouts; the coach can list clients, save a phone, close their coaching. Server + Edge Function only. No app, no dashboard.

## Context
- Repo `/home/user/gym_tracker`, branch `claude/coach-c1a-server` (already checked out). Approved design: `docs/designs/online_coaching.md` (on branch `claude/online-coaching-spec`; read it with `git show origin/claude/online-coaching-spec:docs/designs/online_coaching.md`). Sections that matter: D1, D2, D5, D6, D9, §6.1, §8. Where THIS spec differs from the design, THIS spec wins.
- Read `CLAUDE.md` rules "Supabase", "Security", "Data & errors".
- New migration: `supabase/migrations/0054_online_coaching.sql` (one file).
- Re-create functions from their **newest** body (`grep -ln "function public.X" supabase/migrations/*.sql | tail -1`) and change only what's listed. Keep signatures/grants unless stated.
- Style to copy: 0030 (captain invites, column grants, shape trigger), 0048 (definer RPCs returning `{ok, error}` jsonb, limits under `private.lock_gym`), 0052 (`private.realtime_signal(topic, kind)` triggers), 0031 (`private.log_activity`, `azm.activity_suppress`), 0010 (demo invite: reusable code, `invites` constraints, `redeem_invite_core`). Every definer function: `security definer set search_path = ''`, `revoke all ... from public, anon` then grant to `authenticated` (or `service_role` only for admin ones). Every new table: RLS enabled, `revoke all on table ... from anon, authenticated`, **no policies** (functions only).
- **Local test harness** (already set up, Postgres 16 + pgTAP + Supabase stubs): `/opt/azm-pg/run.sh supabase/tests/<file>.test.sql [...]` — recreates the db, applies stubs + every migration, runs the files, prints `ok=N not_ok=M`. Known harness-only failures on main (ignore, don't fix): `app_versions_rls` #2, `followup_list` #145, `gym_card_links` (desk_check_ins permission). Every other file passes on main.
- Deno for the Edge Function tests: if `deno` isn't installed, install it to `~/.deno` (`curl -fsSL https://deno.land/install.sh | sh -s -- -y` or the GitHub release zip); run `deno test` in `supabase/functions/redeem_invite/`. If you can't install it, say so and still update the tests.

## Exact tasks — migration 0054_online_coaching.sql

1. **`gyms.kind`**: `text not null default 'gym' check (kind in ('gym','coach'))`; `grant select (kind)` is not needed if `gyms` select is table-wide (check 0005/0020: if select is column-granted, add `kind` to it). Constraint `gyms_coach_history_readable check (kind <> 'coach' or history_after_end = 'readable')`. Trigger `gyms_kind_fixed` (BEFORE UPDATE): `kind` can never change (`22023 kind_fixed`).
   Helper `private.is_coach_gym(p_gym uuid) returns boolean` (stable, definer, granted to nobody but used in policies → grant execute to authenticated like other private helpers used in policies).

2. **`coach_spaces`** table (replaces the design's `coach_settings`/`coach_person_id`; I'll update the design doc myself):
   `gym_id uuid primary key references gyms(id) on delete cascade`, `coach_person_id uuid references people(id) on delete set null` (null until the coach accepts), `invited_email extensions.citext` (null after accept), `time_zone text not null default 'Africa/Cairo'` (check: exists in `pg_timezone_names` — use a trigger or a check via an immutable-safe approach; a BEFORE trigger is fine), `max_clients int not null default 30 check (between 1 and 1000)`, `link_paused boolean not null default false`, `created_at timestamptz default now()`. Unique partial index on `coach_person_id where coach_person_id is not null` (one space per person). Trigger: the gym must be `kind='coach'`.

3. **Pending owner invite for a coach space**: widen `memberships_invite_shape_ok` (0030) and the trigger function `private.memberships_invite_shape()` so invite columns are allowed on `status='pending' and person_id is null and (role='captain' or (role='owner' and the gym is kind 'coach'))`. Re-create `my_captain_invites()` and `answer_captain_invite(p_membership, p_accept)` (drop + create if the return type changes) so they also handle the pending owner row of a coach space:
   - `my_captain_invites` gets one extra output column at the end: `kind text` = `'captain'` or `'coach'`.
   - Accepting a coach-space owner invite: same identity checks as today; sets `coach_spaces.coach_person_id` and nulls `coach_spaces.invited_email`; if that person already has a coach space → `23505 already_coach` (keep the row pending). Activity: log nothing for the coach owner (only the captain path logs as today).
   - `create_invite`, `invite_captain`, `resend/revoke_captain_invite` on a coach gym: `invite_captain` refuses (`22023 not_supported`: no captains in a coach space in v1). `revoke_captain_invite` must NOT revoke the coach owner invite (only `admin_*` handles it).

4. **`admin_create_coach_space(p_email text, p_name text) returns jsonb`** (service_role only): validates name like `gyms.name` (1–60, trimmed) and email with `private.clean_email` (0030); if a confirmed `auth.users` row with that email already owns a coach space → `{ok:false,error:'already_coach'}`; inserts `gyms (kind='coach', name)`, `coach_spaces (invited_email)`, and a pending `owner` membership with `display_name` = name's first 40 chars, `invited_email`, `invite_sent_at=now()`, `invite_expires_at=now()+7 days`. Returns `{ok:true, gym_id, membership_id}`. Also `admin_resend_coach_invite(p_gym)` (service_role) → new 7 days.

5. **Guards on gym-only features (D2)**: BEFORE INSERT triggers on `gym_desks` and `gym_pay_options` that raise `22023 not_a_gym` when the gym is `kind='coach'`. (Desk, member requests, gym card and door code all need one of these rows, so this closes them.) pgTAP proves both.

6. **`leave_gym`**: re-create from newest body; refuse when the caller's membership is the `owner` of a coach gym: `22023 owner_cannot_leave`.

7. **Coach link (reusable invite)**:
   - `invites`: add `'coach_link'` to `invites_kind_check`; `invites_expiry_window`: `kind in ('demo','coach_link')` ⇒ `expires_at is null`; `invites_demo_shape` (re-create, keep name): `(kind in ('demo','coach_link')) = (membership_id is null) and (kind not in ('demo','coach_link') or used_at is null)`; `private.invites_demo_guard()` also: `coach_link` needs a `kind='coach'` gym.
   - `private.generate_invite_code(p_len int)` overload (or a new `private.generate_coach_code()`) giving 8 characters of the same 31-letter alphabet, same randomness source as the 6-char one. HMAC with the same `private.hash_invite_code`.
   - `create_coach_link(p_gym) returns jsonb` (owner of that coach gym, permanent session — use `private.can(p_gym, 'members_manage')` or the owner check used in 0030): revokes every unrevoked `coach_link` of the gym, inserts a new one, sets `link_paused=false`, returns `{ok:true, code, invite_id}` (the code is shown once). Activity `coach_link_created`.
   - `pause_coach_link(p_gym, p_paused boolean)` owner → sets `link_paused`; activity `coach_link_paused` with `details {paused}`.
   - `coach_link_status(p_gym)` owner → `{has_link, paused, created_at}`. Never the code.
   - Limit: at most 10 `create_coach_link` per gym per day (`{ok:false,error:'rate_limited'}`).

8. **`coach_join_requests`** table: `id uuid pk default gen_random_uuid()`, `gym_id` → gyms cascade, `person_id` → people cascade, `display_name text not null check 1–40 trimmed`, `status text not null default 'pending' check in ('pending','accepted','declined','cancelled','expired')`, `created_at`, `decided_at`, `membership_id uuid null` (set on accept; FK to memberships on delete set null). Unique partial index `(gym_id, person_id) where status='pending'`; index `(gym_id, status, created_at)`; `(person_id, created_at)`. Trigger: gym must be kind coach.
   - Expiry is lazy: `private.expire_coach_requests(p_gym uuid)` sets `expired` on pending rows older than 14 days (p_gym null = all gyms); called at the start of every request function below and from the daily purge.
   - `public.purge_coach_requests()` (service_role): expire all; delete non-pending rows whose `coalesce(decided_at, created_at) < now() - 90 days`. Add it to `public.schedule_maintenance()` (re-create from the newest body) as job `purge-coach-requests` daily.

9. **`redeem_invite_core`** (re-create from 0010's body = newest; keep signature):
   - Code regex: `'^[A-HJKMNP-Z2-9]{6}([A-HJKMNP-Z2-9]{2})?$'`.
   - New branch for `v_inv.kind = 'coach_link'` (after the revoked check; skip the used/expiry checks): gym must be `kind='coach'` and not deleted else `not_found`; `coach_spaces.link_paused` → reason `revoked`; create the `people` row if missing (`display_name` null is allowed? check `people.display_name` nullable — yes); if the person has an **active** membership in that gym → reason `conflict`; if a pending request exists for (gym, person) → return it again (success, idempotent); else limits: open requests in the gym ≥ 50 → reason `requests_full`; requests created by this person in the last 24 h ≥ 3 → reason `too_many_requests`; client limit is NOT checked here (checked on accept). Insert the request with `display_name = coalesce(people.display_name, 'Client')`. Record `invite_attempts ok=true`. Return `{ok:true, requested:true, request_id, coach:{id: gym id, name, logo_path, logo_updated_at, brand_color}}`.
   - Failures stay recorded as today (`ok=false` attempts).

10. **Request RPCs** (all `returns jsonb` `{ok:true,...}` / `{ok:false,error}` unless noted; owner = active owner of that coach gym with a permanent session; errors `forbidden` for anyone else; `not_found` for a request id that isn't theirs — same answer for every "not yours"):
    - `coach_join_requests_list(p_gym)` owner → `returns table(id, display_name, created_at)` pending only, oldest first, max 100. Raise `42501 forbidden` for non-owners (table functions raise).
    - `coach_join_request_decide(p_request uuid, p_accept boolean)` owner. Under `private.lock_gym(gym)`. Not pending → `already_decided`. Decline → `declined`. Accept → count active trainee memberships of the gym; `>= max_clients` → `client_limit` (request stays pending). Existing membership (gym, person): `active` → mark request `cancelled`, return `already_member`; `ended` → re-activate it: `status='active', joined_at=now(), ended_at=null, ended_by=null, display_name=request name, share_solo_since=null, contact_phone=null, can_edit_targets=true, can_edit_plan=false, can_build_own_plan=false`; none → insert trainee `active` with those flags, `joined_at=now()`, `created_by` = coach person. Request → `accepted`, `membership_id` set. Wrap writes in `azm.activity_suppress` and log one row `client_request_accepted` / `client_request_declined` (target = membership for accept, null for decline; details `{}`). Returns `{ok:true, membership_id}` for accept.
    - `my_coach_join_requests()` (any authenticated person) → `returns table(id, gym_id, coach_name, logo_path, status, created_at)`: the caller's last 20 requests.
    - `cancel_coach_join_request(p_request)` the requester, pending only → `cancelled`.
    - `set_coach_request_name(p_request, p_name)` the requester, pending only, name 1–40 trimmed, no control characters → `bad_name`.

11. **Clients**:
    - `memberships.contact_phone text null` (check: `^\+?[0-9]{6,19}$`), **in no grant** (verify the 0028 column-grant style: new columns are invisible unless granted). Only on trainee rows of a coach gym (trigger or check via trigger).
    - `memberships.share_solo_since timestamptz null`, `grant select (share_solo_since)` to authenticated (column list grant like 0028), not in insert/update grants; only on trainee rows of a coach gym (same trigger).
    - `set_client_phone(p_membership, p_phone text)` owner of that coach gym: strip spaces, dashes, parentheses; convert Arabic-Indic digits (٠-٩, ۰-۹) to ASCII; must match the check; empty/null clears. Error `bad_phone`.
    - `set_coach_sharing(p_membership, p_on boolean)` the member themself, active trainee of a coach gym → `share_solo_since = now()` or `null`.
    - `coach_clients(p_gym)` owner → `returns table(membership_id, display_name, status, joined_at, contact_phone, shares_solo boolean, last_workout_at timestamptz, has_plan boolean)`: trainee memberships that are `active` or `pending`; `last_workout_at` = newest `finished_at` of sessions under that membership with `finished_at >= joined_at` (or of shared solo sessions after `share_solo_since`), whichever newer.
    - `private.coach_can_read(p_membership uuid) returns boolean`: `private.can_for('members_view', p_membership)` AND target `status='active'` AND target gym `kind='coach'` AND target role `trainee`.

12. **Workout reads (D6, D9)**:
    - New permissive select policy on `workout_sessions` `"coach reads shared solo sessions"`: `gym_id is null and exists (select 1 from memberships m where m.person_id = workout_sessions.person_id and m.share_solo_since is not null and workout_sessions.finished_at >= m.share_solo_since and m.status = 'active' and (select private.coach_can_read(m.id)))`.
    - New **restrictive** select policy `"coach sees the current stay only"`: passes when the session is not in a coach gym, or it is the caller's own session, or `finished_at >= joined_at` of its membership. Put the logic in a definer helper `private.coach_session_in_stay(p_gym, p_membership, p_person, p_finished_at)` so the client's own reads and every gym session are unaffected. pgTAP: the owner/captain of a normal gym reads exactly what they read before.

13. **`close_coaching(p_gym) returns jsonb`** owner of the coach gym: revokes the link, `link_paused=true`, sets every pending request `cancelled`, ends every non-owner membership (`status='ended', ended_at=now(), ended_by=coach person`), and for each ended client person with **no** row in `personal_plans`, copies their plan body into `personal_plans` (look at 0022 `save_personal_plan` / the `personal_plans` columns and write it directly as definer). Returns `{ok:true, ended:n}`. Activity: one row `coaching_closed` with `details {ended:n}`.

14. **Activity kinds**: re-create `gym_activity_kind_check` from its newest definition (0035:637) adding `coach_link_created`, `coach_link_paused`, `client_request_accepted`, `client_request_declined`, `client_phone_set`, `coaching_closed`. `set_client_phone` logs `client_phone_set` (details `{}` — never the number).

15. **Real-time**: trigger on `coach_join_requests` (after insert/update, row) → `private.realtime_signal('gym:'||gym_id, 'requests')` and `private.realtime_signal('person:'||person_id, 'requests')`. Kinds are free text per 0052 — confirm and follow how `rt_member_requests` is written.

## Edge Function `supabase/functions/redeem_invite/`
16. `validate.ts`: `CODE_PATTERN = /^[A-HJKMNP-Z2-9]{6}(?:[A-HJKMNP-Z2-9]{2})?$/` (6 or 8); update its comment.
17. `handler.ts`: when `row.ok === true && row.requested === true` → `json({ok:true, requested:true, request_id: row.request_id, coach: row.coach}, 202)`; validate `request_id` is a uuid string and `coach` is an object, else 500. The existing joined shape is unchanged. Add to `FAILURES`: `requests_full: 409`, `too_many_requests: 429` (no Retry-After). Update the function's docs comment / README if any.
18. Deno tests: 8-char codes accepted, 7-char and 9-char rejected; the 202 shape (only whitelisted fields pass, extra fields from the db are dropped); malformed requested rows → 500; the two new reasons; nothing new logged.

## pgTAP (new files; follow captain_invites.test.sql fixture style)
19. `supabase/tests/coach_spaces_rls.test.sql` and `supabase/tests/coach_join_requests_rls.test.sql`: anon and authenticated can't select/insert/update/delete the tables directly (both personas), RLS enabled, functions not executable by anon.
20. `supabase/tests/online_coaching.test.sql` — personas: anon; client A (anonymous session) of coach 1; client B of coach 1; client C in **both** coach 1 and coach 2; coach 1; coach 2; owner and captain of normal gym G where A is also a trainee; coach 1 on an anonymous session. Prove at least:
    - admin_create_coach_space: service only; pending owner sees nothing; accept via `answer_captain_invite` (kind 'coach' in `my_captain_invites`); one space per person (`already_coach`); a pending owner is impossible in a kind 'gym' gym; `kind` can't change; coach gym history must be readable.
    - gym_desks / gym_pay_options insert refused for a coach gym (`not_a_gym`); `invite_captain` refused; coach can't `leave_gym`.
    - coach link: create (owner only, coach 2 forbidden, captain of G forbidden, anon-session coach forbidden), code is 8 chars, status never returns the code, rotate revokes the old code (old code → `revoked`), pause → `revoked`, rate limit.
    - redeem with the link (call `redeem_invite_core` as service_role like existing redeem tests): creates a request; repeat = same request; active member → `conflict`; 51st open request → `requests_full`; 4th request in a day → `too_many_requests`; a 6-char code still works for `join`; malformed 7-char → `not_found`.
    - decide: owner only; accept creates an active trainee with the flags; decline; already_decided; client_limit (set max_clients=1); a person who left and comes back re-activates the same row with sharing off and phone null; expired after 14 days (backdate created_at).
    - isolation: coach 2 sees none of coach 1's clients (memberships select, coach_clients, sessions, requests); captain/owner of G sees none of A's coaching sessions or shared solo sessions; coach 1 can't read A's sessions logged in G.
    - solo sharing: off → coach 1 can't read A's solo sessions; on → only sessions finished after `share_solo_since`; off again → none; only the member can switch it; refused on a gym-kind membership.
    - current stay: after A leaves, coach 1 reads none of A's coaching sessions; after A is re-accepted, coach reads only sessions finished after the new `joined_at`; A still reads all their own sessions.
    - contact phone: owner sets it (Arabic digits normalised), `bad_phone` for junk/injection strings/too long; A, B, coach 2 and G staff can't select the column (`42501`); coach_clients returns it.
    - close_coaching: ends clients, cancels requests, revokes link, copies the plan only when no personal plan exists; afterwards account deletion of the coach is no longer blocked (`private.account_deletion_blockers` or whatever 0011 uses).
    - hostile input: names/phones with `'; drop table`, emoji, 10 KB strings, control characters, nulls.
    - realtime: a request insert writes a `realtime.messages` row on `gym:` and `person:` topics with payload kind `requests` (follow realtime_signals.test.sql).
21. Run every existing test file too and make sure nothing new fails (only the 3 known harness failures).

## Docs
22. `docs/features/gym_accounts_backend.md`: a new section "Online coaching (migration 0054, C1a)" like the "Captain email invites" section: tables, RPC table (who / does / errors), the link code, limits, what's refused for coach spaces, tests. Keep it factual.

## Done when
- `/opt/azm-pg/run.sh supabase/tests/*.test.sql` → only the 3 known failures.
- `deno test` in `supabase/functions/redeem_invite` passes (or you say why it couldn't run); `deno fmt --check` and `deno lint` there if available.
- `flutter test test/security/supabase_backend_test.dart` if flutter is available (`fvm flutter` or `flutter`); else say so.
- `git status` shows only: the migration, the 3 test files, redeem_invite changes, the doc.

## Don't
Commit, push, open PRs, touch `lib/`, `dashboard/`, `website/`, edit existing migrations, weaken or skip any existing test, put secrets anywhere, log codes/phones.

## Report
Files changed, the exact test commands and results (counts), anything you deviated from and why, anything left undone.
