# Design: the gym's own exercise pictures (upload)

Status: **approved by the owner 2026-12-21** (O1–O5 as below). Reviewed by
three goldfish reviewers (design, codebase details, zoom-out); all findings
resolved below.

Owner's ask (2026-12-21): "From the dashboard, the owner or a captain can
upload an exercise picture, because some exercises are not in the uploaded
pictures. Store them on Cloudinary, compress them (above all photos from a
phone camera), and if possible paste a link to a picture on the web that we
copy to our side."

Builds on `docs/features/gym_exercise_images.md` (table `gym_exercise_images`,
0015; current RPC 0031:750) and the dashboard's D2.2 page
(`docs/features/dashboard.md` → "D2 Exercise media").

## 1. Goal, stages, non-goals
**Goal.** On an exercise's page in the dashboard (D2.2), a manager (the owner,
or a captain with `templates_exercises`) uploads a picture of their own; it
joins that exercise's picture list right away (next position, cover if the
list is empty), then **Save** as today. The picture also lands on the gym's
**shelf** ("Your pictures" tab next to "Library") for reuse on other
exercises and for deleting. Members see it in the app, offline too. Most
useful for the gym's own exercises (`ex-…` / `gx_…`, `GymMedia.isCustomId`).

| Stage | What |
|---|---|
| **P1** | Upload by file picker, drag & drop, or paste (`Ctrl/⌘+V`). Browser compresses; our Edge Function strips metadata and stores on Cloudinary. Shelf (list, delete). App shows shelf pictures. Weekly sweep. Works in a phone browser (camera/gallery through `<input type="file" accept="image/*">`). |
| **P2** (only if coaches ask) | Server-side "add from a link" (Cloudinary fetches the URL). |

**"A picture from the web" in P1:** right-click the image → **Copy image** →
paste on the page. The browser hands us the image itself, so it goes through
the same compression and checks, with no server fetching of user URLs (no
SSRF surface). The page says so under the upload tile: "Found it online?
Copy the image and paste it here."

**Non-goals.** Video upload; editing beyond rotate 90°; sharing pictures
between gyms; upload from the member app; upload from Desk (Tauri: CSP is
`ipc:` only and it works offline; Desk keeps showing what the web dashboard
chose); a QR "upload from your phone" flow (the phone browser covers it).

