# Feature: gym accounts — backend

> Step 2 of the delivery plan in [`../decisions/gym_accounts.md`](../decisions/gym_accounts.md) §13.
> No screen yet: this is the database, the Edge Function and the owner's
> invite tool the app and the dashboard will use.

## What it does
- **Gyms, people, memberships, plans, invites** with Row Level Security on
  every table, so a trainee reads only their own rows, a captain only their
  own gym's, and the `anon` role nothing.
- **`redeem_invite`** (Edge Function): the trainee's app sends the code from
  the QR (or typed) together with its install id; the function checks it and
  links the trainee to the gym.
- **`scripts/make_invites`** (run by the owner on their own computer): creates
  N invites for a gym and prints a PDF of QR cards.

## Files
| What | Where |
|---|---|
| Tables, helpers, RLS: gyms, people, memberships, `leave_gym` | `supabase/migrations/0005_gym_accounts.sql` |
| Invites, attempts, pepper, `create_invite`, `revoke_invite`, `admin_create_invites`, `redeem_invite_core` | `supabase/migrations/0006_gym_invites.sql` |
| Plans and `save_plan` (server-side `PlanLimits`) | `supabase/migrations/0007_gym_plans.sql` |
| The 5-day template's real days 4 and 5: stored plans whose days 4/5 are still untouched copies of days 1/2 get them (`private.template_days_upgrade`, one-off update, version + 1) | `supabase/migrations/0018_template_days_4_5.sql`, `supabase/tests/template_days_4_5.test.sql` |
| `gym-logos` Storage bucket and its policies | `supabase/migrations/0008_gym_logos_storage.sql` |
| Gym settings (`gyms` update) and logo writes are owner-only (`private.i_own`) | `supabase/migrations/0020_gym_settings_owner_only.sql`, `supabase/tests/gym_settings_owner_only.test.sql` |
| Gym brand colour: `gyms.brand_color` (`#rrggbb`, lower case, not black / white / grey; null = Azm colours), owner writes, members read, and the join answer carries it | `supabase/migrations/0021_gym_brand_color.sql`, pgTAP `supabase/tests/gym_brand_color.test.sql` (62), spec [`../designs/gym_brand_colours.md`](../designs/gym_brand_colours.md) |
| Backup of a member's own training: `ensure_person()`, `save_personal_plan()`, `personal_state` + `save_personal_state()`, `delete_my_backup()`, a 20,000-workout cap on every insert, `import_solo_data` cap 1000 → 20000 | `supabase/migrations/0022_personal_backup.sql`, pgTAP `supabase/tests/personal_state_rls.test.sql` (68), [`backup.md`](backup.md) |
| Gym logo version: `gyms.logo_updated_at`, set only by the trigger `gyms_touch_logo` (`private.touch_gym_logo`) on every write that names `logo_path` (a logo replaced at the same path still gets a new version), null with no logo, back-filled for existing logos; members read it, nobody writes it; the join answer carries it | `supabase/migrations/0023_gym_logo_version.sql`, pgTAP `supabase/tests/gym_logo_version.test.sql` (24), spec [`../designs/gym_logo.md`](../designs/gym_logo.md) |
| pgTAP, one file per table (+ redeem and storage) | `supabase/tests/*_rls.test.sql`, `redeem_invite.test.sql`, `gym_logos_storage.test.sql` |
| Edge Function | `supabase/functions/redeem_invite/` (`index.ts` wiring, `handler.ts` HTTP layer, `validate.ts` input checks, Deno tests next to them) |
| Review sign-in for App Review: tables `review_sign_in` / `review_sign_in_attempts`, `review_sign_in_start`, `review_sign_in_check` (secret key only), owner-only `admin_rotate_review_code`, `admin_disable_review_code`, `review_sign_in_status`; `purge_invite_attempts()` also purges its attempts; Edge Function `supabase/functions/review_sign_in/` (public, `verify_jwt = false`) | `supabase/migrations/0034_review_sign_in.sql`, pgTAP `supabase/tests/review_sign_in_rls.test.sql` and `review_sign_in_attempts_rls.test.sql`, spec [`../designs/review_sign_in.md`](../designs/review_sign_in.md), [`../security.md`](../security.md) |
| Invite tool | `scripts/make_invites/` (`run.sh`, `make_invites.py`, tests, hash-pinned `requirements.txt`) |
| Static guards | `test/security/supabase_backend_test.dart` |

