# Online coaching

Spec (approved 2026-12-18): [`../designs/online_coaching.md`](../designs/online_coaching.md).

A coach without a gym gets a **coaching space** (a `gyms` row with
`kind = 'coach'`): their own clients, a reusable invite link, plans and
templates as gyms have them, and later weekly check-ins, messages and fees.

## Status
| Step | What | State |
|---|---|---|
| C1a | Server: `gyms.kind`, `coach_spaces`, the coach link (`invites.kind = 'coach_link'`, 8 letters), join requests, `coach_clients`, client phone, solo sharing, `coach_can_read` and the "current stay" rule on workouts, `close_coaching`, `redeem_invite` answers `202` for a request (migration 0054) | done |
| C1b | Owner web (dashboard): coach menu, Clients, client page (phone for WhatsApp), invite link card, This week, Settings "Close my coaching", coach wording on the invite page. See [`dashboard.md`](dashboard.md) → "Coaching spaces (C1b)" | done |
| C1c | App: join by coach link (8-letter codes also on `website/assets/join-code.js`), request sent, My coaches, "Coach <name>" workspace, coach card, leave, sharing switch; migration 0056 (`my_coaching`, role lock) | done |
| C1d | `coach_joined` push to the client when the coach accepts (migration 0057, `notify_members/coach_joins.ts`) | done |
| C2a | Check-ins, the server: `coach_checkins`, submit / stop sharing / reply / seen / weekday RPCs, the coach's access to the photos of a check-in, the `checkin_due` reminder push (migration 0058, `notify_members/checkin_reminders.ts`) | done |
| C2b | Check-ins on the web (dashboard): This week counts and states, client page Check-ins tab (photos, planned vs logged, reply), check-in day selects. See [`dashboard.md`](dashboard.md) → "Check-ins (C2b)". | done |
| C2d | The coach reads the saved check-in days, and gets one daily Web Push when check-ins wait for a reply (migration 0059). See "Daily alert and saved days (C2d)" below | #273 |
| C2e | Photos in check-ins (app): pick up to 3 progress photos of the shared measurement; sending uploads that entry and those photos even with backup off. See "Photos in check-ins (C2e)" below | done |
| C2c | Check-ins in the app: the card row, the form, past check-ins with the coach's reply, stop sharing a measurement, `checkin_due` taps. See "Weekly check-ins in the app (C2c)" below. Photos came in C2e (below) | done |
| C3a | Messages, the server: threads, messages, reports, send / page / read / delete / mute / report RPCs, the `coach_message` pushes (FCM to the client, Web Push alert to the coach), retention (migration 0060). The flag stays off. See "Messages, the server (C3a)" below | done |
| C3b | Messages on the web (dashboard): the Messages tab (thread, composer, pending / retry, Seen, delete, mute), unread and Muted badges on Clients. See [`dashboard.md`](dashboard.md) → "Messages (C3b)" | done |
| C3c | Messages in the app: the card row with an unread badge, the thread (offline queue, Seen, delete, report), the `coach_message` push tap, and the privacy / terms / delete-account / store texts. See "Messages in the app (C3c)" below | done |
| C4a1 | Coach fees, the server: `coach_fees`, `coach_payments`, record / void / page / summary RPCs, `my_coach_fee` (a date only), retention (migration 0062). The flag stays off. See "Coach fees, the server (C4a1)" below | done |
| C4a2 | Coach fees on the coach's web: the Payments tab (fee, record, void, paid until), "Due to renew" and the month total on This week, Due / Due soon chips on Clients. See "Coach fees on the web (C4a2)" below and [`dashboard.md`](dashboard.md) → "Payments (C4a2)" | done |
| C4a3 | The paid-until line on the coach card (a date only), behind flag `coach_fee_status`. See "Paid until in the app (C4a3)" below | done |
| C1d | The 18+ question on the join screen (design Q12), spec [`c1d_age.md`](../handoff/online_coaching_specs/c1d_age.md) | this PR |

