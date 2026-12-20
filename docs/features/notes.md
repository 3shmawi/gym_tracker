# Notes

Spec (approved 2026-12-02): [`../designs/notes.md`](../designs/notes.md).

## Status
| Step | What | State |
|---|---|---|
| PR 1 | Local notes: schema v2, the Notes screen, the home button, `/notes`, removal on delete account (behind `notes`) | merged (#149) |
| PR 2 | Per exercise: the workout's note button and sheet, the latest note on the workout card and home, the exercise screen's Notes card | merged (#150) |
| PR 3 | Backend: `personal_notes`, `save_personal_notes`, `delete_my_backup`, pgTAP (migration 0026, see docs/security.md → Notes) | merged (#151), deployed |
| PR 4 | Backup and restore of notes, Back up now, privacy and store texts | this PR (flag on in staging and prod, see Rollout) |

## What it does
A member writes down what the plan can't hold, like sending themselves a
WhatsApp message: how the day went, what they changed, or something about
one exercise ("seat on 4"). Notes are written **offline first**: Send saves
on the phone at once, with no network.

## User flows
1. **Home → note button** (top bar, next to Menu; only with the `notes`
   flag). The Notes screen opens with the keyboard up (`/notes?compose=1`).
2. **Write → Send.** The note appears at the bottom of the thread; the field
   clears and stays ready for the next one. Empty text or more than 1000
   characters (or 20 lines) can't be sent; past 900 a counter shows.
3. **Link to an exercise** (link button): the exercises of the workout in
   progress (or the next day) first, then the rest of the plan. The bubble
   shows the exercise; tapping it opens `/progress/<id>`.
4. **Long press a note:** Copy, Edit (the composer shows "Editing note" with
   ×), Delete (asks first).
5. The thread: newest at the bottom, a header per day (Today, Yesterday,
   "Fri, Nov 27"), the time on each note. A note's text keeps its own
   direction (an English note in the Arabic app reads left to right).

6. **During the workout** (the exercise being done, and its superset
   partner): **Notes** next to "How to do it" opens a sheet with that
   exercise's last 20 notes and a composer already linked to the exercise
   and today's day; "See all notes" opens `/notes?exercise=<id>`. Not on the
   other exercises' lines: a second button left no room for the name on a
   small phone with large text (pick the exercise, then write).
6b. **After the workout (Done today)**: once a workout is finished, home
   shows "Done today" with its exercises; tapping one opens the same sheet
   as flow 6 (linked to the exercise and the day of that workout), so a
   note can still be written after Finish. Event `today_note_opened`.
7. **The latest note is read when it matters:** under the exercise being
   done ("Seat on 4") and under each exercise on the home list. The whole
   note, wrapping (the app never cuts text off), new lines as spaces.
8. **Exercise screen** (`/progress/<id>`): a "Your notes" card under the
   exercise card with the newest three, **Add a note** (the same sheet) and
   **See all notes**. Without notes: what to write ("the seat, the grip,
   how it felt").

States: loading; empty (what notes are for); error + Try again; **notes
unavailable** when the phone's database didn't open this start (the
workouts then use the old preferences): "They'll be back when you reopen
the app" (no composer). Offline needs nothing: notes are local.

## Architecture
- `domain/`: `Note` (its `toString` never prints the text), `NoteRules`
  (clean: control characters except new lines and the bidi override marks
  removed; 1–1000 code points, ≤ 20 lines; ids `^[A-Za-z0-9_-]{1,64}$`),
  `NotesRepository`, `WriteNote` (add / edit / delete, the 10,000 cap, new
  UUID v4 ids from `core/ids/uuid.dart`).
- `data/`: `SqliteNotesRepository` on the `notes` table of `azm.db` (schema
  **version 2**; times in microseconds UTC). A database error becomes
  `NotesStoreError(step)`, never sqflite's message (it quotes the SQL
  arguments, i.e. the note). A row that breaks the rules goes to
  `quarantine`. A deleted note is removed at once unless it was backed up
  (then an empty `deleted = 1` row waits for the backup: PR 4).
  `UnavailableNotesRepository` when there is no database
  (`NotesFailure(unavailable)`).
- **The upgrade 1 → 2** (`WorkoutDatabase._upgrade`): `CREATE … IF NOT
  EXISTS`, inside sqflite's transaction. A failed upgrade throws
  `DatabaseUpgradeException`: the file is **kept** (never set aside as
  corrupt), this start uses the preferences (event
  `local_db_migration_failed {reason: upgrade}`), the next start tries
  again. An older build opening the file sets the version back to 1 and
  leaves the table; the next upgrade finds it.
- `presentation/`: `notesControllerProvider(exerciseId?)` (family: all
  notes or one exercise's; every write refreshes `latestNotesProvider`),
  `latestNotesProvider` (each exercise's newest note,
  `NotesRepository.latestByExercise`, one SQL `GROUP BY`; empty when the
  flag is off or notes are unavailable: a hint is never an error),
  `noteExercisesProvider`, `noteExerciseNamesProvider`, `NotesPage` →
  `NotesView`, `showExerciseNotesSheet` → `ExerciseNotesSheet`, and the
  shared `NoteBubble`, `NoteComposer`, `NoteLine` (`widgets/`).
- `notesEnabledProvider` (`NotesFlag`, cached like the backup flag, no
  flicker) shows the home button; the router's `_notesGate` sends `/notes`
  home when the flag is off.
- **Leaving the phone:** delete account with "also delete this phone's
  workouts" clears the notes too. Sign-out's "Remove it from this phone" is
  offered only when there are **no notes**, because they aren't backed up
  until PR 4 (removing them would lose them).

## Backup and restore (PR 4)
Backup is one phone's copy, for getting your data back on a new phone
(owner decision); two phones on one account don't share notes live.
- **Sending** (`RunBackup` step 4, after workouts, plan and state): the
  `notes` rows with `synced_at` empty and no `sync_problem`
  (`SqliteNotesQueue`), oldest change first, 100 per
  `save_personal_notes` call. Stored or deleted → `markSynced(id,
  updatedAt)`, which matches the version that was sent, so an edit made
  while it uploads stays queued; a confirmed delete removes the row.
  Refused (or not answered) → `sync_problem`: kept on the phone, never sent
  in a loop, sent again only after an edit. A network failure stops the run
  (the usual back-off).
- **Status**: `BackupStatus.notesPending` / `notesProblems`. "Up to date"
  needs workouts **and** notes sent, so sign-out's "Remove it from this
  phone" is offered only then (and it deletes the notes and both restore
  positions). The Settings card says "2 notes are waiting for the internet"
  / "1 note could not be backed up", on their own line when workouts wait
  too.
- **Back up now** (Settings → Backup, when up to date): runs the backup at
  once, e.g. before changing phones. Backup can be turned on at any time;
  every note on the phone then goes up.
- **Restore** (`RestoreNotes`, the last step of `RunRestore`): 200 a page,
  ordered by `(created_at, client_id)`, the position saved in
  `BackupSettings.notesRestoreCursor` after every page; notes arrive marked
  as backed up and never overwrite one on the phone. A restore stopped
  there goes on from `_resumeRestore`. A phone set up before this version
  has nothing to fetch (its notes go up normally).
- **A damaged database** set aside and rebuilt: with backup on, the notes
  restore position is set to `start`, so the next run brings them back.
- **Erase backup** (`delete_my_backup`) → every note waits again; deleted
  rows are dropped. **Delete account** with "erase": the notes on the phone
  go too (the account's go by cascade). Its list says "Your backed-up
  notes".
- Rows from the account are checked like typed notes (`RestoreRows.note`):
  anything off is skipped and counted, never stored.
- **Privacy policy** changed 2026-12-03 (notes in the backup):
  `ConsentStore.current` is that date, so every member is asked to agree
  again once on the next start.

## Rollout
The `notes` flag (PostHog, id 394754) has been **on in staging and prod
since 2026-12-03** (owner's decision, before the store release with PR 4).
Until that release is installed, a member on the older version writes notes
on the phone only; that version hides sign-out's "Remove it from this
phone" while they have notes, so nothing is lost. Once they update, the
next backup run sends every note.

## Analytics events
| Event | When | Properties |
|---|---|---|
| `notes_opened` | The Notes screen opened | `source`: `home` \| `link` |
| `note_added` | A note was saved | `source`: `home` \| `link` \| `workout` \| `exercise`, `linked` (bool) |
| `today_note_opened` | An exercise of "Done today" on home opened its sheet | `exercises` (count in that workout) |
| `note_edited` | A note was changed | none |
| `note_deleted` | A note was deleted | none |

Never the text, the exercise or an id.

## Feature flags
`notes` (`Flags.notes`): on in staging and prod (Rollout). It hides the
UI only; the table exists either way.

## Tests
- `test/core/ids/uuid_test.dart`
- `test/features/notes/domain/note_rules_test.dart`: empty, spaces,
  1000/1001, emoji, 21 lines, invisible and bidi characters, hostile text,
  ids, no text in `toString`.
- `test/features/notes/data/sqlite_notes_repository_test.dart`: order,
  per exercise, refused text, edit, delete (backed up or not), the cap,
  clear, quarantine, no text in database errors, unavailable.
- `test/features/workout/data/local/workout_database_test.dart` → "schema
  version 2": new install, upgrade keeps workouts, downgrade and back, a
  failed upgrade keeps the file.
- `test/features/notes/presentation/notes_view_test.dart` (+
  `screensUiTests`: empty, thread, unavailable) and
  `notes_controller_test.dart`.
- `test/security/deep_link_test.dart` → `/notes`: flag off, hostile query
  values, look-alike paths.
- `test/features/gym/domain/gym_usecases_test.dart`: delete account clears
  notes only with "erase".
- Part 2: `exercise_notes_sheet_test.dart` (+ `screensUiTests`), the
  "notes (notes flag)" group of `active_workout_view_test.dart`
  (+ `active_workout_with_notes`), the notes card in
  `exercise_history_view_test.dart` (+ `exercise_history_with_notes`), the
  home line in `next_workout_view_test.dart`, `latestByExercise` in the
  repository test.
- Integration (demo): `integration_test/flows/notes_flow.dart`, run from
  `app_test.dart` ("Notes: a quick note, a note on an exercise, an edit"),
  then home's note line, the workout card's note, a note from the
  workout's sheet.

## Decisions & edge cases
See the spec, [`../designs/notes.md`](../designs/notes.md): owner decisions
(offline first, backup for a new phone only, never visible to a gym, the
home button), the review log, and the PR split.
- Two phones on one account don't share notes live (as workouts today).
- A database file found corrupt and set aside loses the notes that were not
  backed up (workouts come back from the old preferences; notes have no such
  copy).

## Demo & post
**Hook:** Your gym notebook, in your pocket.
**Scenario:** home → note button → "Gym was full, did legs first." → link
the bench press → "Seat on 4, grip a bit wider." → long press → edit.
**Caption (English):** Write down what your plan can't hold: how you felt,
what you changed, or a note on one exercise. It saves instantly, even with
no signal in the gym.
**Caption (Egyptian Arabic):** اكتب اللي الخطة مش شايلاه: حسّيت بإيه، غيّرت
إيه، أو ملاحظة على تمرين معيّن. بتتحفظ على طول، حتى لو مفيش شبكة في الجيم.
**Hashtags:** #flutter #buildinpublic #gym #fitness
