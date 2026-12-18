# Feature: body progress

> Keep this page current — it is how a new developer or AI agent learns the feature.
> **Status: server only (PR 1 of 5).** The phone, screens, photos and owner web come in PRs 2 to 5 (`docs/designs/body_progress.md` §5). Nothing is visible to users yet.

## What it does
A member records body measurements over time: weight, body fat %, muscle mass, tape measurements (waist, chest, hips, arm, thigh, neck), InBody numbers (body water, visceral fat, BMR, score) and optional progress photos, and sees them as charts next to workouts and lifts. The member's coach (gym owner, or a captain with the `members_body` permission) can see and add entries, for example a monthly InBody, **only while the member's membership is active and the member turned sharing on**. The data belongs to the person, so it survives a change of gym and is ready for a later online coach.

## User flows
1. (PR 3) The member adds an entry; it is saved on the phone first and works offline.
2. (PR 2 to 3) With backup or sharing on, entries sync; staff entries and every delete come back with a pull by `server_seq`.
3. (PR 3) The member turns on "Let my gym see and add my measurements", and separately "Include photos".
4. (PR 5) The owner or a permitted captain opens the member's Body tab on the owner web, reads the chart and adds a measurement.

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

## Architecture
- Layers / main files: `lib/features/body/` (PR 2 and later; not created yet)
- State: Riverpod (Notifier)
- Data sources: `body_entries`, `body_photos`, `body_shares`, the RPCs above, Storage bucket `body-photos`
- Routes / deep links: `/body`, `azm://body` (PR 3; add to `AppRoutes` and `docs/deep_links.md`)

## Analytics events (planned, PR 3 and 4; no values, dates, gym names or ids)
| Event | When | Properties |
|---|---|---|
| `body_entry_added` | an entry is saved | `source` (self\|gym), `kind` (manual\|inbody), `metric_count`, `photo_count` |
| `body_entry_edited` | an entry is edited | same |
| `body_entry_deleted` | an entry is deleted | |
| `body_chart_viewed` | a chart is opened | `metric`, `range` |
| `body_photos_compared` | two photos are compared | |
| `body_share_changed` | sharing is turned on or off | `on`, `photos` |
| `body_units_changed` | the unit system changes | `system` (metric\|imperial) |

## Feature flags
`Flags.bodyProgress` (`body_progress`), PR 3 and later. Off until PR 4.

## Tests
- pgTAP: `supabase/tests/body_entries_rls.test.sql`, `body_photos_rls.test.sql` (with the storage policies), `body_shares_rls.test.sql`, `body_progress.test.sql`, and the cascade in `account_deletion.test.sql`.
- Edge Function: `supabase/functions/delete-account/handler.test.ts` (`deno test`).
- Unit, widget and integration tests arrive with PRs 2 to 4.

## Decisions & edge cases
- Design, decisions D1 to D8 and why photos stay in Supabase Storage (no Cloudinary): [designs/body_progress.md](../designs/body_progress.md).
- A staff entry shows up for the member through the realtime `body` signal and a pull by `server_seq`.
- The member can delete but not edit a gym entry; staff never touch the member's own entries.
- `body_entries.gym_id` is set to null if the gym is ever removed; the entry keeps `source = 'gym'`.
- A photo row can only point at the same person's entry (composite foreign key).
- Staff activity rows for body entries are new `gym_activity` kinds; the owner web's activity list ignores kinds it does not know until PR 5 teaches it.
- Server only: no analytics events, flag or screens exist yet.

## Demo & post
<!-- Filled when the feature is user-facing (PR 3 and 4). -->
**Hook (first 2 seconds):**