Coaching spaces exist only when the
developer creates one with `admin_create_coach_space` (secret key), and the
app side is behind the `online_coaching` feature flag (turned on in staging and prod on 2026-12-20 for the owner's testing). Flags: `online_coaching` (the app side) and `coach_fee_status` (the paid-until line, C4a3, needs `online_coaching` too); both PostHog, off by default in code, both on in PostHog since 2026-12-20.

## The app (C1c)
Flag `online_coaching` (`Flags.onlineCoaching`). **Off**: an 8-letter code is
not a code (the field stops at 6, a link shows "no valid code", nothing is
sent), no "My coaches", no coach card. **On**:

1. **Join.** `/join/<8 letters>`, a scanned QR or a typed code (the boxes grow
   from 6 to 8 when more than 6 letters are typed) sends a request
   (`redeem_invite` answers `202`) and opens `/join/requested`. The app
   never joins by itself: the person taps Join. For a coach link Join stays
   off until "I'm 18 or older" is ticked (C1d, design Q12; the terms say 18+).
   The tick resets when the code changes, is never stored or sent, and a
   6-letter gym code never asks it. Failures: coach has too many
   open requests (`409 requests_full`), too many requests today
   (`429 too_many_requests`): each a sheet with one OK button.
2. **Request sent.** "Your request is on its way" and an optional name for
   the coach (1–40 characters, no control or direction characters;
   `set_coach_request_name`), prefilled from the account's gym name. Done goes home.
3. **Profile → My coaches.** One row per waiting request ("Waiting for the
   coach") with Cancel request (a confirm sheet; `cancel_coach_join_request`).
   Reloaded by the real-time `requests` signal, when the app resumes and by
   pull-to-refresh. When a request is accepted the memberships are
   refreshed (the Coach workspace appears in the switcher) and `coach_joined`
   is sent. (No push is sent to the client yet.)
4. **Coach workspace.** Named "Coach <name>" with a coach icon
   (`Gym.kind = coach`; a cached gym without `kind` is a gym). Gym-only things
   (gym card, news, member requests, check-in) are hidden.
5. **Coach card** (Profile, in a coach workspace): "Share my solo history"
   (`set_coach_sharing`, from the moment it is turned on; the switch moves at
   once and goes back if the server refuses), the phone number the coach saved
   for you (read with `my_coaching`; shown only if it looks like a phone), and
   **Leave coach** (confirm; `leave_gym`, then back to solo).

Server additions (0056): `my_coaching(p_membership)` (the caller's own
sharing state and phone, nothing else) and a trigger that forbids changing a
membership's role inside a coach gym. See
[`gym_accounts_backend.md`](gym_accounts_backend.md).

## Coach note and target weight
The coach can give each plan exercise a note and a target weight from the
dashboard. The client sees them in the plan and during the workout, offline
too, and the first set starts at the coach's weight; when the coaching ends
they are removed. Details: [workout.md](workout.md#coach-note-and-target-weight).
`workout_finished` carries `coach_notes` and `coach_targets` (counts only).

## Cardio
The coach can prescribe cardio (rounds, a time, a distance in km or m, rest)
in a client's plan, and sees the time, distance and pace the client logged on
the client's progress. The client needs the newest app, and the editor says so.
Details: [dashboard.md](dashboard.md) and
[the design](../designs/cardio_logging.md).

## How it works (server, C1a)
The backend reference (tables, RPCs, errors, limits, tests) is in
[`gym_accounts_backend.md`](gym_accounts_backend.md) → "Online coaching".
In short:

1. The developer runs `admin_create_coach_space(email, name)`; the coach
   signs in to the dashboard with that email and accepts the invite
   (`my_captain_invites` shows it with `kind = 'coach'`).
2. The coach makes a link (`create_coach_link`); the code is shown once,
   can be rotated or paused.
3. A person opens `https://azmm.pages.dev/join/<code>` (or types it): the
   `redeem_invite` Edge Function answers `202 {requested: true, request_id,
   coach}` and a join request waits for the coach.
4. The coach accepts (`coach_join_request_decide`): a trainee membership in
   the space, or the old one re-activated for someone who comes back. The
   coach sees only workouts from the current stay.
5. A client can share solo workouts (`set_coach_sharing`, from the moment it
   is turned on) and can leave at any time (`leave_gym`); the coach can't
   leave their own space and uses `close_coaching` instead.

## Privacy and security
- One coach never sees another coach's clients; a gym's staff never see
  coaching data; a client who leaves disappears for the coach at once
  (pgTAP `online_coaching.test.sql`, `coach_spaces_rls`, `coach_join_requests_rls`).
- The phone a coach types for a client (`contact_phone`) is in no grant:
  only `coach_clients` (the coach) returns it, and the client reads their own
  with `my_coaching`. The privacy policy and terms (2026-12-18, consent
  version bumped) now cover the phone, join requests (name and time, deleted
  90 days after they are answered) and online coaching; the Play and App
  Store forms list the phone number (`store/privacy_forms.md`).
- No analytics on the server. The app's events are below.
- App side: a code, a typed name or a phone is never in an analytics event or
  an error report; the name field refuses control and direction characters.

## Decisions & edge cases
See the spec, §5 (D1–D14), §8 (access table) and §15 (review log).
`coach_spaces` replaced the spec r2's `gyms.coach_settings` jsonb (typed
columns, no new grants on `gyms`).

## Push "Coach <name> accepted you" (C1d)
- **Text**: title `Coach <name>` (Arabic `الكوتش <name>`, name = the coach space name, cut to 60
  characters), body `accepted you as a client. Tap to open.` (Arabic `قبلك كعميل. دوس عشان تفتح.`), in the language
  of each device token. Nothing else: no phone, e-mail or person name. Private on the lock screen, channel `gym_news`.
- **When**: `coach_join_request_decide` with accept sets `coach_join_requests.notify_pending`
  (a decline sets nothing). The push is sent once; a claim is held 10 minutes, a row decided more than a day ago
  or not accepted is dropped, and tokens are only those of a person who is an active trainee of the space.
- **Who sends it**: the dashboard calls `notify_members` with `{ coach_request_id }` right after a successful
  accept (fire and forget; the handler accepts only the active owner of that coaching space), and the
  `admin_push` sweep (`desk_api`) sends what was missed. One drain sends everything waiting (news, member requests,
  coach joins).
- **Data**: `{ type: "coach_joined", id: <request id>, gym_id: <space id> }`.
- **Opens**: the app refreshes the memberships (the acceptance is newer than the cached list), switches to that
  space and opens the home screen; when the person is no longer an active client of it, Profile. A push that
  arrives while the app is open is shown like the others (`PushNewsTap.tryParse` knows the type). The
  `coach_joined` analytics event stays where C1c sends it (the request list sees the acceptance), not on the tap.
- **Tests**: `supabase/tests/coach_joined_push.test.sql`, `notify_members/coach_joins.test.ts` and `handler.test.ts`,
  `desk_api/handler.test.ts`, dashboard `test/coaching.test.ts`, app `test/core/push`, `news_push_host_test.dart`.

## Weekly check-ins (C2a, migration 0058)
The flag `online_coaching` stays off until the lawyer review (spec Q13). Server (C2a), the coach's web screens (C2b), the app's screens (C2c) and the coach's daily alert (C2d) are built.
- **Window**: the due day (`set_checkin_day` per client, `set_space_checkin_day` default, Friday) and the two days after it, in the coach's zone (Saturday–Friday weeks).
- **Client RPCs**: `my_checkin_state(membership)` (due, opens, closes, open, submitted), `submit_checkin(membership, payload)`
  (`mood` 1–5 required; `energy`, `sleep`, `hunger` 1–5; `adherence` 0–100 step 10; `notes` ≤ 1000; `entry_id`; `photo_ids` ≤ 3; any other key or a wrong type is `invalid`),
  `stop_sharing_checkin(checkin, 'body'|'photo'|'nutrition'|'all', photo)`.
- **Nutrition result** (migration 0070): the server adds day counts to a check-in when the client shares nutrition
  with this coach; `'all'` also takes it back. Details: [nutrition](nutrition.md).
- **Coach RPCs** (owner of the space): `coach_week_checkins(gym)`, `reply_checkin(checkin, text)`, `mark_checkin_seen(checkin)`,
  `set_checkin_day(membership, weekday|null)`, `set_space_checkin_day(gym, weekday)`. A coach reads rows with the normal select policy.
- **Body numbers and photos**: one entry of the client (live, measured in the last 10 days); the server copies its numbers (a snapshot, no note). The coach opens only the photos named in a check-in (Storage signed URL, only while the client is active); see `docs/security.md`.
- **Reminder**: push `checkin_due` ("Coach <name>" / "Time for your weekly check-in", Arabic "الكوتش <name>" / "وقت المتابعة الأسبوعية"), data `{type: checkin_due, gym_id, id: membership id}`, once per week at 10:00 local on the due day if nothing was submitted; sent by `notify_members` and the 10-minute `admin_push` sweep. The app opens the check-in on a tap (C2c).
- **Real-time**: kind `checkins` on `gym:<space>` (a submit, a stop sharing, a reply) and `person:<client>` (a reply).
- **Tests**: `supabase/tests/coach_checkins.test.sql`, `coach_checkins_rls.test.sql`, `notify_members/checkin_reminders.test.ts`, `desk_api/handler.test.ts`.
- **Analytics**: none on the server (the app's events are listed under "Analytics events").

## Daily alert and saved days (C2d, migration 0059)
- **Saved days**: `coach_checkin_days(gym)` (owner of the space only; anyone else, a normal gym or `null` is `not_found`) answers `{ok, space_day, clients: [{membership_id, weekday|null}]}` for the active clients, ordered by name. The two columns stay in no table grant; this function is the only reader. The dashboard's selects now show the saved days: Settings → "Weekly check-in day" selects the space's day with a line "Now: Friday", and a client's Check-ins tab selects their own day or "Space default (Friday)". When the read fails the selects start on a prompt as before.
- **Daily alert**: the hourly job `coach-checkins-alert` (`private.coach_checkins_alert_run`, scheduled by `schedule_maintenance()` at minute 23) makes one `gym_alerts` row of kind `checkins_waiting` per coaching space per local date. Rules: between 09:00 and 21:00 in the coach's zone; only when the coach has alerts turned on (an active owner membership with a push subscription; one added later in the day still gets that day's alert); the count is the check-ins with no reply from active clients, from their current stay (`submitted_at >= joined_at`), of the last 14 days (`week_start >= local date - 14`); zero waiting makes no alert (a check-in sent at 14:00 can still give that day's alert). `coach_spaces.checkins_alerted_on` and a row lock make it one per local date even when two runs overlap; an error in one space is a warning (gym id only) and the others go on. The alert is stored with `seen_at` (the coach has no Alerts page).
- **Text**: the existing push (`push_claim` is unchanged; it sends any alert to the gym's active owner and reads `refs.count`): title the space's name, body "Check-ins are waiting for your reply — 2 waiting" / "متابعات مستنية ردّك — 2 مستنيين". No client name, ever. A tap opens This week (`/g/<id>/week`).
- **Turning it on**: the panel "Alerts on this phone" sits under the heading of **This week** (`CoachWeekPage`), with its own sentence and without the weekly-summary switch (`PushPanel` props `weeklySwitch`, `lead`).
- **Service worker**: a tap may open only `/g/<id>`, `/g/<id>/alerts`, `/g/<id>/requests` or `/g/<id>/week` of this origin (before: only `/alerts`, so the weekly summary and member requests fell back to the start page).
- **Tests**: `supabase/tests/coach_checkin_alerts.test.sql`, `desk_api/push_text.test.ts`, `desk_api/push.test.ts`, `dashboard/scripts/sw.test.mjs`, `test/security/web_push_test.dart`, `dashboard/test/coaching.test.ts`, `checkins-ui.test.tsx`, `desk-owner-push-ui.test.tsx`, `dashboard/e2e/coach-checkins.spec.ts`, `owner-push.spec.ts`.
- **Analytics**: none new.

## Weekly check-ins in the app (C2c)
Behind the `online_coaching` flag, in the Coach workspace only.
- **Coach card row** (Profile, `coach_checkin_row`): "Weekly check-in" with the state — *Open now — due by <weekday>* (a badge "Open" while unsent), *Sent*, *Due <weekday>* (not open yet) or *Opens <weekday>* (this week was missed; the next window). It reloads on a realtime `person:` signal of kind `checkins`, on resume and on pull to refresh. Tapping opens the page.
- **Page** `/coach/checkin/<membership id>` (route name `coach_checkin`, `AppRoutes.coachCheckin`): resolves the id against the person's active coach memberships; anything else (an unknown id, another person's, a left coach) goes to Profile; flag off goes home; signed out goes to Welcome. The screen has these states: loading, load error with retry, not open yet, closed, open form, sending, send error (the answers stay), offline (Send off, the answers stay in memory), sent ("Sent. You can still change it until <weekday>").
- **Form**: how the week felt (five drawn faces with a word each, required), optional energy / sleep / hunger (1–5 with Skip), optional plan adherence (slider 0–100 step 10, "Not set" by default), a note (counter, 1000 characters; no control characters except a new line, no direction controls — checked on the phone with the same rules as the server), and the body measurement: a switch to share the newest live entry measured in the last 10 days, or "No measurement in the last 10 days — add one" (opens Body, then the page reads again). "Only coach <name> will see this check-in." Send is pinned at the bottom; while the keyboard is up it moves to the end of the page (`AppPinnedActionBody`, also used by "Request sent").
- **Editing**: a sent check-in is changed until the window closes. The page loads its values; sending replaces **all** fields (a field left empty is cleared; with the switch off the shared measurement is dropped). If the sent check-in had a measurement that is no longer within 10 days, a note says that sending again drops it.
- **Send**: with a measurement, the body sync runs once first (an entry that never reached the account is answered `invalid_entry`: "Your measurement hasn't reached your account yet. Try again in a moment." — the form stays). Errors: `closed`, `too_many`, `invalid_entry` have their own messages; the rest use the common ones. (C2e replaced the best-effort sync alone by an upload, below.)
- **Past check-ins**: the last 12 with week, answers, the coach's reply (text direction from its own content) and, when a measurement was shared, "Measurement shared" with **Stop sharing** (a confirm sheet; `stop_sharing_checkin(id, 'body')`, or `'all'` when the check-in has photos, C2e).
- **Nutrition this week** (N2b, flag `nutrition` and an active share): a card with the week's counts, "Remove from this check-in" on a sent one, and the counts on past check-ins; "Stop sharing" `'all'` removes them too. See [`nutrition.md`](nutrition.md) → "Meals (N2b)".
- **Push**: `checkin_due` switches to that coach space and opens the page (Profile if the membership is gone). A tap on the card row is the other entry (`source`).
- **Tests**: `test/features/gym/domain/checkin_entities_test.dart` (validation parity, hostile notes, payload shape), `checkin_usecases_test.dart`, `supabase_gym_repository_test.dart` (RPC payloads, error mapping), `checkin_controller_test.dart`, `checkin_view_test.dart` (every state, `screensUiTests`), `checkin_flow_test.dart` (through the router), `coach_checkin_card_test.dart`, `live_checkins_test.dart`, push and deep-link tests, `integration_test/flows/coach_checkin_flow.dart`.

## Photos in check-ins (C2e)
Behind the same flag. Builds on body progress photos (`docs/features/body_progress.md`).
- **The rule**: a check-in is an explicit act of sharing with one coach, so **sending a check-in that shares a measurement uploads that one entry, and the photos the person picked for it, even when backup and shares are off.** Nothing else uploads. The coach can open only the photos listed in the check-in (migration 0058 policy), never the other photos. This also fixes the C2c gap where a measurement with backup off answered `invalid_entry`.
- **Form**: under the "Share my latest measurement" switch, when it is on and the measurement has photos: "Add photos" and "Only your coach sees the photos you pick." with up to 3 tiles (`BodyPhotoTile`, keys `checkin_photo_<i>`), tap picks / unpicks, a check badge and a selected border; a screen reader says "<pose> photo, selected / not selected". A photo that is only on the account is downloaded on tap (like the Photos screen). Turning the switch off clears the picks; a sent check-in loads its photos that are still live.
- **Send**: `SubmitCheckin` → body sync (best effort) → `UploadForCheckin` (entry if it waits, then the photo rows, then the files; marks them synced like `SyncBody`) → `submit_checkin` with `photo_ids` (always with an entry; `[]` clears the photos on an edit). An upload failure stops the send and the form stays. A picked photo with no file on the phone and none on the account is `photosMissing` ("A photo is not on this phone any more. Take it out and send again.").
- **Past check-ins**: "Measurement shared · 2 photos", or "2 photos shared" when only photos remain. **Stop sharing** says "Your coach will no longer see this measurement and its photos." and calls `stop_sharing_checkin(id, 'all')` when there are photos. When an edit would drop an old measurement, the note adds "Sending again takes the photos out too."
- **Tests**: `share_for_checkin_test.dart` (what uploads, what stays, failures), `checkin_entities_test.dart` (photo ids, payload, hostile ids), `checkin_usecases_test.dart`, `checkin_controller_test.dart` (photos group), `checkin_view_test.dart` (+ two `screensUiTests` states), `supabase_gym_repository_test.dart`, `coach_checkin_flow.dart` (integration).

## Demo coach space (App Review, migration 0065)
A coaching space with `gyms.is_demo` takes the reusable `demo` invite: the
6-letter code makes an active trainee at once (no request, no coach needed).
Its weekly check-in is open every day, and the nightly `wipe_demo_data()`
clears its messages, reports, check-ins, pending requests and fee records.
Owner steps: `docs/release.md` → "Demo coach space for App Review".

## Analytics events
No personal data, no codes, names or phones.

| Event | Properties |
|---|---|
| `coach_link_opened` | `source`: `link` \| `scan` \| `typed` (a coach code was submitted) |
| `coach_join_requested` | — |
| `coach_join_failed` | `reason`: `invalid` \| `expired` \| `used` \| `conflict` \| `throttled` \| `requestsFull` \| `tooManyRequests` \| `offline` \| `error` |
| `coach_joined` | — (a request was accepted) |
| `coach_left` | — |
| `coach_solo_sharing_changed` | `on`: bool |
| `coach_request_cancelled` | — |
| `checkin_opened` | `source`: `card` \| `push` |
| `checkin_submitted` | `edited`: bool, `with_body`: bool, `fields`: how many optional answers were given (a count), `photos`: how many photos went (0–3, a count) |
| `checkin_failed` | `reason`: `offline` \| `closed` \| `too_many` \| `invalid_entry` \| `photos_missing` \| `invalid` \| `not_found` \| `server` \| `unknown` |
| `checkin_body_unshared` | `with_photos`: bool |
| `messages_opened` | `source`: `card` \| `push` |
| `message_sent` | `queued`: bool (the phone was offline, the message waits in the outbox) |
| `message_failed` | `reason`: `muted` \| `invalid` \| `not_found` \| `rate_limited` \| ... (one word: why a waiting message was set aside) |
| `message_deleted` | — |
| `message_reported` | `reason`: `spam` \| `abuse` \| `sexual` \| `danger` \| `other` |

## Messages, the server (C3a, migration 0060)
- **Access**: `private.thread_role(membership)`: `client` (own trainee row; active, or ended less than 30 days ago = read-only) or `coach` (owner of the space, active clients only). Anything else, an unknown id, another coach, a captain, a coach on an anonymous session: `not_found`. Both sides see only messages since the client's `joined_at`. Writes need an active membership.
- **Tables** (RLS, no grant, no policy): `coach_threads` (read markers, `muted_at`, `client_push_claimed_at`), `coach_messages` (1–2000 characters, plain text, no control or bidi characters; `client_id` idempotency key; a deleted message keeps no text), `content_reports` (developer only).
- **RPCs** (`authenticated`, answers `{ok, error?}`): `send_coach_message(membership, client_id, body)` (`invalid`, `muted`, `rate_limited` = 60 an hour per sender per thread and 500 a day per space, `duplicate`), `coach_messages_page(membership, before_at, before_id, limit)` (keyset, newest first, `role`, `can_send`, `muted`, `other_read_at`, `more`), `mark_thread_read`, `delete_my_message` (sender, within 24 hours, leaves a stub; `too_late`), `set_thread_muted` (coach), `report_message(message, reason, note)` (client, on a coach message), `coach_threads_summary(gym)` (coach: unread, last message, muted per active client) and `my_thread_unread(membership)` (client).
- **Pushes**: the client gets FCM `coach_message` (title `Coach <name>`, body "New message from your coach", data `{type: coach_message, gym_id}`; never the text), at most one per thread per 5 minutes, sent by `notify_members` (`coach_messages.ts`): the coach web calls `notify_members` with `{coach_message_id}` right after a send, so the push leaves at once; the scheduled `admin_push` sweep only catches what was missed (`public.coach_message_claim` / `coach_message_result`, service role). The coach gets a `coach_message` alert (Web Push "New message from a client", no name; a tap opens `/g/<id>/members`), one per client per 5 minutes. The coach's Web Push now leaves at once too: the app calls `notify_members` with `{message_id}` right after a send (client, or coach from the phone); the cron sweep (`desk-push.yml`) is the backup.
- **The app** opens the messages on a `coach_message` tap (C3c; this is the one push kind that has no `id`).
- **Real-time**: kind `messages` on `gym:<space>` (a client sends or deletes, the coach reads) and `person:<client>` (the coach sends or deletes). The dashboard (C3b) and the app (C3c) listen; an unknown kind is ignored.
- **Retention**: `private.purge_coach_threads()` (daily 04:07): threads of clients who left more than 30 days ago, messages of an old stay, reports older than 90 days. Account deletion cascades (person, membership, thread, messages); reports keep their copy; `account_deletion_blockers` needs no change.
- **Tests**: `supabase/tests/coach_messages.test.sql`, `coach_threads_rls.test.sql`, `coach_messages_rls.test.sql`, `content_reports_rls.test.sql`, `notify_members/coach_messages.test.ts`, `desk_api/handler.test.ts`, `desk_api/push.test.ts`, `desk_api/push_text.test.ts`, `dashboard/scripts/sw.test.mjs`, `test/security/web_push_test.dart`, `test/core/push/push_service_test.dart`.
- **Analytics**: none on the server.

## Messages in the app (C3c)
Behind the `online_coaching` flag. Spec: [`online_coaching_specs/c3c.md`](../handoff/online_coaching_specs/c3c.md); design §9.1. Client side only (the coach's side is C3b).
- **Entry**: the coach card (Profile, in the Coach workspace) has a **Messages** row with a "N new" badge (`my_thread_unread`; no badge while loading or on a failure). It opens `/coach/messages/<membership id>` ([`deep_links.md`](../deep_links.md)). A `coach_message` push tap switches to that coach's space and opens the same screen; no active coach: Profile.
- **Thread**: newest at the bottom (reversed list), my messages at the end side, the coach's at the start; day and time under each; "Seen" under my newest message the coach has read; "Load older messages" (keyset, 50 a page). Long-press my message (within 24 hours): **Delete** (confirm; the server leaves "Message deleted"); long-press the coach's: **Report** (reason: spam, abuse, sexual, danger, other, optional note up to 500 characters; "Thanks. We'll review it within 24 hours."). Text is shown as plain text, links are not clickable, direction follows the text.
- **Composer**: 1 to 2000 characters (counter from 1800), no control or bidi characters (`MessageText`), Send disabled while empty. Muted by the coach: the composer is replaced by a note. After the coaching ended: read-only for 30 days ("This coaching has ended"), then Profile.
- **Offline**: the newest 50 messages of a thread are cached in SQLite (`coach_message_cache`, in `private/azm_private.db`) and shown at once, then refreshed. A message written offline (or when the send fails on the network) goes to the outbox (`coach_message_outbox`) with its `client_id` and shows "Waiting to send"; `DrainOutbox` sends oldest first, one at a time, when the app starts, resumes, the connection returns, the thread opens or a message is sent. The server answers a repeated `client_id` as `duplicate`, so a retry never doubles. `rate_limited` and network errors stop the drain and keep the rest; `muted`, `invalid` and `not_found` mark the message "Not sent. Tap to retry" (retry or discard).
- **Live**: the `messages` signal reads the open thread again and asks the unread count again; the thread is marked read when it is on screen. The wait before that read is 100 ms for messages (other signals: 1 s), in the app (`liveMessagesDebounceProvider`) and on the web (`MESSAGE_SIGNAL_DEBOUNCE_MS`, the Messages tab and the unread list). A signal that lands while a read is running is not lost: exactly one more read follows it, so an older answer never replaces a newer one. No message text goes over Realtime, and no Realtime message was added ([`realtime.md`](../designs/realtime.md) → Costs and limits).
- **Erasing**: sign-out, session ended and account deletion clear the cache and the outbox (`GymLocalRepository.clear()`). There is no "remove from this phone" switch for messages (unlike body data). The file is in a folder left out of the phone's cloud backups: see [`security.md`](../security.md).
- **Privacy**: message text is never logged, sent to analytics, Monitoring or a push (`CoachMessage.toString` has no body). Events above carry only a word or a bool.
- **Legal**: `website/privacy.html` (Online coaching: messages), `website/terms.html` ("Messages with your coach"), `website/delete-account.html`, `store/play_app_content.json`, `store/privacy_forms.md` (Messages → Other in-app messages). The policy date and `ConsentStore.current` are `2026-12-20`, the same as C2e, so members who agreed on that date are not asked again.
- **Tests**: `coach_message_entities_test.dart`, `message_usecases_test.dart`, `supabase_coach_messages_repository_test.dart`, `sqlite_coach_message_store_test.dart`, `coach_messages_controller_test.dart`, `coach_messages_view_test.dart` (+ `screensUiTests`, 5 states), `coach_checkin_card_test.dart` (messages row), `live_messages_test.dart`, `message_analytics_test.dart`, `push_service_test.dart`, `news_push_host_test.dart`, `test/security/deep_link_test.dart`, `gym_account_app_test.dart`, `store_pages_test.dart`, `workout_database_test.dart`, `integration_test/flows/coach_messages_flow.dart`.

## Message reports (C3a2, migration 0061)
- **How a report reaches the developer**: a client's report (`report_message`) is a row in `content_reports`. Every day at 06:17 UTC (08:17 Cairo) the workflow `.github/workflows/content-reports.yml` calls `desk_api/admin_reports`, which answers numbers from `public.content_reports_summary(now() - 25 hours)`: `open`, `new`, `oldest_open_at` (to the hour) and the open count per reason. When `new` is above 0 it opens the issue **New message reports to review** (label `content-reports`) or comments on it if it is already open. No new report: no issue, no comment.
- **Numbers only**: the repository is public, so the issue never has a message text, a gym, a person, a report id or a reason note. Each number is checked as digits before it is written.
- **Read one**: Supabase → SQL editor → `select * from public.content_reports where handled_at is null order by created_at;`
- **Close one** after answering: `select public.content_report_handled('<id>');` (sets `handled_at`; service role only, so it works in the SQL editor).
- **The promise**: a report is answered within 24 hours (terms). The issue is the daily nudge; the check is on the developer.
- If the repository becomes private later, the same workflow still works.
- **Tests**: `supabase/tests/content_reports_summary.test.sql` (counts, the `new` window, handled leaves `open`, all five reasons, empty table, `anon` and `authenticated` get `42501`), `desk_api/handler.test.ts` (`admin_reports`).

## Coach fees, the server (C4a1, migration 0062)
- **What it is**: the coach records what a client paid, outside Azm (cash, InstaPay, wallet, bank, other). The app sells nothing and shows no way to pay (D10); the server never sends the client a price, an amount, a method or a note.
- **Tables** (RLS, no grant, no policy; trainee of a coaching space only, trigger `coach_client_only`): `coach_fees` (`monthly_fee` in piastres, 0 to 100,000,000; currency `EGP`; `paid_until`) and `coach_payments` (amount 1 to 100,000,000 piastres, method, `paid_on`, `covers_months` 1 to 12, note up to 200 characters plain text, `client_key` idempotency key, `voided_at`).
- **`paid_until`**: `private.coach_fee_recompute` replays the non-voided payments of the current stay (`created_at >= joined_at`) in `paid_on, created_at` order: each extends from the later of the previous end and its own date by `covers_months` (month ends clamp: Jan 31 + 1 month = Feb 28/29). Record, void and set fee all use it, so they cannot disagree. A fee row from an earlier stay reads as empty (`private.coach_fee_until`).
- **RPCs** (`authenticated`, `{ok, error?}`; the coach of the space for an active client, else `not_found`; bad input `invalid`): `set_coach_fee(membership, monthly_fee)`; `record_coach_payment(membership, client_key, amount, method, paid_on, covers_months, note)` (`paid_on` from 366 days ago to tomorrow in the coach's time zone; the same key again answers `duplicate`; 200 a day per space, `rate_limited`; signals `person:<client>` kind `fees`); `void_coach_payment(payment)` (once, then `duplicate`; current stay only); `coach_payments_page(membership, before_paid_on, before_created, limit)` (keyset, newest first, up to 50, voided ones flagged); `coach_fees_summary(gym)` (`today`, `month_total` of live payments this coach-local month, and per active client `monthly_fee`, `paid_until`, `state` = `none` / `paid` / `due_soon` (today to today + 7) / `due`); `my_coach_fee(membership)` (the client, active only: `{ok, paid_until}` and nothing else).
- **Retention**: `private.purge_coach_fees()` runs from `private.purge_coach_threads()` (daily 04:07): fees and payments of clients who left more than 30 days ago. Account deletion cascades; `account_deletion_blockers` needs no change.
- **Where**: the coach's web is C4a2 and the app line is C4a3 (both below). Q8 ("I paid" from the app) is not built.
- **Tests**: `supabase/tests/coach_fees.test.sql`, `coach_fees_rls.test.sql`, `coach_payments_rls.test.sql`.
- **Analytics**: none on the server.

## Coach fees on the web (C4a2)
- **Where**: the coach's dashboard (`dashboard/`), a coaching space's owner. A **Payments** tab on an active client (`/g/<gym>/members/<client>/payments`): monthly fee, paid until, record a payment, void, history. **This week** gets "Due to renew" (due and due soon, oldest first) and "Recorded this month". **Clients** gets a "Due" / "Due soon" chip. Details, states and tests: [`dashboard.md`](dashboard.md) → "Payments (C4a2)".
- **Data**: only the RPCs of C4a1. Amounts are typed in EGP and sent as piastres; the idempotency key is made once per form and reused on retry.
- **No live signal for the coach**: the server signals `person:<client>`, the coach's web listens on `gym:`. The tab and the lists reload after each own write and every 30 s.
- **Privacy**: `website/privacy.html` (EN + AR) now says the coach can record what a client pays (amount, date, method, months, note), that the client sees only the "paid until" date in the app, and how long it is kept. The policy's date stays 2026-12-20 (the same day as the last change), so `ConsentStore.current` is unchanged; no one is asked to agree again for this text.
- **Analytics**: none (the dashboard has none).

## Paid until in the app (C4a3)
Behind two flags, both needed: `online_coaching` and `coach_fee_status` (`Flags.coachFeeStatus`, PostHog, **off** by default; the flag service having no value is off). Spec: [`online_coaching_specs/c4a3.md`](../handoff/online_coaching_specs/c4a3.md); design §6.4 and §11.1. Client side only.
- **What shows**: one line on the coach card, under the check-in row, with a calendar icon: **"Paid until 15 Jan"** (today is on or before the date) or **"Due since 3 days"** (after it; plural forms in both languages; Arabic: "مدفوع لحد 15 يناير", "متأخر من 3 أيام"). "Today" is the phone's local date. The due line is in the warning colour **and** in words. No line while loading, on a failure, when the coach recorded no date, or with a flag off; never an error card. The line cannot be tapped.
- **Store safety (D10)**: a date state only. No amount, currency, "pay", "renew", "subscribe" or "buy" word, no link or button about paying, no contact-to-pay. `my_coach_fee` answers `{ok, paid_until}` only, so the phone never has an amount. A widget test (EN and AR) guards the words. Google Play's Payments policy: nothing is sold and nothing is unlocked.
- **Code**: `CoachFeeStatus` (`domain/entities/coach_fee.dart`: strict date parsing, `phaseAt`, `daysDueAt`), `GymRepository.loadCoachFee` (`guard`, `my_coach_fee`), use case `LoadCoachFee`, `coachFeeProvider` (family by membership id, auto-dispose; off flag: the server is not asked), `_CoachFeeLine` on `CoachCard` (key `coach_fee_status`).
- **Live**: signal kind `fees` (on `person:<client>`, sent when the coach records or voids a payment or sets the fee) reads the line again; so do coming back to the app and pull-to-refresh on Profile.
- **Analytics**: none (no money events).
- **Tests**: `coach_fee_test.dart`, `coach_fee_providers_test.dart`, `supabase_gym_repository_test.dart` (`my_coach_fee`), `coach_checkin_card_test.dart` (paid, due 1 and 5 days, none, flag off, word guard, + `screensUiTests` states `coach_fee_*`), `integration_test/flows/coach_checkin_flow.dart` (the line shows).
- **Stores**: nothing new is collected from the user (the coach records the date), so "Financial features" stays none; see `store/play_app_content.json`, `store/privacy_forms.md` and the App Review notes ("Coaches bill outside the app; it shows only a date they record").