## Data model (short; the full table is in the decision doc §3)
- `gyms` — name, `logo_path` (`<gym_id>/logo.png|jpg|jpeg` in `gym-logos`),
  `history_after_end` (`readable` | `locked`), `is_demo`, `deleted_at`.
- `people` — one per auth user (`auth_user_id`, cascade on user deletion).
- `memberships` — gym, person (null until redeemed), role, status
  (`pending` → `active` → `ended`), three permission flags (trainees only;
  *edit plan* implies *edit targets*).
- `invites` — **`code_hmac` only** (HMAC-SHA256 with a pepper in Supabase
  Vault; the column that would hold a code does not exist), kind `join` |
  `recover`, `expires_at` ≤ 7 days, `used_at`, `bound_install_id`,
  `revoked_at`, `created_by`. Managers can list invites but the hash column
  is not granted to anyone: use explicit column lists, not `select *`.
- `invite_attempts` — throttle and audit rows (hashed address). No policies:
  nobody reads it through the API. Purged after 30 days.
- `plans` — one per membership: `body` (the on-device `WorkoutPlan` JSON),
  `version`, `updated_by` (a membership id); since 0019 also `template_id`,
  `template_version` (nullable, set only by `apply_plan_template`; the app
  doesn't read them).
- `plan_templates` (0019) — a gym's plan templates: `name` `{ar, en}`, `body`
  (checked by `private.plan_problem`), `version` (grows with the body),
  `created_by` / `updated_by` (memberships, set by the trigger); ≤ 50 per gym.
  Only the gym's managers (permanent session) read and write.

## Who can do what
| | anon | trainee | captain of **another** gym | captain / owner |
|---|---|---|---|---|
| read gyms, memberships, plans | nothing | own | nothing of this gym | their gym's |
| change permissions, end a member | no | no (only `leave_gym` on themselves) | no | trainees (captain) / anyone but the last owner (owner) |
| invites | no | no | no | list, `create_invite`, `revoke_invite` for trainees (owner: also captains) |
| save a plan | no | `save_plan` within their flags | no | `save_plan`, always succeeds (captain wins) |

- Anonymous **sessions** (trainees) never count as managers: `private.is_staff` (behind `private.can` / `can_for`, migration 0028; it replaced `i_manage`)
  requires a permanent JWT (`is_anonymous` not true). A captain must add an
  email first.
- Everything is proven by pgTAP: anon, a trainee, another trainee of the same
  gym, a captain of another gym, the same captain on an anonymous session and
  the owner.

## RPCs
| Function | Who | Does |
|---|---|---|
| `create_invite(membership_id, kind)` | manager (permanent session) | returns `{invite_id, code, expires_at}`; **the code is shown once**; unused older invites of that member are revoked |
| `revoke_invite(invite_id)` | manager | sets `revoked_at` |
| `leave_gym(membership_id)` | the member | ends their own membership |
| `save_plan(membership_id, base_version, body)` | member (with flags) or manager | validates `PlanLimits`; errors `forbidden` (42501), `invalid_plan: <why>` (22023), `plan_changed` (P0001). The base version is checked for trainees only; a manager's save always wins |
| `apply_plan_template(membership_id, template_id, base_version)` (0019) | owner (anyone), captain (trainees) | checks the template is the member's gym's and `base_version` equals the stored version (0 = no plan) — else `forbidden` / `plan_changed` — then calls `save_plan` with the template body and sets `template_id` / `template_version` |
| `admin_create_invites(gym, count, names, flags…)` | **secret key only** | N pending trainee memberships + N invites in one transaction |
| `redeem_invite_core(auth_user, code, install_id, ip)` | **secret key only** (the Edge Function) | the single transaction behind `redeem_invite` |
| `purge_invite_attempts()` | secret key only | deletes attempts older than 30 days |

## Edge Function `redeem_invite`
`POST /functions/v1/redeem_invite`, `Authorization: Bearer <the user's access
token>` (anonymous or permanent), `Content-Type: application/json`:
```json
{ "code": "ABC234", "install_id": "<uuid generated at first launch>" }
```
Exactly these two fields; anything else is `400`. The code is trimmed and
upper-cased; only the 31-letter alphabet (`A-H J K M N P-Z 2-9`) is accepted, as 6
characters (one-time codes) or 8 (a coach's reusable link).

The session is **not** minted here (gym_accounts.md §6): the app calls
`signInAnonymously()` first (with a CAPTCHA token), keeps that session, and
redeems with it. The function links *that* auth user to a `people` row (or
reuses the existing one) and activates the membership.

| Status | Body | Meaning |
|---|---|---|
| 200 | `{ok:true, gym:{id,name,logo_path,logo_updated_at,history_after_end,brand_color}, membership_id, role, permissions:{edit_targets,edit_plan,build_own_plan}}` | joined (the same phone retrying gets the same 200) |
| 202 | `{ok:true, requested:true, request_id, coach:{id,name,logo_path,logo_updated_at,brand_color}}` | a coach's link: a join request was made (or the open one returned), nobody joined yet (C1a, below) |
| 400 | `invalid_request` | wrong types, extra fields, bad characters or length |
| 401 | `unauthorized` | no valid session |
| 404 | `not_found` | unknown code (or deleted gym, or a code that no longer fits its member) |
| 409 | `used` / `conflict` / `requests_full` | already used by another phone / this person is already in this gym or has another identity / the coach has 50 open requests |
| 410 | `revoked` / `expired` | ask the captain for a new code |
| 413 / 415 / 405 | | body over 1 KB / not JSON / not POST |
| 429 | `throttled` + `Retry-After: 600` / `too_many_requests` | too many wrong attempts / 3 join requests in 24 hours (no `Retry-After`) |
| 500 | `server_error` | nothing else is revealed |

The app shows friendly messages; none says whether a code ever existed beyond
these reasons.

**Rate limit** (in Postgres, so it is shared by every function instance): ≤ 10
failed attempts per hour per auth user, ≤ 30 per hour per address (HMAC of the
address, kept 30 days), and a global pause when more than 200 attempts fail in
10 minutes. Throttled calls are not recorded, so a lock ends by itself. With
a 29.7-bit code, one address gets ≤ 30 guesses an hour (≈ 3 × 10⁻⁸ of the
space); a botnet is stopped by the global breaker. The breaker is a
deliberate trade-off: someone can pause joining for ten minutes by failing
200 times; the decision doc's CAPTCHA fallback needs a Turnstile secret that
is not set up yet (see "Not done").

**Never logged:** codes, install ids, tokens, addresses. The only log lines
are fixed texts and a database error *code* (tested).

## Make the QR cards (owner, on your computer)
```bash
export SUPABASE_URL=https://<project-ref>.supabase.co
export SUPABASE_SECRET_KEY=…          # from your password manager
scripts/make_invites/run.sh --gym <gym-uuid> --count 20 --edit-targets
```
- `--names names.txt` (one name per line), `--logo logo.png` (else the gym's
  logo from Storage), `--out cards.pdf` (default `~/azm-invites/…`, mode 0600,
  refused inside the repo), `--edit-targets` / `--edit-plan` /
  `--build-own-plan` for the permissions.
- `--dry-run --count 6` draws sample cards without touching any server.
- Four cards per A4 page: QR (error correction **H**, logo box ≤ 20 % of the
  QR's side, checked by decoding every QR again), the manual code, the link
  `https://azmm.pages.dev/join/<code>` and English + Arabic instructions.
- The link is the **path** form `https://azmm.pages.dev/join/<code>` that the
  apps already claim (decision doc §2 #3); the earlier `?c=<code>` spelling
  is not used.
- Codes exist only on the PDF. Print it, delete it, never send or upload it.
  Lost a card: revoke that invite and make another.
- It refuses to run when `CI` or `GITHUB_ACTIONS` is set and never prints the
  key or a code. Details: `docs/security.md`.

## Tests
- `supabase test db` — pgTAP (CI `security` job): 313 assertions across
  `gyms`, `people`, `memberships`, `invites`, `invite_attempts`, `plans`,
  `redeem_invite_core` (hostile codes, replay, expiry, revoke, conflict,
  recover, 40-guess brute force, per-address and global breaker) and the
  logo bucket.
- `deno test` in `supabase/functions/redeem_invite/` — input parsing (wrong
  types, huge strings, unicode look-alikes, `__proto__`), the HTTP layer
  (statuses, replay, brute force, methods, auth), and that nothing secret
  reaches the log.
- `python -m unittest discover -s scripts/make_invites` — QR decodes with the
  logo at three sizes, refuses > 20 %, hostile arguments/logos/names, no
  secret printed, invites revoked if the PDF cannot be made.
- `flutter test test/security/supabase_backend_test.dart` — RLS on every
  table, a pgTAP file for each, definer functions pin `search_path` and are
  closed to anon, no literal Vault secret, the function logs nothing.

## Part 2: sessions, solo import, demo gym, account deletion
Migrations 0009–0011, Edge Function `delete-account`, `make_invites --demo`.

| Piece | What it does |
|---|---|
| `workout_sessions` | A person's history: `client_id` (unique per person), `gym_id` / `membership_id` (null = solo), `day_id`, `finished_at`, `sets` (validated: ≤ 500 sets, weight 0–1000, reps 0–1000, ids `[A-Za-z0-9_-]{1,64}`, ≤ 64 KB). RLS: a person reads, logs, edits and deletes their own; **staff read only their gym's sessions, only while that member is active, never solo ones**; a `locked` gym hides an ended member's gym sessions from them (never deletes). The app has no session id or start time, so `client_id` is a hash of the session's content and `started_at` does not exist. |
| `personal_plans` | The person's own plan (the solo plan moved into the account). Read-only for clients. |
| `import_solo_data(sessions, plan)` | Moves solo data in chunks of ≤ 50: all-or-nothing per call, idempotent (same `client_id` = skipped), sessions stay solo, the plan is never overwritten, ≤ 1000 solo sessions per person. Returns `{imported, skipped, plan_saved, solo_total}`; the app keeps its local copy until `solo_total` matches. Needs a person (the member has joined a gym). |
| Demo gym | `invites.kind = 'demo'`: reusable, no expiry, only for a gym with `is_demo`, gives a trainee membership with all permissions; `admin_create_demo_invite(gym)` (secret key) makes and **rotates** it; `wipe_demo_data()` clears the demo gym's sessions and plans nightly; `schedule_maintenance()` schedules both daily jobs once `pg_cron` is on. |
| `delete-account` | `POST /functions/v1/delete-account` with `{"confirm": "delete"}` and the user's token: deletes the caller (never an id from the body). `409 last_owner` (with the gym names) while they are the only owner of a gym with members; `200` also when already deleted (a retry is safe). Cascade: `auth.users → people → memberships, workout_sessions, personal_plans`; audit columns (`created_by`, `ended_by`) are set to null. A database trigger refuses to cascade away the last owner as a second line of defense. |

Making the demo card (App Review notes need a code and a sample QR):
```bash
export SUPABASE_URL=https://<project-ref>.supabase.co
export SUPABASE_SECRET_KEY=…
scripts/make_invites/run.sh --demo --gym <demo-gym-uuid>
```
It writes one PDF (never in the repo), revokes the previous demo code and
prints no code. Procedure and rotation: `docs/release.md` → "Demo gym for App Review".

Tests: `supabase/tests/workout_sessions_rls`, `personal_plans_rls`,
`import_solo_data` (hostile chunks, retry, resume, atomicity, cap),
`demo_invites`, `account_deletion` (161 assertions); Deno `delete-account`
(12); Python `--demo` (4).

## Cardio (migration 0067)
Design: [`../designs/cardio_logging.md`](../designs/cardio_logging.md). The app
plans and logs it (PR 2, behind the flag `cardio`). No new table, grant or
policy.
- `plan_problem` takes `unit: "cardio"` with `secs` (1–36000), `meters`
  (1–300000) or both, `dist: "m"`, `reps` 1; `sets_problem` takes `secs` and
  `meters` on a set, which then has weight 0 and reps 1.
- `private.keep_cardio(stored, sent)`: an exercise sent without `unit: cardio`
  whose stored one (same day and exercise id) is cardio gets `unit`, `reps` and
  the targets back. `save_plan` (every writer) and `save_personal_plan` use it
  and check the merged body again.
- `member_exercise_progress` ends with `cardio_secs`, `cardio_meters`,
  `is_cardio`.
- Tests: `supabase/tests/cardio.test.sql`.

## Set effort and warm-ups (migration 0069)
Design: [`../designs/set_effort.md`](../designs/set_effort.md). No new table,
grant or policy. Nothing writes these keys until the app (PR E2, behind the
flag `set_effort`) and the web editor (PR E4) do.
- `sets_problem` takes `rir` (0–5 reps left, 5 = 5 or more) or `warmup`
  (only `true`) on a set, never both and never on a cardio round.
- `plan_problem` takes `target_rir` (0–5) on kg, plate and reps exercises.
  It follows `coach_note`: `keep_coach_fields` puts the stored one back into a
  client's save, and `strip_coach_fields` drops it from templates and ended
  memberships. It goes when the unit becomes seconds or cardio.
- `member_session_stats` and `member_exercise_progress` leave warm-ups out of
  every figure and end with `warmup_sets`; the second also has `rir_at_top`.
- Tests: `supabase/tests/set_effort.test.sql`.

## Plan templates (migration 0019, dashboard D4)
Design: [`../designs/plan_templates.md`](../designs/plan_templates.md).
Backward compatible: a new table, two nullable columns on `plans`, one new
RPC; `save_plan` and the plan JSON are unchanged. pgTAP:
`supabase/tests/plan_templates_rls.test.sql` (56 checks: every role, body and
name rules, hostile input, stamps and versions, the RPC, delete keeps plans,
the 51st template). Checked on 2026-11-10 against a local PostgreSQL 16 with
stand-ins for Supabase's `auth`, `vault`, `storage`, `cron` schemas and the
pgTAP functions used (all 21 pgTAP files pass there, 56/56 for this one); the
real check is CI's `supabase test db`.

### Captain email invites (migration 0030, PR 2 of gym_staff_roles)

Captains are added by email, not by a printed code. Owners only.

| Function | Who | Does | Errors |
|---|---|---|---|
| `invite_captain(p_gym, p_name, p_email, p_permissions, p_all_trainees, p_trainees)` returns the membership id | owner | a pending captain row with the email, permissions, scope, 7 days | `42501 forbidden`; `22023` `invalid_name` (1-40), `invalid_email`, `invalid_permissions`, `invalid_trainees`; `23505` `already_member`, `already_invited`; `23514` `too_many_pending_invites` (20), `invite_rate_limited` (30 sends a day) |
| `captain_invites(p_gym)` | owner | the gym's pending invites: membership id, email, sent, expires | `42501` |
| `resend_captain_invite(p_membership)` returns the new expiry | owner | another 7 days; counts as a send | `42501`; `22023 invalid_membership`; `23514 invite_rate_limited` |
| `revoke_captain_invite(p_membership)` | owner | ends a pending captain (also an old one added with a code); ended is a no-op | `42501`; `22023 invalid_membership` |
| `my_captain_invites()` | the invitee | their pending, unexpired invites: gym, inviter, expiry; no rows (no error) unless the session is permanent and `auth.users.email_confirmed_at` is set | none |
| `answer_captain_invite(p_membership, p_accept)` | the invitee | accept (creates the person if needed, idempotent) or decline | `42501` (not a confirmed permanent session); `22023` `invalid_answer`, `invite_not_found` (same answer for every kind of "not yours"), `invite_expired`; `23505 already_member` |

The email lives in `memberships.invited_email` (citext) with `invite_sent_at`
and `invite_expires_at`, only on a pending captain row; the shape trigger
clears them when the row is accepted, declined or revoked. The three columns
are in no grant: only `captain_invites` (owner) reads them. The invitee is
proven by `auth.users`, never by a claim or a parameter. The insert policy now
allows trainees only; `create_invite` refuses captain rows. Captains who joined
with a code before the migration stay; pending ones can be revoked.

### Activity log (migration 0031, PR 3 of gym_staff_roles)

`gym_activity` (id, gym_id, at, actor_membership_id + actor_role,
kind, target_membership_id, details): one row per staff action, owner read
only (`private.i_own`), no insert/update/delete/truncate for anyone but the
definer functions. `details` is a small object (at most 2 KB) with ids and
counts only, never names, emails or codes. Both membership columns are
`on delete set null`, so a row outlives the people in it.

`private.log_activity(gym, kind, target, details, actor)` is the only writer
(security definer, executable by nobody). It does nothing for the demo gym,
without a current person (service role, cron, wipe), when the caller is not
an active owner or captain of the gym, or while `azm.activity_suppress` is
`on`. The optional `actor` is used once: a decline, where the pending captain
row is the actor.

Where each kind is written:

| Kind | Written by |
|---|---|
| `member_added/ended/renamed/permissions_changed/role_changed` | row trigger on `memberships` (one row per kind that changed; joining is not logged) |
| `staff_access_changed` | `set_staff_access` (counts), or statement triggers on `captain_trainees` (owner's list toggle) |
| `captain_invited/_invite_resent/_invite_revoked/_invite_declined/_joined` | `invite_captain`, `resend_captain_invite`, `revoke_captain_invite`, `answer_captain_invite` |
| `plan_saved` | `save_plan` (staff on a trainee) |
| `plan_template_applied` | `apply_plan_template` (suppresses `save_plan`'s row) |
| `template_created/updated/deleted` | statement triggers on `plan_templates` |
| `exercise_pictures_saved` | statement triggers on `gym_exercise_images` (`set_gym_exercise_images` keeps its delete half quiet: one row) |
| `exercise_video_set/removed` | row triggers on `gym_exercise_videos` |
| `invite_created/invite_revoked` | `create_invite`, `revoke_invite` |
| `gym_settings_changed` | row trigger on `gyms` (name, logo_path, history_after_end, brand_color) |

RPCs that write several tables set `azm.activity_suppress` to `on` (a
transaction-local setting), write, set it `off` and log once. `add_trainee`
does the same around the captain-list row. `purge_gym_activity()` (service
role) deletes rows older than 365 days; `schedule_maintenance()` schedules it
daily (run it once more after the migration). Limit: tamper-proof against
dashboard users, not against the service role. Tests:
`supabase/tests/gym_activity_rls.test.sql`.

## Online coaching (migration 0054, C1a)

Design: `docs/designs/online_coaching.md` (D1, D2, D5, D6, D9, §6.1); where the
C1a build spec differs, the spec wins. Server and Edge Function only: no app,
no dashboard yet. A coach works from a **coaching space**, a `gyms` row with
`kind = 'coach'`: the coach is its owner, clients are trainee memberships.

**Tables** (both: RLS on, no policies, no grants for anon/authenticated, functions only)
- `coach_spaces` (`gym_id` pk): `coach_person_id` (null until the coach
  accepts; unique, so one space per person), `invited_email` (null after
  accepting), `time_zone` (must exist in `pg_timezone_names`, default
  `Africa/Cairo`), `max_clients` (1-1000, default 30), `link_paused`.
- `coach_join_requests`: `gym_id`, `person_id`, `display_name` (1-40),
  `status` (`pending|accepted|declined|cancelled|expired`), `decided_at`,
  `membership_id`. One open request per person and space. Expiry is lazy
  (`private.expire_coach_requests`: pending older than 14 days); the daily job
  `purge-coach-requests` (`purge_coach_requests()`, service role) expires them
  everywhere and deletes decided rows older than 90 days. A trigger signals
  real-time (`gym:` and `person:` topics, kind `requests`).
- Columns: `gyms.kind` (`gym|coach`, never changes: `22023 kind_fixed`; a
  coach space is always `history_after_end = 'readable'`),
  `memberships.contact_phone` (in **no** grant: the coach reads it through
  `coach_clients`), `memberships.share_solo_since` (select-granted, written
  only by `set_coach_sharing`). Both only on a trainee row of a coach space.
  `invites.kind` gains `coach_link`.

**Functions** (answers are `{ok:true,...}` / `{ok:false,error}` unless noted;
"owner" = active owner of that coach space on a permanent session)

| Function | Who | Does | Errors |
|---|---|---|---|
| `admin_create_coach_space(p_email, p_name)` | service role | gym `kind='coach'` + `coach_spaces` + a pending **owner** membership with the e-mail, 7 days | `invalid_name` (1-60), `invalid_email`, `already_coach` (a confirmed user with that e-mail owns a space) |
| `admin_resend_coach_invite(p_gym)` | service role | another 7 days | `not_found` |
| `my_captain_invites()` | the invitee | now has a column `kind` (`captain`, `coach`, or from 0077 `owner`) and, from 0077, `terms` (the version to accept; null for captains) | none |
| `answer_captain_invite(p_membership, p_accept)` | the invitee | also answers the pending owner row; accepting sets `coach_spaces.coach_person_id`; nothing is logged. From 0077, accepting an owner row raises `terms_required` for a gym, and for a coaching space once terms are published | `23505 already_coach` (row stays pending), `terms_required`, plus the old ones |
| `answer_owner_invite(p_membership, p_terms)` | the invitee | migration 0077: accepts a gym or coaching invite with the terms version ticked | `terms_changed`, plus the ones of `answer_captain_invite` |
| `create_coach_link(p_gym)` | owner | revokes the live link, makes a new one, `link_paused=false`; returns the **8-character code once** | `forbidden`, `rate_limited` (10 a day per space) |
| `pause_coach_link(p_gym, p_paused)` | owner | sets `link_paused` | `forbidden`, `invalid` |
| `coach_link_status(p_gym)` | owner | `{has_link, paused, created_at}`, never the code | `forbidden` |
| `coach_join_requests_list(p_gym)` | owner | open requests, oldest first, max 100 | `42501` (table function raises) |
| `coach_join_request_decide(p_request, p_accept)` | owner | decline, or accept: a trainee (`can_edit_targets` only), or re-activates the old row (new `joined_at`, sharing off, phone cleared, default flags) | `not_found` (missing or not yours), `already_decided`, `client_limit` (stays pending), `already_member` (request becomes `cancelled`), `invalid` |
| `my_coach_join_requests()` | the person | their last 20 requests, with the coach name | none |
| `cancel_coach_join_request(p_request)` | the requester | pending only | `not_found`, `already_decided` |
| `set_coach_request_name(p_request, p_name)` | the requester | pending only, 1-40, no control characters | `bad_name`, `not_found`, `already_decided` |
| `coach_clients(p_gym)` | owner | active and pending trainees: phone, `shares_solo`, `last_workout_at`, `has_plan` | `42501` |
| `set_client_phone(p_membership, p_phone)` | owner | strips spaces, dashes, brackets, converts Arabic digits, `^\+?[0-9]{6,19}$`; empty clears; logs `client_phone_set` without the number | `bad_phone`, `not_found` |
| `set_coach_sharing(p_membership, p_on)` | the member | `share_solo_since = now()` or null (already on stays on) | `not_found`, `not_coach`, `invalid` |
| `close_coaching(p_gym)` | owner | revokes the link and pauses it, cancels open requests, ends every client, copies the coach's plan to `personal_plans` for clients with none; logs `coaching_closed {ended}` | `forbidden` |

**The link code.** `invites.kind = 'coach_link'`: 8 characters of the same
31-letter alphabet (about 39.6 bits), HMAC only (`private.hash_invite_code`),
no expiry, no membership, never "used"; a new link revokes the old one;
`redeem_invite_core` accepts 6 or 8 characters. Opening it does **not** join:
it creates (or returns again) a join request. Order of answers: unknown ->
`not_found`; revoked or paused -> `revoked`; active member -> `conflict`; open
request exists -> the same request; 50 open requests in the space ->
`requests_full`; 3 requests by the person in 24 hours -> `too_many_requests`.
The client limit is checked when the coach accepts. Every attempt is recorded
in `invite_attempts` like the 6-letter codes, so the same throttles apply.

**Refused for a coach space.** `gym_desks` and `gym_pay_options` inserts
(`22023 not_a_gym`: desk, member requests, gym card and door code all need one
of those rows), `invite_captain` (`22023 not_supported`), `create_invite` on an
owner row, `leave_gym` for the owner (`22023 owner_cannot_leave`), a pending
owner outside a coach space (`23514`).

**Workout reads.** A restrictive select policy on `workout_sessions`
("coach sees the current stay only") hides, from everyone but the client, a
coach-space session finished before the membership's `joined_at`; sessions of
normal gyms and solo ones are untouched. A permissive policy ("coach reads
shared solo sessions") lets the coach read solo sessions finished after
`share_solo_since` while the client is active (`private.coach_can_read`).

**Also fixed here.** `public.realtime_signal` (0052) built its once-per-
transaction setting name from a hash that could start with a digit, which
`set_config` refuses; the error was swallowed, so about 10 in 16 topics never
sent a signal. 0054 re-creates it with a letter in front of the hash.

**Tests.** `supabase/tests/online_coaching.test.sql` (behaviour, isolation,
hostile input, real-time), `coach_spaces_rls.test.sql`,
`coach_join_requests_rls.test.sql`; Deno tests in
`supabase/functions/redeem_invite/` (8-character codes, the 202 shape, the
two new reasons).

## Online coaching, the app's part (migration 0056, C1c)
- `private.memberships_coach_role_fixed()` (BEFORE UPDATE trigger on
  `memberships`): changing `role` of a membership in a coach gym raises
  `22023 not_supported`. A coach space has the owner and trainees only; nothing
  else may be promoted or demoted there.
- `public.my_coaching(p_membership uuid)` (definer, stable; `authenticated`
  only): for the caller's own active trainee membership in a coach gym returns
  `{ok: true, shares_solo_since, contact_phone}`; for anything else
  `{ok: false, error: 'not_found'}`. It is the only way a client reads their
  own phone.
- Tests: `supabase/tests/coaching_app.test.sql`.

## Online coaching push (migration 0057, C1d)
- `coach_join_requests.notify_pending boolean` and `notify_claimed_at timestamptz` (server-only: the table has no
  client grant). `coach_join_request_decide` (0054 body) queues the push on an accept.
- `public.coach_join_claim(p_limit)` (definer, `service_role` only): the queue, a 10-minute claim, rows older than a
  day or not accepted dropped; returns `(id, gym_id, coach_name, tokens)`, tokens only while the person is an active
  trainee of the space. `public.coach_join_result(p_id, p_dead_tokens)` clears the row and deletes dead tokens.
- 0071: this claim and the other push claims pick their rows once in a `materialized` CTE, so the limit always holds. A
  new queue does the same; never `in (select ... limit n for update skip locked)` (`push_claim_limits.test.sql` checks it).
- Tests: `supabase/tests/coach_joined_push.test.sql`, `supabase/tests/push_claim_limits.test.sql`.

## Online coaching check-ins (migration 0058, C2a)
- `coach_spaces.checkin_day` (default 5 = Friday); `memberships.checkin_weekday` (nullable) and `checkin_reminded_week` (server only): in no
  grant, allowed only on a trainee row of a coaching space (`private.memberships_coach_only`).
- `public.coach_checkins` (RLS, select only): one row per `(membership_id, week_start)`; `mood` 1–5, `energy`, `sleep`, `hunger`,
  `adherence` (0–100 step 10), `notes`, `entry_id`, `body` snapshot (≤ 4 KB), `photo_ids` (≤ 3), `coach_reply`, `replied_at`, `seen_by_coach_at`,
  `submit_count`, `nutrition` (0070: day counts set by the server, only with a nutrition share;
  [nutrition](nutrition.md)). Trigger on `body_photos` removes a tombstoned or deleted photo from `photo_ids`.
- Helpers: `private.coach_zone`, `private.checkin_window(zone, weekday, at)`, `private.checkin_week(membership, at)`,
  `private.checkin_text_ok`, `private.coach_week_core`, `private.checkin_reminder_due(at, limit)`.
- `private.can_see_body_object` also opens a photo listed in a check-in the caller may read.
- RPCs for `authenticated`: `submit_checkin`, `stop_sharing_checkin`, `reply_checkin`, `mark_checkin_seen`, `set_checkin_day`,
  `set_space_checkin_day`, `coach_week_checkins`, `my_checkin_state`; for `service_role`: `checkin_reminder_claim(p_limit)`
  `(membership_id, gym_id, coach_name, tokens)`, `checkin_reminder_result(p_dead_tokens)`.
- Tests: `supabase/tests/coach_checkins.test.sql`, `supabase/tests/coach_checkins_rls.test.sql`.

## Not done in this step (see the decision doc)
- The app screens, the dashboard.
- A CAPTCHA fallback for the global breaker (needs Cloudflare Turnstile keys).
- Server-side "ids are never reused": the server keeps no id history; the app
  creates fresh ids.
- Deleting stale anonymous users (no automatic cleanup in Supabase; a job for
  users older than 30 days without a person). `pg_cron` on the plan is still
  unverified: `schedule_maintenance()` says so instead of failing.

## Analytics
None from the backend. The app step adds `gym_join_started`, `gym_joined`,
`gym_join_failed` (decision doc §9).

## Online coaching messages (migration 0060, C3a)
- Tables `coach_threads`, `coach_messages`, `content_reports` (RLS, no grant, no policy); `private.thread_role`, `private.plain_text_ok`, `private.message_text_ok`; `gym_alerts` kind `coach_message`.
- RPCs for `authenticated`: `send_coach_message`, `coach_messages_page`, `mark_thread_read`, `delete_my_message`, `set_thread_muted`, `report_message`, `coach_threads_summary`, `my_thread_unread`; for `service_role`: `coach_message_claim(p_limit)` `(membership_id, gym_id, coach_name, tokens)`, `coach_message_result(p_dead_tokens)`; `private.coach_message_due(at, limit)`, `private.purge_coach_threads()` (cron `purge-coach-threads`, 04:07, in `schedule_maintenance()`).
- Tests: `supabase/tests/coach_messages.test.sql`, `coach_threads_rls`, `coach_messages_rls`, `content_reports_rls`. See [`online_coaching.md`](online_coaching.md).
