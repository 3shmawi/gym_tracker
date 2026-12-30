# Feature: body progress

> Keep this page current — it is how a new developer or AI agent learns the feature.
> **Status: all five PRs are in: server (PR 1), the phone's data layer + sync (PR 2), the phone screens (PR 3), progress photos with the privacy/store pages (PR 4) and the owner web's Body section (PR 5).** The phone screens are behind the `body_progress` flag (off); nothing is visible to members until it is on. The owner web section shows only for members who turned sharing on.

## What it does
A member records body measurements over time: weight, body fat %, muscle mass, tape measurements (waist, chest, hips, arm, thigh, neck), InBody numbers (body water, visceral fat, BMR, score) and optional progress photos, and sees them as charts next to workouts and lifts. The member's coach (gym owner, or a captain with the `members_body` permission) can see and add entries, for example a monthly InBody, **only while the member's membership is active and the member turned sharing on**. The data belongs to the person, so it survives a change of gym and is ready for a later online coach.

## User flows
1. (PR 3) The member adds an entry; it is saved on the phone first and works offline.
2. (PR 2 to 3) With backup or sharing on, entries sync; staff entries and every delete come back with a pull by `server_seq`.
3. (PR 3) The member turns on "Let my gym see and add my measurements" (and, with PR 4, separately "Include photos").
4. (PR 5) The owner or a captain with the "Body measurements" switch opens the member's page on the owner web, reads the Body section (chart, table, photos on request) and adds, changes or deletes a gym measurement.
5. The counter InBody: the desk PC opens the owner web in its browser, the member's page, "Add measurement"; the person at the desk types the machine's printout (weight, body fat, muscle, then "InBody numbers"). It is saved as a gym entry of kind `inbody` and reaches the member's phone on the next pull or `body` signal.

## Server part (this PR: migration `0055_body_progress.sql`)
- **Permission** `members_body`: the 6th captain permission, implies `members_view`, in no default and not backfilled (the owner turns it on per captain). It is in the shape check, `private.can`, `can_for`, `visible_trainees`, `clean_staff_permissions` and `set_staff_access`.
- **Tables** (RLS on; `select` only for `authenticated`; writes only through RPCs): `body_entries` (typed columns with range checks, `source` self|gym, `kind` manual|inbody, tombstones with `deleted_at`, `server_seq` set by a trigger), `body_photos` (pose, tombstone, same cursor), `body_shares` (one per own trainee membership, `photos` flag).
- **Rule:** `private.can_see_body(person, photos)`: the person, or staff with `members_body` on an active trainee membership of that person that has a share (and `photos = true` for photos).
- **RPCs:** `save_body_entries` and `save_body_photos` (own rows, 100 per call, refused items listed, caps 5,000 entries / 300 photos / 3 per entry), `set_body_share`, `save_body_entry_for` (staff add, edit, delete a gym entry; `not_shared` when the member did not share; logs `body_entry_*` in the activity log without numbers), `get_body_entries_for` (staff read for the owner web), `delete_my_body_data`; `delete_my_backup` also erases it (`body_deleted`).
- **Real-time:** kind `body` (`docs/designs/realtime.md`).
- **Storage:** private bucket `body-photos`, `image/jpeg`, 2 MB, path `<person id>/<photo id>.jpg`; policies in `docs/security.md` ("Body progress").
- **Purge:** tombstones older than 180 days, daily, in `schedule_maintenance()`.
- **`delete-account` Edge Function:** removes the person's photo folder after the blockers check and before deleting the user; failure = `photos_failed`, nothing deleted.
- Errors: `forbidden` (42501), `not_shared` (42501), `invalid_body_items` / `invalid_body_entry` / `invalid_body_share` (22023), `too_many_body_entries` (22023 from the staff RPC; a refusal reason in the batch RPCs), `too_many_body_photos`, `gym_entry` (member tried to edit a gym entry).