## 2. Owner decisions (defaults used here)
| # | Question | Default |
|---|---|---|
| O1 | Server-side link import | Not now: copy-paste covers it (§1). Revisit if coaches get stuck. |
| O2 | Pictures on one gym's shelf | **100** |
| O3 | Who uploads | Same as who picks pictures: `private.can(gym, 'templates_exercises')` (owner, or captain with that permission; permanent session; live gym). |
| O4 | Uploads per gym per day | **50** (an append-only count: deleting doesn't give uploads back) |
| O5 | Pictures of a closed (soft-deleted) gym | removed **30 days** after `gyms.deleted_at` |

## 3. Flow
```
dashboard (browser)                              Edge Function gym_pictures/upload        Cloudinary
 file / drop / paste
 sniff bytes (extend checkLogoFile): JPEG, PNG, WebP, GIF (first frame), HEIC (Safari only)
 decode (createImageBitmap, imageOrientation from-image) → rotate? → ≤ 1600 px
 → WebP 0.82 (JPEG 0.85 if no WebP encoder)            (generalised reencodeLogo)
 anything it can't decode → "Save it as JPEG and try again"
 POST multipart {gym_id, file} + user JWT ──────▶ CORS (shared helper) · body ≤ 2 MB
                                                  bytes are JPEG or WebP, ≤ 1600 px
                                                  RPC can_upload_gym_picture(gym)   (as the user)
                                                  strip metadata (JPEG APPn/COM, WebP EXIF/XMP)
                                                  id = random uuid
                                                  upload, Basic Auth, fixed fields ──▶ gym-pictures/<id>
                                                                                         incoming c_limit,w_1600,h_1600,q_auto:good
                                                  RPC add_gym_picture (service role) ◀─ width,height,bytes,format
                                                  failed? → destroy gym-pictures/<id> now, then answer
 ◀── {id, public_id}   → added to the exercise's list; Save → set_gym_exercise_pictures
```
**Why through our function** (not a direct browser upload): Cloudinary's docs
don't state CORS support for the upload endpoint and say not to call signed
requests from client code; our function can check type, size and metadata
before anything is stored; the CSP stays as it is; the file is already small
(typically < 500 KB, to be measured).

No "pending" state: the row is written only after Cloudinary stored the
file, and a failed row write destroys the file before answering. Files left
anyway (function killed mid-way) are caught by the sweep (§6).

## 4. Data
### 4.1 Table `gym_pictures`
| Column | Rule |
|---|---|
| `id` | uuid, made by the function (random), primary key |
| `gym_id` | `gyms.id`, cascade on delete; the only column used for authorization |
| `public_id` | generated: `'gym-pictures/' || id`; unique. No gym id or name in the URL. |
| `width`, `height` | 1–1600 |
| `bytes` | 1 – 2 MB |
| `uploaded_by` | `people.id`, **on delete set null** (pictures belong to the gym; a captain deleting their account keeps the shelf). Set from the caller in `add`. |
| `created_at` | set by the database |

`unique (gym_id, id)` for the composite FK in 4.2.
`private.gym_picture_uploads (gym_id, at)`: append-only, one row per stored
upload (O4); purged after 2 days by the existing daily cron pattern (0010:1324).

**RLS / grants.** `revoke all` from `anon, authenticated`; grant `select (id,
gym_id, public_id, width, height, created_at)` to `authenticated`.
Policy "members read their gym's pictures": `private.my_role_in(gym_id) is not
null`. No write grants. `uploaded_by` and `bytes` are read by staff through
`list_gym_pictures(p_gym_id)` (security invoker, checks `private.can(p_gym_id,
'templates_exercises')`), which also returns "used by N exercises".

### 4.2 `gym_exercise_images` accepts shelf pictures
New migration, proved on local PostgreSQL 16 (2026-12-21):
- Drop the FK `public_id → exercise_images`. Add generated stored columns
  `library_public_id` (`public_id` when it starts with `exercises/`) → FK
  `exercise_images(public_id) on delete cascade` (today's behaviour), and
  `gym_picture_id` (the uuid when `public_id ~ '^gym-pictures/<uuid>$'`) →
  composite FK `(gym_id, gym_picture_id) → gym_pictures(gym_id, id) on delete
  cascade`; check: exactly one is set. A picture of another gym → FK error; a
  URL → check error.
- Grants unchanged (generated columns can't be written; inserts name only
  `gym_id, exercise_id, public_id, position`, 0015:97). Limits unchanged.
- **The old save must not wipe shelf pictures.** Today's dashboard drops
  non-library ids on load (`dashboard/src/exercises/media.ts:82`) and
  `set_gym_exercise_images` replaces the whole list. So:
  - new RPC `set_gym_exercise_pictures(gym, exercise, ids)`: same rules as
    0031:750 (`private.can`, activity suppression for the delete half), also
    takes shelf ids;
  - the old `set_gym_exercise_images` keeps its signature and refuses with
    `22023 reload_needed` when the exercise has shelf rows (an old dashboard
    tab or an old Desk then shows "Reload the page"). Library-only exercises
    behave as today.
- Deleting a shelf picture cascades into `gym_exercise_images` and fires the
  activity trigger (0031:349). `delete_gym_picture` sets
  `azm.activity_suppress` and writes one `exercise_pictures_saved` row per
  exercise it changed, with the deleting person as actor (same as a save).
  The sweep suppresses activity.

**Published apps.** `GymExercisePicture.tryParse` drops non-`exercises/` ids
(gym_media.dart:51): old apps skip shelf pictures and show the next picture or
the bundled drawing. A gym's own exercise whose only pictures are shelf
pictures shows no pictures on old apps (accepted).

### 4.3 Functions (all `search_path = ''`)
| Function | Who | Does |
|---|---|---|
| `can_upload_gym_picture(p_gym_id) returns void` | `authenticated` (called by the function with the user's JWT) | `private.can(p_gym_id, 'templates_exercises')` else `42501`; shelf `< 100` else `23514 shelf_full`; today's uploads `< 50` else `23514 too_many_uploads` |
| `add_gym_picture(p_id, p_gym_id, p_person_id, p_width, p_height, p_bytes)` | `service_role` only | under a per-gym advisory lock: re-check both limits, insert the row and the ledger row |
| `delete_gym_picture(p_id) returns text` | `authenticated`, security definer, `private.can(row.gym_id, …)` | delete row (cascade), activity rows as above, return the public id |
| `gym_picture_sweep()` | `service_role` | delete rows of gyms whose `deleted_at` < now − 30 days; return the set of live `public_id`s for the prefix check |

## 5. Edge Function `gym_pictures` (`verify_jwt = true`)
Routes: `POST upload` (multipart `gym_id`, `file`), `POST delete` (JSON `id`:
RPC, then Cloudinary `destroy` with `invalidate=true`; a failed destroy is left
to the sweep, the answer is still 200).
- **CORS**: move `ALLOWED_ORIGINS`/`preflight`/`withCors` from
  `notify_members/handler.ts:107-150` to `_shared/cors.ts`, reuse them;
  `OPTIONS` handled.
- **Body**: `_shared/read_body_bytes.ts` (extracted from `readJsonBody`'s
  Content-Length check + streamed count + cancel), max 2 MB → 413; then parse
  multipart.
- **File**: JPEG or WebP by bytes (no SVG, no HTML, nothing else → 415);
  dimensions read from the header ≤ 1600 → else 415.
- **Metadata**: the function removes JPEG `APP1–APP15` and `COM` segments
  (keeps `APP0`/JFIF and the ICC profile `APP2` only if we choose to; default:
  drop) and WebP `EXIF`/`XMP ` chunks (fixing the `VP8X` flags). Deterministic,
  tested with fixture files carrying GPS; doesn't depend on Cloudinary.
- **Cloudinary call**: built from fixed fields only (`public_id`,
  `asset_folder=gym-pictures/<gym_id>`, `allowed_formats=jpg,webp`,
  `transformation`, `overwrite=false`); nothing from the request but the
  (stripped) bytes reaches it.
- **Destroy guard**: every `destroy` asserts `^gym-pictures/[0-9a-f-]{36}$`
  first (the API key can reach the whole cloud, including the library), with a
  Deno test.
- **Logs**: route, status, byte size. Never the file, a token, a gym or a name.
- **Secrets**: a **separate Cloudinary API key** for this function
  (`CLOUDINARY_UPLOAD_API_KEY`, `CLOUDINARY_UPLOAD_API_SECRET`, plus
  `CLOUDINARY_CLOUD_NAME`) as **repository** secrets, pushed by a new step in
  `supabase.yml` copied from "Set the guide key" (umask 077 env file,
  `mask_secrets.sh`, `supabase secrets set --env-file`, warn and skip when
  missing). The `cloudinary` environment's secrets stay for the library
  workflow. Missing secrets → the function answers 503 `uploads_off`; the
  dashboard hides Upload. Check at build time whether our plan offers
  role-limited API keys; if so, give this key upload + destroy only.

## 6. Sweep (in `desk_api`, not a new function)
`admin_gym_picture_sweep` behind the existing `adminGate`
(`desk_api/handler.ts:408-460`; `desk_api` has `verify_jwt = false`), called
by a new step in `.github/workflows/body-photos-sweep.yml` (renamed "Storage
sweeps", run daily). It runs `gym_picture_sweep()`, lists Cloudinary resources under the
prefix `gym-pictures/` (Admin API, paged), and destroys every asset older
than 1 day with no row (orphans from crashes, failed destroys, closed gyms),
at most 500 per run. Answer: counts only.

## 7. Compression
1. Browser (always): ≤ 1600 px, WebP 0.82 / JPEG 0.85, orientation applied;
   re-encoding drops metadata too. Previews and rotation are drawn on a
   canvas (the CSP has no `blob:`/`data:` in `img-src`, on purpose, as the
   logo code does).
2. Function: metadata strip (§5), size and type checks.
3. Cloudinary incoming transformation `c_limit,w_1600,h_1600,q_auto:good`.
4. Delivery unchanged: `c_limit,w_160|640,f_webp,q_auto`.

## 8. Privacy, copyright, content
- Delivery URLs are public to **anyone with the link** (ids are random and
  not listed, but a link can be shared), like the library. Members' phones
  keep cached copies up to 60 days after a delete (existing cache rule).
- Privacy policy: staff-uploaded exercise pictures are stored on Cloudinary
  and shown to the gym's members; metadata is removed. Terms: the gym must own
  the pictures or have the right to use them; we remove one on a valid
  request (the developer runs `delete_gym_picture` as service role).
- Hint under the upload tile: "Avoid photos where people's faces show."
- `store/play_app_content.json`: the member app shows staff photos and
  collects none from members; re-check the "Photos" answer.
- Optional hardening (manual, Cloudinary Console): **strict transformations**
  with only the two delivery transformations allowed. It affects the library
  too, so it is enabled only after checking live that every app and dashboard
  URL still answers.

## 9. The app
- `CloudinaryUrl.picture`: a second branch for `^gym-pictures/<uuid>$`, URL
  `…/c_limit,w_<n>,f_webp,q_auto/gym-pictures/<id>` (no extension; to check
  live). `GymExercisePicture` gets a separate shelf pattern; the library
  pattern used by `SoloPictures.choose` and `CatalogPicture` stays
  library-only, so solo members can't store shelf ids.
- Credit line: "Everkinetic · CC BY-SA 4.0" while a library picture shows; a
  shelf picture shows "Picture from your gym" (new ARB keys, both languages).
- Shelf pictures: swipe only (auto-advance needs two frames of one library
  move, unchanged).
- Cache, offline copy, sync: unchanged. Test that a shelf picture shows on a
  gym exercise's guide screen (`gx_…`) as well as a library one.

## 10. The dashboard
- D2.2: upload tile (click, drop, paste anywhere on the page), canvas preview
  with rotate, progress, then the picture joins the list. Tabs **Library** /
  **Your pictures** in the picker; the shelf shows count "37 / 100", delete
  with "used by N exercises".
- Code: `pictures.ts` (`PUBLIC_ID`, `pictureUrl` without `.png` for shelf
  ids, `addPicture`), `media.ts` (load keeps shelf ids; save calls
  `set_gym_exercise_pictures`), `settings.ts` helpers generalised and moved to
  `src/core/image.ts` (logo keeps 512 px / its limits).
- States: loading, empty, error with retry, offline (upload off), refused
  (type, size, shelf full, too many today, forbidden), uploads off, reload
  needed.
- English and Arabic, RTL, dark, keyboard (the drop zone is a button), and a
  phone viewport (e2e at 390 px + a manual check on an iPhone and an Android).

## 11. Tests (files)
- pgTAP: new `gym_pictures_rls.test.sql` (roles incl. captain without
  `templates_exercises` and an anonymous-session captain; limits incl. the
  ledger after deletes; FK by gym; `uploaded_by` set null on person delete;
  sweep and `add` service-only; hidden columns); update
  `gym_exercise_images_rls.test.sql` (shelf ids, old RPC `reload_needed`, new
  RPC).
- Deno: `gym_pictures/handler.test.ts`, `metadata.test.ts` (fixtures with
  GPS), `_shared/cors.test.ts`, `read_body_bytes.test.ts`,
  `desk_api/gym_picture_sweep.test.ts` (destroy guard, paging, cap).
- Dashboard: `image.test.ts`, `pictures.test.ts`, `media.test.ts`,
  `exercises-ui.test.tsx`, e2e `exercise-upload.spec.ts` (+ a11y, phone).
- App: `cloudinary_url_test`, `gym_media_test`, credit line widget test,
  exercise screen `screensUiTests`.
- `test/security/`: the new function, `workflow_secrets_test` for the new
  `supabase.yml` step.

## 12. Analytics
Dashboard: `gym_picture_uploaded`, `gym_picture_deleted`, no properties —
**deferred**: the dashboard has no analytics module yet (checked at build).

## 13. Open questions (checked at build time)
1. ~~Cloudinary delivery of a public id without extension (§9).~~ Checked
   2026-12-21 on Cloudinary's public `demo` cloud: `…/c_limit,w_160,f_webp,q_auto/sample`
   answers 200 `image/webp`, same bytes as with `.png`.
2. Role-limited API keys on our plan (§5).
3. Cloudinary plan storage and bandwidth for 100 × ~300 KB × gyms.

## Docs read (2026-12-21)
Cloudinary (pages show no "last updated" date): Upload API `upload` and
`upload_parameters` (`public_id`, `asset_folder`, `allowed_formats`, incoming
`transformation`, `overwrite` defaults to true for signed calls, no max-size
parameter); `authentication_signatures` (signatures valid one hour; Basic Auth
for server-side calls); `client_side_uploading` (CORS not stated; don't call
signed requests from client code); `eager_and_incoming_transformations`
(incoming runs before storing); `destroy` (`invalidate`); Admin API delete and
list by prefix (trailing slash); `control_access_to_media` (strict
transformations; restricted image types: fetched URL). Not stated anywhere
read: EXIF stripping, HEIC, SVG handling, free-plan size limit; the design
doesn't rely on them.
