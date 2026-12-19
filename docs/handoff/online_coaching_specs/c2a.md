# C2a build spec: weekly check-ins, the server

Repo 3shmawi/gym_tracker. Worktree `/home/user/wt-c2a`, branch `claude/coach-c2a-checkins`, from the latest `origin/main` (has C1a–C1d: migrations up to 0057). Read `CLAUDE.md` first. Do **not** commit or push. Report at the end.

Design: `docs/designs/online_coaching.md` §6.2, §7, §8, §9.2, §10 (read them). Body progress is in `supabase/migrations/0055_body_progress.sql` (body_entries, body_photos, body_shares, `private.can_see_body`, `private.can_see_body_object`, storage policies on bucket `body-photos`). Coaching is in 0054 (`coach_spaces`, `private.is_coach_gym`, `private.coach_can_read`, `private.i_own_coach`, `private.memberships_coach_only`, `public.realtime_signal`), 0056, 0057 (`coach_join_claim` = the pattern for a push claim).

## Adaptation to body progress as built (write this into the design doc, §7 and §6.2, as "As built (C2a)")
Body progress landed with **per-membership shares** and a Storage select policy, so check-ins do **not** need the `coach_photo` Edge Function from §7.3:
- A check-in can carry **one body entry** of the client (`entry_id`). The server copies that entry's numbers into `coach_checkins.body` (a snapshot; later edits or deletion of the entry don't change it). The client never sends numbers to `submit_checkin`.
- A check-in can carry **0–3 photo ids** (the client's own live `body_photos`). The coach opens them with Storage signed URLs (the dashboard, C2b), allowed by extending `private.can_see_body_object(name)`: it is also true when the photo id (file name without `.jpg`) is in `photo_ids` of a check-in whose membership `private.coach_can_read` allows. So a coach sees only the photos put in a check-in, not the client's other photos, and only while the client is active. Nothing else in 0055 changes (same `allow_any_operation` limit to sign/get_authenticated stays on the staff select policy — read it; the new path must go through the same policy, so put it inside `can_see_body_object`).
- Deleting or tombstoning a photo removes its id from every `coach_checkins.photo_ids` (trigger on `body_photos` after update of `deleted_at` / after delete).

## Migration `supabase/migrations/0058_coach_checkins.sql`
(Use the next free number if 0058 is taken; say so.) Docs-read line with date at the top like 0056.

1. `coach_spaces.checkin_day smallint not null default 5 check (checkin_day between 0 and 6)` (Postgres `extract(dow)`: 0 = Sunday … 5 = Friday). `memberships.checkin_weekday smallint check (between 0 and 6)` nullable (null = the space's day), **no grant** to clients (follow how 0054 kept `contact_phone` out of grants; check `memberships` column grants), and add it to `private.memberships_coach_only` (only a trainee in a coach gym may have it). `memberships.checkin_reminded_week date` (server-only, no grant), same trigger rule.
2. `private.coach_zone(p_gym uuid) returns text`: `coach_spaces.time_zone`, default `'Africa/Cairo'`.
3. `private.checkin_week(p_membership uuid, p_at timestamptz) returns table(week_start date, due date, opens timestamptz, closes timestamptz)`: the due day = the membership's weekday (or space default). Week is Saturday–Friday in the coach zone (same as 0047). `due` = the date in the current Sat–Fri week (by local date of p_at) whose dow = the due weekday; but the window may spill into the next week, so return the week whose window contains `p_at` if any (check the current week's and the previous week's windows), else the current week's (not yet open or already closed). Window: `due 00:00 local` to `due + 2 days 23:59:59.999 local` (store as timestamptz). Pure and stable; unit-test it in pgTAP across a DST-free zone and a week boundary (due Friday → open Fri, Sat, Sun; due Saturday → week_start = that Saturday).
4. Table `public.coach_checkins`:
   ```
   id uuid pk default gen_random_uuid(),
   gym_id uuid not null, membership_id uuid not null,
   person_id uuid not null references people on delete cascade,
   week_start date not null,
   submitted_at timestamptz not null, updated_at timestamptz not null,
   mood smallint not null check 1..5, energy/sleep/hunger smallint null check 1..5,
   adherence smallint null check (between 0 and 100 and adherence % 10 = 0),
   notes text null check (char_length between 1 and 1000, no control chars except \n),
   entry_id uuid null, body jsonb null check (pg_column_size(body) <= 4096),
   photo_ids uuid[] not null default '{}' check (cardinality <= 3),
   coach_reply text null check (1..1000, same char rule), replied_at timestamptz,
   seen_by_coach_at timestamptz,
   unique (membership_id, week_start),
   foreign key (gym_id, membership_id) references memberships (gym_id, id) on delete cascade
   ```
   (Check memberships has unique (gym_id, id); 0054's coach_join_requests or 0048 shows how a composite FK was done.) Indexes for (gym_id, week_start) and (person_id). RLS on; revoke all from anon, authenticated; grant select to authenticated; policies: select where `person_id = private.current_person_id()` or `private.coach_can_read(membership_id)`. No insert/update/delete policy.
   Trigger: on `body_photos` tombstone/delete remove the id from `photo_ids` (array_remove) for that person's check-ins.
5. RPCs (security definer, `set search_path = ''`, revoke public/anon, grant authenticated), answers `jsonb {ok, error?}` like 0054's coach RPCs, errors as words:
   - `submit_checkin(p_membership uuid, p_payload jsonb)`: caller's own active trainee membership in a coach gym, else `not_found`. Window open now (`checkin_week`), else `closed` (with `opens` in the answer when not yet open). Payload keys only: `mood` (required int 1–5), `energy`, `sleep`, `hunger` (int 1–5 or null), `adherence` (int 0–100 step 10 or null), `notes` (string or null; trim; empty → null; ≤1000; no control chars except `\n`), `entry_id` (uuid or null: a live `body_entries` row of the caller, measured within the last 10 days, else `invalid_entry`), `photo_ids` (array ≤3 of distinct uuids: live `body_photos` of the caller, else `invalid_photos`). Unknown key, wrong JSON type (string "3" for mood, float 2.5, NaN-like strings, nested objects) → `invalid`. Builds `body` from the entry server-side: `{v:1, measured_at, weight_kg, body_fat_pct, muscle_kg, waist_cm, chest_cm, hips_cm, arm_cm, thigh_cm, neck_cm, body_water_kg, visceral_fat, bmr_kcal, inbody_score, kind}` (only non-null fields; no note). Insert, or update the same week's row (keeps id, `submitted_at`; sets `updated_at`; keeps the coach's reply). Rate: ≤ 20 submits per membership per day (`too_many`; use a simple count on updated rows or a small counter — keep it simple, e.g. reuse a pattern from 0054 rate limits). Real-time: `realtime_signal('gym:' || gym_id, 'checkins')`. Answer `{ok, id, week_start}`.
   - `stop_sharing_checkin(p_checkin uuid, p_what text, p_photo uuid default null)`: caller's own check-in (any time, even closed or after leaving); `p_what` in `body` (sets entry_id and body null) or `photo` (removes that id) or `all`; else `invalid`.
   - `reply_checkin(p_checkin uuid, p_text text)`: `coach_can_read(membership)` and caller is the owner of that coach gym (`private.i_own_coach` or equivalent), else `not_found`; text trimmed 1–1000, same char rule, else `invalid`; sets `coach_reply`, `replied_at`; also sets `seen_by_coach_at` if null. Real-time `person:<person_id>` kind `checkins` (check how 0054 builds the person topic). Empty text clears the reply? No: refuse (`invalid`).
   - `mark_checkin_seen(p_checkin uuid)`: coach (same check), sets `seen_by_coach_at = now()` if null. Idempotent.
   - `set_checkin_day(p_membership uuid, p_weekday int)`: coach of that active client; 0–6 or null (= space default); else `invalid`.
   - `set_space_checkin_day(p_gym uuid, p_weekday int)`: owner of the coach space; 0–6.
   - `coach_week_checkins(p_gym uuid) returns table(membership_id, week_start, due date, state text, checkin_id uuid)` for the coach's "This week": per active client: `submitted` / `open` (window open, nothing yet) / `not_yet` (before window) / `missed` (window closed, nothing). Owner only; others get no rows.
   - `my_checkin_state(p_membership uuid) returns jsonb`: for the client: `{ok, week_start, due, opens, closes, open bool, submitted bool, checkin_id}`.
6. Reminder push queue (sent by `notify_members`, like 0057):
   - `public.checkin_reminder_claim(p_limit int default 50) returns table(membership_id uuid, gym_id uuid, coach_name text, tokens jsonb)`, service_role only: active trainee memberships in non-deleted coach gyms where the local time (coach zone) is on the due date and ≥ 10:00 and the window is open, nothing submitted for that week, and `checkin_reminded_week is distinct from week_start`; sets `checkin_reminded_week = week_start` as the claim (once per week; a failed send is not retried — say so in a comment). Tokens like 0057 (person's push_tokens with lang). Limit clamp 1..200.
   - No result function needed except dead tokens: `public.checkin_reminder_result(p_dead_tokens text[])` deletes dead tokens. service_role only.
7. Deletion/retention: check-ins go with the membership row (cascade) and with the person. When a client leaves, the coach loses access (coach_can_read) and the client keeps their check-ins and replies (Q11). Confirm `account_deletion_blockers` needs nothing.

## Edge function
- `supabase/functions/notify_members/checkin_reminders.ts` (+ test), like `coach_joins.ts`: title `Coach <name>` / `الكوتش <name>` (cut 60), body en `Time for your weekly check-in`, ar `وقت المتابعة الأسبوعية`; data `{type: "checkin_due", gym_id, id: membership_id}`; same apns/android blocks; counts-only log. Wired into the drain in `index.ts` (after coach joins, own try block) and into `desk_api`'s `admin_push` sweep (optional dep, like `drainCoachJoins`). Deno tests as CI runs them (read `.github/workflows` for flags). Deno is in `/tmp/claude-0/s/220616256687/scratchpad/deno/`.
- App handling of `checkin_due` taps is **not** in this PR (C2c); the app's `PushNewsTap.tryParse` ignores unknown types — verify, and say so in the doc.

## Tests (pgTAP, new `supabase/tests/coach_checkins_rls.test.sql` and `supabase/tests/coach_checkins.test.sql`)
Personas like `online_coaching.test.sql` (copy its fixture setup): coach A with clients C1, C2; coach B; client of both; a gym owner G with the same person as a trainee; anon.
- RLS: anon nothing; authenticated can't insert/update/delete; C1 reads own only; coach A reads C1's, not B's clients'; coach A after C1 leaves reads nothing; gym owner G can't read a coach check-in of a shared person; coach B can't read A's.
- submit: window closed/not open → `closed`; open → ok; second submit same week updates (same id, reply kept); hostile payloads (unknown key, `"mood":"3"`, `2.5`, 6, 0, notes 1001 chars, control chars, `\u202e`? — decide: bidi controls count as control? `[[:cntrl:]]` doesn't match U+202E; also refuse `[\u200e\u200f\u202a-\u202e\u2066-\u2069]` like C1c's name rule), another person's entry/photo, a tombstoned photo, 4 photos, duplicate ids → right errors; body snapshot equals the entry's numbers and has no note; editing the entry afterwards doesn't change the snapshot.
- Photos: Storage select through `can_see_body_object` — coach A can see a photo in C1's check-in; cannot see C1's other photo; cannot after C1 leaves; coach B never; stop_sharing removes it; tombstoning the photo removes the id.
- reply/seen/set day: only the coach owner; captain? (coach spaces have no captains — 0054 refuses them; one assertion that a non-owner gets not_found).
- `checkin_week` boundaries; `coach_week_checkins` states; `my_checkin_state`.
- Reminder claim: only due day ≥10:00 local, once per week, not if submitted, tokens only for that person, anon/authenticated can't call (42501). Fake time by setting the membership's weekday relative to `now()` in the zone, since now() can't be faked; or factor the claim core into `private.checkin_reminder_due(p_at timestamptz)` that the public claim calls with now(), and test the private one with fixed times (preferred).
- Real-time: use the pattern from `online_coaching.test.sql` (in-transaction replacement of `public.realtime_signal` recording into a temp table), not `realtime.messages`.
- `supabase/tests/staff_permissions.test.sql` #17 lists memberships columns: add the new ones if it fails.
Run: `REPO=/home/user/wt-c2a /opt/azm-pg/run.sh supabase/tests/<files>` and once the whole `supabase/tests/*.test.sql` (only `followup_list` #145 and `report_range` #83 may fail; they fail on main here too).
Also run `flutter test test/security/supabase_backend_test.dart` (`export PATH=/opt/flutter/bin:$PATH`; `flutter pub get`) — it checks every table has RLS + a `*_rls.test.sql`.

## Docs
- `docs/designs/online_coaching.md`: "As built (C2a)" notes in §6.2 and §7 (the adaptation above; no `coach_photo` function; one entry per check-in; reminders through the 10-minute `admin_push` sweep, not an hourly job; the coach's daily Web Push count is left for C2b).
- `docs/features/online_coaching.md`: status table rows C2a (this PR), C2b web, C2c app; the RPC list; the flag stays off until the lawyer review (spec Q13).
- `docs/security.md` online coaching section: check-ins (who reads, the photo path, stop sharing, input rules, reminder claim service_role only).
- `docs/features/gym_accounts_backend.md`: migration 0058.
- `docs/designs/realtime.md`: kind `checkins` on `gym:` and `person:`.
- `docs/decisions/push_notifications.md`: `checkin_due`.

## Done when
pgTAP new files pass and the full suite has only the two known failures; Deno `notify_members` and `desk_api` pass (fmt, lint, test as CI); `supabase_backend_test.dart` passes. Report files, counts, deviations.
