# Build spec C3c — messages in the app (client side) + legal texts

Design: `docs/designs/online_coaching.md` §6.3 (+ "As built (C3a)"), §9.1,
§9.3, §10 (offline: newest 50 cached, outbox with `client_id`, "Tap to retry";
RTL: bubbles start/end, per-message direction), §11.3 (report, block, no
clickable links), §11.4 (website texts). Server contract:
`docs/features/online_coaching.md` → "Messages, the server (C3a)" and the SQL
in `supabase/migrations/0060_coach_messages.sql` (read `send_coach_message`,
`coach_messages_page`, `mark_thread_read`, `delete_my_message`,
`report_message`, `my_thread_unread` for the exact args, answers and errors).
The coach web side (C3b, `dashboard/src/coaching/messages.ts`) parses the same
answers: use it as a reference for shapes, not for code.

No migration. Flag `online_coaching` stays off. The app is the **client**
only (a coach uses the web).

## Domain (`lib/features/gym/domain/`)

- `CoachMessage {id, mine (bool), fromCoach (bool), body (String?; null when
  deleted), deleted, createdAt (UTC), clientId?}` from one item of
  `messages` (`id`, `sender` coach|client, `body`, `deleted`, `created_at`,
  `mine`, `client_id` only on own). Bad items are skipped (not a throw for
  the page). `toString()` never prints the body.
- `ThreadPage {canSend, muted, otherReadAt?, messages (newest first), more}`
  from `{ok, role, can_send, muted, other_read_at, messages, more}`; `role`
  must be `client` here (else `FormatException`).
- `MessageText`: same rules as the server (`private.plain_text_ok(…, 2000)`:
  trimmed, 1–2000 characters, no control characters except `\n`, no bidi
  controls U+200E/F, U+202A–E, U+2066–9). Reuse `CheckinText`'s helpers if they
  are generic; else a sibling with the same tests. Report note: same rules, ≤ 500.
- `ReportReason` enum `spam, abuse, sexual, danger, other` (wire names).
- Failures: `MessageProblem` (like `CheckinProblem`) for `muted`,
  `rate_limited`, `too_late`, `invalid`, `not_found`, mapped to text in
  `state_views.dart` (`AppFailure` rules of CLAUDE.md).
- Repository interface `CoachMessagesRepository` (new file in
  `domain/repositories/`): `page(membershipId, {before})`, `send(membershipId,
  clientId, body)`, `markRead(membershipId)`, `deleteMine(messageId)`,
  `report(messageId, reason, note)`, `unread(membershipId)` → `Future<Result<…>>`.
  Supabase implementation in `data/` through `Backend` + `guard`; an
  unconfigured one like the others. Wire it in `core/di/dependencies.dart`.
- Use cases: `LoadThread`, `SendMessage`, `DeleteMyMessage`, `ReportMessage`,
  `LoadUnread`, and `DrainOutbox` (below).

## Offline: cache + outbox (`lib/features/gym/data/`)

Follow the SQLite pattern of `lib/features/notes/data/sqlite_notes_queue.dart`
and the tables in `lib/features/workout/data/local/workout_database.dart`
(add a schema version step; never break older databases; a test for the
upgrade like the other steps).

- `coach_message_cache (membership_id, id, from_coach, mine, body, deleted,
  created_at)`: the newest 50 per membership, replaced on each successful
  first-page load. Shown at once when the screen opens (then the network
  page replaces it).
- `coach_message_outbox (client_id pk, membership_id, body, created_at,
  state: pending|failed, problem)`: a message written offline or while
  sending. Shown at the end of the thread with a clock (pending) or "Not sent.
  Tap to retry" (failed).
- `DrainOutbox(membershipId?)`: sends pending items **oldest first, one at a
  time**, with their `client_id` (a retry after a lost answer gets
  `duplicate` = ok). `ok`/`duplicate` → delete from the outbox and reload the
  page. `rate_limited` or a network failure → stop, keep pending (next
  trigger). `muted`, `invalid`, `not_found` → that item `failed` with the
  problem, go on to the next. Runs: when the thread screen opens, on send, when
  the network comes back and when the app returns to the front (hook into the
  same place that already re-runs sync on resume / connectivity; find it).
- Clear both tables on sign-out, on "remove from this phone" and on account
  deletion (find where notes / body tables are erased and add these).
- The cache holds message text on the phone: same protection as the rest of
  the app database (check it's in the backup exclusion like the workout
  database; if the workout database is backed up, say so in the PR and the
  security doc instead of changing backup rules here).

## Presentation

