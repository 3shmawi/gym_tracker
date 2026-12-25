# Design: online coaching (a coach with clients, no gym needed)

Status: **Approved** (2026-12-18, r2). C1a (server) built: migration 0054,
[`../features/online_coaching.md`](../features/online_coaching.md). Owner: Mohamed. The owner accepted
every recommended answer in §14 on 2026-12-18. C1 is being built first.

- **r1** first draft, written by hand: the EGM plugin was not loaded in the
  session (no `/egm:` commands), so `/egm:egm-brainstorm` → `draft` → `review`
  → `resolve` could not run.
- **r2** after one independent review pass (a fresh reviewer that read only
  this spec and the code). What changed is listed in §15.

Builds on:
[`gym_staff_roles.md`](gym_staff_roles.md) (permissions, `can_for`, activity
log), [`plan_templates.md`](plan_templates.md),
[`member_requests.md`](member_requests.md) (renew by transfer, the R5 state
machine, the member push queue), [`renewals_followup.md`](renewals_followup.md)
and [`retention_insights.md`](retention_insights.md) (follow-up lists),
[`gym_announcements.md`](gym_announcements.md) and
[`../decisions/push_notifications.md`](../decisions/push_notifications.md)
(FCM, W8b), [`realtime.md`](realtime.md) (signals, 0052), and
[`../decisions/gym_accounts.md`](../decisions/gym_accounts.md) (people,
memberships, workspaces). **Body progress** (weight, measurements, InBody,
photos) is being designed in a parallel session; §7 says what check-ins need
from it.

## 1. Problem

Many Egyptian coaches coach online today with WhatsApp and Excel:

- the plan is a PDF or a photo of a sheet; the client can't log against it;
- the weekly check-in is a WhatsApp message with photos mixed into the chat;
- the coach has no view of what the client actually lifted;
- money is tracked by memory: who paid, who is due, who stopped.

Azm already has most of the pieces (plans, templates, workout history that
staff can read, invites, push, real-time signals, follow-up lists, renew by
transfer), but all of them hang on a **gym**. A coach without a gym can't
use them, and gyms are created by the developer only.

## 2. Goals

1. **An independent coach account**: a coach gets a *coaching space* of their
   own, with a client list and a **reusable invite link**. A gym is optional:
   a coach who is also a captain in a gym keeps both, separately.
2. **Plans the coach sends**: today's plans, templates and `apply_plan_template`,
   unchanged.
3. **A weekly check-in** from the client (weight, optional photos, how they
   felt, adherence), shown next to the client's real logged workouts.
4. **Coach ↔ client messages** with push.
5. **Payment**: a monthly fee per client. First recorded by hand (like renew
   by transfer), later online, only if the store rules in §11 allow it.
6. **A coach dashboard**: who didn't train this week, who missed a check-in,
   who is due to renew.

## 3. Non-goals (v1)

- Coach marketplace or discovery (clients find coaches outside Azm).
- Video calls, voice notes, files, or photos inside messages.
- Group coaching, broadcast to all clients (the announcements feature could be
  reused later, §13).
- Assistant coaches in a coaching space (the captain roles exist; later).
- Nutrition plans and meal logging (now its own phase: [nutrition.md](nutrition.md)).
- Coach tools in the phone app (§5 D3: the coach works on the web dashboard,
  as gym staff do).
- Azm taking a cut of the client's fee, or holding money for coaches.
- Automatic checking of transfers.

## 4. What exists (checked 2026-12-18 on `main` @ 646ec0a)

- **Gyms and memberships** (0005): `gyms` (name, logo, `history_after_end`,
  `is_demo`, `deleted_at`), `people` (one per auth user, cascade on delete),
  `memberships (gym_id, person_id, role owner|captain|trainee, status
  pending|active|ended, unique (gym_id, person_id))`; a pending row has no
  person. Gyms are created by the developer; there is no self-service RPC.
- **Staff checks** (0028): `private.can(gym, perm)` and
  `private.can_for(perm, target_membership)`; the owner passes every check;
  sessions must be permanent (email). An owner of one gym sees nothing of
  another gym: every policy goes through these helpers.
- **Invites** (0006, 0010): per-membership codes (HMAC only, 7 days), the
  `redeem_invite` Edge Function, `invite_attempts` throttles and a global
  breaker. `kind = 'demo'` is the one reusable code. Deep link:
  `https://azmm.pages.dev/join/<code>` and the enter-code screen.
- **Plans** (0007, 0019): one plan per membership, `save_plan` (manager wins),
  `plan_templates` (≤ 50 per gym), `apply_plan_template`.
- **Workouts** (0009): `workout_sessions` with `gym_id`/`membership_id`;
  staff read a member's gym sessions only while the member is active, never
  solo ones. The app has **one active workspace** (solo or one membership);
  a workout is logged under the active one.
- **Leaving**: `leave_gym(membership)`; `history_after_end` decides what the
  member can still read.
- **Account deletion** (`delete-account`): cascade from `auth.users`;
  `409 last_owner` while the person is the only owner of a gym with members.
  Storage objects are **not** removed by the cascade (only `gym-logos` exists
  as a user bucket today).
- **Follow-up** (0042, 0046): lists over the **desk** mirrors (subscriptions,
  visits). A coaching space has no desk, so these functions don't apply.
- **Push**: members get FCM (W8b/W8c, `push_tokens`, `notify_members`, claim
  queues like `announce_claim` / `member_request_claim`); owners and
  `desk_reports` captains get Web Push from `gym_alerts` (0043, `push_claim`).
- **Real-time** (0052): `gym:<id>` (owner/captain), `members:<id>`,
  `person:<id>` topics, payload `{kind}` only.
- **Renew by transfer** (0048): `member_requests` with payer + reference,
  purged after 90 days, for desk gyms only.
