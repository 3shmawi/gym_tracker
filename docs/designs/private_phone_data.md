# Keep health data out of the phone's own backup

*   **Status:** approved by the owner 2026-12-25 (both decisions); built.
    The owner confirmed `training_backup` is on in prod. The EGM
    plugin wasn't loaded, so there was no goldfish review.
*   **Replaces:** "`azm.db` leaves the phone's backups" (`nutrition.md`, decision 5).
*   **Updates when built:** `never_lose_history.md` §1.

## Problem
iCloud and Android back up the app's files. The progress photos are left out;
`azm.db` is not. It holds training **and** body measurements **and** messages
with the coach. Nutrition days would join them.

Apple's guideline 5.1.3(ii) says apps "may not store personal health information
in iCloud". The text doesn't say whether a device backup counts.

## Why not leave the whole file out
The phone's backup is the only copy for someone who never turned on account
backup. Leaving `azm.db` out would lose their **whole training history** on a new
phone. Apple's own page says not to exclude what people made and can't re-create.

## Decision: two files

| File | Holds | Phone backup |
|---|---|---|
| `azm.db` (as today) | workouts, plan, draft, level, notes | **stays in** |
| `private/azm_private.db` (new) | body measurements, photo rows, coach message cache and outbox, nutrition days and targets | **left out** |

**Who loses what when restoring a phone backup onto a new phone:**

| Person | Training | Body measurements | Coach messages |
|---|---|---|---|
| Account backup on | comes back | come back from the account | come back from the server |
| Account backup off | comes back | **lost** (today they come back) | sent ones come back after signing in; unsent ones are lost |

That one loss is the price. Decision 2 makes it visible to the person.

## How
**Folder.** `<app support>/private/`, the same pattern as `body_photos/`. A folder
and not a file, because SQLite makes extra files beside the database (`-journal`,
`-wal`) that hold the same data.
- iOS: `BackupExclusion.exclude(folder)` on **every** start, before the file is
  opened. Apple: some file operations reset the flag, and the flag is guidance to
  the system, "not a mechanism to guarantee". So our texts say "we leave it out",
  not "it can never be there".
- Android: exclude `private/` in `cloud-backup` (12+) and in `backup_rules.xml`
  (11 and older). A direct phone-to-phone move on 12+ still carries it: nothing
  goes to a cloud there.

**The move.** On start, before any screen or sync, if the old tables have rows:
1. In one transaction on the private file: copy every row. The same id in both →
   the newest `updated_at` wins. Check that every id is there, then commit.
2. Only then, delete the rows from `azm.db` with `secure_delete` on, then
   `VACUUM` and checkpoint, so the old bytes don't stay in the file that is
   backed up. Measurements set aside as unreadable (`quarantine`, kind
   `body`) move too.

| Case | What happens |
|---|---|
| Killed between 1 and 2 | The next start repeats both; nothing doubles |
| Private file can't be opened, or no space | The old rows are **not** touched. Body shows its error state; coach messages load from the server and are kept in memory for that run; training works; tried again next start |
| The move can't finish | Everything stays in `azm.db` for that run, and nothing is written to the private file |
| Sign-out or "erase this phone" while the private file can't be used | Remembered in the preferences; the next start erases both files **before** the move, so nothing comes back for the next person |
| Private file damaged | Set aside **inside** `private/`, a new one is made, and the account's rows are pulled again |
| Older app version installed again | The old tables stay, empty, so it doesn't crash. What it adds moves over on the next update |
| A phone backup from before this change is restored | Its rows are in `azm.db`, so they move like the first time |
| A damaged `azm.db` set aside earlier | It may hold body rows: moved into `private/` |

`WorkoutDatabase.version` stays 4, so tracks A and B don't collide with this.

**The trap: pull cursors.** `body.pull_cursor` and `body.photo_pull_cursor` say how
far the phone has read from the account. They are in the preferences, which **are**
in the phone backup. After a restore the body file would be empty while the cursor
says "all read", so the measurements would **never** come back. They move into the
private file, so both are always lost or kept together. Nutrition's cursor starts
there.

**Old copies.** The phone replaces its backups over time. We can't delete the ones
already made.

## Left as it is
- **Workouts stay in.** They are fitness data, and a strict reader could call them
  health information. Losing people's history is worse, and the guideline doesn't
  settle it. The legal review should confirm.
- **Notes stay in:** the person's own words, about training.
- **The gym plan copy** (`gym.plan.<id>`, preferences) can hold a coach's note. It
  stays in; `docs/security.md` already says so.

## PR
One PR holds both parts (P1 and P2 were merged): the private file, the
exclusion, the move, the cursors, the privacy page (en + ar), `security.md`,
`never_lose_history.md`, `body_progress.md`, and the "only on this phone" line on
the Body screen (decision 2). That line is hidden while `training_backup` is off
(there is nothing to turn on) and while a gym share is on (the account has the
body data then).

**It merges before nutrition's app part (N1b)**, so nutrition's tables start in the
private file and never need moving.

**No flag:** storage is chosen before flags load. Its safety is that nothing
is deleted before the copy is checked.

**Before release:** `training_backup` had to be on in prod, or people have no way to
save their measurements. The owner confirmed it on 2026-12-25.

## Tests
- Move: 0, 1 and 5,000 rows; killed at each step; no space; run twice; the same id
  in both; back to the old version and forward again.
- The bytes of `azm.db` no longer contain a marker written in a body note and a
  message.
- Restore case: preferences kept, private file gone → everything is pulled again.
- Private file broken → workouts still load and save.
- `platform_config_test`: both Android files exclude `private/`; the exclusion runs
  before the open.
- **Real phones, needs a person:** back up, erase, restore, on an iPhone and an
  Android. Training is there; measurements are not until signing in. Also a direct
  iPhone-to-iPhone move, which Apple doesn't describe for excluded files.

## Decisions for the owner
1. Two files instead of leaving all of `azm.db` out. *Recommended: yes.*
2. With account backup off, the Body screen says "These numbers are only on this
   phone" with a button to turn backup on. *Recommended: yes.*

## Sources read 2026-12-25
- Apple, "Optimizing Your App's Data for iCloud Backup" and
  `isExcludedFromBackupKey`; App Review Guidelines 5.1.3(ii).
- Android, "Back up user data with Auto Backup": folder rules, `cloud-backup` and
  `device-transfer`, a missing section means everything is carried.