- Route `AppRoutes.coachMessages(membershipId)` = `/coach/messages/:membershipId`
  (name `coach_messages`), like `coachCheckin`: signed-in people only, flag on,
  the id must be one of the person's own trainee memberships of a coach space
  (active, or ended less than 30 days ago); anything else → `NotFoundPage`.
  Add to `docs/deep_links.md` and a case in `test/security/deep_link_test.dart`
  (unknown id, someone else's, hostile strings, very long).
- Coach card (`coach_profile_cards.dart`): a "Messages" / "الرسايل" action with
  an unread badge (`my_thread_unread`, refreshed by the real-time signal and on
  resume). Semantics label includes the count ("Messages, 3 unread").
- Thread screen `coach_messages_page.dart` → `coach_messages_view.dart`
  (`AppScaffold`, title "Coach <name>"):
  - Bubbles: mine at `end`, the coach's at `start`; each `Text` gets
    `textDirection` from its first strong character (helper + tests with
    mixed AR/EN); time under each bubble (app time format, both languages);
    "Seen" under my newest message when `otherReadAt` ≥ its time.
  - Plain text only: no link detection, `SelectableText` or `Text` — never a
    clickable URL.
  - Deleted: "Message deleted" / "الرسالة اتمسحت" in muted style.
  - Load older at the top (keyset `before` = the oldest shown), spinner, stop
    when `more` is false.
  - Long press (and a semantics action) on: my message (not pending, < 24 h
    old) → Delete (confirm); a coach message → Report (sheet: the five reasons
    as radio items in both languages, optional note ≤ 500 with counter, Send;
    success → "Thanks. We'll review it within 24 hours." / AR; `duplicate` is
    success too).
  - Composer pinned at the bottom: multi-line, `maxLength` 2000 with the
    counter only near the end (≥ 1800), Send disabled when empty/invalid.
    Sending puts the item in the outbox first, then drains.
  - `canSend == false`: no composer; a banner: muted → "Your coach paused
    messages from you." / ended (read-only window) → "You left this coach.
    You can read these messages until <date>." (date = left + 30 days, if the
    membership's end date is known; else without the date).
  - `mark_thread_read` when the screen shows the newest page and on each
    refresh while visible (not when offline; ignore failures).
  - Real-time: `GymSignal.messages` (new kind `messages` in
    `gym_signal.dart`, parsed from the person channel the app already listens
    on) → reload the newest page (debounced like the others).
  - States: loading (cache first if any), empty ("No messages yet. Say hi to
    your coach." / AR), error with retry, offline (global banner; cached
    thread + outbox still shown, composer still works = queued).
  - All touch targets ≥ 48, `EdgeInsetsDirectional`, tokens only.
- Push: `PushTapKind.coachMessage` for `type: coach_message`. Its data has
  **no `id`** (only `gym_id`): accept it without `id` for this kind only (keep
  every other kind strict), and open the messages screen of the person's
  active trainee membership of that coach space (`checkinDueMembershipFor`
  style helper); none → Profile. Tests in `push_service_test.dart` and the
  host test. Update `docs/decisions/push_notifications.md`.

## Analytics (no text, no ids)

`messages_opened {source: card|push}`, `message_sent {queued: bool}`,
`message_failed {reason}`, `message_deleted`, `message_reported {reason}`.
List them in the feature doc; check the allow-list test in
`test/security/gym_account_app_test.dart` the way C2e did (properties built
in a `*_analytics.dart` helper are pinned in its own test).

## Legal texts (same PR; design §11.4)

- `website/privacy.html` EN + AR, "Online coaching": messages with your coach
  (what is stored, that the coach and Azm's operators only for a report or a
  legal request can read them, not end-to-end encrypted), kept while you train
  with the coach, read-only 30 days after leaving then deleted, a reported
  message is kept 90 days even if deleted, the newest messages are kept on your
  phone until you sign out. Bump "Last updated" to today in both languages and
  `ConsentStore.current` (+ its tests).
- `website/terms.html` EN + AR, coaching terms: the coach is responsible for
  their advice; not medical advice; no illegal, abusive, sexual or unsafe
  content; Report on any coach message, answered within 24 hours; Azm may
  end a coaching space after reports; links in messages are not clickable;
  minimum age 18 for coaching (check what C1c already wrote and extend, don't
  duplicate). Bump its date if it has one, and the consent version if terms
  are part of it.
- `website/delete-account.html` EN + AR: messages, check-ins and progress
  photos are deleted with the account; a coach must close their coaching
  first (clients keep their check-ins).
- Store forms: `store/play_app_content.json` and `store/privacy_forms.md`:
  add "Messages → Other in-app messages" (collected, shared with the coach,
  not for ads, required for the feature, deletable) if not there.
- `test/security/store_pages_test.dart` and any website test must stay green.

## Tests

- Unit: entity parsing (good, bad items skipped, wrong role), `MessageText`
  (hostile input: empty, 2001 chars, control and bidi characters, injection-
  like strings, emoji), repository answers → failures, every use case,
  `DrainOutbox` (order, duplicate, rate_limited stops, muted marks failed and
  continues, network failure keeps all), SQLite cache/outbox (replace 50,
  erase, upgrade step), direction helper.
- Controller tests for the thread (cache then network, send online/offline,
  retry, delete, report, load older, signal refresh, mark read).
- Widget: `coach_messages_view_test.dart` with one `screensUiTests({...})`
  listing: loading, empty, thread (mixed AR/EN, mine/coach, deleted, pending,
  failed, seen), muted, read-only, error. Coach card badge test.
- Security: deep link cases (above), hostile message/note input, push tap
  without `id` only for `coach_message`.
- Integration: `integration_test/flows/coach_messages_flow.dart` (demo style
  with `beat`, wired in `app_test.dart` like `coach_checkin_flow`): coach card
  → Messages → type and send → the coach's reply arrives (fake signal) →
  long-press → Report → reason → sent. Must compile (no device here).

## Docs (same PR)

`docs/features/online_coaching.md` (C3c section, status row, analytics,
offline), `docs/deep_links.md`, `docs/security.md` (message text cached on
the phone, cleared on sign-out; never in logs/analytics/push), handoff (C3c
row "merged (this PR)", next step C4a; known issues found).

## Checks

`flutter analyze`, `dart format --set-exit-if-changed lib test integration_test`,
narrow tests while building, the full `flutter test` once, `test/security/`,
`test/l10n/arb_test.dart`, golden updates for the new view and a look at the
en/ar phone screenshots and one dark/large-text one.