- **Activity log** (0031): every staff change, owner-only.
- **The app has no captain tools** (gym_accounts decision, changed
  2026-11-03): staff work in the web dashboard, which works on phones (#161).
- **Body progress**: not on `main` and no open PR yet. §7 lists the contract.

## 5. Decision summary

| # | Decision |
|---|---|
| D1 | **A coaching space is a `gyms` row with `kind = 'coach'`.** The coach is its `owner`, clients are `trainee` memberships. Everything that hangs on a gym (plans, templates, exercise pictures, workout reads, `can_for`, real-time topics, activity log, account deletion, leaving) works with no new access rules. One coach can never see another coach's clients because that is already true between two gyms, and pgTAP proves it again for `kind = 'coach'`. |
| D2 | `gyms.kind text not null default 'gym' check (kind in ('gym','coach'))`, set only by the definer functions that create a space (`gyms` has no insert grant). A coach space always has `history_after_end = 'readable'` (a check), so a client who leaves keeps their own workouts. Desk, member requests, follow-up over the desk, gym card and door code **refuse** a coach space (`22023 not_a_gym`); pgTAP checks each entry point. A person may own at most **one** coaching space. |
| D3 | **The coach works on the web dashboard** (`azmm-dash.pages.dev`), not in the app: same sign-in (email code), same pages for plans and templates, plus new coach pages. The **client** uses the phone app. Whether coaches later get a phone "coach mode" is open question Q3. |
| D4 | **Creating a space**: pilot = the developer creates it (`admin_create_coach_space(email, name)`, secret key; the coach accepts like a captain invite, 0030). Later = self-service `create_coach_space(name)` on the dashboard, behind the server switch `coach_signup_open` and limits (§6.1). |
| D5 | **Invite link**: a reusable per-space code, `invites.kind = 'coach_link'` (HMAC, rotatable, can be paused). Opening it does **not** join: it creates a **join request** the coach accepts or declines. Per-client codes (the existing `join` kind with a pending membership) also work, for coaches who add a client by name first. |
| D6 | **Workspaces stay one at a time.** A client of a coach who also trains in a gym switches workspace in the app; workouts are logged under the active one. The coach reads only workouts logged under the coaching membership, plus solo workouts **only if the client turns on "Share my solo workouts with my coach"** (off by default). Workouts logged in another gym are never shown to a coach. |
| D7 | **Check-ins** are a new table owned by the client's membership, one per client per week. Body numbers and photos come from body progress (§7) as a **snapshot shared with this coach**, not a live view of the client's whole body history. |
| D8 | **Messages**: one thread per coaching membership, text only, ≤ 2000 characters, push to the client (FCM) and the coach (Web Push). The push says "New message from your coach" / "New message from <first name>"; **the message text never goes into the push**. |
| D9 | **A client can leave at any time** (`leave_gym`). The coach's access to everything is through one helper, `private.coach_can_read(membership)` = `can_for('members_view', m)` **and** `m.status = 'active'` **and** the gym is `kind='coach'` **and** the row's date ≥ `m.joined_at` (only the current stay: a client who comes back doesn't bring old data back). `can_for` alone is not enough: it never checks the target's status (0028:218–263). At once: the coach loses access to the client's workouts, check-ins, photos and messages. The client keeps read-only access to their check-ins and messages for 30 days, then the thread is deleted (§9). |
| D10 | **Payment v1 is a record, not a purchase.** The coach sets a monthly fee per client and records payments on the web. The app shows the client only "Paid until <date>" / "Due on <date>". **No payment instructions, handles, buttons or links to pay in the app** (store rules, §11). The client's "I paid" button is open question Q8. |
| D11 | **Online payment (Paymob/Fawry/InstaPay)** is not designed here. It depends on §11 and on who is the merchant (Q9). A spike and a separate spec come first. |
| D12 | **Coach dashboard lists** are new server functions over `workout_sessions`, check-ins and fees (not the desk mirrors): *didn't train this week*, *missed check-in*, *due to renew*. Same shape as the follow-up lists, with a WhatsApp button when the coach saved the client's phone. |
| D13 | **Flags**: PostHog `online_coaching` (app: coach link joining, the coach card), `coach_checkins`, `coach_messages`, `coach_payments`. Server switches: `coach_signup_open`, and per space `checkins_enabled`, `messages_enabled`, `fees_enabled`. |
| D14 | **Sensitive data stays out of** analytics, logs, error reports, push texts, real-time payloads and the activity log's `details` (ids and counts only). |

## 6. Design by phase

Each phase is its own set of PRs (server → web → app), ships behind its flag,
and is useful on its own. Migration numbers are the next free ones at merge.

### 6.1 Phase 1 — coach accounts, clients, plans (C1)

**Server**

- `gyms.kind` (D2) and a table **`coach_spaces`** (one row per coaching
  space: `coach_person_id`, `invited_email`, `time_zone`, `max_clients`,
  `link_paused`; RLS on, functions only). *Built in 0054 instead of the
  `gyms.coach_settings` jsonb and `gyms.coach_person_id` of r2: typed columns
  and no new grants on `gyms`.*
- `admin_create_coach_space(p_email, p_name)` (secret key): a `gyms` row with
  `kind='coach'` and a **pending owner** row with `invited_email`. Today the
  0030 invite columns allow only pending **captains**
  (`memberships_invite_shape_ok`, 0030:34–40, and the BEFORE trigger
  `memberships_invite_shape` clears them otherwise), so the migration widens
  the check and the trigger to "pending captain, or pending owner of a
  `kind='coach'` gym", and `my_captain_invites` / `answer_captain_invite` learn
  the owner row (shown as "Coaching invite"). pgTAP: a pending owner sees
  nothing until they accept; a pending owner is impossible in a `kind='gym'`
  gym.
- `coach_spaces.coach_person_id` (unique where not null, set when the coach
  accepts) is the "one coaching space per person" rule, enforced by the
  index, not only by the function.
- Coaching-space settings change only through owner functions (later:
  `set_coach_settings`); nobody has a grant on `coach_spaces`.
- **The coach can't leave their own space**: `leave_gym` refuses the owner of
  a coach space (`owner_cannot_leave`); they use "Close my coaching" (§9.3).
- `create_coach_space(p_name)` (later, D4): permanent confirmed-email session,
  `coach_signup_open` on, at most one coaching space per person, at most 5
  creations a day across the project while the pilot runs. Returns the gym id.
- **Client limit** per space: `coach_spaces.max_clients` (default 30,
  set by the developer; raised by the pricing plan, §12). Counted under
  `private.lock_gym` when a request is accepted or a client is added.
- **Coach link** (D5): `create_coach_link(p_gym)` returns the code once (like
  `create_invite`) and revokes the previous link; `pause_coach_link`,
  `coach_link_status`. The code is HMAC only, 8 characters from the existing
  31-letter alphabet (≈ 39.6 bits: it is reusable, so longer than the 6-letter
  one-time codes), no expiry, can be rotated.
- `redeem_invite_core` learns `coach_link`: same throttles and breaker; on a
  valid code it inserts a `coach_join_requests` row (not a membership) and
  returns `{ok:true, requested:true, request_id, coach:{name, logo_path,
  logo_updated_at}}`. The Edge Function today forwards only the "joined"
  shape and maps anything else to `500 server_error`
  (`supabase/functions/redeem_invite/handler.ts`), so C1a changes the
  handler to whitelist this second shape as `202`, with Deno tests; the app
  treats only `200` as joined. Repeating it is idempotent (same person, same
  space → the same open request).
- **Abuse of a reusable code**: a guessed or shared link only creates a
  request, never access. Limits: ≤ 50 open requests per space (the 51st gets
  `requests_full`), ≤ 3 a day per person, ≤ 20 new-request pushes a day per
  space (the rest are counted on the page). Rotating the link keeps the
  pending requests; pausing stops new ones. Failed guesses count in the same
  `invite_attempts` throttles and global breaker as the 6-letter codes (no
  new way to pause joining that doesn't exist today).
- `coach_join_requests (id, gym_id, person_id, display_name 1–40, created_at,
  status pending|accepted|declined|cancelled|expired, decided_at)`: RLS on, no
  policies; functions only. ≤ 50 open per space, ≤ 3 a day per person,
  expire after 14 days. `coach_join_requests_list(gym)`,
  `coach_join_request_decide(id, accept)` (owner; accept = a trainee
  membership with `can_edit_targets = true`, `can_edit_plan = false`, the
  client limit), `my_coach_join_requests()`, `cancel_coach_join_request(id)`.
  A person with an **active** membership in the space gets `already_member`.
  A person who **left** before: `memberships` has `unique (gym_id,
  person_id)`, so accepting re-activates the old row: `joined_at = now()`,
  flags back to defaults (sharing off, `checkin_weekday` default, phone
  cleared), and because of the `joined_at` rule in D9 the coach sees nothing
  from the earlier stay. The old thread was already purged or is purged now.
- **Client contact**: `memberships.contact_phone` (coach-only column, not in
  the select grant, read through `coach_clients(gym)`), typed by the coach;
  same cleaning rule as the desk (`+` and 6–19 digits). Used only for the
  WhatsApp button. It is in no select, insert or update grant: only
  `set_client_phone` (owner) writes it. It is personal data about the client:
  the privacy policy says so, and the client sees it on the coach card
  ("Your coach saved your phone: 01…").
- `share_solo_since timestamptz null` on `memberships` (D6; null = off),
  allowed only on a trainee row of a `kind='coach'` gym (trigger), set only by
  the member through `set_coach_sharing(membership, on)`. Turning it on stores
  `now()`: **only solo workouts finished after that moment** are shared (the
  switch says so). Turning it off hides them all at once; turning it on again
  starts a new moment.
  `can_read_member_sessions` can't do this (its policy needs `gym_id` and
  `membership_id`, solo rows have neither, 0009), so a **new select policy**
  on `workout_sessions`: `gym_id is null` and there is a membership `m` with
  `m.person_id = session.person_id`, `m.share_solo_since <= finished_at`,
  `coach_can_read(m.id)`. pgTAP: a gym owner/captain never matches it, even
  if the same person is their trainee.
- Real-time: a new trigger on `coach_join_requests` signals `gym:` kind
  `requests` and `person:` of the requester (the 0052 trigger covers
  `member_requests` only). The coach is the gym's owner, so
  `realtime_can_listen('gym:<id>')` already lets them listen; pgTAP adds
  coach 2 and a client trying to listen on coach 1's `gym:` topic.
- Activity log kinds: `coach_link_created`, `coach_link_paused`,
  `client_request_accepted`, `client_request_declined`.

**Web (dashboard)**

- A coach space shows the coach menu: **Clients**, **This week**, **Plans &
  templates** (existing pages), **Exercises** (existing), **Settings**. No
  Desk, Money, Requests or Announcements pages for `kind='coach'`.
- **Clients**: list (name, last workout, plan name, status chips from §6.5),
  join requests on top (Accept / Decline), "Invite link" card: copy link,
  QR, share to WhatsApp (`wa.me/?text=` with the link only), rotate, pause.
- **Client page**: plan (existing editor), workouts (existing progress views),
  later tabs for check-ins, messages, payments.

**App**

- `/join/<code>` and the enter-code screen accept a coach link (same route,
  the server answers the kind). Result screen: "Request sent to coach
  <name>. You'll get a notification when they accept." Pending requests are
  listed in Profile → My coaches with Cancel.
- The workspace switcher shows a coaching space as **"Coach <name>"** with a
  coach icon (new `AdaptiveIcons.coach`), not as a gym.
- Profile → coach card: coach name, "Share my solo workouts with my coach"
  switch, **Leave coach** (confirm sheet: "Your coach won't see your workouts,
  check-ins or messages any more").
- Push (FCM): "Coach <name> accepted you" (type `coach_joined`), opens the
  space.

### 6.2 Phase 2 — weekly check-ins (C2)

Depends on body progress being merged (§7).

**What the client fills** (one screen, all optional except "how was the
week"):

| Field | Type | Rule |
|---|---|---|
| Weight | from body progress | a new body entry, or the latest from this week |
| Measurements / InBody | from body progress | only the entries the client ticks "share" on |
| Photos | from body progress | 0–3 (front, side, back), shared with this coach only |
| How was the week | 1–5 faces | required |
| Energy, sleep, hunger | 1–5 each | optional |
| Followed the plan | 0–100 % slider in steps of 10 | optional |
| Notes | text | ≤ 1000 characters |

The coach sees, side by side: the answers, the **planned vs. logged
workouts** of that week (from the plan's days per week and
`workout_sessions` of the coaching membership; computed, not typed), the
volume trend, the weight trend from earlier check-ins, and the photos next
to the previous check-in's photos.

**Server**

- `coach_checkins (id, gym_id, membership_id, person_id, week_start date,
  submitted_at, mood 1–5, energy, sleep, hunger, adherence 0–100,
  notes ≤ 1000, body jsonb ≤ 4 KB (snapshot: weight, measurements,
  InBody numbers, units), photo_ids uuid[] ≤ 3, coach_reply ≤ 1000,
  replied_at, seen_by_coach_at)`, unique `(membership_id, week_start)`,
  composite FK `(gym_id, membership_id) → memberships (gym_id, id) on delete
  cascade`. RLS: the client reads/writes their own (insert/update only in the
  open week, through `submit_checkin(membership, payload)`); the coach reads
  through `private.coach_can_read(membership)` (D9: active, current stay
  only), writes only `coach_reply` through `reply_checkin(id, text)`. The
  client can remove the body snapshot or a photo from a sent check-in at any
  time ("Stop sharing").
- **Due day** per client: `memberships.checkin_weekday` (0–6, coach sets it,
  default `coach_spaces.checkin_day` (added in C2), default Friday). The week is
  Saturday–Friday in the space's time zone (`coach_spaces.time_zone`,
  default `Africa/Cairo`; `private.desk_zone` needs a desk, so a coach space
  has its own, read by `private.coach_zone(gym)`), the same Saturday–Friday
  week as the weekly summary (0047). Open from the due day 00:00 to due day + 2 days
  23:59; after that the week is **missed** and can't be filled.
- Reminders: a separate hourly job `private.coach_hourly()` (added to
  `schedule_maintenance()`; the desk chain skips gyms without a desk) queues one FCM push on the due day at 10:00 local ("Time for your
  weekly check-in" / "وقت المتابعة الأسبوعية"), and one coach Web Push per day
  with the count of check-ins waiting.
- Real-time: `gym:` kind `checkins` on submit; `person:` kind `checkins` on
  reply.
- Photos: §9.2.

**App**: Coach card → "Weekly check-in" (badge when due), the form, a list
of past check-ins with the coach's reply. Offline: §10.

**Web**: client page → Check-ins tab; **This week** shows "submitted / not yet
/ missed" counts; a check-in opened by the coach sets `seen_by_coach_at`.

**As built (C2a, migration 0058, 2026-12-19)** — the server side; the web (C2b)
and the app (C2c) come next.

- A check-in carries **one body entry** of the client (`entry_id`), not "the
  entries the client ticks". The server copies that entry's numbers into
  `coach_checkins.body` (`{v:1, measured_at, weight_kg, body_fat_pct, muscle_kg,
  waist_cm, chest_cm, hips_cm, arm_cm, thigh_cm, neck_cm, body_water_kg,
  visceral_fat, bmr_kcal, inbody_score, kind}`, only the non-null fields, never
  the note); the client sends no numbers, and the entry must be live and
  measured within the last 10 days. Later edits or deletion of the entry don't
  change the snapshot (`stop_sharing_checkin` is the only way to take it back).
- 0–3 photo ids (the client's own live `body_photos`, distinct).
- RPCs (all `security definer`, `set search_path = ''`, answers `{ok, error?}`):
  `submit_checkin` (insert, or update the same week's row: same id and
  `submitted_at`, the coach's reply stays; `closed` / `invalid` / `invalid_entry`
  / `invalid_photos` / `too_many`), `stop_sharing_checkin(id, 'body'|'photo'|'all',
  photo)`, `reply_checkin`, `mark_checkin_seen`, `set_checkin_day`,
  `set_space_checkin_day`, `coach_week_checkins(gym)` (states `submitted` /
  `open` / `not_yet` / `missed`), `my_checkin_state(membership)`. A client can
  send one check-in at most 20 times (a counter on the row; this replaces "20 a
  day", which a one-row-per-week table cannot count).
- The window is `private.checkin_week(membership, at)`: due day (the
  membership's `checkin_weekday`, else `coach_spaces.checkin_day`, else Friday)
  from 00:00 to due + 2 days 23:59:59.999 in the coach's zone; the week is
  Saturday–Friday and the week whose window holds `at` wins, so a Friday window
  that runs into the next week still belongs to the week of its due day.
- `coach_checkins` has no write policy: the table is read-only for the API
  (client: own rows, also after leaving; coach: `coach_can_read`).
- Reminders do **not** use an hourly job: `public.checkin_reminder_claim()`
  (service_role only) is called by `notify_members` and by the 10-minute
  `admin_push` sweep (`desk_api`). It claims, once per week
  (`memberships.checkin_reminded_week`), active clients who have a device, nothing
  submitted, local time on the due day ≥ 10:00 and the window open. A send that
  fails is not retried. Push type `checkin_due`, data `{type, gym_id, id =
  membership id}`; the app ignores it until C2c (`PushNewsTap.tryParse` returns
  null for an unknown `type`, checked 2026-12-19).
- The coach's **daily Web Push with the count of check-ins waiting** is built in
  C2d (migration 0059): `private.coach_checkins_alert_run` (hourly, 09:00–21:00 coach
  time, one `gym_alerts` row of kind `checkins_waiting` per space per local date, only
  when the coach has alerts on and at least one reply is waiting from an active client's
  current stay in the last 14 days); the dashboard's push panel on This week turns it on;
  `coach_checkin_days` lets the selects show the saved days.

### 6.3 Phase 3 — messages (C3)

- `coach_threads (membership_id pk, gym_id, last_message_at,
  client_last_read_at, coach_last_read_at, closed_at)` and `coach_messages (id,
  gym_id, membership_id, sender text check (sender in ('coach','client')),
  client_id uuid (idempotency, unique per thread), body text 1–2000,
  created_at, deleted_at)`. Composite FKs to memberships, cascade.
- RLS through functions only: `send_coach_message(membership, client_id,
  body)`, `coach_messages_page(membership, before, limit ≤ 50)`,
  `mark_thread_read(membership)`, `delete_my_message(id)` (sender, within 24
  hours; leaves a "message deleted" stub). Client: their own membership,
  active only (or read-only for 30 days after leaving, D9). Coach:
  `coach_can_read(membership)`.
- Limits: 60 messages an hour per sender per thread, 500 a day per space
  (spam guard). Text is stored as typed: no HTML, rendered as plain text; links
  are not clickable in v1 (phishing guard, §11.3).
- **Report and block** (store UGC rules, §11.3): the client can *Report*
  a message (goes to a `content_reports` table read by the developer only,
  with the message copy kept 90 days) and *Leave coach* (ends the thread);
  the coach can *Mute* a client's messages for the thread or end the client.
- Push: client FCM type `coach_message` (data `{type, gym_id}`; text "New
  message from your coach"), grouped: at most one push per thread per
  5 minutes. Coach Web Push: a `gym_alerts` row kind `coach_message` with
  `refs = {membership_id}` and no text, same 5-minute grouping. Unread counts
  on the coach card and on the dashboard's Clients list.
- Real-time: `person:` and `gym:` kind `messages`; the open thread reloads
  its newest page.

**As built (C3a, migration 0060, 2026-12-20)** — the server only; the web (C3b) and the app (C3c) come next.
- **Access** is one function, `private.thread_role(membership)`: `client` (the caller's own trainee row, active, or ended less than 30 days ago = read-only, D9), `coach` (owner of the space and `coach_can_read`, so active clients only), else null. Every RPC answers `not_found` when it is null, so nothing tells whether a membership exists. Writes (send, delete, mute) need an active membership. Both sides see only messages made since `joined_at` (a client who comes back starts an empty thread).
- Tables `coach_threads`, `coach_messages`, `content_reports`: RLS on, no grant, no policy (functions only). `closed_at` is **not** a column: it is derived from the membership (ended = closed).
- A **muted** client gets the answer `muted` on send (the client is told; nothing is hidden or silently dropped, no text is stored). The coach can still send. `set_thread_muted` is the coach's only.
- **Idempotency**: a retry with the same `client_id` answers the stored row (`duplicate: true`) and skips the checks and limits.
- **Pushes**: the client gets FCM `coach_message` ("New message from your coach", never the text; one per thread per 5 minutes; claimed in the database like `checkin_due`). The coach gets a `coach_message` gym alert (Web Push) grouped per client for 5 minutes, and its text is **"New message from a client" with no name** (D14 over D8: a lock screen can be read by others).
- **Reports**: `report_message` (the client, on a coach message, also during the 30 read-only days) saves a copy in `content_reports` (90 days) and logs `content_report <id>` (ids only). The developer reads them with SQL (Supabase dashboard) or the Postgres log. **How the developer is told within 24 hours is an owner decision, still open.**
- **Retention**: `private.purge_coach_threads()` daily at 04:07 (threads 30 days after the client left, messages of an old stay, reports after 90 days).

### 6.4 Phase 4 — payment (C4)

**C4a, manual (record only)**

- `coach_fees (membership_id pk, gym_id, monthly_fee bigint piastres,
  currency 'EGP', paid_until date, updated_at)` and `coach_payments (id,
  gym_id, membership_id, amount, method in ('cash','instapay','wallet',
  'bank','other'), paid_on, covers_months 1–12, note ≤ 200, created_at,
  voided_at)`. Coach-only writes (`record_coach_payment`,
  `void_coach_payment`), `paid_until` moves by `covers_months` from
  `greatest(paid_until, paid_on)`. The client reads only `{paid_until,
  monthly_fee}` through `my_coach_fee(membership)`.
- The app shows "Paid until 15 Jan" or "Due since 3 days", nothing else (D10),
  behind its own flag `coach_fee_status` so it can be hidden at once if a
  store reviewer reads it as selling. The review notes say: "Coaches bill
  their clients outside the app; the app only shows the date the coach
  recorded."
- Web: client page → Payments; **This week** → "Due to renew" (paid until
  in the next 7 days or past); a monthly total for the coach.
- Q8 (the owner's call): add the client's "I paid" from the app, with payer
  and reference like `member_requests` (and its 90-day purge), **only after**
  the store question in §11 is answered.

**C4b, online**: separate spec (D11).

### 6.5 The coach's "This week" page (D12)

One RPC `coach_week(p_gym, p_week_start)` (owner of a coach space), one row
per active client, with the flags below; the page shows three lists and the
counts.

| List | Rule |
|---|---|
| Didn't train | 0 workouts under the coaching membership (plus shared solo, D6) since the week started; from Tuesday on, also "behind plan": logged < planned × elapsed days ÷ 7, rounded down |
| Missed check-in | the client's check-in window closed with no check-in (phase 2) |
| Due to renew | `paid_until` < today + 7 (phase 4) |

Each row: name, the reason, last workout date, and **WhatsApp** (when the
coach saved a phone) / **Message** (phase 3). Like the desk follow-up, a
"contacted" mark per row per week (`coach_contacts`, append-only, coach-only).
Owner-only; no counts are sent anywhere else.

## 7. Body progress contract (for the parallel session)

Check-ins **reuse** body progress; they don't store body data of their own
except a snapshot. What phase 2 needs from it:

1. Body entries belong to the **person**, not to a membership, and no coach
   or gym can read them directly.
2. A way to **share one entry** (and its photos) with one membership: the
   check-in stores the numbers it shares in `coach_checkins.body` and the
   photo ids in `photo_ids`. Deleting the body entry later does not change the
   coach's snapshot numbers, but **does** remove the photos (they are the
   client's).
3. Photos in a private Storage bucket, path `<person_id>/<photo_id>.jpg`,
   re-encoded on the phone (EXIF and location stripped, longest side ≤ 1600
   px, ≤ 1 MB), readable by the owner only (Storage policies like
   `gym-logos`, 0008). A coach gets a **signed URL for 60 seconds** from an
   Edge Function `coach_photo` (service role signs; Postgres can't), which
   first calls a definer RPC checking `coach_can_read`, that the photo is in
   that check-in and belongs to that person; ≤ 300 URLs an hour per coach.
   A signed URL is a bearer link for its 60 seconds: that is the accepted
   limit, stated in the privacy policy.
6. Deleting a photo removes its id from every `coach_checkins.photo_ids`
   (trigger), so no check-in points at a missing or re-used photo.
4. Account deletion removes the bucket folder (the `delete-account` function
   deletes Storage objects before the cascade, since a cascade can't).
5. Units: kg and cm, decimal with one place.

**As built (C2a, 2026-12-19).** Body progress (0055) landed with per-membership
shares and a Storage select policy, so there is **no `coach_photo` Edge
Function**. Photos are opened by the coach with a normal Storage signed URL:
`private.can_see_body_object(name)` (the check of the staff select policy, which
still allows only sign / get, never list) is also true when the photo id (the
file name without `.jpg`) is in `photo_ids` of a check-in whose membership
`private.coach_can_read` allows. The coach therefore sees only the photos put in
a check-in, not the client's other photos, and only while the client is active.
A tombstoned or deleted photo is removed from every `photo_ids` by a trigger on
`body_photos`; `stop_sharing_checkin` removes one at once. Point 2 changes in one
way: deleting the body entry removes the photos (they cascade) but the numbers
snapshot stays, as designed. The hourly rate limit on signed URLs of §7.3 is not
built (Storage signs; the 60 seconds and the policy are the limit).

If body progress lands with a different shape, phase 2 adapts to it; these
five points are what this spec relies on. If body progress isn't ready,
phase 2 waits (it does not build its own photo store).

## 8. Data model and access (summary)

| Table | Client (own membership) | Coach (owner of that space) | Another coach / gym staff | anon |
|---|---|---|---|---|
| `gyms` (kind coach) | name, logo | settings | nothing | nothing |
| `memberships` | own row | clients of the space | nothing | nothing |
| `coach_join_requests` | own requests | their space's | nothing | nothing |
| `plans`, `plan_templates` | as today | as today | nothing | nothing |
| `workout_sessions` | own | coaching-membership sessions + shared solo, active only | nothing | nothing |
| `coach_checkins` | own, write in the open week | read while active, write the reply | nothing | nothing |
| `coach_threads` / `coach_messages` | own thread (read-only 30 days after leaving) | while active | nothing | nothing |
| `coach_fees` / `coach_payments` | `paid_until`, fee | read/write | nothing | nothing |
| `coach_contacts` | nothing | own | nothing | nothing |
| `content_reports` | insert through `report_message` | nothing | nothing | nothing |
| photos bucket | own folder | signed URL through a check-in, while active | nothing | nothing |

Rules applied to every new table (CLAUDE.md, `gym_staff_roles.md`): RLS on,
`revoke all from anon, authenticated` then explicit grants, writes only through
definer functions with `search_path=''`, composite FKs `(gym_id,
membership_id)` so a row can't point into another space, permanent session
for the coach.

**pgTAP personas for every new table**: anon; client A of coach 1; client B
of coach 1; client C in **both** coach 1 and coach 2; coach 1; coach 2; a gym
owner; a captain of a gym where client A also trains; client A after leaving;
coach 1 on an anonymous session. They prove at least: coach 2 sees nothing of
coach 1's clients, including C's coach-1 check-ins and thread; the gym captain
sees none of A's coaching data; A's solo workouts are hidden from coach 1
until A shares them; a left client's data disappears for the coach at once;
the client can't write the coach's reply or fee; nobody can insert a
check-in for another person's membership.

## 9. Sensitive data: messages and photos

### 9.1 Messages

- Stored in Postgres (encrypted at rest by Supabase), never in analytics,
  logs, error reports, push payloads or real-time payloads.
- **Retention**: while the client is active, kept. When the membership ends
  (either side, or account deletion of the coach), the thread is closed: the
  coach loses access at once, the client reads it for 30 days, then
  `purge_coach_threads()` (daily) deletes it. `content_reports` copies are
  deleted after 90 days.
- **Account deletion**: the client's deletion cascades (person → membership →
  thread, messages). A coach's deletion: §9.3.
- Messages are not end-to-end encrypted. The privacy policy says the coach
  and Azm's operators (only for a report or a legal request) can read them.

### 9.2 Photos

- Body photos are the most sensitive thing Azm would hold. They are optional,
  never required for a check-in, and the screen says who will see them
  ("Only coach <name> will see these photos").
- Storage as §7.3. Never in backups of the phone's workouts, never cached by
  the dashboard beyond the browser's memory (signed URLs, `Cache-Control:
  no-store` on the response that returns them).
- **Retention**: the client owns them. When they leave, the coach's access
  ends. The photo is deleted when the client deletes it, deletes the body
  entry, or deletes the account.
- No face blurring in v1; the screen suggests "You can crop out your face".

### 9.3 A coach deletes their account or stops coaching

- `delete-account` today returns `409 last_owner` for an owner of a gym with
  members. For a coach space the dashboard offers **"Close my coaching"**:
  every client membership ends (clients get a push "Coach <name> closed
  their coaching"; their plan is copied to their personal plan so they keep
  training), threads follow §9.1, then the account can be deleted.
- Fees and payments are deleted with the space. Check-ins and the coach's
  replies stay with the client as their record (Q11); the client deletes them
  with their account.
- Account deletion today is blocked only for an active owner of a gym with
  other pending or active members (`account_deletion_blockers`, 0011), so
  "Close my coaching" (all clients ended) lifts it. `delete-account` gets one
  new step: delete the person's Storage folder in the photos bucket **before**
  the cascade (C2a, with Deno tests).
- `content_reports.reporter_person_id` is `on delete set null`: a report and
  its copy of the message survive the reporter's deletion for their 90 days
  (abuse evidence), and the privacy policy says that a reported message can
  outlive "delete message" for 90 days.

## 10. Offline, Arabic/RTL, accessibility

**Offline (app)**

- Check-in: written offline first (like notes): the draft and photos are
  saved on the phone and sent when online; the screen shows "Will be sent
  when you're online". The server uses `(membership, week_start)` so a retry
  never makes two. If the window closed before it could be sent, the client
  is told and the draft is kept for them.
- Messages: the newest 50 per thread are cached; a message written offline
  shows a clock and is sent in order with its `client_id` (no doubles);
  failed ones show "Tap to retry".
- Coach card, fee and plan show the last known values with the offline
  banner. Joining with a coach link needs internet (as joining a gym does).

**Web**: the dashboard's offline banner; writes are disabled offline (as
today).

**Arabic and RTL**

- All copy in Egyptian Arabic and English in both ARB files; "كوتش" for coach,
  "متابعة أسبوعية" for check-in, "عملاء" on the web for clients ("المتدربين"
  in the app).
- Message bubbles use `start`/`end` (yours at `end`), and each message picks
  its own direction from its first strong character (mixed Arabic/English
  chats are normal). Numbers in weights follow the app's number format.
- The week starts on Saturday; the due day uses Arabic day names.

**Accessibility**: the 1–5 faces have text labels for screen readers; photo
slots say "Front photo, not added"; touch targets ≥ 48; all states (loading,
empty, error with retry, offline) on every new screen; `screensUiTests` for
each.

## 11. Store and legal impact

Checked **2026-12-18**. Apple: App Review Guidelines page (read directly; the
page shows no date). Google: the Play Payments policy page could not be opened
from this session (`play.google.com` and `support.google.com` are not in the
network allow-list), so its text was read through search results only:
**re-read it before C4 starts**.

### 11.1 Selling coaching (the real risk)

- **Apple 3.1.1**: unlocking features or content in the app needs in-app
  purchase. **3.1.3(d)** lets apps take other payment methods for *real-time*
  person-to-person services between two people, naming fitness training as an
  example; one-to-few and one-to-many need in-app purchase. **3.1.3(e)**:
  services consumed outside the app must *not* use in-app purchase (that is
  why the gym's renew by transfer is fine: a gym membership is used in the
  gym). Outside the US storefront, an app in these sections may not *encourage*
  users inside the app to pay another way (3.1.3 intro).
- **Our coaching is not real-time**: plans, check-ins and messages are
  asynchronous and are used **inside the app**. That is closer to a digital
  subscription than to 3.1.3(d). If the app sold it, Apple would likely ask
  for in-app purchase.
- **Google Play**: Play billing is required for digital content and services
  in the app (subscription services, fitness named as an example) and must
  **not** be used for physical services (gym memberships named as an example).
  Online coaching delivered in the app falls on the digital side.
- **So v1 (D10)**: the app sells nothing and shows no way to pay. The
  relationship and the money are between the coach and the client, outside
  Azm; the coach records payments on the web. The app only shows a status
  date. This is how many coaching tools work, and nothing in the app unlocks
  anything for money (the coach adds and removes clients, not a payment).
- **Online payments in the app later** (C4b) would need either in-app
  purchase (Apple/Google take 15–30 %; Azm becomes the seller and pays coaches
  out: tax and contract work) or a web checkout that the app never links to.
  Owner's decision, Q9; needs a fresh read of both stores' rules at the time.
- **Re-read 2026-12-20**: Google Play Payments policy
  (support.google.com/googleplay/android-developer/answer/9858738, no date on
  the page). Billing is required for apps "requiring or accepting payment for
  access to in-app features or services" (§2, subscriptions including
  fitness); apps "may not lead users to a payment method other than Google
  Play's billing system" (§4: buttons, links, messaging, calls to action).
  C4a takes no payment, shows no price and no way to pay, and unlocks nothing,
  so it stays outside both; any future price, "pay" button or link would not.
  This closes the owner item "Re-read Google Play's Payments policy before C4"
  for C4a (C4b needs its own read).
- **Azm charging coaches** (§12): coaches pay on the web (the dashboard),
  and the app has no "become a coach" purchase or link, so no store rule
  applies to it.

### 11.2 Store forms

- **Play Data safety** (`store/play_app_content.json`, `store/privacy_forms.md`):
  add *Messages → Other in-app messages* (collected, shared with the coach the
  user chose; purpose App functionality; deletable), *Photos* (optional,
  shared with the coach), *Health and fitness* answers per the body progress
  spec, and the coach's *phone number* typed by the coach (Personal info →
  Phone number, collected about the client). Encrypted in transit: yes.
  Deletion request: yes (in-app and the website page).
- **App Store privacy labels**: Health & Fitness, Photos or Videos, Other User
  Content (messages), Phone Number; linked to the user; not used for
  tracking.
- **Play "Financial features"**: stays "none" for C4a (Azm moves no money).
- **App Review notes**: a demo coach space with a demo client, like the demo
  gym, so the reviewer can see a check-in and a thread.

### 11.3 User-generated content (Apple 1.2; Google's UGC policy)

Messages and check-in notes are user content between two people. Apple asks
for a way to filter objectionable material, report it with a timely response,
block abusive users, and published contact details. v1 answers: **Report**
on any message (reaches the developer, answered within 24 hours, stated in
the terms), **Leave coach** / **Mute** as the block, non-clickable links,
rate limits, and the existing contact address on the website. A word filter
is open question Q10.

### 11.4 Website

- `website/privacy.html` (EN + AR): what a coach sees (workouts in that
  space, check-ins, shared photos, messages), retention (§9), that Azm is not
  a party to the coach–client agreement or payment, and the report path.
- `website/terms.html`: coaching terms: the coach is responsible for the
  advice; not medical advice; no illegal or unsafe content; Azm may end a
  coaching space after reports; minimum age (Q12).
- `website/delete-account.html`: messages, check-ins and photos are deleted;
  what happens to a coach's clients (§9.3).
- Egypt's Personal Data Protection Law (151/2020) may treat health data and
  photos as sensitive data with extra duties; **a lawyer should confirm**
  before C2 ships (Q13). This spec doesn't claim compliance.

## 12. Who pays, and pricing (owner's decisions)

Options to choose from (Q1–Q2):

| Option | How it works | Good | Bad |
|---|---|---|---|
| A. Coach pays per active client | e.g. free up to 3 clients, then a monthly price per tier (10, 30, 100 clients) | grows with the coach's income; clients pay nothing to Azm | needs billing for coaches (manual transfer at first, like gyms) |
| B. Coach pays a flat monthly fee | one price, client limit | simple | small coaches won't start |
| C. Free during a pilot | `max_clients` set by hand | fastest to learn | no revenue signal |

Recommended: **C for the pilot (5–10 coaches), then A**, billed on the web by
transfer first (the developer records it and raises `max_clients`). The
client never pays Azm.

## 13. Analytics, flags, rollout

**App events** (snake_case, no names, text, amounts, weights or ids of
people; listed in the feature doc when built):

| Event | Properties |
|---|---|
| `coach_link_opened` | `source` (link, scan, typed) |
| `coach_join_requested` / `coach_join_failed` | `reason` (failed only: the server error code) |
| `coach_joined` | none |
| `coach_left` | none |
| `coach_solo_sharing_changed` | `on` |
| `checkin_started` / `checkin_submitted` | `photo_count` (0–3), `has_weight`, `offline` |
| `checkin_missed_seen` | none |
| `checkin_reply_opened` | none |
| `coach_message_sent` | `offline` |
| `coach_thread_opened` | `from_push` |
| `coach_message_reported` | none |
| `coach_fee_status_viewed` | `state` (paid, due) |

The dashboard has no analytics today; none are added.

**Flags**: D13, plus `coach_fee_status` (§6.4). Rollout: pilot coaches only (developer-created spaces) →
`coach_signup_open` later. Each phase's flag stays off in prod until its
pilot works for two weeks.

**Later, not in this spec**: coach announcements to all clients (reuse
`gym_announcements` for `kind='coach'`), assistant coaches (reuse captain
roles), a phone coach mode, online payments, photos in messages.

## 14. Open questions for the owner (answered: the recommended answers, 2026-12-18)

| # | Question | Recommended answer |
|---|---|---|
| Q1 | Who pays Azm? | The coach; the client never pays Azm (§12). |
| Q2 | Pricing for coaches? | Free pilot, then per active client tiers (§12). |
| Q3 | Coach tools only on the web dashboard, or a coach mode in the app? | Web first (works on phones, Web Push); app later if pilot coaches ask. iPhone Web Push needs the dashboard added to the Home Screen: we show how. |
| Q4 | Who creates coaching spaces at first? | The developer (pilot), self-service later (D4). |
| Q5 | Invite link: join at once, or request + accept? | Request + accept (D5): a shared link reaches strangers. |
| Q6 | Can the coach see the client's solo workouts? | Only if the client turns it on; never another gym's workouts (D6). |
| Q7 | Check-in fields and day? | As §6.2; Friday by default, coach can change per client. |
| Q8 | "I paid" + transfer reference from the app? | Not in v1 (store risk, §11.1). Revisit after a store check. |
| Q9 | Online payments: in-app purchase, web checkout, or none? | Decide after the pilot; needs its own spec. |
| Q10 | A word filter on messages? | No in v1; report + leave + mute and rate limits. |
| Q11 | After the client leaves, does the client keep the coach's check-in replies? | Yes, they're part of the client's record. Messages: 30 days then deleted. |
| Q12 | Minimum age for coaching? | The terms set no minimum age today. Recommended: 18 to join a coach (body photos, health data, money), asked once on the join screen and stated in the terms. |
| Q13 | Legal check of body photos and health data under Egyptian law? | Yes, before C2 ships. |
| Q14 | Client limit per coach in the pilot? | 30. |

## 15. Review log (r2)

One independent reviewer read only this spec and the code on `main`. Changes
made:

1. Pending **owner** rows don't fit 0030's invite check and trigger →
   widened explicitly (§6.1).
2. `redeem_invite`'s handler forwards only the "joined" shape → a second,
   whitelisted `202` shape with Deno tests (§6.1).
3. `can_for` doesn't check the target's status, so a left client would stay
   visible → `coach_can_read` (active + current stay) everywhere (D9).
4. Solo sharing can't be a branch of `can_read_member_sessions` → a new
   policy, coach spaces only, from the moment it is turned on (§6.1).
5. Reusable link abuse → request caps, push caps, rotate/pause rules (§6.1).
6. A client who comes back re-activates the old row (unique gym + person) →
   reset flags; the `joined_at` rule hides the earlier stay (§6.1, D9).
7. The coach leaving their own space, Storage on account deletion, reports
   after deletion → defined (§6.1, §9.3).
8. The 0052 trigger covers `member_requests` only → a new trigger (§6.1).
9. `desk_zone` and the desk's hourly chain need a desk → `coach_zone` and
   `coach_hourly` (§6.2).
10. Photo URLs: who signs, checks, rate limit, dangling ids → §7.
11. `history_after_end` forced to `readable` for coach spaces (D2).
12. No insert grant on `gyms`; one space per person needs an index (§6.1).
13. The coach-typed phone is the client's personal data → shown to the client
    and in the privacy policy (§6.1).
14. A reported message outlives deletion for 90 days → said (§9.3).
15. The "paid until" line could still read as selling → own flag and review
    note (§6.4).

## 16. Delivery

| Step | What | Needs |
|---|---|---|
| C1a | Server: `gyms.kind`, coach space creation, coach link, join requests, sharing, `coach_can_read`, `coach_clients`, pgTAP (§8 personas), the `redeem_invite` handler change + Deno tests, a `test/security/deep_link_test.dart` case for a coach link | owner approval |
| C1b | Web: coach menu, Clients, client page, invite link card, This week (didn't train) | C1a |
| C1c | App: join by coach link, "Coach <name>" workspace, coach card, leave, `coach_joined` push, integration test | C1a |
| C2a/b/c | Check-ins: server (table, window, `coach_hourly`, the `coach_photo` function, the `delete-account` Storage step), web tab + This week, app form + offline | body progress merged, Q13 |
| C3a/b/c | Messages: server (tables, limits, reports, purge, push queue), web thread + Web Push, app thread + FCM | C1 |
| C4a | Manual fees: server, web Payments + due list, app status line | C1, Q1/Q2 |
| C4b | Online payments | its own spec (Q9) |

Every step ships with the CLAUDE.md "Every feature ships with" list: unit,
widget (`screensUiTests`), integration (demo-style) tests, the feature doc
`docs/features/online_coaching.md`, the security tests (deep link, RLS,
hostile input in names, notes, messages, references), and the store and
website updates of §11 in the same PR as the data they describe.