## On the phone (PR 2: data layer and sync, no screens)
- **Where:** `<app support>/private/azm_private.db` (`PrivateDatabase`), left out of the phone's own backup ([design](../designs/private_phone_data.md)). Rows an older version kept in `azm.db` move there on start (`movePrivateRows`). The pull cursors are in its `meta` table.
- **Tables** (`WorkoutDatabase.createBodyTables`, `IF NOT EXISTS`): `body_entries` (id, `measured_at`, `source` self|gym, `kind`, `gym_id`, the 13 metric columns in metric units, `note`, `created_at`, `updated_at`, `deleted`, `server_seq`, `synced_at`, `sync_problem`) and `body_photos` (created now, unused until PR 4). Times are microseconds UTC. `server_seq` is null for a row the account never had, `0` for one it has but whose position was not read yet.
- **Units:** values are stored in kg / cm. `BodyUnits` converts for display and input (kg↔lb 0.45359237, cm↔in 2.54): shown with 1 decimal, masses stored with 3 so 180.0 lb → 81.647 kg → 180.0 lb. The choice (`body.units`) is in the preferences, metric by default.
- **Input rules** (`BodyEntryRules`, the server's ranges): the text is trimmed; Arabic-Indic and Eastern Arabic-Indic digits and `.` `,` `٫` are accepted; empty, NaN, Infinity, exponents, signs and more than 7 digits are refused; the range is checked in metric after conversion; whole-number metrics refuse decimals. Note: optional, 1–200 characters, no control characters. At least one metric; date from 2015-01-01 to now + 1 day. Cap: 5,000 live entries on the phone (`BodyLimitFailure`).
- **Writing never waits for the network.** Edit works only on `source = self` entries (`BodyGymEntryFailure` otherwise); the gym's entries can be deleted. Deleting an entry the account never had removes the row; deleting one it has leaves a tombstone (`deleted = 1`, values and note cleared) until the delete is confirmed.
- **Sync** (`SyncBody`, run by `BodySync`, one run at a time, back-off 30 s → 15 min, never throws):
  1. `myShares()` (own `body_shares` rows, filtered by the caller's person id because staff policies add up). No person or signed out (`UnauthorizedFailure`) → local only, not an error. The shares are cached (`body.shares`).
  2. **Upload only if backup is on or any share is on:** pending rows (`synced_at IS NULL`, no `sync_problem`, only `self` entries and any delete), 100 per call, oldest change first. `stored`/`deleted` → synced at the version sent (an edit made meanwhile stays queued; a confirmed delete removes the row); `refused` → `sync_problem = reason`, kept on the phone and not resent until edited. A network failure stops the run (back-off).
  3. **Pull always** (backup off and no share too: it brings the coach's entries and every tombstone): pages of 200 after the cursor `body.pull_cursor`, `server_seq` ascending. Per row: a tombstone deletes the local row unless that has unsent changes; a live row with an unsent local `self` edit (or a pending local delete) is skipped, the local one wins and uploads (member deletes while the coach edits: delete wins); every other live row replaces the local one (`synced_at` = now, `server_seq` stored). The cursor is saved after each page. Rows the app can't read are counted and skipped.
- **Triggers:** the end of `BackupSync.run()` (so app start, return to the front and the network back, wrapped so it can't break the backup); the realtime signal `GymSignal.body` (`LiveRefresh`, debounced like the others, on the channels the phone already listens on); `BodySync.nudge()` (2 s debounce) for PR 3 after local writes.
- **Stays local:** with backup off and no share, entries never leave the phone. The one exception is a coach check-in that shares a measurement: sending it uploads that one entry (and the picked photos) first (online coaching C2e).
- **Erasing:** "remove from this phone" (`removeTrainingFromPhone`) and delete account with "also delete this phone's data" clear the body tables, the pull cursor and the cached shares (`EraseBodyOnPhone`). `disableAndErase()` calls `delete_my_backup`, which now erases the body rows on the server, then resets the body queue (every own entry waits again, tombstones and the gym's entries are dropped, the cursor goes to 0). A repaired private database starts with no cursor, and so pulls everything again.
- **Errors:** database errors are rethrown as `BodyStoreError(step)` (no SQL, values or note); entries' `toString` shows no values; `BodyUnavailableFailure` when the database didn't open.
- Files: `lib/features/body/` (`domain/entities`, `domain/usecases/` incl. `SyncBody`, `domain/repositories/body_repositories.dart`, `data/sqlite_body_repository.dart`, `sqlite_body_queue.dart`, `supabase_body_remote.dart`, `prefs_body_units_store.dart`, `presentation/body_providers.dart`, `body_sync.dart`).

## Screens (PR 3, phone, flag `body_progress`)
Design board: https://claude.ai/artifact/CYGeNLKtLo8strrQnt9dnM. Screens use `AppScaffold`, `AppCard`, `showAppSheet`; icons `AdaptiveIcons.body` / `.scale`; every string in both ARB files (`body*` keys).
- **Body** (`/body`, `BodyPage` → `BodyView`): metric chips (weight first, then the others that have data; "More" and "InBody" groups), a chart card with the latest value, the change over the range and `AppLineChart` (touch a point to read value and date), range chips (1 month, 3 months, year, all), the list of entries (newest first, tap to edit, a gym entry opens a read-only sheet with Delete), the share cards (one per gym the member trains at) and a dock button "Add measurement". Pending sync shows a banner only when the member is signed in and backup or a share is on. States: loading, empty (invitation), error with retry, offline (global banner).
- **Add / edit sheet** (`AddBodyEntrySheet`): weight field first, then "More measurements" (body fat, muscle, waist, chest, hips, arm, thigh, neck) and "InBody" (body water, visceral fat, BMR, score) groups, a date row (Material or Cupertino picker through `showAdaptiveDatePicker`), a note and Save (pinned under the form, above the keyboard; fields keep their error line above the keyboard); each photo is one block: thumbnail with a remove × on its top-end corner and the pose chips under it. Range errors read "Between 20 kg and 400 kg" (no ".0", numbers kept left to right); units follow the member's choice and an untouched field keeps its exact stored value when editing. Input rules are `BodyEntryRules`; the error shows under the fields.
- **Body card on Progress** (`BodyCard`): latest weight, the 30-day change (hidden with fewer than two weights in 30 days) and a tiny trend line; with no weight it invites to the first entry. Tap opens `/body`.
- **Share card** (`BodyShareCard`) on the Body screen and, per gym, on the gym profile (`BodyShareSection`): "Let my gym see and add my measurements" switch, optimistic and reverted with a message when the account call fails. Since PR 4 a second switch, "Include photos" (`body_share_photos_switch`), decides whether staff with the permission may also open the member's photos; it is only offered once sharing is on.
- **After joining a gym** (`JoinedPage`): once per membership (`body.share_asked.<membershipId>` in the preferences, marked before the question opens) a trainee is asked "Share your body progress with your coach?" with Share / Not now. Captains and owners are never asked.
- **Settings → Body units**: `kg · cm` / `lb · in`, only for body measurements (lifts keep their own unit).
- **Delete account** lists the body measurements among what is lost.
- **Shared widget:** `AppLineChart` (`lib/core/ui/app_line_chart.dart`, docs/design.md): pure `chartLayout`, grid, selected point, RTL-aware, `compact` mode for cards.

**Only on this phone:** with entries, backup offered (`training_backup`) but off and no gym share, a banner says the numbers are only on this phone, with "Turn on backup" (opens `/backup`).

## Progress photos (PR 4)
Packages (docs read 2026-12-19): `image_picker` 1.2.4 (camera / library, no storage permission on Android, `requestFullMetadata: false`) and `image` 4.13.1 (decode, re-encode in an isolate), both pinned exactly.
- **Add:** in the add / edit sheet, "Add progress photos · only on this phone" opens an action sheet (Cupertino on iOS, Material sheet on Android): Take photo / Choose from library. Up to 3 per entry (and 300 per person); each shows a pose chip (Front, Side, Back, Other: the next free pose is suggested) and a remove × (48 dp target). A photo is processed before anything is saved.
- **Processing** (`processBodyPhoto`, `Isolate.run`): refuses empty files, more than 25 MB, anything that does not decode, more than 12,000 px a side or 60 megapixels (read from the header first, so a decompression bomb is never decoded) and truncated JPEGs; applies the EXIF orientation, scales the long side to at most 1280 px, **strips every metadata block (EXIF, GPS, ICC, text)**, writes JPEG quality 75 (retry 1024 px / q65 when over 2 MB). 1280 px / q75 (was 1600 px / q80) keeps a photo around 150–250 KB, so the Supabase Free plan's 1 GB of storage (checked 2026-12-20, supabase.com/pricing) holds about 40% more photos. A refusal is `BodyPhotoInvalidFailure` ("This photo can't be used").
- **Storage on the phone:** `<app support>/body_photos/<photo id>.jpg` (`LocalBodyPhotoFiles`, atomic write, UUID-checked names). The folder is left out of the iOS iCloud backup (`azm/backup_exclusion` channel, `isExcludedFromBackup`) and of Android cloud backup (`data_extraction_rules.xml`, `backup_rules.xml`). On Android 12+ a direct phone-to-phone move still carries it. A copy downloaded from the account (another phone) is a cache in the temp folder, cleared on sign-out.
- **Photos leave the phone only when** (backup on **and** "Back up progress photos" on) **or** a gym share with "Include photos" on **or** the member sends a coach check-in with that photo picked (`UploadForCheckin`: only the picked photos, up to 3, and their entry; the coach can open only the photos listed in that check-in). Otherwise rows and files stay local. Order: the row goes first (`save_body_photos`), then the file to the private `body-photos` bucket; on delete the file is removed through the Storage API first, then the tombstone is sent (a failed file delete is kept in a retry list). Deletes are always sent, whatever the switches say.
- **Photos screen** (`/body/photos`, `BodyPhotosPage` → `BodyPhotosView`; app-bar Photos button on Body): grid grouped by date, tap opens a viewer with pinch zoom and Delete (confirmation); **Compare** picks two dates and one pose (defaults: oldest and newest of the pose with two or more photos) and shows them side by side. States: loading, empty, error with retry; a photo that is only on the account shows "Tap to load" (downloaded on demand) and "On another phone" / "Not on the backup" when it can't be loaded.
- **Settings → Backup:** "Back up progress photos" switch (off by default, only with the Body flag on). Turning backup off or erasing it removes the photo files from the account first (`BackupSync.disableAndErase`; if that fails nothing is erased and the member can retry).
- **Entries list** shows a photo icon and count per entry.
- **Server sweep:** the daily workflow `body-photos-sweep.yml` ("Storage sweeps") calls `desk_api/admin_body_photo_sweep`, which removes the files of people who no longer have a `people` row, and files older than 24 hours with no live photo row (docs/security.md → Body progress). Counts only.
- **Website / stores:** `website/privacy.html` ("Body progress"), `website/delete-account.html`, `store/play_app_content.json` and `store/privacy_forms.md` (Photos collected; Health and Fitness notes name body measurements; Apple: Health + Photos or Videos), checked 2026-12-19.

## Consent (measurements and photos)
Spec: [designs/body_consent.md](../designs/body_consent.md). Server: migration `0080_body_consent.sql` (`member_consents`, `my_body_consent`, `give_body_consent`, `withdraw_body_consent`) and `0081_body_consent_text.sql` (the published text's fingerprints). `0082_body_consent_enforced.sql` enforces it: without a yes the server refuses new or changed measurements and photos, sharing, and check-ins that carry them (`consent_required`; deletes always pass), and staff see nothing, a check-in holding a copy of a measurement included. The member always sees their own. It is merged only after a forced update to an app version with the consent screen.
- **The yes:** its own full screen (`BodyConsentPage`), switches off at first (photos only with measurements), an age box, Agree and "Not now" the same size. `ensureBodyConsent` opens it before: turning a share on (also the question after joining), "Back up progress photos", attaching a measurement or photos to a check-in, the first save with backup on (once), and the first open of Body when the account already holds data with no answer (at most once a day). Offline it says so and nothing is sent.
- **Without it:** `SyncBody` loads the answer first (a failed load sends nothing), then sends deletes only; the pull still runs. Body shows "Only on this phone · Review" when backup or a share is on.
- **Settings → Measurements and photos** (`/settings/privacy`, signed in, flag `body_progress`): both choices with their date, agree, withdraw.
- **Withdraw:** pulls first, offers "Save to this phone first" for photos only the account has, then: server withdrawal (deletes the server copy; if it fails nothing changes), the phone keeps every entry and photo file but unlinks them from the account, photo backup goes off, photo files are removed from Storage (retried by sync until done). A withdrawal made on another phone is applied the same way once.
- **The text** is `app_en.arb` / `app_ar.arb` (`bodyConsent*`). Changing a word needs a new `BodyConsentText.version` and a new migration with both fingerprints (`body_consent_text_test.dart` fails otherwise).

## Architecture
- Layers / main files: `lib/features/body/` (layered: `domain/` pure Dart, `data/`, `presentation/` providers and `BodySync`; screens come in PR 3)
- State: Riverpod (Notifier)
- Data sources: `body_entries`, `body_photos`, `body_shares`, the RPCs above, Storage bucket `body-photos`
- Routes / deep links: `/body`, `/body/photos`, `/settings/privacy`, `azm://body` (flag `body_progress`, off: home; `docs/deep_links.md`)

## Analytics events (no values, dates, gym names, paths or ids)
| Event | When | Properties |
|---|---|---|
| `body_entry_added` | an entry is saved | `source` (self\|gym), `kind` (manual\|inbody), `metric_count`, `photo_count` (number of photos of the entry) |
| `body_entry_edited` | an entry is edited | same |
| `body_entry_deleted` | an entry is deleted | |
| `body_chart_viewed` | a chart is opened | `metric`, `range` |
| `body_photo_deleted` | a photo is deleted from the viewer | |
| `body_photos_compared` | two photos are compared | `pose` |
| `body_photos_backup_changed` | "Back up progress photos" is switched | `on` |
| `body_backup_tapped` | "Turn on backup" is tapped on the Body screen | none |
| `private_db_failed` | the private database could not be used, or was rebuilt | `reason`: `open`, `erase`, `move`, `no_workout_db`, `repaired` |
| `body_share_changed` | sharing is turned on or off | `on`, `photos` |
| `body_units_changed` | the unit system changes | `system` (metric\|imperial) |
| `body_consent_answered` | the consent screen is answered | `choice` (body\|body_photos\|not_now\|delete), `via` (save\|share\|check_in\|backup_photos\|body_open\|body_line\|settings) |
| `body_consent_withdrawn` | consent is withdrawn | `kinds` (body\|body_photos) |

## Feature flags
`Flags.bodyProgress` (`body_progress`): the `/body` route (off: home), the Body card on Progress, the share card on the gym profile, the units row in Settings and the question after joining. Cached like the notes flag. Still off in prod until the owner turns it on.

## Tests
- pgTAP: `supabase/tests/body_entries_rls.test.sql`, `body_photos_rls.test.sql` (with the storage policies), `body_shares_rls.test.sql`, `body_progress.test.sql`, the cascade in `account_deletion.test.sql`, `member_consents_rls.test.sql` (consent) and `body_consent_enforced.test.sql` (what is refused and hidden without it).
- Edge Function: `supabase/functions/delete-account/handler.test.ts` (`deno test`).
- Unit (PR 2, `test/features/body/`): rules and hostile input, units round trips, repository / queue / merge rules on a real sqflite ffi database, remote mapping, `SyncBody` and `BodySync` with fakes, the schema 1→3 and 2→3 upgrades in `workout_database_test.dart`.
- PR 3: controller (`body_controller_test.dart`), view and sheets (`body_view_test.dart`, one `screensUiTests`), add-sheet hostile input (`add_body_entry_sheet_test.dart`), flows over the real router (`body_flows_test.dart`: route flag, Progress card, units row, profile share card, question after joining once), `body_card_test.dart`, `app_line_chart_test.dart`, deep links in `test/security/deep_link_test.dart`, integration demo `integration_test/flows/body_flow.dart`.
- PR 4: `body_photo_processor_test.dart` (resize, metadata stripped, bombs, truncated, hostile bytes), `body_photos_store_test.dart` (files, prefs, repository, queue, use cases), `sync_body_photos_test.dart` (switches, order, retry list, pull), `body_photos_controller_test.dart`, the photo group in `add_body_entry_sheet_test.dart`, `body_photos_view_test.dart` (one `screensUiTests`), backup / share card switches, `/body/photos` cases in `test/security/deep_link_test.dart`, backup-rules test in `test/security/platform_config_test.dart`, `supabase/functions/desk_api/body_sweep.test.ts` and the route tests in `handler.test.ts`, the photo part of `integration_test/flows/body_flow.dart`.
- Owner web (PR 5): `dashboard/test/body.test.ts`, `member-body-ui.test.tsx`, permission, staff-access and activity tests; `dashboard/e2e/member-body.spec.ts`.

- Consent: `body_consent_gate_test.dart` (gate, detach, withdraw, save first, share and check-in refused), `supabase_body_consent_remote_test.dart`, `body_consent_text_test.dart`, `body_consent_page_test.dart`, `body_privacy_page_test.dart`, the consent group in `body_flows_test.dart`, `/settings/privacy` in `deep_link_test.dart`, integration `integration_test/flows/body_consent_flow.dart`.

## Decisions & edge cases
- Consent: [designs/body_consent.md](../designs/body_consent.md).
- Design, decisions D1 to D8 and why photos stay in Supabase Storage (no Cloudinary): [designs/body_progress.md](../designs/body_progress.md).
- A staff entry shows up for the member through the realtime `body` signal and a pull by `server_seq`.
- The member can delete but not edit a gym entry; staff never touch the member's own entries.
- `body_entries.gym_id` is set to null if the gym is ever removed; the entry keeps `source = 'gym'`.
- A photo row can only point at the same person's entry (composite foreign key).
- Staff activity rows for body entries are new `gym_activity` kinds; since PR 5 the owner web's Activity page words them ("added a body measurement for {member}", group "Body measurements").
- Owner web (PR 5): see [dashboard.md → Body section](dashboard.md). `members_body` is a separate switch on a captain's page, off in both presets (D2). Metric units only on the web. The web sends no analytics events for body data.
- A share-switch failure shows an `AppToast` (it works on plain surfaces too) and the switch goes back.
- Pull to refresh is not needed: the controller listens to repository changes and the realtime signal.

## Demo & post
Demo: `integration_test/flows/body_flow.dart` (add the `demo` label to the PR to record it).

**Hook (first 2 seconds):** your weight, your waist, one line going the right way.

**Scenario:** Progress → the Body card → Add measurement → 82.4 → More measurements → waist 88 → Add progress photos → Choose from library → Save → the chart and the entry (photo count) → a second weight 81.6 and the change → switch the range → the Photos button → Compare before / after → Settings → `lb · in` → Body shows pounds.

**Caption (EN):** Weight, waist, InBody and progress photos in one place, saved on your phone first (photos stay on your phone unless you turn backup on). Share them with your coach only if you want to. #Azm #GymTracker #BodyProgress #FitnessApp #Flutter #BuildInPublic

**Caption (AR, Egyptian):** وزنك ومقاس وسطك والـ InBody وصور التطور في مكان واحد، بتتسجل على موبايلك الأول (والصور مبتسيبش موبايلك غير لو فعّلت النسخ الاحتياطي). وتشاركها مع المدرب لو انت عايز بس. #عزم #جيم #تمارين #متابعة_الجسم #BuildInPublic

**Design board:** https://claude.ai/artifact/CYGeNLKtLo8strrQnt9dnM
