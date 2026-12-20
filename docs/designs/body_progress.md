# Design: body progress (measurements, InBody, progress photos)

> **Status: approved by the owner on 2026-12-18 with every recommendation
> (D1 to D8 as recommended).** Written by hand: the EGM `/egm:` commands
> were not loaded in the writing session, so there was **no EGM review**. To
> get one later: `/egm:egm-review docs/designs/body_progress.md`, then
> `/egm:egm-resolve`. Build order: §5.
>
> **Cloudinary for photos? No (owner asked, 2026-12-18).** Progress photos
> are the most sensitive data in the app. Supabase Storage keeps them under
> the same access rules as the numbers (`private.can_see_body` in the
> storage policies), in the same project, deleted by the same
> `delete-account` call, with no new vendor in the privacy policy and store
> forms and no new secret (Cloudinary signed uploads need an API secret on
> a server). Cloudinary's strengths (resizing, CDN, transformations) are not
> needed: the phone already shrinks each photo to at most 2 MB and photos
> are opened rarely. Revisit only if storage cost or speed becomes a problem.
>
> **Official docs.** Supabase docs read **2026-12-18** from their source
> (`raw.githubusercontent.com/supabase/supabase/master/apps/docs/content/guides/…`,
> since `supabase.com` is blocked in the writing session): Storage
> `security/access-control`, `security/permissions`, `schema/helper-functions`,
> `management/delete-objects`, `serving/downloads`, `buckets/fundamentals`;
> Realtime `authorization`. What they changed is in §3.4.
> **To verify before PR 4** (Google and Apple pages blocked here): Google Play
> "Health apps declaration" categories and Data safety "Photos"; Apple App
> Privacy "Health & Fitness" and "Photos or Videos"; `image_picker` / `image`
> changelogs (pin exact versions).

## 1. Goal
1. A member records body measurements over time: weight, body fat %, muscle
   mass, optional tape measurements, InBody numbers, optional progress photos.
2. Charts next to workouts and lifts, in Arabic (RTL) and English, kg/cm or lb/in.
3. The member's coach (gym captain/owner with permission) can **see and add**
   entries for their trainee, for example a monthly InBody, **only while an
   active relation exists and the member agreed**.
4. The data model is ready for a later **online coach not tied to a gym**
   (separate design). No coaching is built now.

**Non-goals (v1):** Apple Health / Health Connect import, InBody device or
photo-of-printout OCR, goals and targets, coach comments, staff uploading
photos, desk (Windows) entry form (see decision D6), body data in exports/CSV.

## 2. What exists today (checked 2026-12-18, `main` at 646ec0a)
- **People:** `people` row per person; gym members (anonymous auth) get one
  when they redeem an invite; a solo member gets one only with a permanent
  (email) session through `ensure_person()` (0022). Solo without email = no
  server identity.
- **Roles:** `memberships.role` owner / captain / trainee. Captains have
  `staff_permissions` (`templates_exercises`, `members_view`,
  `members_plans`, `members_manage`) and a trainee scope (`all_trainees` or
  `captain_trainees`), checked by `private.can_for(perm, membership_id)` and
  `private.visible_trainees(gym, perm)` (0028). Owners can do everything.
