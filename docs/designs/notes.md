# Design: notes (quick notes and per-exercise notes)

Status: **approved by the owner 2026-12-02** (open questions answered with the recommendations: the latest note shows on the home list too; notes can be edited at any time). Reviewed
by three EGM reviewers (design, implementation readiness, code accuracy);
their findings are folded in (see "Review log" at the end).

Owner decisions (2026-12-02):
- Notes are **always written offline first** (the gym often has no internet).
- They are saved on the phone **and** go into "Back up my training".
- Backup is **for getting your data back on a new phone**, and the member
  can turn it on (or back up now) **whenever they want**. Live sync between
  two phones on one account stays out of scope, as for workouts today (§4).
- Notes are **never** visible to a gym or captain.
- The quick button is a **note icon in the home top bar**.

## Goal
A member writes down what the plan can't hold, as fast as a WhatsApp
message:
- a **quick note** about the day ("slept badly", "gym was full, did the
  machines in another order", "left knee hurt");
- a **note on an exercise** that shows up the next time they do it ("seat on
  4", "grip wider", "last set too heavy, drop 2.5").

Non-goals (v1): pictures or voice, reminders, sharing with the captain,
search, export, rich text or links, live sync between two phones.

## What exists today (checked 2026-12-02 against the code)
- Workouts live in SQLite (`azm.db`, `WorkoutDatabase`, schema **version 1**:
  `sessions`, `kv`, `quarantine`). `WorkoutDatabase.open` treats **any**
  `DatabaseException` while opening as a corrupt file: it renames the file
  `azm.db.corrupt-<time>` and rebuilds it from the old preferences
  (`workout_database.dart` ~91–100). If the database can't open, that start
  uses SharedPreferences.
- Backup (`features/backup/`, migration 0022): `private.current_person_id()`,
  `save_personal_plan`, `personal_state`, `delete_my_backup()`, solo workouts
  in `workout_sessions` with a 20,000 cap, advisory locks 1 and 2.
  `BackupSync.run()` runs after a workout, at start, on resume and when the
  network returns; it first finishes an unfinished restore
  (`_resumeRestore`, stops when the cursor is `done`), then `RunBackup`
  (workouts → plan → state). `SqliteBackupQueue` keeps refused workouts with
  `sync_problem`.
- Restore runs **once** per sign-in (`RunRestore` → `RestoreSessions`,
  cursor in `BackupSettings.restoreCursor`). There is no regular download,
  so a second phone never sees the first one's new workouts. That is fine
  for "new phone" and is the model notes follow.
- Sign-out "Remove it from this phone" (`BackupSync.removeTrainingFromPhone`,
  `backup_sync.dart` ~132) clears the history and the workout cursor; it is
  offered only when the backup is up to date (`BackupState.upToDate`,
  `profile_page.dart` ~57). Delete account's "erase the local copy" switch
  always shows (`delete_account_view.dart` ~107) and runs through
  `DeleteAccount` → `EndAccount` → `clearHistory()` (`end_account.dart`
  ~42–46), not through `BackupSync`.
- Signing in with the email code on a second phone does **not** sign the
  first out (Supabase's sign-out is per device). Both phones then upload,
  and neither downloads the other's later data.
- No "Back up now" button today: backup runs by itself when it is on.
- Exercise ids: library exercises share one id everywhere (solo and every
  gym); custom exercises get `ex-…` ids (made by the app's plan editor and by
  the captain dashboard, `dashboard/src/plans/model.ts`).
- Home bar: one `AppIconButton` (Menu), with a code comment "one menu button
  instead of four icons" (`next_workout_view.dart` ~157): the owner's
  decision adds a second, notes only. "How to do it" is an icon-only
  `AppIconButton` (key `how_to_<id>`) on both `_CurrentExercise` and
  `_ExerciseLine` rows of the active workout (`active_workout_view.dart`). `/progress/<exerciseId>` shows an exercise (card, how-to,
  history) since PR #148. Menus use `AppMenuCard` / `AppMenuRow` (PR #148).
- Feature flags: `Flags` constants + cached notifiers (like
  `TrainingBackupFlag`) in `lib/core/feature_flags/`.

## Decisions

### 1. What a note is
| Field | Rule |
|---|---|
| `id` | UUID v4 made on the phone; the server's `client_id`. |
| `body` | Plain text, trimmed, **1–1000 Unicode code points** (phone and server count the same way), at most **20 lines**, control characters except newline removed. Shown with `Text` only: never parsed as links, HTML or markdown. |
| `exerciseId` | Optional: the exercise it is about (`^[A-Za-z0-9_-]{1,64}$`). Not tied to a plan or gym, so a library exercise shows its notes in every workspace. |
| `dayId` | Optional, display only ("Day 2" chip) when written during a workout. Same pattern. |
| `createdAt` | Set on the phone (UTC). Notes are ordered by it. |
| `updatedAt` | Set on every edit (UTC). Used only to know an edit is waiting (§4), never to settle conflicts between phones. |

Time units on the phone: `created_at` / `updated_at` are **microseconds** since
the epoch, UTC (like `sessions.finished_at`); `synced_at` is
**milliseconds** (like `sessions.synced_at`). Ids are made by a shared UUID
v4 helper pulled out of `SecureInstallIdStore._newUuid` (there is no `uuid`
package). Body cleaning reuses `PlanNames`' invisible-character rule
(it also removes bidi override marks), keeping `\n`, and counts code points
like `PlanNames.length`.

A note written in a gym workspace is still the person's own: it is not
tagged with the gym, and the gym never sees it.

### 2. On the phone
**Schema version 1 → 2**, created in both `onCreate` (new installs) and
`onUpgrade` (existing ones), all statements `IF NOT EXISTS`, awaited, run
on the `db` sqflite passes in (it is already inside a transaction):
```sql
CREATE TABLE IF NOT EXISTS notes(
  id TEXT PRIMARY KEY,
  body TEXT NOT NULL,
  exercise_id TEXT,
  day_id TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,   -- 1: deleted, waiting to delete it in the backup
  synced_at INTEGER,                    -- null: waiting for the backup
  sync_problem TEXT                     -- the backup refused it (kept on the phone)
);
CREATE INDEX IF NOT EXISTS notes_by_exercise ON notes(exercise_id, created_at);
CREATE INDEX IF NOT EXISTS notes_by_time ON notes(created_at);
```
- **Upgrade safety** (a review blocker). `open` tells an *upgrade* failure
  apart from a corrupt file. An exception from `onUpgrade` **never** sets
  the file aside. That start uses the preferences fallback, reports to
  Monitoring and tries again next start. **Downgrade** (an older build): no
  `onDowngrade`. The older build ignores the `notes` table, and the next
  upgrade's `IF NOT EXISTS` finds it in place.
- **Writing** is one local transaction and never waits for the network.
  Send works in flight mode, and the note is on screen at once.
- **Delete**: backup **off**, or the note was never backed up → the row is
  deleted at once. Backup **on** and the note was backed up → `deleted = 1`,
  body emptied, `synced_at = null`. When the server confirms the delete, the
  row is removed. So deleted rows exist only while a delete is waiting.
- **Edit**: new body/link, `updated_at = now`, `synced_at = null`,
  `sync_problem = null`.
- **Cap**: **10,000 rows** on the phone (all rows, so deleting and writing in
  a loop can't grow it), checked in the repository before an insert:
  "You've reached the notes limit — delete some to write new ones".
- **Note text never reaches logs or Sentry**: `SqliteNotesRepository`
  catches database errors and rethrows a body-free `NotesStoreError(kind)`
  (sqflite's `DatabaseException` text includes SQL arguments, so it holds
  the body). A test forces a constraint error and checks what Monitoring
  receives. `Note.toString()` has no body.
- **Database couldn't open this start** (preferences fallback): there is no
  notes store. The Notes screen shows `ErrorView` with the new failure
  `NotesUnavailableFailure` ("Notes aren't available right now", Retry tries
  the database again). The workout card and home show no notes line. No
  second copy in preferences. Retry re-reads; the database is opened again
  only at the next start (like workouts), so the message says "Notes will be
  back after you reopen the app". A database file found corrupt and set
  aside loses the notes that were not backed up (workouts come back from the
  old preferences, notes have no such copy): written in the feature doc.
- Rows the app can't read go to `quarantine` (the existing path), not
  silently skipped.
- **Database repaired** (`report.repaired`, the file was set aside) and
  backup on: the notes restore cursor is reset, so notes come back from the
  backup on the next `BackupSync.run()` (§4).
- Feature folder `lib/features/notes/` (layered). `domain/`: `Note`,
  `NoteBody` (validation), `NotesRepository`, `NotesQueue`, use cases
  `AddNote`, `EditNote`, `DeleteNote`, `LatestNotes`. `data/`:
  `SqliteNotesRepository`, `SqliteNotesQueue`. `presentation/`.
  `WorkoutDatabase` owns the schema (one file, one version) and exposes the
  `Database`. Providers: `notesRepositoryProvider` (null without a
  database), `notesQueueProvider`.

### 3. On the server (migration `0026_personal_notes.sql`)
```sql
create table public.personal_notes (
  person_id   uuid not null references public.people(id) on delete cascade,
  client_id   uuid not null,
  body        text not null,
  exercise_id text,
  day_id      text,
  created_at  timestamptz not null,
  updated_at  timestamptz not null,
  primary key (person_id, client_id),
  check (char_length(body) between 1 and 1000),
  check (array_length(string_to_array(body, E'\n'), 1) <= 20),
  check (exercise_id is null or exercise_id ~ '^[A-Za-z0-9_-]{1,64}$'),
  check (day_id is null or day_id ~ '^[A-Za-z0-9_-]{1,64}$')
);
create index personal_notes_restore on public.personal_notes(person_id, created_at, client_id);
```
- **RLS** on. Revoke all from `anon` and `authenticated`, then grant back
  `select` to `authenticated` only. One policy: `for select to authenticated
  using (person_id = (select private.current_person_id()))`. **No staff
  policy**: captains, owners and the dashboard never read notes. pgTAP
  proves it, also for a captain of the member's own gym.
- **Writes only through** `save_personal_notes(p_notes jsonb) returns jsonb`.
  It is `security definer`, `set search_path = ''`, with qualified names,
  `revoke … from public, anon`, `grant execute … to authenticated`.
  - **Input**: a JSON array of up to **100** items `{client_id, body,
    exercise_id, day_id, created_at, updated_at, deleted}` (times ISO UTC;
    `deleted: true` items need only `client_id`).
  - **Whole-call errors**: no person → `forbidden` (42501); not an array,
    more than 100 items, or a repeated `client_id` → `invalid_notes` (22023).
  - Takes the per-person **advisory lock 3** (0022 uses 1 and 2), so two
    calls can't both pass the cap.
  - Per item: `deleted` → `delete` the row (none is fine). Otherwise upsert
    by `(person_id, client_id)`, and the phone's version replaces the stored
    one (backup is one phone's copy, §4). Checks: the table's checks,
    `created_at` from 2020 to now + 1 day, `updated_at` ≥ `created_at` and
    ≤ now + 1 day.
  - **Output**: `{"stored": [ids], "deleted": [ids], "refused": [{"client_id":
    id, "reason": "invalid_note" | "too_many_notes"}]}`. A refused item
    doesn't fail the others.
- **Cap**: 10,000 notes per person, counted under the lock. Over the cap,
  new ids get `too_many_notes`; edits of existing ones still pass.
- `delete_my_backup()` also deletes the person's notes, and its result adds
  `notes_deleted` (a count). Account deletion cascades from `people`: the
  `delete-account` function is unchanged, and `supabase/tests/account_deletion.test.sql` proves the notes
  go.
- **Dart mapping**: `forbidden` → `UnauthorizedFailure`, `invalid_notes` →
  `ValidationFailure`, the rest as `guard` maps today.

### 4. Backup and restore (one phone's copy, for moving to a new phone)
- **Sending**: in `RunBackup`, after state: rows with `synced_at` null and
  no `sync_problem`, ordered by `updated_at`, then `id`, 100 a call. The
  triggers and back-off are the existing ones.
  - `stored` / `deleted` → `markSynced(id, updatedAt)`. The update is `WHERE
    id = ? AND updated_at = ?`, so an edit made while uploading stays
    queued. A confirmed delete removes the row.
  - `refused` → `sync_problem = reason`: the note stays on the phone, isn't
    sent again (until edited), and is counted as "couldn't back up".
  - A network failure stops the run, as for workouts.
- **Only when backup is on.** Turning backup on queues every note once.
  `disableAndErase` / `delete_my_backup` → `NotesQueue.resetAll()`: every
  note waits again, and deleted rows are dropped.
- **Restore** (a new phone, or a sign-in that restores):
  - `RunRestore` gets a step after state, `RestoreNotes`, with its own
    cursor `BackupSettings.notesRestoreCursor`
    (`<created_at ISO>|<client_id>`, `done`, or null = not started).
  - Pages: 200 at a time, ordered by `(created_at, client_id)`, filtered
    `person_id = me`, fetching 201 to know whether more follow.
  - Each row: `insert or ignore` by id, arriving with `synced_at` set.
  - `_resumeRestore` also finishes an unfinished notes cursor.
  - A phone set up **before** this release has its workout cursor `done`
    and its notes cursor null. Its own notes upload normally. Nothing needs
    to come down, because its backup has no notes from elsewhere.
  - A restore that would pass the phone's 10,000 cap stops at the cap and
    reports it, which can't happen when the server holds at most 10,000.
- **Two phones on one account** (out of scope): each phone uploads its own
  notes. The account then holds both phones' notes, and an edit of the same
  note on both phones keeps the last upload. Neither phone downloads the
  other's later notes. Same as workouts today, written in the feature doc.
- **Backup card** (`BackupStatus` gets `notesPending`, `notesProblems`): "3
  workouts and 2 notes waiting", "1 note couldn't be backed up". The state
  is `upToDate` only when workouts **and** notes are sent. So sign-out's
  "Remove it from this phone" is offered only then, and it also deletes the
  notes and both cursors (`removeTrainingFromPhone`). `EndAccount
  eraseLocalWorkouts` (the `DeleteAccount` path) also deletes the notes,
  and its "what you lose" list gets a notes line.
- **Back up now** (owner: "backup whenever they need"): the Backup card in
  Settings gets a "Back up now" button while backup is on. It runs
  `BackupSync.run()` at once (spinner, then the card's usual result). Backup
  can be turned on at any time; turning it on sends everything on the phone,
  notes included.

### 5. UX (follows the Design System; no Design board yet)
New icons in `AdaptiveIcons`: `note` (SF `note.text` / Material
`sticky_note_2_outlined`), `noteAdd`, `link`. No emoji in the UI.

**Notes screen** `/notes` (route name `notes`):
- Opened from the **note icon in the home top bar** (next to Menu; tooltip
  "Notes"; key `home_notes_button`). From that button the screen opens with
  `?compose=1`, and the composer has focus as it appears, with the keyboard
  up.
- **Thread** like your own WhatsApp messages: bubbles on the end side,
  newest at the bottom, day headers ("Today", "Yesterday", "Tue, Oct 27"),
  the time under each. A note about an exercise shows a chip ("Bench
  press"). Tapping the chip opens `/progress/<id>`. Built by a reversed
  `ListView.builder`: bubbles are plain rounded surfaces (`palette` tokens),
  not glass cards.
- **Composer** (a bar pinned at the bottom):
  - a growing field (1–6 lines visible);
  - a **link** button: pick an exercise in this order: the workout in
    progress' day, else the next day, in plan order; then the other days,
    in plan order, each exercise once. The pick shows as a removable chip.
  - **Send**: on when the text is valid. Over 1000 the counter turns error
    colour and Send is off. Send clears the field and keeps the keyboard up.
- **Long press a bubble** → `showAppSheet` with an `AppMenuCard` of
  `AppMenuRow`s: Copy, Edit, Link to an exercise / Unlink, Delete
  (`danger`; asks first with the `showPlanDeleteSheet` pattern). Edit fills the composer with an
  "Editing note" bar and a × to cancel.
- **States**: loading; empty ("Write what the plan can't hold — how you
  felt, what you changed. Notes stay on your phone" + "and in your backup"
  when backup is on); error + Retry; offline needs nothing.

**Per exercise:**
- **During the workout**: a **note** `AppIconButton` (key `note_<id>`, ≥ 48,
  label "Notes for <exercise>") next to "How to do it" on `_CurrentExercise`
  (the exercise being done and its superset partner). Built in PR 2: not
  on `_ExerciseLine` rows, where a second button left no room for the name
  on a small phone with large text; pick the exercise, then write. It opens a sheet: the
  exercise's last 20 notes, newest first, plus "See all" (`/notes?exercise=
  <id>`), plus the composer, already linked to the exercise and the day.
  `_CurrentExercise` shows the **latest note** of the exercise as one line
  under the targets: note icon + text, secondary colour, one line, ellipsis.
- **Home list**: the same one line under an exercise that has a note
  (owner question 1).
- **Exercise screen** (`/progress/<id>`): a "Notes" card under the exercise
  card, with the last 3 notes, "Add a note" (opens the sheet) and "See all".
- `/notes?exercise=<id>`: the thread filtered to one exercise, titled with
  its name, composer linked. An unknown or hostile id shows the empty
  thread, never an error.
- **Flag off**: no button, line or card. `/notes…` links open home through a
  router gate like `_moveGate` (`app_router.dart`). `AppRoutes.notes` sits
  next to `exerciseHistory`; ids are checked with the same pattern as the
  server's `c_id_re`.

### 6. Privacy and stores
- Notes may hold **health information** the member types ("knee hurt").
- **Privacy policy** (English + Arabic):
  - "Backing up your training": add "notes you write (free text, may
    include how you felt or an injury)".
  - "Never visible to a gym", said explicitly.
  - `website/delete-account.html`: deletion includes notes.
- **Google Play Data safety** (`store/play_app_content.json`): "Health and
  fitness → **Health info**" (optional, user-entered, collected only with
  backup on, not shared, deletable), plus "App activity → Other
  user-generated content".
- **App Store privacy**: "Health & Fitness → Health" and "User Content →
  Other User Content", linked to the user, not used for tracking.
- Both store categories are to be confirmed against Google's and Apple's
  current pages in PR 4, with the date written in `store/`.
- **Analytics** (never the text, never the exercise): `note_added` `{source:
  home|workout|exercise, linked: bool}`, `note_edited`, `note_deleted`,
  `notes_opened` `{source: home|workout|exercise|link}`. Listed in the
  analytics security test.

### 7. Rollout
- Feature flag **`notes`** (`Flags.notes`, cached notifier like
  `TrainingBackupFlag`): off in prod until the last PR, on in staging.
- The flag hides the UI only. The schema and migration exist either way. A
  member with notes and backup on keeps backing them up even if the flag
  goes off again, so no data is stranded.
- The migration merges (and deploys) before any app that sends notes.

### 8. PR split (each safe alone)
1. **Local notes**:
   - schema v2 with the upgrade-safety change and its tests;
   - `features/notes/` domain + data;
   - the Notes screen + home button + `/notes`;
   - sign-out / delete-account removal of notes;
   - flag, l10n, `AdaptiveIcons`;
   - integration demo `integration_test/flows/notes_flow.dart` (run from `app_test.dart`, like the other flows);
   - `docs/features/notes.md`.
2. **Per exercise**:
   - workout button + sheet + latest-note line;
   - home line;
   - exercise screen card;
   - `/notes?exercise=`.
3. **Backend**:
   - migration 0026, `save_personal_notes`, `delete_my_backup` change;
   - `supabase/tests/personal_notes_rls.test.sql`: anon nothing, own rows
     only, no staff, cap, lock, duplicates, hostile bodies, delete;
   - the account-deletion cascade proved in
     `supabase/tests/account_deletion.test.sql` (the Deno handler never
     touches the database); the cascade is described in 0026's header
     instead of editing the deployed 0011;
   - `docs/security.md`.
4. **Backup + restore of notes**:
   - queue, `RunBackup` step, `RestoreNotes` (reusing the `RestoreSessions`
     page loop and `RestoreCursor` checks), repaired-database reset;
   - Backup card counts, "remove" rule, **Back up now** button;
   - privacy + store texts, `docs/features/backup.md`;
   - flag on in prod.

### 9. Tests
- **Domain**:
  - body rules: empty, spaces only, 1000 / 1001 code points, emoji, 21
    lines, control characters, RTL + LTR mixed, `<script>`, SQL-like text
    stored as text;
  - edit, delete (backed up or not), cap.
- **Data**:
  - upgrade v1 → v2 keeps every workout (a v1 file fixture);
  - fresh v2;
  - v2 → v1 build → v2 again;
  - `onUpgrade` throws → the file is **not** set aside, the preferences are
    used, the workouts are intact;
  - queries by exercise;
  - hostile stored rows skipped;
  - `markSynced` with a changed `updated_at` keeps the row queued;
  - no body in errors sent to Monitoring.
- **Widgets**:
  - Notes screen: empty, thread with day headers, chip, composer valid /
    over limit, compose focus, edit mode, long-press menu, delete confirm,
    error + retry, unavailable;
  - workout sheet and card line, home line, exercise card;
  - `screensUiTests` for each screen and sheet.
- **Backup**:
  - `RunBackup` with notes stored / refused / network down;
  - `RestoreNotes` paging and resume;
  - status counts;
  - "remove" offered only when notes are sent.
- **Security**:
  - `deep_link_test.dart`: `/notes`, `/notes?compose=1`,
    `/notes?exercise=<hostile>`, flag off;
  - analytics test (no text);
  - pgTAP as in PR 3.
- **Integration (demo)**:
  - home → note icon → type "Gym was full, did legs first" → send;
  - start the workout → note button on the first exercise → "Seat on 4" →
    send;
  - finish → home shows the line "Seat on 4" under that exercise.

### 10. Strings (en + ar, final wording in PR 1)
`notesTitle`, `notesHomeButton`, `notesEmpty`, `notesEmptyBackedUp`,
`notesComposerHint`, `notesSend`, `notesLinkExercise`, `notesUnlink`,
`notesEditing`, `notesCopy`, `notesEdit`, `notesDelete`,
`notesDeleteConfirm`, `notesTooLong`, `notesLimitReached`,
`notesUnavailable`, `notesSeeAll`, `notesAdd`, `notesForExercise(name)`,
`notesCardTitle`, `notesReopenApp`, `backupNotesWaiting(count)`,
`backupNotesProblems(count)`, `backupNow`, `deleteAccountLossNotes`.

### 11. Docs
- `docs/features/notes.md` (new, linked from `docs/README.md`), with this
  spec under "Decisions & edge cases" and a "Demo & post" section:
  - hook: "Your gym notebook, in your pocket";
  - captions in English and Egyptian Arabic.
- Also updated: `docs/features/workout.md`, `docs/features/backup.md`,
  `docs/deep_links.md`, `docs/security.md`, privacy + delete-account pages,
  `store/`.

## Official docs checked (2026-12-02)
- **sqflite 2.4.6** (pub.dev, the version in `pubspec.yaml`) and its
  `doc/opening_db.md`:
  - `onCreate` runs only for a new database; an existing one needs a higher
    `version` and `onUpgrade`, so the table is created in both;
  - `onCreate` / `onUpgrade` run inside a transaction before the version is
    stored: use the given `db`, await everything, start no transaction;
  - `onDowngrade` is optional (not set here, §2).
- **Supabase, Row Level Security guide**:
  - name the role (`to authenticated`) and wrap helpers in `(select …)`;
  - revoke the default grants and grant back only what is needed;
  - security definer functions use `set search_path = ''` and qualified
    names, with helpers kept in `private`;
  - index the policy column, and test with pgTAP.
  - 0022 already does all of this; 0026 copies it.
- Store data-safety categories: re-checked on the stores' current pages in
  PR 4.

## Owner answers (2026-12-02)
1. The latest exercise note shows on the home list too.
2. Notes can be edited at any time.

## Review log (draft 1 → 2)
- **Blocker, upgrade failure could set the database aside and lose
  workouts.** Fixed in §2 (upgrade errors are separate from corruption,
  `IF NOT EXISTS`, downgrade policy) and tested in §9.
- **Blocker, multi-phone claims were false (restore runs once, the cursor
  misses edits).** Resolved by the owner's decision: backup is one phone's
  copy. Server rows are now upsert + hard delete, with no tombstones kept
  and no last-write-wins. The restore cursor is now `(created_at,
  client_id)`.
- **RPC contract missing.** Written in §3: input, output, errors, lock 3,
  duplicates, time ceilings, Dart mapping.
- **Refused notes blocked the queue.** Fixed with `sync_problem` and
  `markSynced(id, updatedAt)` (§2, §4).
- **Note text could reach Sentry through `DatabaseException`.** Fixed in §2
  (`NotesStoreError`) with a test.
- **Tombstones grew without bound.** Deleted rows now live only until the
  server confirms; the cap counts all rows.
- **Repaired database lost notes.** The notes cursor is reset (§2).
- **Sign-out / erase not wired, "remove" counted workouts only.** Wired in §4
  and moved into PR 1.
- **Flag wiring, fallback failure kind, cap enforcement, icons instead of an
  emoji, l10n keys, integration file, demo section, untestable wording.** All
  in §2, §5, §7, §8 and §10.
- **Code accuracy** (third review): the delete-account path goes through
  `DeleteAccount`, not `BackupSync`. No runtime reopen of the database.
  Grapheme vs code-point lengths now match. Time units are stated. The
  cascade is proved in pgTAP, not Deno. Real widget names for the workout
  buttons. The home-bar rule is overridden by the owner. Existing helpers
  are reused (UUID, text cleaning, quarantine, restore loop, router gate).
- **Play "Health info".** Decided in §6.
