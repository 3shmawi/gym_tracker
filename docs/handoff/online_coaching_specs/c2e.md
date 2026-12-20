# Build spec C2e — photos in check-ins (app side)

Design: `docs/designs/online_coaching.md` §6.2 (table row "Photos: 0–3, shared
with this coach only"), §7 points 2 and 6 and "As built (C2a)". Server: already
done in 0058 (`submit_checkin` takes `photo_ids`, ≤ 3, the client's own live
`body_photos`, distinct → else `invalid_photos`; `stop_sharing_checkin(id,
'body'|'photo'|'all', photo)`; a tombstoned photo leaves every check-in by
trigger). The coach web already opens check-in photos (C2b, signed URLs). Body
progress photos are merged (#272): `lib/features/body/` (`BodyPhoto`,
`BodyRepository.photosOf`, `BodyRemote.savePhotoRows` / `uploadPhoto` /
`saveEntries`, `BodyQueue`, `sync_body.dart`, `BodyPhotoTile`).

No migration. Flag `online_coaching` stays off.

## The rule this step adds (decided by the master, 2026-12-20)

Today a body entry or photo leaves the phone only with backup on, or a gym
share on (`docs/features/body_progress.md` → "Photos leave the phone only
when"). A check-in is an explicit act of sharing with one coach, so:

**Sending a check-in that shares a measurement uploads that one entry, and
the photos the person picked for it, even when backup and shares are off.**
Nothing else uploads. The coach can open only the photos listed in the
check-in (0058 policy), never the person's other photos. This also fixes the
C2c gap where a measurement with backup off answered `invalid_entry`.

## Domain (`lib/features/gym/domain/`, `lib/features/body/domain/`)

1. `Checkin`: replace `photoCount` with `photoIds` (`List<String>`, ≤ 3, each a
   UUID; a bad item → `FormatException` like the other fields), and keep a
   getter `int get photoCount => photoIds.length`. Equality/hashCode include
   the list (use `listEquals`-style compare, `Object.hashAll`). `toString()`
   unchanged (no ids).
2. `CheckinDraft`: add `photoIds` (`List<String>`, default `const []`).
   `isValid` also checks: ≤ 3, distinct, each a UUID, and photos only when
   `entryId != null`. `toPayload()` (or whatever builds the RPC map today)
   sends `photo_ids` **always** when `entryId != null` (an empty list clears
   them on an edit, matching the server's update) and never otherwise. Fix the
   doc comment that says "never `photo_ids` in this version".
3. New use case in `lib/features/body/domain/usecases/share_for_checkin.dart`:
   `UploadForCheckin(BodyRepository repo, BodyRemote remote, BodyQueue queue,
   BodyPhotoFiles files)` → `Future<Result<void>> call({required BodyEntry
   entry, required List<String> photoIds})`:
   - If the entry is not synced at its current version (read how
     `SyncBody` decides an entry is pending and how it marks it synced via
     `BodyQueue.markSynced(id, updatedAt)` — do exactly the same),
     `remote.saveEntries([entry])`; `refused` for it → `Failed(ValidationFailure())`.
   - For each photo id: it must be a live photo of that entry
     (`repo.photosOf(entry.id)`, not deleted) else `ValidationFailure`. If the
     row was not sent (`!rowSynced`): `remote.savePhotoRows([BodyPhotoItem.of(p)])`
     (one call for all). If the file isn't on the account (`uploadedAt == null`):
     read the local file (`files.read` or the existing method name) and
     `remote.uploadPhoto(id, bytes)`; no local file and not on the account →
     `Failed(const CheckinFailure(CheckinProblem.photosMissing))` (new problem,
     see below). Mark each done the way `SyncBody` does (`repo.markPhotoSynced(...)`
     with the same arguments it uses).
   - Network/other failures pass through as the `Failed` from the remote.
   - Never logs ids, bytes or paths.
4. `SubmitCheckin`: takes an optional `Future<Result<void>> Function(BodyEntry
   entry, List<String> photoIds)? upload` instead of relying only on
   `_syncBody`. Order: validate draft → if an entry is shared, run `upload`
   (a `Failed` stops and is returned, the form stays) → `_gyms.submitCheckin`.
   Keep `_syncBody` as a best-effort run **before** `upload` only when it is
   given (so an entry synced by the normal path is not sent twice). The draft
   carries `entryId`; the controller passes the `BodyEntry` it already has.
   Keep the use case Flutter-free.
5. `CheckinProblem.photosMissing` (local only, never from the wire): message
   EN "A photo is not on this phone any more. Take it out and send again." /
   AR "صورة مش موجودة على الموبايل ده. شيلها وابعت تاني.". Add it wherever
   `CheckinProblem` maps to text and to the `checkin_failed` analytics reason.

## Presentation (`lib/features/gym/presentation/`)

1. `CheckinPageData` gets `photos` (`List<BodyPhoto>`: the live photos of
   `entry`, ≤ 3, newest first, loaded with the entry in `_loadAll` via
   `BodyRepository.photosOf`; a failure → empty list, not an error).
2. `CheckinForm` gets `photoIds` (`List<String>`, default empty). `fromSent`
   takes the sent check-in's `photoIds` that are still in `photos` (only when
   `shareBody` ends up true). `toDraft` passes them only when `shareBody`.
   Turning `shareBody` off clears `photoIds`.
3. Controller: `togglePhoto(String id)` (adds/removes; ignored when not in
   `photos` or when 3 are already picked). `submit()` builds the upload closure
   from `bodyRepositoryProvider`, `bodyRemoteProvider`, `bodyQueueProvider`,
   `bodyPhotoFilesProvider` (via a new `checkinUploadProvider` next to
   `checkinBodySyncProvider`, so tests can fake it) and passes the entry.
4. `stopSharing(checkinId)` now calls `stop_sharing_checkin` with `'all'`
   when the check-in has photos, else `'body'` (repository method
   `stopSharingCheckin(String id, {required bool withPhotos})`, rename the
   old one; keep the `guard` + answer mapping). On success clear both
   `shareBody` and `photoIds` in the form if it is this week's.
5. View, in the measurement card, under the "Share my latest measurement"
   switch, only when `shareBody` is on and `photos` is not empty:
   - a label "Add photos" / "أضف صور" and a hint "Only your coach sees the
     photos you pick." / "الكوتش بس هو اللي بيشوف الصور اللي تختارها.";
   - a `Wrap` of up to 3 `BodyPhotoTile`s (size `AppDimens.scaled(72)` or the
     nearest existing token; reuse the tile's `loadBytes`/`onDownload` wiring
     from `body_photos_page.dart` through providers, not new code paths), each
     with a selected state: a check badge (`AdaptiveIcons`, add a `check`
     icon there only if none exists) and a `Semantics(selected:, button: true,
     label: "<pose> photo, selected"/"not selected")` in both languages; tap
     toggles; ≥ 48 touch target. Keys: `checkin_photo_<index>`.
   - `bodyWouldBeDropped` text: when the sent check-in had photos and they
     would be dropped, say "Sending again takes the photos out." too (new
     key) — keep the existing measurement text otherwise.
6. Past check-ins card: "Measurement shared" row also says "· 2 photos" when
   `photoCount > 0` (plural ARB key, AR plural forms like the other plurals);
   when only photos are shared (body taken out earlier by the old app) show
   "2 photos shared". The "Stop sharing" confirm text becomes "Your coach will
   no longer see this measurement and its photos." when photos exist (new key).
7. Analytics: `checkin_submitted` gets `photos: <0–3>` (a count, not ids);
   `checkin_body_unshared` gets `with_photos: bool`. Update the allow-list in
   `test/security/gym_account_app_test.dart` and the feature doc table.

All new strings in `app_en.arb` and `app_ar.arb`, then `flutter gen-l10n`.
No hard-coded sizes/colors; `EdgeInsetsDirectional`; RTL-safe.

## Tests

- `test/features/gym/domain/checkin_test.dart` (or the existing entity test):
  `photo_ids` parsing (good, too many, non-UUID, non-string → FormatException),
  draft validation (photos without entry, 4 photos, duplicates, bad ids,
  hostile strings), payload has `photo_ids` only with an entry and `[]` clears.
- `test/features/body/domain/usecases/share_for_checkin_test.dart`: with
  in-memory fakes (reuse those of `sync_body_photos_test.dart`): uploads entry
  + rows + files when backup and shares are off; skips what is already synced
  / uploaded; photo of another entry or deleted → validation; no local file
  and not uploaded → `photosMissing`; remote failure stops before the RPC;
  nothing else is uploaded (another pending entry/photo stays pending).
- Use case `SubmitCheckin`: upload failure → no RPC; success → RPC with ids.
- Controller tests (extend the existing check-in controller test): photos
  loaded with the entry, toggle (max 3, unknown id ignored), shareBody off
  clears photos, fromSent keeps only still-live photos, stopSharing chooses
  `all` vs `body`, analytics properties.
- Widget test (extend `checkin_view_test.dart`): photo row hidden when share
  off or no photos; tap selects (semantics selected); add the new states
  (share on with 3 photos, one selected; past check-in with photos) to the
  file's single `screensUiTests({...})` call. Photo bytes in tests: a tiny
  valid JPEG/PNG fixture already used by body tests.
- Repository test: `stopSharingCheckin` sends `p_what` `all`/`body`;
  `submitCheckin` payload includes `photo_ids`.
- Integration: extend `integration_test/flows/coach_checkin_flow.dart` with
  "pick one photo" between share-measurement and submit only if the flow's
  fakes already have body photos; otherwise add the fake photo to its setup
  the same way `body_flow.dart` does. Must compile (`flutter analyze`).
- Security: no new route. Add a case to the check-in hostile-input tests for
  `photoIds` (hostile strings, 10 000-char string).

## Docs (same PR)

- `docs/features/online_coaching.md`: C2e section (what is sent, the upload
  rule above, stop sharing `all`), status row, analytics changes.
- `docs/features/body_progress.md`: "Photos leave the phone only when" gets the
  third case (a check-in the person sends, only the picked photos and their
  entry); same for entries ("Stays local").
- `docs/security.md`: the client side of check-in photos (picked photos only,
  coach sees only listed ids, signed URLs 60 s already documented).
- `website/privacy.html` EN + AR: the online coaching paragraph says photos
  you pick for a check-in are uploaded and shared with that coach; bump the
  "Last updated" date (2026-12-20) in both languages and
  `ConsentStore.current` in `lib/core/legal/legal.dart` with its tests, as C2c
  did. `store/play_app_content.json` / `store/privacy_forms.md`: photos are
  already declared by body progress — check and add "shared with your coach"
  if the forms distinguish it.
- Handoff: C2 photos row "merged (this PR)", next step C3c.

## Checks

`flutter analyze`, `dart format --set-exit-if-changed .`, the narrow tests
while building, then `flutter test` once (full), `test/security/`,
`test/l10n/arb_test.dart`, `./scripts/ui_review.sh` (or the check-in view
golden update) and look at the new screenshots (en/ar, phone/tablet, dark).