- **Closest model: notes** (`docs/designs/notes.md`, 0026): offline-first
  SQLite rows on the phone, `client_id` uuid, a queue with `synced_at` /
  `sync_problem`, batch RPC `save_personal_notes` (100 a call, refused items
  don't fail the call, per-person advisory lock + cap), restore cursor,
  only with backup on. Notes are never visible to a gym.
- **Workouts:** gym workouts go to the server automatically (gym outbox)
  and staff read them while the membership is active; solo ones only with
  backup. Phone database `WorkoutDatabase` (sqflite) owns one schema version.
- **Realtime (0052):** `realtime_signal(topic, kind)`, topics `gym:`,
  `members:`, `person:`, payload `{kind}` only, AFTER triggers that never
  break the write.
- **Storage:** private buckets `gym-logos` (RLS on `storage.objects`) and
  `desk-photos` (no policies, signed URLs from `desk_api`). The
  `delete-account` Edge Function deletes the auth user and relies on SQL
  cascades; it removes **no storage files** today.
- **Units:** the app is kg only (`WorkoutFormat.weight`); no lb anywhere.
- **Charts:** no chart package in `pubspec.yaml`; the app draws with
  `CustomPainter` (level, pose, logo).
- **Desk:** has its own customer photos and lists "InBody" among the old
  Access program's fields, but no InBody data or form. The desk has no
  Supabase user; it talks to `desk_api` with its own key.
- **Stores:** Play Data safety already declares Fitness info and Health info
  (notes); no Photos. Play Health declaration: "Activity and fitness".

## 3. Decisions

### 3.1 Whose data it is
An entry belongs to the **person** (`person_id`), never to a gym. It keeps
`source` and `gym_id` only to say who measured it. So it survives leaving a
gym, joining another, and a later online coach. Access by anyone else is a
**grant from the person** (§3.3), never implied by a membership alone.

### 3.2 Server tables (migration `0055_body_progress.sql`)
```sql
create table public.body_entries (
  id               uuid primary key,              -- made on the phone / web
  person_id        uuid not null references public.people(id) on delete cascade,
  measured_at      timestamptz not null,          -- 2015-01-01 .. now()+1 day
  source           text not null check (source in ('self', 'gym')),
  kind             text not null default 'manual' check (kind in ('manual', 'inbody')),
  author_person_id uuid references public.people(id) on delete set null,
  gym_id           uuid references public.gyms(id) on delete set null,  -- set when source = 'gym'
  -- all metric, all optional, at least one present (check)
  weight_kg        numeric(6,3) check (weight_kg between 20 and 400),
  body_fat_pct     numeric(4,1) check (body_fat_pct between 2 and 75),
  muscle_kg        numeric(6,3) check (muscle_kg between 5 and 200),   -- skeletal muscle mass
  waist_cm  numeric(5,1), chest_cm numeric(5,1), hips_cm numeric(5,1),
  arm_cm    numeric(5,1), thigh_cm numeric(5,1), neck_cm numeric(5,1), -- each 10..300
  body_water_kg    numeric(5,2) check (body_water_kg between 5 and 150),
  visceral_fat     smallint     check (visceral_fat between 1 and 30),
  bmr_kcal         smallint     check (bmr_kcal between 500 and 5000),
  inbody_score     smallint     check (inbody_score between 0 and 100),
  note             text check (note is null or (char_length(note) between 1 and 200 and note !~ '[[:cntrl:]]')),
  created_at  timestamptz not null,
  updated_at  timestamptz not null,
  deleted_at  timestamptz,                         -- tombstone, so phones learn of deletes
  server_seq  bigint not null,                     -- set by trigger from a sequence: pull cursor
  check (source = 'gym' or gym_id is null),   -- built in 0055: a deleted gym nulls gym_id, the entry stays 'gym'
  check (num_nonnulls(weight_kg, body_fat_pct, muscle_kg, waist_cm, chest_cm, hips_cm,
         arm_cm, thigh_cm, neck_cm, body_water_kg, visceral_fat, bmr_kcal, inbody_score) >= 1
         or deleted_at is not null)
);
create index body_entries_person_seq on public.body_entries (person_id, server_seq);
create index body_entries_person_time on public.body_entries (person_id, measured_at desc) where deleted_at is null;

create table public.body_photos (
  id          uuid primary key,
  person_id   uuid not null references public.people(id) on delete cascade,
  entry_id    uuid not null references public.body_entries(id) on delete cascade,
  pose        text not null check (pose in ('front', 'side', 'back', 'other')),
  created_at  timestamptz not null,
  deleted_at  timestamptz,
  server_seq  bigint not null
);  -- object path is derived: body-photos/<person_id>/<id>.jpg (never stored free-form)

create table public.body_shares (
  id            uuid primary key default gen_random_uuid(),
  person_id     uuid not null references public.people(id) on delete cascade,
  grantee_kind  text not null check (grantee_kind in ('gym')),   -- later: 'coach'
  membership_id uuid references public.memberships(id) on delete cascade,  -- the member's OWN membership
  photos        boolean not null default false,  -- photos are a separate yes
  created_at    timestamptz not null default now(),
  check ((grantee_kind = 'gym') = (membership_id is not null)),
  unique (membership_id)
);
```
- **Typed columns, not JSON:** checks in the database, simple charts,
  pgTAP-testable ranges. A new InBody number later is one `alter table`.
- **Weight stored with 3 decimals** so lb → kg → lb gives back what was typed.
- **Tombstones** (unlike notes): a coach's delete must reach the member's
  phone, and the member's delete must reach the coach. `purge_body_tombstones()`
  in the existing daily `schedule_maintenance()` removes tombstones older than
  180 days (a phone offline longer than that pulls from scratch, §3.6).
- **Caps** (per person, under advisory lock 4): 5,000 live entries,
  3 photos per entry, 300 live photos.
- **Online coaching later:** adds `grantee_kind = 'coach'` with a
  `coach_relation_id` column and one more branch in
  `private.can_see_body` / `private.can_add_body` (§3.3). Nothing else changes:
  entries, photos, phone sync and charts already key on the person.

### 3.3 Access rules (RLS)
- RLS on for all three tables; `revoke all from anon, authenticated`; grant
  back `select` to `authenticated` only. **All writes go through RPCs**
  (security definer, `set search_path = ''`, `revoke … from public, anon`).
- New staff permission **`members_body`** (implies `members_view`): read and
  add body entries for in-scope trainees. Owners always have it. Existing
  captains do **not** get it automatically (body data is more sensitive than
  workouts); the owner turns it on per captain in the dashboard's staff
  screen. The 0028 shape check moves from `≤ 4` to `≤ 5` values.
- `private.can_see_body(p_person uuid, p_photos boolean)`:
  - the caller is that person, **or**
  - a `body_shares` row of that person, `grantee_kind = 'gym'`, whose
    `membership_id` is an **active trainee** membership, and
    `private.can_for('members_body', membership_id)` is true for the caller
    (owner of that gym or captain with the permission and scope), and when
    `p_photos`, `photos = true`.
  - (later) an active coach relation.
- Policies: `select` on `body_entries` / `body_photos` using
  `(select private.can_see_body(person_id, false))` and for photos
  `(select private.can_see_body(person_id, true))`. `body_shares`: the
  person reads their own; staff read the shares of members they can see
  (to show "shared" / "not shared"), nothing else.
- A staff member **never** sees: a member who did not share, a member whose
  membership ended or who left, solo-only data of another kind (notes,
  solo workouts), members outside their scope. pgTAP proves each.

**RPCs**
| Function | Caller | Does |
|---|---|---|
| `save_body_entries(p_items jsonb)` | the person | up to 100 upserts/deletes of their own entries (notes pattern: `stored`, `deleted`, `refused[{id, reason}]`). An entry with `source = 'gym'` can only be **deleted** by the member, not edited (D3). |
| `set_body_share(p_membership_id, p_on bool, p_photos bool)` | the person | create/update/delete their share for their own active membership |
| `save_body_entry_for(p_membership_id, p_entry jsonb)` | staff with `members_body` on that trainee and an active share | insert, or update/delete an entry **with `source = 'gym'` and that gym's `gym_id`**; never touches the member's own entries |
| `delete_my_body_data()` | the person | everything (entries, photos rows, shares); the app removes the files first (§3.4). Also called from `delete_my_backup()`. |

Errors: `forbidden` (42501), `invalid_body_entry` / `invalid_body_items`
(22023), `too_many_body_entries`, `not_shared` (42501, so the web can say
"this member hasn't shared their measurements"). Staff writes also insert a
`gym_activity` row ("added a measurement for X", no numbers).

### 3.4 Photos (sensitive)
- **Off by default, phone first.** Photos are saved in the app's private
  storage (not the gallery, excluded from iOS/Android cloud backup with the
  `NSURLIsExcludedFromBackupKey` / `android:dataExtractionRules` exclusion).
  They leave the phone **only** if the member turns on "Back up photos"
  (Settings → Backup) **or** shares photos with their gym (§3.3). Two
  separate switches, both off.
- Picked or taken with `image_picker` (new dependency, version pinned after
  reading its changelog), then **re-encoded on the phone** with `image`
  (max 1280 px long side, JPEG q75; was 1600 px / q80, changed 2026-12-20
  to save storage on the Supabase Free plan): this **drops EXIF, including GPS**.
  A test checks the output has no EXIF block.
- Bucket **`body-photos`**: private, `image/jpeg` only, 2 MB limit. Path
  `<person_id>/<photo_id>.jpg` only (policy checks the regex).
  Storage policies on `storage.objects` (docs 2026-12-18: one `SELECT`
  policy covers list **and** download unless narrowed with
  `storage.allow_any_operation()`; `remove()` needs `SELECT` + `DELETE`;
  `createSignedUrl()` needs `SELECT`, operation `storage.object.sign`):
  - delete: own folder and the strict name only (built in 0055: no live
    row needed, so a retry after the row was tombstoned still works).
  - insert: `bucket_id = 'body-photos'`, first folder
    (`storage.foldername(name)[1]`) is the caller's `current_person_id()`,
    name matches `^<uuid>/<uuid>\.jpg$`, and a live `body_photos` row with
    that id exists (so the row is written first, then the file).
  - select, **the person**: own folder, every operation (list, download,
    sign, and the `SELECT` half of delete).
  - select, **staff**: `private.can_see_body(<folder>::uuid, true)` **and**
    `storage.allow_any_operation(array['storage.object.sign',
    'storage.object.sign_many', 'storage.object.get_authenticated'])`: they
    can open a photo they were told about (from `body_photos`), never list
    a member's folder.
  - no update policy (no upsert, no overwrite); nobody lists another folder.
  - Deleting only through the Storage API, never `delete from
    storage.objects` (docs: a SQL delete leaves the file orphaned).
- **Viewing:** `createSignedUrl` with **120 s** expiry (a signed URL skips
  the policy check until it expires, so it stays short), kept in memory only,
  never logged, never sent to Sentry or analytics (the URL holds a token).
  Downloaded bytes are cached in a private temp folder and cleared on sign-out.
- **Deleting a photo:** the app deletes the file through the Storage API,
  then tombstones the row. If the file delete fails, the row is still
  tombstoned and the path goes to a local retry queue.
- **Account deletion:** `delete-account` lists `body-photos/<person_id>/`
  and removes every file (Storage API, pages of 100) **before** deleting the
  auth user. If that fails, it returns an error and deletes nothing, so the
  member can retry (no orphaned photos after a "deleted" account).
  `delete_my_body_data` follows the same order from the app. A weekly check
  (PR 4, next to `desk-retention.yml`) lists folders whose person no longer
  exists and removes them (belt and braces). Test in
  `supabase/functions/delete-account/handler.test.ts`.
- Staff can **view** shared photos; staff **cannot upload** photos in v1.

### 3.5 Units
- Server and phone store **metric** only. A new Settings row "Units":
  `kg, cm` (default) or `lb, in`, stored in preferences, applied when typing
  and showing body numbers. Conversion in one pure Dart class `BodyUnits`
  (1 lb = 0.45359237 kg, 1 in = 2.54 cm), shown with 1 decimal. Unit tests
  cover round trips (e.g. 180.0 lb typed → 81.647 kg → 180.0 lb).
- Lifts stay kg in v1 (changing workouts is a separate change, D5).
- Body fat %, visceral level, BMR, score have no unit choice.
- Owner web shows metric (Egyptian gyms use kg/cm); not configurable in v1.

### 3.6 On the phone: offline entry and sync
- **Feature folder** `lib/features/body/` (layered). Domain: `BodyEntry`,
  `BodyPhoto`, `BodyMetric` enum, `BodyUnits`, `BodyEntryRules` (the same
  ranges as the server), use cases `AddBodyEntry`, `EditBodyEntry`,
  `DeleteBodyEntry`, `BodySeries` (chart points per metric and range),
  `SetBodyShare`, `SyncBody`. Data: `SqliteBodyRepository`, `SqliteBodyQueue`,
  `SupabaseBodyRemote`, `FileBodyPhotoStore`.
- **SQLite**: `WorkoutDatabase` schema version +1, tables `body_entries`
  (server columns + `synced_at`, `sync_problem`, `deleted`) and `body_photos`
  (+ `local_path`, `uploaded_at`), created `IF NOT EXISTS` in `onCreate` and
  `onUpgrade` (the notes upgrade-safety rules apply unchanged). Values and
  notes never reach logs: errors are rethrown as body-free `BodyStoreError`.
- **Writing never waits for the network.** Save works in flight mode.
- **Upload** (same queue pattern as notes, 100 a call) runs when the member
  has a person **and** (backup on **or** any share on). Otherwise entries
  are phone-only, exactly like solo workouts.
- **Pull** (new, notes don't have it): `select … where person_id = me and
  server_seq > cursor order by server_seq limit 200`. It brings the coach's
  entries and every tombstone. A row from the server replaces the local one
  unless the local one has unsent changes (the local edit wins and is sent;
  only the member edits `self` entries and only staff edit `gym` ones, so
  real conflicts are a member deleting while the coach edits: delete wins).
  Cursor in preferences; reset to 0 after a database repair.
- **When it runs:** app start, return to foreground, pull-to-refresh on the
  Body screen, after a local write, and on the realtime `body` signal
  (§3.7). Back-off and triggers are the existing `BackupSync` ones.
- **As built (PR 2):** the phone only ever uploads `self` entries (and deletes
  of gym entries); a pull always runs, whatever backup or sharing says; a
  pending local delete also beats a coach edit of a gym entry; `server_seq`
  is `0` on a row the account has but whose position was not read yet.
- **Restore on a new phone** is the same pull from 0; photos download lazily
  when shown.
- Sign-out "remove from this phone" and delete account also clear body rows,
  photos files and the cursor; the "what you lose" list gets a line.

### 3.7 Real-time signals
Migration 0055 adds kind **`body`** (payload stays `{kind}` only, no ids or numbers):
| Source | Topics |
|---|---|
| `body_entries` / `body_photos` insert/update by **staff** (`source = 'gym'`) | `person:<person_id>` |
| every `body_entries` / `body_photos` change while a share exists (built in 0055: also a member deleting a gym entry) | `gym:<gym_id>` of each shared membership |
| `body_shares` insert/update/delete | `gym:<gym_id>` and `person:<person_id>` |
Dedupe and the never-break-the-write rule are 0052's. The phone listens on
`person:` (already open) and runs `SyncBody`; the owner web reloads the
member's Body tab on `gym:`.

### 3.8 UI (phone)
Follows `docs/design.md`; screens built from `app_ui.dart`. A Claude Design
board for the four screens is made **before PR 3** and shown to the owner.
- **Progress area:** a "Body" card on the progress/home area next to
  workouts and lifts: latest weight, change over 30 days, tiny trend line.
- **Body screen** (`/body`): metric chips (weight, body fat, muscle, waist,
  …, only metrics that have data), range 1M / 3M / 1Y / All, line chart,
  then the entries list (date, values, badge "Gym · InBody" for gym entries).
  Loading / empty ("Add your first measurement") / error (retry) / offline
  (entries still shown, "will sync") states.
- **Add/edit sheet** (`showAppSheet`): weight first (number keypad, unit
  shown), "More measurements" opens the rest, "InBody numbers" opens the
  InBody group, date (default now), optional note, optional photos.
- **Photos screen**: grid by date, compare two dates side by side.
- **Share card** (Body screen and the gym profile): "Let <gym> see and add
  your measurements" switch, and under it "Include photos" (off). Also one
  question after joining a gym, only when the flag is on: "Share your body
  measurements with your coach?" (Not now / Share).
- **Chart:** a new `AppLineChart` in `lib/core/ui/` drawn with `CustomPainter`
  (no new dependency): RTL mirrors the time axis, numerals follow the
  locale, dark mode from the theme, `Semantics` gives a text summary
  ("Weight, 3 months: from 84.2 to 81.0 kg"), touch a point for its value
  (≥ 48 targets).
- New `AdaptiveIcons`: `body` (SF `figure.stand` / Material
  `accessibility_new_outlined`), `scale` (SF `scalemass` / Material
  `monitor_weight_outlined`), `photo` (SF `photo` / Material `photo_outlined`).
- All strings in `app_en.arb` and `app_ar.arb` (Egyptian Arabic).

### 3.9 Owner web (dashboard)
- Member page gets a **Body** tab (only for owners and captains with
  `members_body`): the same metrics chart (SVG, RTL-aware), entries list,
  shared photos (signed URLs, 120 s), and **"Add measurement"** form with
  an InBody section. If the member hasn't shared: a short explanation, no data.
- Staff screen: the new `members_body` permission switch with a line saying
  what it allows.
- This covers the monthly InBody at the counter: the desk PC opens the owner
  web in a browser. (The Windows desk app itself: D6.)

### 3.10 Feature flag, analytics, deep links
- Flag **`body_progress`** (`Flags.bodyProgress`): the Body card, screen,
  share question and `/body` route. Off → nothing shown, but sync of
  existing rows keeps working (so turning it off never loses data). The
  owner web tab is gated by the permission only (the dashboard has no
  PostHog); with the phone flag off nobody can share, so it shows nothing.
- Analytics (no values, no dates, no gym names, no ids):
  `body_entry_added {source: self|gym, kind: manual|inbody, metric_count, photo_count}`,
  `body_entry_edited`, `body_entry_deleted`,
  `body_chart_viewed {metric, range}`, `body_photos_compared`,
  `body_share_changed {on, photos}`, `body_units_changed {system: metric|imperial}`.
  Listed in `docs/features/body_progress.md`.
- Route `AppRoutes.body = '/body'`, name `body`; `azm://body` deep link,
  documented in `docs/deep_links.md`, a case in `test/security/deep_link_test.dart`
  (bad query params, flag off → home).

### 3.11 Privacy, stores, website
- `website/privacy.html`: new "Body progress" section: what is recorded;
  stays on the phone unless backup or sharing is on; who sees it (only staff
  of a gym you shared with, with the permission, while you are an active
  member; never other members); photos (separate switch, private, never
  shown to anyone you didn't share them with, EXIF/location removed);
  deletion (delete an entry, "erase backup", or delete account removes
  entries **and** photo files). "What your gym sees" gets one line.
- `website/delete-account.html`: list body measurements and photos.
- `store/play_app_content.json` + `store/privacy_forms.md`:
  Data safety → **Health and fitness → Fitness info** (now also body
  measurements) and **Photos and videos → Photos**: collected, not shared,
  optional, App functionality. Health declaration: add **"Nutrition and
  weight management"** if Play's current list says body-composition
  tracking belongs there (check first). Apple App Privacy: Health & Fitness
  → Health; Photos or Videos → Photos (App Functionality, linked to user,
  not tracking).
- No HealthKit / Health Connect: no new entitlements or permissions.
  `image_picker` needs `NSCameraUsageDescription` (exists) and
  `NSPhotoLibraryUsageDescription` (new, en + ar `InfoPlist.strings`).

## 4. Edge cases
- Member leaves the gym / membership ends → share stops working at once
  (active check) and the share row is deleted (0055 trigger on
  `memberships`), rows stay the member's. Coming back (same or new
  membership) needs a new share. This also holds for an online coaching
  space (`gyms.kind = 'coach'`, 0054), where the coach is the space's owner.
- Captain loses `members_body` or the trainee leaves their scope → no access.
- Coach edits an entry while the member deletes it offline → delete wins.
- Two entries the same day → both kept; the chart uses each one's time.
- Anonymous gym member without backup → uploads only because of the share;
  turning the share off stops uploads but does not delete what is on the
  server (the switch says so and offers "also delete from the server").
- Recovery code moves the person (0028): body data moves with the person.
- Account deletion blocked by "last owner" → photos are not removed either
  (blockers checked before the photo step).
- Database couldn't open (prefs fallback) → Body screen shows ErrorView
  "Measurements aren't available right now" (new `BodyUnavailableFailure`).
- Hostile input: NaN, Infinity, negative, `1e309`, comma decimals, Arabic
  digits (accepted and converted), 201-char notes, control characters, wrong
  JSON types, 101 items, repeated ids, another person's id, path traversal
  in photo ids → refused on both phone and server, tested.

## 5. PR split (each safe alone; flag off until PR 4)
1. `feat(gym): body progress backend` — 0055 (tables, RLS, RPCs,
   `members_body`, realtime kind, tombstone purge, bucket + storage
   policies), pgTAP `body_entries_rls`, `body_photos_rls`, `body_shares_rls`,
   `body_progress.test.sql`, `delete-account` photo cleanup + test,
   `docs/security.md`.
2. `feat(gym): body measurements on the phone (data)` — SQLite, repo,
   queue, pull, `BodyUnits`, unit tests.
3. `feat(gym): body progress screen and charts` — UI, `AppLineChart`,
   share card, Settings units, ARB, widget tests + `screensUiTests`,
   integration test (demo style), feature doc, deep link + security test.
4. `feat(gym): progress photos` — picker, re-encode, upload, compare,
   privacy page + store forms, flag ready to turn on.
5. `chore(desk): body tab and measurement form on the owner web` — tab,
   form, permission switch, vitest + Playwright.

## 6. Tests (beyond the usual)
- pgTAP: anon nothing; member reads/writes own only; member can't edit a
  gym entry; staff without share / without `members_body` / out of scope /
  ended membership / other gym → nothing; owner with share → read + add;
  photos need `photos = true`; storage policies (other person's folder,
  bad path, no row); caps; tombstone purge; realtime payload is `{kind}`.
- Dart: rules parity with server ranges, unit round trips, sync (pull
  merge, local edit wins, delete wins, cursor reset), no values in logs or
  `toString()`, EXIF stripped, signed URL never logged.
- Integration: add weight offline → chart shows it → share with gym.

## 7. Decisions needed from the owner (recommendation first)
- **D1 Consent:** gym staff see a member's measurements **only after the
  member turns on sharing** (recommended), *or* every gym member shares
  automatically like workouts.
- **D2 Permission:** a new captain permission `members_body`, off for
  existing captains (recommended), *or* reuse `members_view`.
- **D3 Gym entries:** the member can delete but not edit an entry the gym
  measured (recommended, keeps InBody numbers trustworthy), *or* edit too.
- **D4 Photos:** phone-only by default; upload only with "Back up photos" or
  "share photos", both off (recommended). Staff can view shared photos but
  not upload in v1.
- **D5 Units:** the kg/lb choice covers body numbers only in v1
  (recommended); lifts in lb later.
- **D6 Desk:** no form in the Windows desk app in v1; the counter uses the
  owner web Body form (recommended). A desk form needs a new `desk_api`
  route and desk-staff rules: a later spec if wanted.
- **D7 Chart:** our own `CustomPainter` chart, no new package (recommended),
  *or* `fl_chart`.
- **D8 Which tape measurements:** waist, chest, hips, arm, thigh, neck
  (recommended). InBody: weight, body fat %, skeletal muscle, body water,
  visceral fat, BMR, InBody score.
