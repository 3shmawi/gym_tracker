# Feature: captain web dashboard (`dashboard/`)

> Step 0 of the delivery plan in [`../decisions/gym_accounts.md`](../decisions/gym_accounts.md) §13
> and the hosting rule in §7: a plain web app on **its own origin**
> (`https://azmm-dash.pages.dev`), not Flutter web. Phases **D0** (sign in,
> list the gyms you run), **D1** (members and invite codes), **D2** (exercise
> pictures and videos), **D3** (a member's plan, copy a plan), **D4** (gym plan
> templates) and **D5** (trainee progress, gym settings) are built.

The same code also builds the Windows front desk app (`vite build --mode desk`): see [desk.md](desk.md).

## Scope

| Phase | What | State |
|---|---|---|
| **D0** | Project, build and deploy, headers/CSP, sign-in by email code, session, "my gyms", members page shell (empty state), English + Arabic (RTL), light/dark | **built (this doc)** |
| **D1** | Members and invites: member list, add trainees, QR cards, permissions, end a member | **built (this doc, "D1 Members and invite codes")** |
| **D2** | Exercise media: gym-chosen pictures, videos and steps (tables `gym_exercise_images`, `gym_exercise_videos`, `gym_exercise_steps`) | **built (this doc, "D2 Exercise media")** |
| **D3** | Plans: view and edit a member's plan through `save_plan`, copy a plan to other members | **built (this doc, "D3 A member's plan")** |
| **D4** | Plan templates: save, rename, delete, replace a plan with one, what changed and Reset, apply a change to everyone on a template (backend: migration 0019) | **built (this doc, "D4 Gym templates")** |
| **D5** | Progress (the `member_*` views, [trainee_dashboard_data.md](trainee_dashboard_data.md)) and gym settings (name, logo, history after a membership ends) | **built (this doc, "D5 Progress and gym settings")** |

D0 to D3 add **no** migration, no RPC and no table; they only use what
migrations 0005, 0006, 0007, 0008, 0013, 0015, 0016 and 0017 already allow.
D4 adds migration `0019_plan_templates.sql` (one table, two nullable columns
on `plans`, one RPC).

## Design
- Board: https://claude.ai/artifact/8dPMf6CPxewxFRgtjovg1P. D0 uses boards
  **0.1 to 0.5**; D1 uses **1.1 to 1.7**.
- Based on the Design System https://claude.ai/artifact/WUzyEppnEkcQXvVYec4m9H
  and the exercise media board https://claude.ai/artifact/VDxBpGdwNidSZgrGjfARJo
  (the app side of exercise media).
- D2 board: https://claude.ai/artifact/1hRNf6WxKvsmZ1vpK5S1YK (D2.1 to D2.4,
  approved Nov 2026: the exercise media boards cover the app only).
- **Mixed Arabic and English:** a name or note keeps its own reading order but
  starts on the page's side (`.plain`, `.plain-text`, `dir="auto"` use
  `text-align:match-parent`, not `start`, which would follow the text's own
  language). Chat bubbles and typed text keep their own side. Checked by
  `e2e/text-side.spec.ts`.
- Same rules as the app: no invented styles, Arabic and English (RTL with
  logical CSS), dark mode, loading / empty / error / offline states, touch
  targets of at least 48 px, labels for screen readers.

## Stack and pinned versions
Everything is pinned to an exact version in `dashboard/package.json` and
`dashboard/package-lock.json`. Node 22 (`dashboard/.node-version`,
`engines.node >= 22.12.0`).

| Package | Version | Why |
|---|---|---|
| `preact` | 11.0.1 | small UI library, no virtual-DOM extras |
| `@supabase/supabase-js` | 2.118.0 | Auth + PostgREST |
| `vite` | 8.3.4, `@preact/preset-vite` 2.10.6 | build and dev server |
| `typescript` | **6.0.3** | stays below 6.1: `typescript-eslint` 8.72.0 supports `<6.1.0` only |
| `eslint` 10.13.0, `typescript-eslint` 8.72.0, `@eslint/js` 10.0.1 | | lint |
| `vitest` | **4.1.12** | the first version that fixes GHSA-82fw-gwwq-j7x9 and GHSA-qxg6-89mg-rqv8 |
| `jsdom` | 30.1.3 | DOM for unit tests |
| `@playwright/test` 1.65.1, `@axe-core/playwright` 4.14.0 | | browser tests, accessibility; the CI image `mcr.microsoft.com/playwright:v1.65.1-noble` must be the same version (digest read from `mcr.microsoft.com/v2/playwright/manifests/v1.65.1-noble` on 2026-11-23). Dependabot bumps the package alone: bump the image in its PR, or every e2e test fails at browser launch |
| `minimatch` | **11.0.25** (npm `overrides`) | fixes GHSA-g3hv-75wg-m249, GHSA-cf2h-pxjq-68xw, GHSA-c859-jr93-m5j4, GHSA-hqmv-qgp3-jx75 and GHSA-p9q2-3w37-w9wr in a transitive dependency (eslint) |
| `cross-spawn` | **7.1.2** (npm `overrides`) | fixes GHSA-ghv9-86vm-4v8m in a transitive dependency (eslint, dev only) |

Lockfile note: `package-lock.json` was generated with **npm 11.21.1**,
because npm 10.9.9 crashes while resolving vitest 4.1's peer set. A plain
`npm ci` with npm 10 installs from the finished lockfile without problems
(Cloudflare's build image uses its own npm, which is fine for the same
reason). When you change dependencies, regenerate with npm 11.

## Architecture
```
dashboard/
  index.html, public/          shell (no inline script or style), icons
  build/headers.ts             writes dist/_headers (CSP and friends)
  vite.config.ts               validates the env, adds the headers plugin
  src/
    main.tsx                   start-up
    app/                       App (state wiring), router.ts
    core/                      config, supabase client, result/failure, text, prefs, online
    auth/auth.ts               email-code sign-in, session
    gyms/gyms.ts               the gyms the person manages
    exercises/                 D2: library copy, link parser, picture rules, media repository
    plans/                     D3: plan model and rules, edits, diff, save_plan repository;
                               D4: templates repository, differences from a template
    i18n/                      en.ts, ar.ts
    ui/ pages/ styles/         screens and styling
  test/                        unit tests (Vitest) and e2e (Playwright)
```
- **Result / Failure.** Nothing throws to the UI. Every call goes through
  `guard()` (`core/result.ts`) and returns `Result<T>` (`ok` or
  `{ ok: false, failure }`). `core/failure.ts` turns Supabase Auth, PostgREST
  and network errors into a small set of kinds (`offline`, `forbidden`,
  `session_ended`, `not_found`, `conflict`, `invalid`, `rate_limited`,
  `code_wrong`, `code_expired`, `server`). The UI shows a message per kind,
  never the server's text. Same idea as `guard` in the Flutter app.
- **Pages are thin.** Pages wire state to views that only take data and
  callbacks.
- **Routes** (`src/app/router.ts`, a tiny History API router):

| Path | Screen |
|---|---|
| `/` | home: sends a signed-in person to `/gyms`, otherwise to `/sign-in` |
| `/sign-in` | email, then the code |
| `/gyms` | the gyms you run (owner or captain) |
| `/g/<gym-uuid>/members` | members page (`/g/<gym-uuid>` is the same) |
| `/g/<gym-uuid>/members/<member-uuid>` | one member (D1) |
| `/g/<gym-uuid>/members/<member-uuid>/plan` | that member's plan (D3) |
| `/g/<gym-uuid>/members/<member-uuid>/messages` | a coach client's Messages tab (C3b); `/payments` is the Payments tab (C4a2); `/checkins[/<YYYY-MM-DD>]` is the Check-ins tab (C2b) |
| `/g/<gym-uuid>/members/add` | add trainees (D1) |
| `/g/<gym-uuid>/members/add-captain` | add a captain by email, owners only (migration 0030) |
| `/g/<gym-uuid>/templates` | the gym's plan templates (D4) |
| `/g/<gym-uuid>/settings` | gym settings (D5) |
| `/g/<gym-uuid>/members/<member-uuid>/plan/{replace,copy,save-template}` | the member's plan with that quick-action dialog open (D3/D4) |
| `/g/<gym-uuid>/exercises` | the exercise list (D2) |
| `/g/<gym-uuid>/exercises/<library-id>` | one exercise's pictures and video (D2); an id that is neither in the library nor an `ex-…` plan id is "not found" |
| anything else | not found |

  The gym id must match the UUID pattern, otherwise the route is "not found";
  trailing slashes are ignored. Cloudflare Pages serves `index.html` for
  every path (single-page-app fallback, automatic while the build has no
  top-level `404.html`).

## Contracts used (migration 0005, no new RPC)
Read through the signed-in person's session; Row Level Security decides.

| Table | Policy that lets the dashboard read it |
|---|---|
| `people` | "read own person" (`id` where `auth_user_id` is me) |
| `memberships` | "read own memberships" (status `active`, role `owner` or `captain`) and "staff read gym memberships" (for member counts; owner: all rows; captain: staff rows plus the trainees `private.can_for('members_view', id)` lets them see; migration 0028) |
| `gyms` | "members read their gyms" (deleted gyms are hidden) |

`src/gyms/gyms.ts` does: `people` (my person id) then `memberships` joined
with `gyms` (`role in ('owner','captain')`, `status = 'active'`), then one
head-count per gym of memberships that are not `ended`. Writes and RPCs are
D1 (see "D1 Members and invite codes").

## D1 Members and invite codes
Boards **1.1 to 1.7**: the owner or captain sees who is in the gym, adds
trainees with a printed QR card each, changes what a trainee may edit, makes a
new code for someone who lost their phone, and ends a membership.

| Board | Screen | Code |
|---|---|---|
| 1.1 | Members: counts, tabs (All / Active / Waiting to join / Ended), search, role and status, "Can change" column; table on desktop, cards on a phone. "Needs you" chips (each filters the list): **trainees** without a plan (owners and captains are never counted, even without a plan; an owner who trains adds himself as a member), **active trainees who haven't trained in 7+ days** (last workout 7 or more days ago, or joined 7 or more days ago and never trained), expired codes. A "Last workout" 7+ days ago shows as a warning badge | `src/pages/MembersPage.tsx`, `needsTraining` in `src/progress/progress.ts` |
| 1.2 | One member: name, role (owner only), permissions, status | `src/pages/MemberPage.tsx` |
| 1.3 | Member states: read-only for a captain looking at a captain or owner, ended, loading, error | `MemberPage.tsx`, `src/ui/states.tsx` |
| 1.4 | Add trainees: names, permissions, make codes, codes table, copy links (captains are added by email: `AddCaptainPage.tsx`) | `src/pages/AddMembersPage.tsx` |
| 1.5 | Failures: partial add ("2 of 3 codes made", "Try again for 1"), recovery code refused because the person is in another gym (F), a code that was not made (G) | `AddMembersPage.tsx`, `MemberPage.tsx`, `src/ui/memberText.ts` |
| 1.6 | Print view: A4, 2 x 2 cards, English and Arabic lines | `src/ui/PrintSheet.tsx`, `src/styles/app.css` (`@media print`) |
| 1.7 | Names from Excel or CSV, or pasted | `src/ui/NamesImport.tsx`, `src/invites/namesFile.ts` |

### Contracts used (migrations 0005, 0006, 0008; nothing new)
Everything is decided by Row Level Security and the RPCs. `src/members/members.ts`
only asks, and the UI mirrors the rules so a refusal shows a message instead of
a crash. The rules are in the comments at the top of that file.

| What | Table / RPC | Policy or rule |
|---|---|---|
| Read members | `memberships` (`id, display_name, role, status, can_edit_targets, can_edit_plan, can_build_own_plan, joined_at, ended_at, created_at`, `gym_id = eq.<gym>`) | "staff read gym memberships" (`private.can_for('members_view', id)`, permanent session; the columns `staff_permissions` and `all_trainees` are read-only column grants, 0028) |
| Read invites | `invites` (`id, membership_id, kind, created_at, expires_at, used_at, revoked_at`) | "managers read invites". **`code_hmac` is never selected** (no select grant, 0006) |
| Add a pending member | `memberships` insert (`gym_id, display_name, role, can_*, created_by = my person id`) | "owners add pending members" (trainees only since 0030; captains come from `invite_captain`); captains add trainees with `add_trainee` |
| Change a member | `memberships` update (`display_name`, `role`, `status`, the three flags) | "staff update members" (owners change anyone; a captain with `members_manage` changes the trainees they see, and cannot change a role, `private.can_for('members_manage', id)`); `memberships_guard` keeps at least one active owner (`23514`, "a gym needs at least one active owner") and allows only `pending` or `active` to `ended`; `memberships_plan_implies_targets` (whole plan implies targets) and `memberships_flags_trainee_only` |
| Make a code | RPC `create_invite(p_membership_id, p_kind)`, kind `join` (waiting) or `recover` (new phone) | returns `{ invite_id, code, expires_at }`; older unused codes of that member stop working; `person_in_other_gym` (`22023`) for a recovery across gyms; `42501 forbidden` |
| Revoke a code | RPC `revoke_invite(p_invite_id)` | managers of that gym |
| Gym logo | Storage bucket `gym-logos`, object `<gym-id>/logo.png\|jpg` | "members read their gym logo" (0008) |
| My person id (for `created_by`) | `people` where `auth_user_id` is me | "read own person" |

An `update` that RLS filters out changes 0 rows and raises no error, so the
dashboard asks for the row back (`select('id')`) and treats "nothing came back"
as forbidden. Every refusal becomes a fixed message per failure kind; the
server's own text is never shown.

### The code-once rule
The plain code comes back from `create_invite` **once** (the server keeps only
an HMAC). The dashboard keeps it **in component memory only**: never in the URL,
`localStorage`, `sessionStorage`, a cookie, a log or an event. A page reload or
leaving the page loses it, and the answer is "make a new code" (the older one
stops working). While codes are on screen the page warns before leaving:
- on the add page, "All members" and "Done" open a Stay / Leave dialog;
  everywhere else (header brand and navigation, "All members" on the member
  page) the browser's `confirm` asks;
- browser Back/Forward asks as well (`useLeaveWarning`, `setLeaveGuard` in
  `src/app/router.ts`), and closing or reloading the tab triggers
  `beforeunload`.

### QR cards
Same rules as `scripts/make_invites` (decision `gym_accounts.md` §2 #4, §15):
- the link is `https://azmm.pages.dev/join/<code>` (code alphabet
  `ABCDEFGHJKMNPQRSTUVWXYZ23456789`, 6 characters, checked with a regex before
  anything is drawn);
- error correction **level H**, smallest version that fits, quiet zone of 4
  modules;
- the logo box is **18 %** of the symbol's side (never above the 20 % limit;
  `logoBoxPx` throws above it). The logo is the gym's `gym-logos` picture, else
  the app icon (`/logo-96.png`), else none;
- **every QR is decoded again with `jsQR` before it may be printed**. A card
  whose QR does not read back is left out, the page says which one, and offers
  "Try again" and "Try without the logo". The print button only prints the cards
  that passed;
- layout: A4, 2 x 2 cards per page, gym name, the member's name, the QR, the code
  in large type, the scan and single-use lines in English and Arabic, and the
  link (`PrintSheet.tsx`, 4 cards per page, extra pages by `break-after`).

`scripts/make_invites` stays for the owner's command-line use (for example the
first captain, see "Owner bootstrap"); for captains the dashboard replaces it.

### Printing through the browser
"Print N cards" calls `window.print()`. The print sheet exists only between the
request and `afterprint`, and `@media print` hides everything else (header,
navigation, the screen content). To get a PDF choose **Save as PDF** as the
printer. The QR is a `<canvas>` (the one that was drawn and read back), so no
`blob:` or `data:` URL is needed and the CSP (`img-src 'self'`) is unchanged.

### Names from Excel, CSV or paste
Read in the browser; **nothing is uploaded**.
- `.xlsx` and `.csv` only, up to **1 MB** (checked on `file.size` and again on
  the bytes). `.xls` gets "save it as .xlsx"; a password-protected workbook (an
  OLE file with an `.xlsx` name) says it has a password; other types say
  "wrong type".
- `.xlsx` is a zip: unzipped with `fflate` through a **filter** that takes only
  `xl/workbook.xml`, its rels, `xl/sharedStrings.xml` and `xl/worksheets/sheetN.xml`,
  and stops if the unzipped size is over 20 MB (a zip bomb cannot fill memory).
  XML is parsed with the browser's `DOMParser` (data only, no external entities).
  Only the **first sheet** is read, up to 5000 rows and 26 columns.
- `.csv`: UTF-8 (BOM allowed), delimiter `,` `;` or tab picked from the first
  line, quoted cells.
- The person picks the column, says whether row 1 is a title, and may start at a
  later row (more than 50 names: the first 50 go in, the page names the row to
  start at next time). Every cell goes through `cleanName` (hidden direction and
  control characters removed). Empty cells and repeated names are reported, not
  hidden; names over 40 characters are marked by line.
- Pasting a column from Excel works too (cells arrive one per line, tabs between
  columns: the first column is used).
- Limits of one batch: 50 names, 1 to 40 characters each.

### New dependencies (checked 2026-11-04, no OSV advisories)
| Package | Version | Used for |
|---|---|---|
| `qrcode-generator` | 2.0.4 | the QR matrix (level H) |
| `jsqr` | 1.4.0 | reading each QR back before printing |
| `fflate` | 0.8.3 | unzipping `.xlsx` with a size cap |

All three are pinned exactly in `dashboard/package.json` and the lock file, run
in the browser only, and make no network request.

### Events
**None.** D1 sends no analytics and no feature flag calls (the dashboard still
has no PostHog or Sentry). Names and codes are personal data and are never put in
logs.

### D1 tests
- `dashboard/test/members.test.ts`, `members-ui.test.tsx`, `qr.test.ts`,
  `namesFile.test.ts`: repository calls and failure mapping, the pages with a
  fake repository, QR round trip and logo limit, file parsing (zip bomb cap, OLE,
  CSV delimiters, hostile cells).
- `dashboard/e2e/members.spec.ts` (list, tabs, search, who sees "Add a captain"),
  `member.spec.ts` (permissions, read-only, end membership dialog, last-owner and
  RLS refusals, new and recovery codes, locked-history wording),
  `add-members.spec.ts` (the add-trainees demo, partial failure and retry, leave
  guard, Excel/CSV/paste import, print view and PDF),
  `members-a11y.spec.ts` (axe on every D1 screen in English light and Arabic dark,
  keyboard) and `members-security.spec.ts` (hostile names, no request leaves the
  site, no code in storage or the URL). The fake Supabase
  (`e2e/fixtures/supabase.ts`) keeps members and invites per test and can make
  one insert, `create_invite` or `PATCH` fail.

### Demo & post (D1)
- **Hook:** "Add your whole gym in a minute: type the names, print a QR card for
  each."
- **Scenario** (the Playwright `add-members.spec.ts` "add trainees (the demo)"
  test, Supabase mocked): open Members, press "Add trainees", type three names
  (one Arabic), pick what trainees can change, make the codes (progress shown),
  copy the links, "Check and print" (every QR read back), and open the print view
  with the A4 page of cards in English and Arabic.
- **Caption (EN):** "New in the Azm captain dashboard: type your trainees' names,
  get a single-use QR code for each, and print the cards. Every QR is checked
  before it prints. Hand one to each trainee, they scan it, done."
- **Caption (AR, Egyptian):** "جديد في لوحة الكابتن بتاعة Azm: اكتب أسامي المتدربين
  واطلع لكل واحد كود QR يتستخدم مرة واحدة، واطبع الكروت. كل QR بيتفحص قبل ما
  يتطبع. إدّي كل متدرب كارته، يعمل سكان وخلاص."
- **Hashtags:** #Azm #GymApp #BuildInPublic #QRCode #Preact #Egypt

## D2 Exercise media
Boards **D2.1 to D2.4** (link above): the owner or a captain picks the pictures
and the how-to video the gym's members see for each library exercise. The app
already shows them (`gym_exercise_images.md`, `exercise_videos.md`).

| Board | Screen | Code |
|---|---|---|
| D2.1 | Exercises: all 43 library exercises (both names, muscle, the gym's cover), search (English, Arabic, id), filters All / Has your media / No video, a summary line | `src/pages/ExercisesPage.tsx` |
| D2.2 | One exercise: the chosen pictures (cover first, move earlier/later, remove, remove all, undo), search the 538-picture library with both frames of a move side by side ("Add both"), save; the gym's video (paste a link, see the id, save, remove, open on YouTube) | `src/pages/ExercisePage.tsx`, `src/ui/Picture.tsx` |
| D2.3 | Arabic RTL in dark: a refused link, the 6-picture limit | same |
| D2.4 | States: loading, nothing found, no pictures yet, error with retry, offline, saved, refused | same, `src/ui/states.tsx` |
| D2.5 | Upload your own picture (docs/designs/gym_uploaded_pictures.md): a tile (choose, drop, or paste with Ctrl/⌘+V), a canvas preview with Rotate, then Upload; the picture joins this exercise's list (Save keeps it). Tabs **Library** / **Your pictures**: the gym's shelf (newest first, "N / 100", add to the list, delete with "Used by N exercises"). Refusals: type, size, can't decode ("save it as JPEG"), shelf full, 50 uploads a day, forbidden, offline, uploads off (tile hidden), reload needed (an old tab saving over a shelf picture) | `src/exercises/UploadPanel.tsx`, `src/exercises/ShelfTab.tsx`, `src/exercises/upload.ts`, `src/core/image.ts`, `src/exercises/media.ts` (`uploadPicture`, `listShelf`, `deletePicture`, save via `set_gym_exercise_pictures`) |

### Where the exercise list comes from
The library lives in the app (`lib/features/library/data/exercise_catalog.dart`
and `exercise_videos.dart`; decision doc §20, "`ExerciseLibrary` is the seam").
There is no table for it, so the dashboard keeps a **generated copy**:
`node scripts/library_from_dart.mjs > src/exercises/library.ts` (ids, both
names, muscle, whether the library has a video). `test/library.test.ts` fails
when the copy drifts from the Dart files, so a new library exercise is one
command away. Today: **43 exercises**, 23 with a library video (the ones added for
days 4 and 5 have none yet). Exercises written into a plan (`ex-…` ids)
show in D3's plan editor (with the gym's cover if one was saved for that id).

**Sections (phase 1 of docs/designs/exercise_sections.md).** The Exercises page
and the plan editor's "Add an exercise" picker group the library into muscle
sections in a fixed order: Chest, Back, Shoulders, Legs, Arms, Core, then
"Written by you" last. Each section splits into sub-sections (upper/middle/flies,
width/thickness, ...) from the map in `src/exercises/sections.ts` (core has one,
so no sub-heading). On the page every section is a collapsible header with its
counts (exercises, with your pictures, with your video), and "Jump to" chips
open and scroll to a section. Search and the filter tabs work across sections:
sections are open while searching and empty ones hide. The picker shows the same
headings (sticky) in its scrolling list. Tests: `test/sections.test.ts` (every
library id has exactly one place), `test/exercises-ui.test.tsx`,
`test/plan-ui.test.tsx`, the e2e specs.

**Exercises written into plans (follow-up to D2).** The Exercises tab lists
them after the 43 library exercises, marked "Written by you", with no muscle
group; they count in the summary and the "No video" filter, and search finds
them in both languages. `MediaRepository.customExercises(gymId)` reads the
gym's membership ids, then only `days:body->days` of their plans (≤ 500 rows),
and `customFromDays` keeps ids of the app's shape (`^ex-[a-z0-9]{1,20}(-n)?$`,
never a library id), one entry per id, names cleaned like the plan editor and
capped at 200. A failed read leaves just the library (quiet on purpose). The
route `/g/<gym>/exercises/ex-…` opens the same page as a library exercise
(pictures and video saved under that id); an `ex-` id no plan names and no
media row mentions is "not found". Tests: `test/media.test.ts` (extraction,
hostile entries, query), `test/router.test.ts`, `test/exercises-ui.test.tsx`,
`e2e/exercises.spec.ts`, `e2e/exercises-a11y.spec.ts`.

**Quick actions per member.** The wide members table has *Plan*, *Template* and
*Copy* buttons next to *Manage* for active members you can manage; the member
page's Plan card has *Open the plan*, *Replace with template*, *Copy to other
members* and *Save as template*. They are links to fixed paths
`/g/<gym>/members/<id>/plan/{replace|copy|save-template}`; the plan page opens
that dialog once and puts the address back to the plain plan (a reload does not
reopen it). Copy and Save-as-template open only when the member has a plan.
Phone cards still open the member page, where the same actions are. Tests:
`test/router.test.ts`, `e2e/templates.spec.ts` ("quick actions on a member").

**Simpler to get to (UX pass).**
- Member page order: the plan card (with its quick actions) and the progress come first, then phone recovery / codes / end membership, and the person's own name and permissions last.
- Members list: a "Needs you" row shows only when something needs doing: members without a plan (a button that filters the list to them, read with one `plans.versions` request for the active people you manage; a failure hides it) and expired codes (opens the Waiting tab).
- Phone: each card has a "more" button with Plan, Template and Copy, so the actions of the wide table exist on a phone too.
- Exercises: a "No pictures" tab next to "No video".

**Picture search cards in Arabic.** The English picture title and the two
frames keep their own left-to-right order inside the card (title isolated and
wrapped cleanly; "start of the move" then "end of the move" like a timeline),
so mixed Arabic/English no longer pushes the title to the far edge.

**Steps (migration 0029, design `docs/designs/gym_exercise_steps.md`).** A
third card on the exercise page, after Video: the how-to steps members see in
the app, 1 to 8, each written in Arabic, English or both (a step in one
language shows that text in either app language). Table
`gym_exercise_steps (gym_id, exercise_id, position 1-8, text_ar, text_en,
updated_by, created_at, updated_at)`, primary key `(gym_id, exercise_id,
position)`; each text is at most 300 characters, trimmed, with no control
characters, and a step needs one of the two; a gym holds at most 4000 rows
(trigger `gym_exercise_steps_guard`, which also stamps `updated_by` and
`updated_at`). Read: the gym's active members; write: the owner or a captain
with `templates_exercises` (`private.can`). There is no update grant: a save is
the RPC `set_gym_exercise_steps(p_gym_id, p_exercise_id, p_steps jsonb)`
(security invoker, one transaction: delete the exercise's rows, insert the
array in order; `[]` removes the gym's steps; refusals `forbidden` 42501,
`invalid_list` 22023, `too_many_steps` 23514). The card shows the gym's steps,
else the app's built-in ones (copied into `src/exercises/library.ts` by
`scripts/library_from_dart.mjs`, so the library test still catches drift) under
the caption "The app's steps — write your own to replace them"; an `ex-…`
exercise with none says "No steps yet". *Edit* opens a list editor (prefilled
with the app's steps when the gym has none): an Arabic box (`lang="ar"
dir="rtl"`) and an English box per step, move earlier/later, remove, "Add a
step" (off at 8, with the reason), Cancel, Save (off while `stepsProblem()`
reports `too_many`, `too_long` or `empty_step`, shown in an alert). Texts are
cleaned like names (hidden and control characters out, spaces and line breaks
collapsed, trimmed) before they are sent, and shown only as text.
*Use the app's steps* (only when the gym has steps) asks first, then saves an
empty list. Offline, refused (fixed messages, never server text) and saved
states work like pictures; the one leave-without-saving guard now covers
pictures and steps together. The list row gets a "Steps: yours" badge from one
extra read of `exercise_id` (distinct ids; a failed read counts as "none" and
never breaks pictures and videos). The dashboard sends no analytics event.
The app shows the gym's steps in place of its own in a later app release; until
then members keep seeing the bundled steps. Tests: `test/media.test.ts` (read
order, bad rows, the RPC body, `stepsProblem` with empty, 301 letters, 9 steps,
markup, SQL-like text, whitespace, control characters),
`test/exercises-ui.test.tsx`, `test/library.test.ts` (2 or 3 steps in both
languages per exercise), `e2e/exercises*.spec.ts` (editor flow, axe, keyboard,
hostile text), and `supabase/tests/gym_exercise_steps_rls.test.sql` (pgTAP).

### Contracts used (migrations 0013, 0015, 0017 and 0029)
`src/exercises/media.ts` only asks; Row Level Security decides.

| What | Table / RPC | Rule |
|---|---|---|
| Read the gym's pictures | `gym_exercise_images` (`exercise_id, public_id, position`, `gym_id = eq.<gym>`, ordered, ≤ 1200 rows) | "members read …" (`private.my_role_in`) |
| Read the gym's videos | `gym_exercise_videos` (`exercise_id, video_id, start_seconds, end_seconds`, ≤ 300 rows) | same |
| Search the library | `exercise_images` (`public_id, exercise_key, frame, title_en`, `keywords=cs.{…}` (all the words), ≤ 60 rows; only when that finds nothing and there are two or more words, `keywords=ov.{…}` (any word, ≤ 400 rows, ranked by how many words match, cut to 60)) | public read (0013). Words are cleaned like the app (lower case, Latin/Arabic letters and digits, ≤ 5 words of ≤ 30) and sent as **values** of the array filter, never as SQL |
| Picture titles (alt text) | `exercise_images` (`public_id=in.(…)`, ≤ 6) | public read |
| Save an exercise's pictures | RPC `set_gym_exercise_images(p_gym_id, p_exercise_id, p_public_ids)` | one transaction replaces the list; array order = position, `[]` removes all; security invoker, `private.can(gym, 'templates_exercises')` (permanent session; owners always) |
| Set the video | `gym_exercise_videos` **update** (`video_id, start_seconds, end_seconds`) when the gym has one, else **insert** (`gym_id, exercise_id, video_id, start_seconds, end_seconds`) | insert/update policies (`private.can(gym, 'templates_exercises')`); a `23505` on insert (someone added one meanwhile) turns into an update, an update that changes no row into an insert |
| Remove the video | `gym_exercise_videos` delete (`gym_id`, `exercise_id`) | delete policy; members then see the library's video, if any |
| Read a gym's steps | `gym_exercise_steps` (`position, text_ar, text_en`, `gym_id` and `exercise_id` equal, ordered, ≤ 8 rows); the list reads `exercise_id` only (≤ 4000 rows) | "members read …" (`private.my_role_in`) |
| Save an exercise's steps | RPC `set_gym_exercise_steps(p_gym_id, p_exercise_id, p_steps)`, `p_steps` = `[{"ar": …, "en": …}]` | one transaction replaces the list; array order = position, `[]` removes the gym's steps; security invoker, `private.can(gym, 'templates_exercises')` |

**Not an upsert.** PostgREST's upsert writes every sent column in
`ON CONFLICT … DO UPDATE SET` (`src/library/PostgREST/Query/QueryBuilder.hs`,
`PostgREST/postgrest` main, read 2026-11-10), and 0017 grants `UPDATE` only on
`video_id`, `start_seconds`, `end_seconds`: an upsert carrying `gym_id` and
`exercise_id` would be refused with `42501`. Insert and update are each covered
by `supabase/tests/gym_exercise_videos_rls.test.sql`.

Before anything is sent the dashboard checks the gym id (UUID), the exercise
id (the tables' own pattern, and the route accepts library ids only), every
`public_id` (`exercises/[a-z0-9-]`), at most 6, no repeats, and the video id
and times (same rules as the database). Rows read back that break the rules are
dropped, never shown; titles go through `cleanName`.

**Errors** (one fixed message each, never the server's text,
`saveFailureKey` in `src/exercises/useGymMedia.ts`): `42501` → only the owner
and captains; `23514 too_many_pictures_in_gym` → 1,200 pictures;
`too_many_videos_in_gym` → 300 videos; `too_many_pictures` → the 6 limit;
`22023`/`23503` → refused, reload; offline; session ended; anything else →
nothing was changed, try again.

### Video links
`src/exercises/youtube.ts` implements the app's rules
(`lib/core/media/youtube_link.dart`) and runs the **same 55 shared vectors**
(`docs/features/youtube_link_vectors.json`, `test/youtube.test.ts`), plus
more hostile cases. The link is split by hand rather than with `new URL()`
(the browser's parser resolves `..`, punycodes hosts and decodes parts); dot
segments are refused. **Only the id** (and start/end seconds) is sent and
stored, never the link. The page shows "This is video `<id>`" with the start
and end before saving. Nothing is fetched from YouTube (no thumbnail, no
oEmbed); "Open on YouTube" is a plain link built from the id.

### Pictures and the CDN
URLs come only from `pictureUrl(cloud, public_id, size)`:
`https://res.cloudinary.com/<cloud>/image/upload/c_limit,w_160|640,f_webp,q_auto/<public_id>.png`,
the same fixed transformations as the app, so both use the same cached files.
The cloud name is the new **publishable** setting `VITE_CLOUDINARY_CLOUD_NAME`
(same value as the app's `CLOUDINARY_CLOUD_NAME`; `[a-z0-9][a-z0-9_-]{0,62}`,
else the build fails). Without it the pages work with plain tiles. With it the
CSP's `img-src` gains `https://res.cloudinary.com/<cloud>/image/upload/` only
(CSP Level 3 path matching, W3C WD 2026-10-27, read 2026-11-10). Images load
with `referrerpolicy="no-referrer"`; a picture that fails shows the plain tile.
Credit line: "Pictures: Everkinetic · CC BY-SA 4.0".

**The app's own drawings.** Where the gym chose no picture, the exercises
list, the exercise page, the plan and the weight progress show the drawing
members see in the app. The build takes the files straight from the repo's
`assets/exercises/` (`src/exercises/appPictures.ts`), so there is no second
copy, no CDN and no CSP change (`'self'`). An exercise with no drawing (the
gym's own, or written in a plan) keeps the dumbbell tile. Tests:
`test/library.test.ts` (a drawing for every library exercise, both sizes),
`test/exercises-ui.test.tsx`, `e2e/exercises.spec.ts`.

### States
Loading (skeleton), error with **Try again**, empty (no pictures yet, nothing
found, no exercise in this filter), offline (the global bar; what was loaded
stays, Search and Save are off with "Saving needs internet"), saved, refused,
the 6-picture limit. Unsaved picture changes say "Not saved yet." and leaving
the page asks first (`useLeaveWarning`, the same as D1's codes). Keyboard:
every action is a button; moving a picture keeps focus on that picture's move
button; removing one moves focus to the "Pictures" heading.

### Events
**None** (the dashboard has no analytics). Nothing about the gym's choices,
links or words is kept in the browser.

### D2 tests
- `test/youtube.test.ts` (the 55 shared vectors and 22 more hostile links),
  `test/library.test.ts` (the copy equals the generator's output, all 43 ids,
  the 23 videos; lookups, Arabic search folding; routes with hostile ids),
  `test/media.test.ts` (picture rules and URLs, search words, what each call
  sends and drops, the insert/update video path and its races, refusals before
  any request, failure messages), `test/exercises-ui.test.tsx` (both pages with
  a fake repository, English and Arabic, every state), `test/config.test.ts`
  and `test/headers.test.ts` (cloud name, `img-src`).
- `e2e/exercises.spec.ts` (main flow: list → pick pictures, order, cover, save →
  paste a link, save, change → reload → remove; remove all with the leave
  warning; error with retry; offline; refusals; the 6 limit),
  `e2e/exercises-a11y.spec.ts` (axe on 7 screens in English light and Arabic
  dark; RTL; keyboard-only flow), `e2e/exercises-security.spec.ts` (crafted ids
  in the URL, another gym, hostile rows and titles from the server, hostile
  links and search words, every request goes to the site, the project or the
  one picture path, the CSP, nothing stored). The fake Supabase answers the
  three tables, the RPC and the picture CDN.

### Gym sections and exercises (phase 2)
Design `docs/designs/exercise_sections.md` ("Phase 2 spec"); migration
`0032_gym_exercise_sections.sql`. The owner and captains with
`templates_exercises` can:
- **Manage sections** (`/g/<gym>/exercises/sections`, button "Manage sections"
  on the Exercises page): add a section or a sub-section (two levels, up to 50
  per gym), rename, move up or down, delete when empty ("Empty the section
  first" otherwise). Archived exercises don't count: they are deleted with the
  section. Names: 1-40 characters per language.
- **Create their own exercises** ("New exercise"): ids `gx_` + 6-20 base36
  characters, sets, reps, rest, weight step and unit (the plan's limits), up
  to 500 per gym (archived ones count). Their page (`/g/<gym>/exercises/gx_...`)
  edits, archives or **deletes** them (migration 0033; an archived one can only
  be deleted). Deleting asks first, takes the exercise's pictures, video and
  steps with it, and goes back to the list; plans that already use it keep it.
  The page takes pictures, video and steps like any exercise.
- **Move or hide library and `ex-` exercises** from the **Section** card of the
  exercise page ("Move to", "Back to its own section", "Hide from your gym's
  list", "Show again"). Hidden ones sit in a collapsed "Hidden" section at the
  end of the list and are not offered in the plan editor's picker; plans that
  already use them keep them.
- Order on the Exercises page and in the picker: the gym's sections, the
  built-in muscle sections, "Written by you", "Hidden" (`arrangeForGym` in
  `src/exercises/sections.ts`). Access: the manage page needs
  `templates_exercises` (`src/app/access.ts`); other staff get "not found".
- Reads and writes go through `src/exercises/gymSections.ts` (repository with
  `guard`/`Result`; update-then-insert instead of upsert). If the reads fail the
  page shows the phase 1 layout with a banner and **Try again**.
- Events: none. Tests: `test/gymSections.test.ts`,
  `test/gym-sections-ui.test.tsx`, `test/sections.test.ts` (`arrangeForGym`),
  `e2e/exercise-sections.spec.ts` (main flow, delete, archive, hostile names,
  crafted `gx_` ids, a captain without the permission, a failing write, axe on
  the page and its dialogs in English light and Arabic dark), the fake backend
  in `e2e/fixtures/supabase.ts`, and the pgTAP files of the three tables.

### Deploy note
Add `VITE_CLOUDINARY_CLOUD_NAME` to the Pages project (Production and
Preview, Settings > Variables and Secrets) with the app's cloud name, and
redeploy. Until then the exercise pages work with plain tiles.

### Demo & post (D2)
- **Hook:** "Your gym's own pictures and video for every exercise, chosen in a minute."
- **Scenario** (`e2e/exercises.spec.ts`, main flow): open Exercises, pick Flat
  Dumbbell Press, search "dumbbell press", "Add both" frames, add the incline
  start frame and move it to the cover, save; paste a YouTube Shorts link, see
  "This is video …", save; reload and everything is there.
- **Caption (EN):** "New in the Azm captain dashboard: pick the pictures and the
  how-to video your members see for each exercise. Paste a YouTube link and
  they get it in the app."
- **Caption (AR, Egyptian):** "جديد في لوحة الكابتن بتاعة Azm: اختار الصور وفيديو
  الطريقة اللي أعضاء الجيم يشوفوها لكل تمرين. الصق لينك يوتيوب ويوصلهم في
  التطبيق."
- **Hashtags:** #Azm #GymApp #BuildInPublic #Supabase #Preact #Egypt

## D3 A member's plan
From a member's page, **Open the plan** (shown when the person may change it:
owners for anyone, captains for trainees; not for ended memberships). Board
"Dashboard 5" (copy) and "Dashboard 6" (targets in a table) of
https://claude.ai/artifact/26EDAr572B4Qr8eBLB4D75; the editor itself has no
board, so it follows those two boards and the app's plan editor
(`docs/features/workout.md` → "Plan editor").

| Screen | Code |
|---|---|
| Plan: day tabs (with exercise counts), the day's name in both languages, move/rename/delete the day, add a day; a table of exercises (gym cover, else the app's drawing, else a dumbbell tile, both names, "Written by you" for `ex-…` ids) with sets, reps, rest, weight step, "Logged by" and "With next" edited in place; move/rename/delete per row; **Save plan** and **Undo changes** in a bar that stays at the bottom | `src/pages/PlanPage.tsx`, `src/ui/PlanDayView.tsx` |
| Under each exercise, the coach's **Target weight** (kg or plate; hidden for reps and seconds), **Reps left** (kg, plate and reps; `docs/designs/set_effort.md`) and **Note for this client** (up to 200 characters), or one button, "Add a note or target" ("Add a note" for seconds and cardio). Bad text keeps Save off and is kept while you switch days. Beside a target, the client's last lifted weight ("Last: 100 kg × 5 · 12 Dec", plus " · 2 left" when the member answered, newest 500 results) and **Reached** (kg only). Plain text for someone who can't edit | `src/ui/CoachFields.tsx`, `lastTopSets` in `src/progress/progress.ts` |
| Add an exercise: **From the library** (D2's list of 43, search in both languages; one already in the day says so) or **Write your own** (Arabic and English, one is enough) | `src/ui/PlanDialogs.tsx` |
| Conflict: "Someone saved this plan while you were editing", what they changed and what you changed (by id: added, deleted, renamed, moved, targets), **Load the newest plan** | `PlanPage.tsx`, `src/plans/diff.ts` |
| Copy to other members: active and waiting members this person may write for, "Has a plan · will be replaced" / "No plan yet", a warning with the count, one save per member, results per member, **Try again for N** | `src/ui/CopyPlanDialog.tsx` |
| States: loading, error with retry, no plan yet (**Start a plan**: one day "Day 1 / اليوم 1"), a stored plan the dashboard can't read (shown, not editable), ended membership, offline (Save and Copy off), unsaved changes ("Not saved yet." and a warning before leaving) | |

### The rules (the same as the app and the server)
`src/plans/model.ts` and `src/plans/edit.ts` mirror `PlanLimits`, `PlanNames`,
`validatePlan`, `newPlanId` (`lib/features/workout/domain/usecases/plan_rules.dart`)
and `EditPlan` (`edit_plan.dart`), and `planProblem()` returns
`private.plan_problem`'s own words:
- 1–14 days; ≤ 30 exercises a day; names 1–40 characters in each language
  (counted like Dart's runes), cleaned to one line, control and direction
  characters removed; one language fills the other; sets 1–10, reps 1–100,
  rest 0–600 s (inputs step 15), weight step > 0 and ≤ 50 (choices 0.5, 1,
  1.25, 2, 2.5, 5; another stored value shows as its own choice); `unit`
  `kg` / `plate` / `reps` / `cardio` (below) / `seconds` (a hold, migration 0025: read and
  kept, not offered in the picker, so a captain can't give it to a member
  on an app that reads it as kg), written only when not kg; `top` (a rep range set
  by the member in the app, migration 0024: an integer from `reps` to 100,
  `reps` is then the bottom) **read and kept, not edited here**: the reps cell
  shows "up to 10", a captain's save writes it back unchanged, raising reps
  above it raises it too, and Reset to a template copies or removes it
  (spec `docs/designs/rep_ranges.md`); day and exercise ids
  `^[A-Za-z0-9_-]{1,64}$`, unique in their list; the body exactly
  `{days:[{id,name,exercises:[{id,name,sets,reps,rest,step,superset,unit?,coach_note?,target_weight?,top?,secs?,meters?,dist?}]}]}`.
- **Cardio** (migration 0067,
  [`../designs/cardio_logging.md`](../designs/cardio_logging.md)): the picker
  and the Exercises page list the library's 8 cardio exercises (no pictures
  yet: the dumbbell tile), and "Write your own" asks **Weights / Cardio**,
  which can't be changed later. The gym's own exercises (`gx_…`) are never
  cardio. A new cardio exercise has 1 round, 60 s rest and the library's
  target (your own: 20 min). Its row has **Rounds**, **Time** and **Distance**
  (km or m) and rest; no reps, weight step, "Logged by" or target weight (the
  coach's note works). Under it: "The client needs the newest app to see time
  and distance." and the client's last result ("Last: 5 km · 29:40 · date",
  a set without time and distance is skipped). Typing follows the app
  (`plans/cardioEntry.ts`): Arabic digits; km at most 2 decimals; metres whole
  ("1,000" is refused); time `m:ss`, `h:mm:ss` or minutes alone; `secs`
  1–36000, `meters` 1–300000. A value is written when the field is left; an
  empty field turns that target off and one must stay. Text that can't be
  read stays in its field with a message and keeps Save off; Undo clears it.
  km → m keeps the distance, m → km rounds it to 10 m. Staff who can't edit
  read the target as text ("5 km in under 30 min"). No edit changes an
  exercise between cardio and strength, so where a plan and its template
  differ in kind there is no Reset, and "apply to everyone" skips it with the
  same message. Reset, apply to everyone, copy, templates, Undo and the change
  lists cover the targets.
- **Coach note and target weight** (migration 0066,
  [`../designs/coach_exercise_notes.md`](../designs/coach_exercise_notes.md)):
  edited here, part of the draft (Save, Undo, leave warning, conflict screen).
  A target takes `.`, `,` or `٫` and Arabic digits, with no thousands
  separator ("1,000" is an error). A malformed stored value is ignored. A new
  unit drops the target weight (and says so) and keeps the note; **Copy to
  other members** leaves both out, the server removes both from templates, and
  the copy, replace and save-as-template dialogs say so. The change lists name
  the field, never the note's text.
- **Target reps left** (migration 0069,
  [`../designs/set_effort.md`](../designs/set_effort.md)): a list with "No
  target", 0–4 and "5 or more" (stored as `target_rir` 0–5), for kg, plate and
  reps exercises. Part of the draft like the note; "No target" removes it. A
  unit change to seconds drops it and says so. Staff who can't edit read
  "Reps left: 2". Copies and templates leave it out.
- **Size:** the server checks `octet_length(body::text)` ≤ 64 KB, and Postgres
  prints jsonb with a space after every `:` and `,`; `bodyBytes()` counts the
  same way. A full 14 × 30 plan with long Arabic names is over the limit; the
  page says so ("This plan is too big to save").
- **Ids never change and are never reused:** renaming keeps the id; a library
  exercise keeps the library id (so the member's history matches); a new
  day or written exercise gets `day-` / `ex-` and the time in microseconds in
  base 36, checked against every id in the stored plan, the draft and the
  ids issued in this session. A library exercise starts with the library's
  targets (`scripts/library_from_dart.mjs` now also copies them).
- **Supersets:** "with the next one"; the last exercise of a day never keeps it
  (moving or deleting its partner ends it); the first of a pair shows "After
  the pair" instead of its own rest.
- A stored body the dashboard can't read strictly is **not editable** (so it
  is never re-sent changed); the member still sees it in the app.

### Contracts used (migrations 0007, 0016, 0024 and 0025; nothing new)
| What | How | Rule |
|---|---|---|
| Read a plan | `plans` (`body, version, updated_by, updated_at`, `membership_id = eq.<id>`) | "read plans of my membership or my gym" (`private.can_read_plan` → `can_for('members_view')`: owners anyone, captains the trainees they may see) |
| Versions for the copy list | `plans` (`membership_id, version`, `membership_id = in.(…)`, ≤ 500) | same |
| Save | RPC `save_plan(p_membership_id, p_base_version, p_body)` only | security definer; `can_for('members_plans')`; `private.plan_problem`; a manager's save always wins and bumps `version`; the app shows "Your captain updated your plan" |

Errors (fixed messages, `src/plans/text.ts`): `42501 forbidden` → you can't
change this member's plan; `22023 invalid_plan: <why>` → the server didn't
accept it (should not happen: the page checks the same rules first);
`P0001 plan_changed` → the conflict screen; offline; session ended; anything
else → nothing was changed.

**Conflicts: what the server does and doesn't do.** `save_plan` checks
`p_base_version` **only for a trainee**; for a manager it always saves. So
the dashboard reads the stored `version` right before it saves and stops with
`plan_changed` (nothing sent) when someone saved meanwhile; the server's own
`plan_changed` (two first plans at once) leads to the same screen. The gap
left is the moment between that read and the save. Closing it needs
`save_plan` to check the version for managers too, a backend change kept out
of D3 (see "Open points").

### Copy a plan (decision doc §20)
The **saved** plan is copied (Save first, the button says so). Each member gets
the same body, ids included, through `save_plan` with their own current
version (0 when they have none), one after the other; a member who has a plan
gets it replaced, after the warning; workout history is never touched. Results
are shown per member; **Try again for N** repeats only the failed ones.
Offered: members this person may write for (`canManage`: owners anyone,
captains trainees), not ended, not the source.

### Events
**None** (no analytics in the dashboard). Plans, names, notes and drafts are kept in
memory only: nothing in `localStorage`, the URL or a log.

### Open points
- Server-side version check for managers (above): `apply_plan_template` (D4)
  has it; `save_plan` still doesn't. Adding it is an open question in
  [`../designs/plan_templates.md`](../designs/plan_templates.md).
- `updated_by` is shown as "Last saved by <name>" when that membership is in
  the list the person can read; otherwise only the date.

### D3 tests
- `test/plans.test.ts` (names, the body round trip, strict reading, the
  server's rules and size, ids, every edit, supersets, the diff in both
  languages, the repository: columns, crafted ids, version pre-check,
  `plan_changed`, refusals, copy), `test/plan-ui.test.tsx` (save, conflict,
  first plan, copy, error), `test/router.test.ts` (the plan route),
  `test/library.test.ts` (the library copy with targets). Coach fields:
  `test/plans.test.ts` (weight parsing), `test/progress.test.ts`
  (`lastTopSets`), `test/plan-ui.test.tsx` (fields, errors, unit change, view
  only, last lifted, dialogs).
- `e2e/plans.spec.ts` (main flow: member page → plan → edit targets, add from
  the library and by hand, reorder, superset, rename the day → save; the
  conflict path; copy to two members with a failure and retry; a first plan;
  error/refused/offline/leave; who sees the plan), `e2e/plans-a11y.spec.ts`
  (axe on 7 screens in English light and Arabic dark, RTL, keyboard, dialogs),
  `e2e/plans-security.spec.ts` (crafted ids in the URL, hostile and 41+
  character names, control characters, injection-like text, hostile stored
  plans, a hostile coach note, clamped numbers, every request goes to the
  site, the project or the picture path, nothing stored). Coach fields: write,
  save, reload, copy (`plans.spec.ts`); axe with them open in both languages
  and themes, no sideways scroll at 320px (`plans-a11y.spec.ts`).

### Demo & post (D3)
- **Hook:** "Change a trainee's plan from your laptop, and copy it to the whole group."
- **Scenario** (`e2e/plans.spec.ts`, main flow and copy): open Ahmed's plan,
  4 sets on the press, add Barbell Back Squat from the library and a "Cable
  Fly" written by hand, pair it with the next one, rename the day, save; then
  copy the plan to Mona and Youssef.
- **Caption (EN):** "New in the Azm captain dashboard: edit any trainee's plan
  (days, exercises, sets, reps, rest) and copy it to other members in one go.
  They see 'Your captain updated your plan' in the app."
- **Caption (AR, Egyptian):** "جديد في لوحة الكابتن بتاعة Azm: عدّل خطة أي متدرب
  (الأيام والتمارين والمجموعات والعدّات والراحة) وانسخها لباقي الأعضاء مرة
  واحدة. هيشوفوا "الكابتن حدّث خطتك" في التطبيق."
- **Hashtags:** #Azm #GymApp #BuildInPublic #Supabase #Preact #Egypt

## D4 Gym templates
Spec (with the open questions): [`../designs/plan_templates.md`](../designs/plan_templates.md).
Boards "Dashboard 5" (Save as template, Replace with template) and
"Dashboard 6" (one change for one member, Reset, apply to everyone).

| Screen | Code |
|---|---|
| Plan page: **Save as template** (name in both languages, from the saved plan), **Replace with template** (pick one; the same warning and copy rule as D3), Copy | `src/pages/PlanPage.tsx`, `src/ui/TemplateParts.tsx` |
| Plan page: "From the template X. N changes for Y. Everything else follows the template." (N by id, D3's diff), "The template changed since…", "The template … was deleted"; rows that differ: "Template: 3 × 12 · 90 s" and **Reset** (that exercise back to the template, in the draft) | `src/plans/templateDiff.ts`, `src/ui/PlanDayView.tsx` |
| **Apply a change to everyone on this template…** (saved plan): pick the change; members (readable, not ended) whose plan came from the template; one `save_plan` each with their own version; skipped when they don't have that exercise; results per member, retry; "Change the template too" (default on, once) | `ApplyToAllDialog` in `src/ui/TemplateParts.tsx` |
| Templates page `/g/<gym>/templates` (menu "Templates"): name in both languages, size, last change; rename; delete ("plans made from it stay"); empty state; error with retry; offline | `src/pages/TemplatesPage.tsx` |

### Contracts (migration 0019)
| What | How |
|---|---|
| List | `plan_templates` (`id, name, body, version, updated_at`, `gym_id = eq.<gym>`, ≤ 50) |
| Save as template | insert `gym_id, name, body` only (the rest is set by the trigger); `23514 too_many_templates_in_gym` → "Your gym has 50 templates" |
| Rename / change body / delete | update `name` or `body`, delete; a row RLS hid (0 rows) → forbidden |
| Replace a member's plan | RPC `apply_plan_template(p_membership_id, p_template_id, p_base_version)` with the stored version; `plan_changed` → the conflict message |
| Which template a plan came from | `plans` (`template_id, template_version`) in its own query; "column/table missing" (`42703`, `PGRST204/205`, `42P01`) = no template, so the page works even if the dashboard deploys before the migration |
| Plans on a template | `plans` (`membership_id, version, body`, `template_id = eq.<id>`) |

### D4 tests
- `supabase/tests/plan_templates_rls.test.sql` (pgTAP, 56).
- `test/templates.test.ts` (rows, columns, insert payload, refusals before any
  request, the 51st, RLS-hidden rows, the RPC, the missing-migration fallback,
  differences, Reset, skipped members, the route), `test/plan-ui.test.tsx`.
- `e2e/templates.spec.ts` (save as template → templates page → rename →
  delete; replace → no changes → change → badge → Reset; apply to everyone with
  a skipped member and the template updated; a deleted template; before
  migration 0019; a stale version), `e2e/templates-a11y-security.spec.ts` (axe
  on 5 screens in English light and Arabic dark; crafted and foreign gym ids;
  hostile and malformed templates; 41+ characters and hidden characters in a
  name; requests; storage).

### Demo & post (D4)
- **Hook:** "One template, the whole gym: change it once, everyone gets it."
- **Scenario** (`e2e/templates.spec.ts`): save Ahmed's plan as "Push / Pull",
  start Youssef from it, give Ahmed 5 sets of Abs and see "1 change", apply
  that change to everyone on the template.
- **Caption (EN):** "New in the Azm captain dashboard: save a plan as a gym
  template, start members from it, see what you changed for each one, and push
  a change to everyone on the template."
- **Caption (AR, Egyptian):** "جديد في لوحة الكابتن بتاعة Azm: احفظ خطة كقالب
  للجيم، وابدأ منه الأعضاء، وشوف غيّرت إيه لكل واحد، وطبّق تغيير على كل اللي
  على القالب مرة واحدة."
- **Hashtags:** #Azm #GymApp #BuildInPublic #Supabase #Preact #Egypt

## D5 Progress and gym settings
Boards 10 ("trainee page": the panel "his workouts in this gym", the members
list's "last workout") and 12 ("gym settings") of
https://claude.ai/artifact/XjCnp9ZLUVZ57o7pJ7odBu (they open now; §21 said they
once didn't). Where the boards show nothing (charts, tables, states), the
screens follow the Design System and D0–D4.

### Progress (member page)
`src/ui/MemberProgress.tsx`, data `src/progress/` (read-only, no write).

| Shown | From (migration 0012, `security_invoker` views) |
|---|---|
| summary tiles: **last workout** (today / yesterday / N days ago, the date, and a warning badge "No workout for N days" from 7 days), **last 4 weeks** (workouts, and the change against the 4 weeks before, in words), **average workout length** (last 4 weeks, without workouts left open), **sets completed** (% of planned, last 4 weeks, "—" when planned is unknown), **weight records** (last 30 days) | `member_session_stats`, `member_exercise_progress` (`recentStats`, `recentRecords`) |
| workouts, a week on average (since the first workout), level and best level, streak, weeks to the next level (or back to the best: "comeback"), first and last workout | `member_progress_summary` (`level, best_level, streak_weeks, comeback, weeks_to_next, workouts_total, first_workout_at, last_workout_at`) |
| weeks: bar chart of workouts per week with the "active (3)" line (oldest to newest, left to right), and a table, newest week first (week Sat–Fri, workouts, training days, sets done / planned, minutes, active, and a note when workouts were left open) | **derived from the workouts**, not read from `member_weekly_attendance` (the dashboard no longer reads that view): `weeksFrom()` in `src/progress/progress.ts` |
| recent workouts (the newest 10 of the same query): date, day name (from the member's plan), time ("Left open (not counted)" for one over 4 hours), sets done / logged / planned (with "2 warm-up sets, not counted" under it when there were any), skipped exercises by name, "New records: n" | `member_session_stats` (`finished_at ≥` the Saturday of the oldest of 12 weeks, newest first, ≤ 400 rows), records counted from `member_exercise_progress` |
| weight progress: a table per exercise (first, latest and best top weight, change in kg and %, last date, records), then pick an exercise (gym cover tile from D2), line chart of the top weight per workout with records marked, and a table. When any of the exercise's workouts has them, the table adds **Reps left** (the fewest left among the sets at the top weight; 5 shows as "5+"; "—" not answered; a caption says so) and **Warm-up sets**, and the chart's tip adds "2 left". Cardio is never counted here | `member_exercise_progress` (≤ 2000 rows); `exerciseSummary()` |
| cardio: per exercise the latest workout's best round (distance · time · pace, "Done" for a set without both), its rounds (`sets_done`), the best round ever (longest distance, then shorter time; with no distance the longest time), workouts and last date; then pick one for a chart of distance in km (minutes when no workout has a distance) and a table. No records (they are in the member's app) | `member_exercise_progress` rows with `is_cardio`; `cardioSummary()` |
| members list: "Last workout" column (cards on a phone) | `member_progress_summary` (`membership_id, workouts_total, last_workout_at`, `gym_id = eq.<gym>`) |

- **Weeks start at the week the member joined** (`joined_at`, else the first workout), at most 12 weeks back, so there are no empty weeks before they joined. A week is **active** with 3 workouts or more (the server's rule). Training days are distinct Cairo dates.
- **Left open:** a workout reaches the server only after the trainee taps **Finish** in the app and the phone is online (uploads run at app start, resume, network back, after finishing), so one still open on the phone isn't there yet (the panel says so). A workout left open for hours has a huge duration (779 or 1395 minutes seen): over `LEFT_OPEN_SECONDS` (4 h) it is kept and shown as "Left open (not counted)", and left out of minutes and the average; over 24 h the duration is unknown ("—").

- **Weeks** are the gym week of the app and the server (`private.gym_week`):
  Saturday to Friday by the date in `Africa/Cairo`, numbered from Saturday 1
  January 2000 (`src/progress/weeks.ts`). Labels read "Sat 7 Nov – Fri 13 Nov".
- **Numbers use Western digits** (like the app) in both languages, in the
  whole dashboard (product decision, D5): numbers in texts and dates format
  with `ar-EG-u-nu-latn` (`numberLocale()` in `src/i18n/index.ts`), and no
  Arabic text holds Arabic-Indic digits (checked by `test/i18n.test.ts`). A
  first plan's day is "Day 1 / اليوم 1".
- **Names:** exercises and days from the member's plan (D3), else the library
  (D2), else "An exercise no longer in the plan" / "A day no longer in the plan".
  A Move games round (`day_id` `move`) shows as "Move · push-up round
  (camera)" (`MOVE_DAY_ID`, kept in step with the app by `progress.test.ts`).
- **Limits shown, not hidden:** a null duration or planned count is "—", not 0;
  "planned sets are approximate" (compared with today's plan); "level counts
  gym workouts only"; "only workouts logged in this gym".
- **Who sees what** (RLS of the views): an owner sees everyone's, a captain
  trainees' only (the panel isn't shown for others); only while the
  membership is active.
- **States:** loading, error with retry, no workouts in this gym yet (solo
  workouts are never visible), waiting to join, ended (progress isn't shown
  for an ended membership; what the former member can read follows
  `history_after_end`).
- **Charts:** plain SVG, no library. Single series, so no legend; the colour
  token `--chart` (`#15803D` light, `#16A34A` dark) passed the dataviz palette
  validator (lightness, chroma, ≥ 3:1 against the surface) in both themes. Each
  chart has a text summary as its name, a tooltip per mark (bigger hit area),
  the same numbers in a table, and time running left to right in both
  languages. Records are a ring diamond, not colour only.

### Phone layout (all screens)
Under 720 px nothing scrolls sideways. Tables keep their real `<table>` markup;
CSS stacks each row as a card and each cell shows its column name from
`data-label` (texts from i18n; the header row stays for screen readers). The
plan page shows one card per exercise (name on top, numbers in two columns,
actions at the bottom, a sticky save bar). Page heads and toolbars stack with
full-width buttons, tabs (`.seg`) scroll in one line (44 px targets), the
member cards keep their "more" button inside the card, the background glow is a
fixed layer (works on phones), and the charts measure their width so axis text
is 11 px. `e2e/phone-layout.spec.ts` checks `scrollWidth <= innerWidth` on every
screen in Arabic and English (and at 320 px for members, a member and the plan).

The app bar on a phone is 56 px plus the top safe area: the menu button at the
inline start, the gym name in the middle, the logo at the inline end. The menu
is a side drawer `min(84vw, 320px)` wide (from the right in Arabic) over a dim
scrim: tap outside or press Escape to close, Tab stays inside, the page behind
doesn't scroll, and a wider window closes it. Amounts use the shared `Money`
(`src/desk/Money.tsx`) and `egp()` isolates the number in Arabic, so "885 ج.م"
never mixes with the text around it; closed shifts show expected, counted and
the signed difference as a label/amount grid.

### Gym settings (`/g/<gym>/settings`, menu "Settings")
`src/pages/SettingsPage.tsx`, `src/gyms/settings.ts`.
- **Name:** 1–60 characters, cleaned like other names (control and direction
  characters removed, spaces collapsed); `update gyms set name` (the table's
  own check: 1–60 and trimmed).
- **Logo:** PNG or JPEG ≤ 512 KB. Checked in the browser **before any
  request**: the size, and what the first bytes are (PNG/JPEG signatures; an
  SVG or a renamed file is refused; the browser's type must not contradict the
  bytes). Then the picture is **decoded and drawn again** (≤ 512 px a side, same
  type), so only pixels are uploaded: no EXIF (camera, GPS place, time). The
  object path is `<gym_id>/logo.png|jpg` from the gym id and the checked type,
  never from the file name; `upsert`, then `gyms.logo_path`, then the old
  object under another extension is removed. Remove = `logo_path = null`, then
  the object. The preview is drawn on a canvas (like the QR cards), so the CSP
  is unchanged (no `blob:`/`data:`).
- **History after a membership ends:** two choices with plain explanations
  (readable: the former member can open what they logged here, nothing new;
  locked: hidden from them, never deleted, back if they rejoin).
- **Who:** the **owner** changes them. A **captain** sees the same page
  read-only (name, logo, the history choice and a note "Only the gym owner can
  change these settings"), as board 12 shows: no field, no button, no request
  that writes. The database enforces the same since migration
  `0020_gym_settings_owner_only.sql`: `update (name, logo_path,
  history_after_end)` with "owners update their gym" = `private.i_own`
  (active owner, permanent session), and the `gym-logos` insert / update /
  delete policies use `private.i_own` too (reading is unchanged). A refusal
  (RLS returns no row) says "You can't change this gym's settings". After a
  save the gym list reloads quietly (header and switcher follow).
- **States:** saved / refused per section, offline (everything off), errors
  with fixed messages.

### Events
**None** (no analytics in the dashboard).

### Needs a backend step
- **Rest overruns** are not shown: they are not stored
  (trainee_dashboard_data.md → "What is NOT stored yet").
- **Planned vs done per week** is approximate (plans keep no history).
- **Progress of an ended member** is not readable by managers (the views and
  policies are active-only); if captains should see a former member's history,
  that is a policy change.
- (Done) **Captains and settings:** migration 0020 makes gym settings and
  logo writes owner-only on the server too (pgTAP
  `supabase/tests/gym_settings_owner_only.test.sql`).

### D5 tests
- `test/progress.test.ts` (the gym week and labels, Western digits, every view
  row with its nulls, chart data, the repository's columns and filters,
  crafted ids, the route), `test/settings.test.ts` (names with hostile input,
  61 characters, emoji; logo bytes/size/type checks, crafted file names, the
  object path; repository calls, RLS-hidden rows, old logo removal).
- `e2e/progress-settings.spec.ts` (progress with data, empty / waiting / ended /
  error states, the members list column; settings: rename, upload, remove,
  history, refused files before any request, hostile names, offline, a
  captain's read-only page with no write request),
  `e2e/progress-settings-a11y-security.spec.ts` (axe on 7 screens in English
  light and Arabic dark, RTL and Western digits, keyboard only; crafted ids,
  a foreign gym, a captain and the owner's progress, requests, storage). The
  fake Supabase answers the four views (with their visibility rules), `gyms`
  updates and `gym-logos` uploads (multipart, as supabase-js sends them).

### Demo & post (D5)
- **Hook:** "See who trains, how often, and how much stronger they got."
- **Scenario** (`e2e/progress-settings.spec.ts`): open Ahmed: 38 workouts,
  intermediate, the last 12 weeks, last workout, a new record on the dumbbell
  press; then Settings: rename the gym, upload the logo, lock history.
- **Caption (EN):** "New in the Azm captain dashboard: each trainee's progress
  (attendance, time, sets, records, weights and level) and your gym's name,
  logo and privacy setting in one place."
- **Caption (AR, Egyptian):** "جديد في لوحة الكابتن بتاعة Azm: تقدّم كل متدرب
  (الحضور، الوقت، المجموعات، الأرقام الجديدة، الأوزان والمستوى) واسم الجيم
  وشعاره وإعداد الخصوصية في مكان واحد."
- **Hashtags:** #Azm #GymApp #BuildInPublic #Supabase #Preact #Egypt

## D6 Gym brand colour
Spec: [`../designs/gym_brand_colours.md`](../designs/gym_brand_colours.md)
(approved 2026-11-11). The app side:
[`gym_brand_colours.md`](gym_brand_colours.md).

A **Brand colour** panel on the settings page (`src/ui/BrandColour.tsx`,
`src/gyms/brandColor.ts`, `GymSettingsRepository.setBrandColor`).
- **Pick:** the browser's colour input, a code field (`#RRGGBB`, any letter
  case, saved in lower case) and seven starting colours.
- **What the app will use:** a light and a dark sample with the generated
  button colour, the coloured text, and a sentence when the colour was made
  darker or lighter ("Buttons are 33% darker than your colour, so they show
  on light").
- **Readability check:** the three contrast ratios for light and dark
  (buttons against the background ≥ 3:1, text on buttons ≥ 4.5:1, coloured
  text ≥ 4.5:1). They always pass: the rule adjusts the colour, so the table
  explains, it does not block. Numbers are rounded down.
- **Refused before any request:** a code that is not `#` + six hex digits,
  and black, white and greys (channels less than 40 apart). A colour close
  to the error red gets a note, not a refusal.
- **Preview:** two small drawings of the app (light, dark) with three
  screens: home with exercise pictures, the workout with the pill, a sheet.
  With no colour, or a code that can't be saved, they show Azm's colours,
  as the app would.
- **Save** sends `{brand_color: '#rrggbb'}` only; **Reset to Azm colours**
  sends `{brand_color: null}`. RLS answering with no row is "You can't
  change this gym's settings".
- **Who:** the owner. A captain sees the saved colour, the samples and the
  preview read-only: no field, no button, no request that writes. The
  database agrees (migration `0021_gym_brand_color.sql` + the 0020 policy).
- **The same rule as the app.** `brandColor.ts` is a port of the app's
  `brand_color_rule.dart`; both are tested against
  `docs/features/brand_colour_vectors.json`, so the preview shows what the
  phone shows.
- **CSP unchanged.** A gym's colours reach the page as CSS custom
  properties set from script (`style.setProperty`), never a `style`
  attribute; an e2e test checks no CSP violation is reported.
- The dashboard itself stays in Azm's colours.

### Contract (migration 0021)
| Action | Request |
|---|---|
| Read | `brand_color` in the `gym:gyms(...)` list of the memberships query |
| Save / reset | `PATCH gyms?id=eq.<gym>` with `{brand_color}` |

### Events
**None** (no analytics in the dashboard).

### D6 tests
- `test/brandColor.test.ts`: the rule against the shared vectors (the
  luminance table, 64 colours × 2 modes), valid and hostile stored values,
  the guarantees on a sweep of the colour cube, what the owner types.
- `test/settings.test.ts`: only a valid colour or null is sent, alone;
  hostile values and a crafted gym id never reach the network; RLS = forbidden.
- `test/gyms.test.ts`: a bad stored value reads as no colour.
- `e2e/brand-colour.spec.ts` (desktop and phone): pick, samples, numbers,
  preview, save, reset; a saved colour on open; keyboard only; captain
  read-only; offline; hostile codes; the request body and target; another
  gym's id; a server refusal; no CSP violation; axe (WCAG 2.1 AA) for five
  states in English light and Arabic dark; Arabic right to left without
  page overflow.

### Demo & post (D6)
Hook: "One colour. Your gym's app."
Scenario: Settings → Brand colour → tap yellow → the two phones turn
yellow, the light one a darker gold with the reason written under it →
Save.
Captions: EN "Pick your gym's colour once. Azm makes it readable in light
and dark, and your members see it the next time they open the app." · AR
"اختار لون جيمك مرة واحدة. Azm بيظبطه يبان في الفاتح والغامق، وأعضاءك
يشوفوه أول ما يفتحوا التطبيق."
Hashtags: #Azm #GymApp #BuildInPublic #Preact

## Captain permissions (PR 1 of gym_staff_roles)

Design: [`docs/designs/gym_staff_roles.md`](../designs/gym_staff_roles.md).
Migration `0028_staff_permissions.sql`. Docs read 2026-12-06 (Supabase RLS and
column privileges, PostgREST error codes).

An owner decides what each captain can do, and for which trainees. Owners
always can everything. A captain's permissions are a few switches (the sixth, `members_body`, is a separate "Body" switch) and a scope.

| Permission | What it allows | Implies |
|---|---|---|
| `templates_exercises` | Make, rename and delete plan templates; exercise pictures and videos; the Exercises and Templates pages. Custom exercises are read through the RPC `gym_custom_exercises`, so this needs no right to read plans. | |
| `members_view` | The Members list, a trainee's page, plan and progress, read only. | |
| `members_plans` | Edit a plan, apply or save a template, copy a plan, quick plan actions. | `members_view` |
| `members_manage` | Add trainees (RPC `add_trainee`), join and recovery codes, change names and what a trainee may edit, end a membership. | `members_view` |
| `members_body` | Read and add body measurements (and read shared photos) of the trainees in scope, only for members who turned on sharing with their gym (migration 0055, [designs/body_progress.md](../designs/body_progress.md)). Off by default for every captain, never backfilled. On the owner web: the "Body measurements" switch on a captain's page and the Body section of a member's page (below). | `members_view` |

- **Scope.** "All trainees" (also the ones added later) or "Only these" (rows
  in `captain_trainees`). A trainee not on the list does not exist for that
  captain: not in the list, not in plans, progress, invites or sessions. A
  scoped captain who adds a trainee gets them on their own list.
- **Captains only ever act on trainees**, never on owners or other captains,
  and never change a role.
- **Landing.** Members when the captain may view trainees, else Exercises when
  they have `templates_exercises`, else the "No access yet" page. A closed
  route shows "This page doesn't exist" (the menu hides it too). Settings is
  always there. The dashboard only follows the permissions; the database
  (RLS) is what enforces them.
- **Presets** in the owner's panel: "Plans & exercises only" (templates and
  exercises, see trainees, change plans) and "Full captain" (all four).
  Anything else shows "Custom". A preset never includes `members_body` (it is
  off unless the owner turns it on); a set that has it reads "Custom", and
  picking a preset turns it off again (money and reports, `desk_reports`, are
  the only switch a preset keeps). Existing captains were backfilled to all four
  and all trainees, so nothing changes for them on deploy.
- **Recovery codes** are made only for a trainee whose account is anonymous
  (a phone with no email). A person who signs in with an email gets the
  `has_email` explanation instead; there is nothing to recover.

### Where the owner changes it

On a captain's page: "What this captain can do" (presets, the four checkboxes
with their implications, the "Money and reports" switch, the "Body measurements"
switch ("See and add body measurements of members who shared them with the
gym."; it includes seeing trainees), scope All trainees / Only these with a searchable
list, one Save). On a trainee's page: "Captains who see this trainee" (one
checkbox per captain who has their own list; captains who see everyone are
listed as such). Both are owner only. Source: `src/ui/StaffAccess.tsx`,
rules in `src/gyms/permissions.ts` (parsing, implications, landing) and
`src/app/access.ts` (route gate).

### Contracts (migration 0028)

| Action | Call | Notes |
|---|---|---|
| Read my permissions | `memberships` select `role, staff_permissions, all_trainees, gym:gyms(...)` | A missing column (`42703` / `PGRST204`, before 0028) falls back to the old select, and a captain then has all four, all trainees. |
| Read captains' permissions | `memberships` select with `staff_permissions, all_trainees` | Same fallback. Both columns are select-only for `authenticated`. |
| Set a captain's access | RPC `set_staff_access(p_membership, p_permissions, p_all_trainees, p_trainees)` | Owner only; replaces the list; `42501` forbidden, `22023` `invalid_membership` / `invalid_permissions` / `invalid_trainees`. |
| Read / change lists | `captain_trainees` select, insert, delete | Owner reads all; a captain reads own rows. A missing table (`PGRST205` / `42P01`) hides the panel. |
| Add a trainee | RPC `add_trainee(p_gym, p_name, p_can_edit_targets, p_can_edit_plan, p_can_build_own_plan)` | Falls back to the direct insert when the function is missing (`PGRST202` / `42883`). Captains are still added by a direct insert (owner only). |
| Custom exercises | RPC `gym_custom_exercises(p_gym)` | Falls back to reading plan bodies when missing. |

### Tests

- Unit (`dashboard/test/`): `permissions.test.ts` (parsing, implications,
  presets, landing), `gyms.test.ts` (the column fallback, other errors are not
  hidden), `members.test.ts` (`add_trainee` and its fallback, staff columns,
  `set_staff_access`), `media.test.ts` (RPC first, fallback).
- e2e (`dashboard/e2e/staff-access.spec.ts`, mock in `e2e/fixtures/supabase.ts`):
  the owner's editor (presets, implications, scope list, saved / refused /
  offline), the trainee panel, a templates-only captain, a captain with no
  access, a scoped captain, `add_trainee` and its fallback, `has_email`; axe in
  en-light and ar-dark.
- pgTAP: `supabase/tests/staff_permissions.test.sql` and
  `captain_trainees_rls.test.sql`.

## Adding a captain (PR 2 of gym_staff_roles, migration 0030)

- **Owner:** Members, "Add a captain" (`/g/<gym>/members/add-captain`,
  `AddCaptainPage`): the captain's name and email, the permissions and which
  trainees (the same editor as the captain page, `StaffAccessFields`), then
  Save. The page shows an "Invite ready" message to copy ("You were added as a
  captain of {gym}. Open {url} and sign in with {email}."); the dashboard sends
  nothing itself. No code is made and nothing is printed.
- **Pending:** the members list shows "Invite sent · expires {date}", "Invite
  expired", or, for an old captain added with a code, "Added with a code -
  invite by email instead". The captain's page has an Invite panel: the email,
  sent and expiry, Copy message, Resend (another 7 days), Revoke (asks first).
- **Captain:** signs in with that email (a new address gets an account now:
  `shouldCreateUser: true`, same answer for every address). After sign-in the
  page shows "{gym} added you as a captain": Accept, or Decline (asks first). "Not now" shows only
  for someone who already runs a gym and hides the page until reload. Without
  an invite or a gym the person sees "No gym".
- **Limits:** 20 pending invites per gym, 30 sends (new + resends) per gym per
  24 hours, invites last 7 days.
- Tests: `test/captainInvites.test.ts`, `test/captain-invites-ui.test.tsx`,
  `e2e/captain-invites.spec.ts` (axe in en-light and ar-dark),
  `supabase/tests/captain_invites.test.sql`.

Contracts (all `rpc/`):

| Function | Who | Does | Errors |
|---|---|---|---|
| `invite_captain(p_gym, p_name, p_email, p_permissions, p_all_trainees, p_trainees)` returns the membership id | owner | a pending captain row with the email, permissions, scope, 7 days | `42501 forbidden`; `22023` `invalid_name` (1-40), `invalid_email`, `invalid_permissions`, `invalid_trainees`; `23505` `already_member`, `already_invited`; `23514` `too_many_pending_invites` (20), `invite_rate_limited` (30 sends a day) |
| `captain_invites(p_gym)` | owner | the gym's pending invites: membership id, email, sent, expires | `42501` |
| `resend_captain_invite(p_membership)` returns the new expiry | owner | another 7 days; counts as a send | `42501`; `22023 invalid_membership`; `23514 invite_rate_limited` |
| `revoke_captain_invite(p_membership)` | owner | ends a pending captain (also an old one added with a code); ended is a no-op | `42501`; `22023 invalid_membership` |
| `my_captain_invites()` | the invitee | their pending, unexpired invites: gym, inviter, expiry; no rows (no error) unless the session is permanent and `auth.users.email_confirmed_at` is set | none |
| `answer_captain_invite(p_membership, p_accept)` | the invitee | accept (creates the person if needed, idempotent) or decline | `42501` (not a confirmed permanent session); `22023` `invalid_answer`, `invite_not_found` (same answer for every kind of "not yours"), `invite_expired`; `23505 already_member` |

The email lives in `memberships.invited_email` (citext) with `invite_sent_at`
and `invite_expires_at`, only on a pending captain row; the shape trigger
clears them when the row is accepted, declined or revoked. The three columns
are in no grant: only `captain_invites` (owner) reads them. The invitee is
proven by `auth.users`, never by a claim or a parameter. The insert policy now
allows trainees only; `create_invite` refuses captain rows. Captains who joined
with a code before the migration stay; pending ones can be revoked.

## Body section (member page, body progress PR 5, migration 0055)

Design: [`docs/designs/body_progress.md`](../designs/body_progress.md) §3.9, D2, D3, D6. Feature
doc: [`body_progress.md`](body_progress.md). No new migration: the server part is
`get_body_entries_for`, `save_body_entry_for`, `body_photos` and the `body-photos` bucket.

A "Body" panel on the member page (after "Progress"), only for an **active trainee** and only when
`canFor(gym, 'members_body', role)` (the owner always; a captain with the switch and the trainee in
scope). Without the permission there is no panel and nothing is asked of the server.

- **Not shared:** the member has not turned on "Share with the gym" in the app. The panel says so and
  where they turn it on ("Body → Share with {gym}"); no data, no form.
- **Shared:** metric chips (only metrics that have a value, weight first), range 1M / 3M / 1Y / All,
  the latest value and the change over the range (neutral colour, never good or bad), a line chart
  (`LineChart` in `ui/Charts.tsx`, `role="img"` with a text summary such as "Weight, 3 months: from
  84.2 kg to 81 kg"; in Arabic the time axis is mirrored) and the entries table, which is also the
  text alternative: date, every metric that has data, source ("Gym · InBody", "Gym" or "Member"),
  note, actions.
- **Add / edit / delete** (gym entries only; the member's own are read only, the server refuses them
  anyway): "Add measurement" opens a dialog: date (today by default, no future, 2015 or later), weight,
  "More measurements" (body fat, muscle, waist, chest, hips, arm, thigh, neck), "InBody numbers" (body
  water, visceral fat, BMR, score) and an optional note (200 characters). It is an `inbody` entry when
  any InBody number is given, else `manual`. Metric units only (kg, cm): the form says so. A new day is
  saved at noon UTC (the same day in Cairo); editing keeps the original time when the day is unchanged.
  Numbers accept `,` or `٫` as the decimal sign and Arabic-Indic digits. Nothing else is accepted (no
  sign, exponent, letters). The ranges and decimals are in one place, `METRICS` in
  `src/members/body.ts`, copied from `private.body_entry_ok` and the column scales, and the server checks
  again. Errors are inline per field; server refusals say `not_shared`, `invalid_body_entry` or
  `too_many_body_entries` in words (`failureText`); a save retried after a failure reuses the same id.
- **Photos** (when the member shared them): nothing is fetched until the person taps "Show photos".
  Then `body_photos` rows of the entries are read (RLS), each of the newest 24 is signed
  (`createSignedUrl(<person>/<photo>.jpg, 120)`) and shown as `<img src>` with
  `referrerpolicy="no-referrer"`. The URL lives in memory only: never a link, never a download button,
  never logged or put in the address bar or storage; "Hide photos" drops them. The CSP `img-src` gains
  only `https://<project>.supabase.co/storage/v1/object/sign/body-photos/` (`build/headers.ts`,
  `scripts/check_dist.mjs`).
- **States:** loading, error with Retry, offline (adding and photos are disabled with a note), the empty
  state with the add button.
- **Live refresh:** the member page reloads the panel quietly on the `body` signal (a staff or member
  change; `body` is now a known kind in `src/core/realtime.ts`), on the 30 s timer and on focus, like the
  other panels.
- **Code:** `src/members/body.ts` (`BodyRepository`, parsing, the rules, series for the chart),
  `src/ui/MemberBody.tsx`, wired in `src/pages/MemberPage.tsx` (`body` prop from `App`).
  Strings in `src/i18n/bodyEn.ts` and `bodyAr.ts`.
- **Activity:** `body_entry_added`, `body_entry_edited`, `body_entry_deleted` (group "Body measurements"),
  logged by the server without numbers: "{actor} added a body measurement for {member}".
- **Counter InBody:** the InBody machine's printout is typed at the desk PC on this page (the owner web,
  open in the PC's browser): date, weight, body fat, muscle and the InBody numbers.
- **Tests:** `test/body.test.ts` (rules, hostile input, parsing, RPC payloads, errors, photos),
  `test/member-body-ui.test.tsx` (every state, the form with hostile input, edit, delete, photos, who
  sees the panel), `test/permissions.test.ts`, `test/staff-access-ui.test.tsx`, `test/activity*.test.ts*`,
  `test/headers.test.ts`; e2e `e2e/member-body.spec.ts` (add, edit, delete, validation, not shared,
  captain with and without the switch, photos, Arabic RTL, the staff switch, axe in en/ar light/dark) and
  three screens in `e2e/members-a11y.spec.ts`.

## Activity (PR 3 of gym_staff_roles, migration 0031)

- **Who sees it:** the gym's owner only (nav "Activity", `/g/<gym>/activity`,
  `ActivityPage`). A captain has no link and the address is "not found"
  (`routeAllowed`); the database refuses the read as well (RLS).
- **What it shows:** changes made by the owner and captains, newest first, 50
  at a time ("Load more"): who, what, to whom, when. Names come from the
  members list (the log holds ids and counts only); a deleted member is "a
  former member", a deleted actor "Someone who has left". Filters: person,
  what changed (groups), member, from and to dates; changing one reloads from
  the first page. States: loading, empty, no match (with Clear filters), error
  with Retry, offline, and "The activity log turns on after the next update"
  when the table is not deployed yet.
- **What is logged:** only changes by an owner or captain. Not logged: reads,
  a trainee changing their own plan, the nightly demo wipe, the demo gym,
  service-role changes. Kept 365 days.
- **Kinds:** `member_added`, `member_ended`, `member_renamed`,
  `member_permissions_changed`, `member_role_changed`, `staff_access_changed`,
  `captain_invited`, `captain_invite_resent`, `captain_invite_revoked`,
  `captain_invite_declined`, `captain_joined`, `plan_saved`,
  `plan_template_applied`, `template_created|updated|deleted`,
  `exercise_pictures_saved`, `exercise_video_set|removed`,
  `invite_created`, `invite_revoked`, `gym_settings_changed`, `desk_pairing_created`,
  `desk_revoked`, and (body progress) `body_entry_added|edited|deleted`.
- **Code:** `src/activity/activity.ts` (`ActivityRepository.page`, keyset
  paging, parsing that skips unknown kinds), `src/ui/activityText.ts`
  (sentences in English and Arabic). Tests: `test/activity.test.ts`,
  `test/activity-ui.test.tsx`, `e2e/activity.spec.ts` (with axe).

## Live updates (real-time, owner web)

Owner pages refresh themselves in the background: no spinner, scroll kept, and never while
the person is editing, a dialog is open or a save is running
(`dashboard/src/desk-owner/useAutoRefresh.ts`). Three triggers, all with the same guards
(tab visible, online, no reload already running):

- **Timer:** every 30 s.
- **Visibility / online:** when the tab comes back, it reloads at once if it is stale.
- **Signals:** the database sends `{ kind }` (and nothing else) on the private Realtime
  Broadcast channel `gym:<gym id>`, event `changed` (migration 0052,
  `docs/designs/realtime.md`). `src/core/realtime.ts` keeps one channel per gym for the
  whole page, ignores any payload that is not one of the 9 known kinds (`desk`, `alerts`, `requests`, `members`, `plan`, `news`, `workouts`, `card`, `body`), and never throws:
  a refused or failed join just means no signals and the timer carries on. A matching
  signal reloads after a 1 s debounce (several in a second give one reload); while the tab
  is hidden it only marks the page stale and the reload runs when it is visible again.
  The auth token is set before joining and again when the session refreshes.

| Page | Signals it reloads on |
|---|---|
| Today | `desk`, `alerts`, `requests`, `members`, `workouts` |
| Money, Desk | `desk` |
| Follow-up | `desk`, `members` |
| Requests | `requests` |
| Alerts | `alerts` |
| Members | `members`, `plan`, `workouts`, `card` |
| Member | `members`, `plan`, `workouts`, `requests`, `body` |
| Activity | `workouts`, `members` (only while "Show more" was not used) |
| Announcements | `news` (not while sending or confirming) |
| Templates | none: timer and visibility only |
| Plan | `plan`; the plan is **never** replaced while it has unsaved edits, an open dialog or a running save (a save still meets `plan_changed`) |

CSP: `connect-src` already lists `wss://<project>.supabase.co` next to the https origin
(`build/headers.ts`, `test/headers.test.ts`); the desk does not use Realtime. In the e2e
fixtures the websocket to the fake project is routed to nobody, so nothing connects.
Tests: `test/realtime.test.ts`, `test/desk-owner-auto-refresh.test.tsx`,
`test/plan-ui.test.tsx`.

## Sign-in flow and session
1. **Ask for a code.** `signInWithOtp({ email, options: { shouldCreateUser: true } })`
   (since migration 0030: a captain invited by email has no account yet). The
   "check your email" screen is the same for every address, so the page can't
   be used to find out who manages a gym; an account with no membership and no
   invite sees "No gym". If sign-ups are switched off in the project, Supabase
   answers HTTP 422 `otp_disabled` and the screen is the same.
2. **Type the code.** `verifyOtp({ email, token, type: 'email' })`. Six digits
   (Arabic-Indic digits are accepted and converted). Wrong or expired codes
   show their own message.
3. **Permanent session only.** `private.is_staff()` (and so every `can` / `can_for`) requires a permanent
   (non-anonymous) JWT. If the session is anonymous, the dashboard signs it out
   locally and shows the signed-out state; an anonymous session never manages.
4. **Session storage.** supabase-js keeps the session in `localStorage` under
   `sb-<project-ref>-auth-token`; `persistSession: true`,
   `autoRefreshToken: true`, `detectSessionInUrl: false` (a crafted address can
   never plant a session; sign-in is by typed code, never a link).
5. **Sign out** uses `scope: 'local'`: this browser only; the person's phone
   session is untouched.

Supabase behaviour (docs read **2026-11-04**,
https://supabase.com/docs/guides/auth/auth-email-passwordless and
https://supabase.com/docs/guides/auth/rate-limits):
- A **code** (not a link) is sent when the **Magic Link** email template
  contains `{{ .Token }}` and not `{{ .ConfirmationURL }}`.
- One request per address per **60 seconds**; a code expires after **1 hour**
  (Authentication > Sign In / Providers > Email > Email OTP expiration).
- Code length is 6 by default, configurable 6 to 10 (`auth.email.otp_length`).
  The dashboard expects **6** (`CODE_LENGTH` in `src/auth/auth.ts`); change
  both together.
- The built-in email service is limited to **2 emails per hour**: set up a
  custom SMTP server before real use.

## Data kept in the browser
Only two things, neither shown to anyone else:
- the supabase-js session (`sb-<project-ref>-auth-token`);
- `azm.dashboard.prefs.v1`: `{ lang, theme }`. No personal data.

Storage may be blocked (private window): the dashboard still works for that
tab; every access is guarded.

## Events
**None.** The dashboard has no analytics and no feature flags in D0 to D5 (no
PostHog, no Sentry, no cookies). Its only third-party requests are the
exercise pictures from the one Cloudinary path (D2). If that changes,
update this section, `website/privacy.html` and `store/privacy_forms.md` first.

## How to run
```bash
cd dashboard
npm ci
cp .env.example .env.local        # then fill the two publishable values
npm run dev                       # http://localhost:5173
npm run check                     # typecheck + lint + unit tests + build
npm run e2e                       # Playwright, Supabase is mocked, no network
```
`.env.local` holds `VITE_SUPABASE_URL=https://<project-ref>.supabase.co` and
`VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_…` (Supabase > Project settings >
API Keys). **Publishable values only**: they end up in the public bundle. The
build fails when either is missing, when the URL is not
`https://<20-character ref>.supabase.co`, or when the key looks secret
(`sb_secret_…`, or contains `service_role`); see `src/core/config.ts`. `.env*`
files are git-ignored except `.env.example`.

## Deploy (Cloudflare Pages, Git integration; for the owner)
Like the website, the dashboard is deployed by **Cloudflare Pages' own Git
integration**: no GitHub workflow and no Cloudflare API token in this repo.
**No GitHub secret is needed for D0.** Menu names below were read from the
docs on **2026-11-04** and may move
(https://developers.cloudflare.com/pages/configuration/git-integration/,
https://developers.cloudflare.com/pages/configuration/build-configuration/,
https://developers.cloudflare.com/pages/configuration/build-watch-paths/,
https://developers.cloudflare.com/pages/configuration/build-image/,
https://developers.cloudflare.com/pages/configuration/headers/).

**A. Create the Pages project (once)**
1. Cloudflare dashboard > **Workers & Pages** > **Create** > **Pages** >
   **Connect to Git**; pick `3shmawi/gym_tracker`.
2. **Project name:** `azmm-dash` (this gives `azmm-dash.pages.dev`; the name
   must be unique across Cloudflare, pick another and update the docs if it is
   taken).
3. **Production branch:** `main`. **Framework preset:** None.
4. **Build command:** `npm run build`. **Build output directory:** `dist`.
5. **Root directory (advanced) > Path:** `dashboard`. The output directory is
   relative to the root directory: check in the first deploy that
   `dist/_headers` and `dist/index.html` are picked up (verify in the
   dashboard preview).
6. **Environment variables**, added for **Production and Preview** (Settings >
   Variables and Secrets): `VITE_SUPABASE_URL`,
   `VITE_SUPABASE_PUBLISHABLE_KEY` and (D2) `VITE_CLOUDINARY_CLOUD_NAME`.
   Publishable values only. Add
   `VITE_TURNSTILE_SITE_KEY` (the Turnstile **site** key, publishable) as soon
   as CAPTCHA protection is on in Supabase (see C).
7. **Save and Deploy.** Node comes from `dashboard/.node-version` (22); the
   build image v3 default is Node 22.23.4.
8. **Settings > Build > Build watch paths > Include** `dashboard/*` and
   `assets/exercises/*` (the app's drawings are built into the dashboard), so
   only commits that change it rebuild it. Optional: in the website project (`azmm`),
   include `website/*` so dashboard commits don't rebuild the site.

Things to know:
- A repo can have at most 5 Pages projects.
- Every PR and branch gets a preview URL (`<hash>.azmm-dash.pages.dev`,
  `<branch>.azmm-dash.pages.dev`) with `X-Robots-Tag: noindex` added
  automatically. Previews are **public** unless Cloudflare Access is turned on;
  they use the same Supabase project, so don't share them around.
- `_headers` (in `dist/`) allows 100 rules and 2,000 characters per line;
  `build/headers.ts` throws if a line is too long.
- Pages adds `Access-Control-Allow-Origin: *` by default; our `_headers`
  removes it (`! Access-Control-Allow-Origin`).
- A dashboard-only commit does **not** make a store release:
  `scripts/next_version.sh` ignores commits that change only `dashboard/`
  (`test/scripts/next_version.test.mjs`).

**B. Supabase dashboard (once)**
1. **Authentication > URL Configuration:** keep **Site URL** as it is if the app
   uses it. Add the Redirect URL `https://azmm-dash.pages.dev/**`. This is
   optional for code sign-in (codes don't redirect); keep it for safety.
2. **Authentication > Emails > Templates > Magic Link:** the body must contain
   `{{ .Token }}` and must **not** contain `{{ .ConfirmationURL }}`. Suggested
   text:
   - English: `Your Azm Dashboard code: {{ .Token }}. It works for 1 hour. If you didn't ask for it, ignore this email.`
   - Arabic: `كود دخولك إلى لوحة Azm: {{ .Token }}. يشتغل لمدة ساعة. لو إنت ما طلبتوش، تجاهل الإيميل ده.`

   (A template is one text per project: put both lines in the body.)
3. **Authentication > Sign In / Providers > Email:** provider enabled, **Email
   OTP expiration** `3600`, **OTP length** `6`.
4. **Authentication > Emails > SMTP Settings:** set up **custom SMTP** before
   real use. The built-in service sends 2 emails per hour.
5. Check the CSP once: the project ref in `dist/_headers` must be the one in
   `VITE_SUPABASE_URL`.

**C. Turnstile (when CAPTCHA protection is on in Supabase)**
Supabase's CAPTCHA protection covers "sign-in, sign-up, and password reset
forms" (https://supabase.com/docs/guides/auth/auth-captcha, read 2026-11-04),
so once it is on for the app's anonymous sign-in, the dashboard's "send me a
code" needs a Turnstile token too. **Order matters**, as for the app
(`docs/release.md` → Turnstile):
1. Cloudflare > **Turnstile** > the widget > **Domains**: add
   `azmm-dash.pages.dev` (next to `azmm.pages.dev`).
2. Cloudflare Pages > `azmm-dash` > Settings > Variables and Secrets: add
   `VITE_TURNSTILE_SITE_KEY` (Production and Preview) and redeploy. The build
   then adds `https://challenges.cloudflare.com` to `script-src` and
   `frame-src` (Cloudflare's CSP guidance,
   https://developers.cloudflare.com/turnstile/reference/content-security-policy/,
   read 2026-11-04); without the key the CSP keeps `frame-src 'none'`.
3. Only then turn CAPTCHA protection on in Supabase. With protection on and no
   site key, managers cannot sign in.

## Owner bootstrap: the first owner of a pilot gym
**Since the pilot terms** (`website/gym-terms.html`, migration 0079), new gyms and coaches are added from the owner console
([owner_console.md](owner_console.md), PR 7), which replaces this runbook: the owner signs in here with the invited email,
ticks the two boxes and accepts. The steps below are only the fallback.

**Owner invites** (migration 0077): an invite to run a gym or a coaching space appears on the invites page after sign-in. With a
published terms version, two boxes (terms and privacy; deletion after 90 days) must be ticked before **Accept**, which calls
`answer_owner_invite`. If the terms changed meanwhile, the page reads the invites again and asks again.

Sign-in uses `shouldCreateUser: false`, so a person who has never been created
**cannot** sign in to create themselves. The first owner is created by hand.
This is a runbook **you** run, in the **Supabase dashboard**; never from CI or
from a script in the repo.

1. **Authentication > Users > Add user** (create new user) with the owner's
   email, with **Auto Confirm User** on. (They get no password; they sign in
   with email codes.)
2. **SQL Editor**, replace the three placeholders and run:

```sql
-- Runs with the SQL editor's privileges (it bypasses RLS and column grants).
-- Run it by hand, once per owner. Never from CI or a script.
-- <email>: the owner's email as typed in step 1. <name>: 1 to 40 characters.
-- <gym-uuid>: public.gyms.id of the pilot gym (it must already exist).
insert into public.people (auth_user_id, display_name)
select id, '<name>' from auth.users where email = '<email>'
on conflict (auth_user_id) do nothing;

insert into public.memberships
  (gym_id, person_id, display_name, role, status, joined_at)
values (
  '<gym-uuid>',
  (select id from public.people
    where auth_user_id = (select id from auth.users where email = '<email>')),
  '<name>', 'owner', 'active', now()
);
```
   - The `memberships_person_matches_status` check requires a `person_id` for
     an `active` membership, which is why the person row comes first.
   - `unique (gym_id, person_id)` makes a second run fail, not duplicate.
   - Check: sign in on the dashboard with that email; the gym opens (or shows
     on "Pick a gym" when there are several) with the role Owner.
3. **Captains** are not made by SQL. In D1 the owner adds a captain on the
   dashboard and prints the code; the captain joins in the **app** with it
   (anonymous account), then adds an email in the app's Profile ("Add email",
   `updateUser`), and from then on signs in to the dashboard with that email.
   `private.is_staff()` only counts a permanent (email) session.

## Tests
- `dashboard/test/` (Vitest + jsdom): config (missing/secret/odd keys), failure
  mapping, text cleaning (bidi and control characters, email, code), router
  (UUID only, hostile paths), auth (no enumeration, anonymous refused), gyms,
  headers (CSP exact, `_headers` limits), pages.
- `dashboard/e2e/` (Playwright + axe, Supabase mocked, no network): sign-in
  flow, wrong code, offline, Arabic RTL, dark mode; D1 to D3 specs are listed
  under "D1 tests", "D2 tests" and "D3 tests".
- Locally, the Playwright browser can be a preinstalled Chromium:
  `PW_CHROMIUM=/path/to/chrome npm run e2e`.
- `test/security/dashboard_test.dart` (Flutter side, static guards) and the
  OSV scan of `dashboard/package-lock.json`; see
  [`../security.md`](../security.md) → "Captain dashboard".

## Demo & post
- **Hook:** "Your gym, from your laptop: sign in with a code, no password."
- **Scenario** (the Playwright sign-in flow, Supabase mocked): open the
  dashboard, type the owner's email, get the code, type it, land on "My gyms"
  with the gym card and its member count, open it, switch to Arabic (the page
  flips to RTL) and to dark mode.
- **Caption (EN):** "Azm now has a captain dashboard. Sign in with a one-time
  code, see your gyms, and soon invite members with a QR card. No passwords."
- **Caption (AR, Egyptian):** "لوحة الكابتن بتاعة Azm وصلت! تدخل بكود على
  إيميلك من غير باسورد، وتشوف جيماتك، وقريب تدعو الأعضاء بكارت QR."
- **Hashtags:** #Azm #GymApp #BuildInPublic #Supabase #Preact #Egypt

## Coaching spaces (C1b)
Spec: [`../designs/online_coaching.md`](../designs/online_coaching.md);
overview: [`online_coaching.md`](online_coaching.md). A gym with
`kind = 'coach'` (`ManagedGym.kind`, read by `GymsRepository`; a missing
column means `'gym'`) gets a coach version of the dashboard. Gyms with
`kind = 'gym'` behave exactly as before.

- **Menu (coach owner):** Clients, This week, Templates, Exercises,
  Activity, Settings. Desk, Today, Follow-up, Alerts, Money, Requests and
  Announcements are not offered and their paths show "not found"
  (`routeAllowed`); adding a captain is not offered either.
- **Clients** (`/g/<id>/members`, `src/pages/ClientsPage.tsx`): join
  requests (accept / decline with a confirm; RPCs `coach_join_requests_list`,
  `coach_join_request_decide`), the invite-link card (`create_coach_link`,
  `pause_coach_link`, `coach_link_status`): the 8-letter code and link are
  shown **once** with a QR, Copy and a WhatsApp share, then only "link is
  on" with Make a new link (confirm), Pause / Resume; the clients list
  (`coach_clients`) with last workout and plan state. Errors `client_limit`,
  `rate_limited`, `already_member`, `forbidden`, `not_found`,
  `already_decided` have their own messages.
- **This week** (`/g/<id>/week`, `src/pages/CoachWeekPage.tsx`): how many
  active clients trained since Saturday 00:00 (Africa/Cairo, `weekStart` in
  `src/coaching/week.ts`) and who has not, with a WhatsApp link to the
  client's phone.
- **Client page:** a "Phone for WhatsApp" card (`set_client_phone`, up to
  64 characters; empty clears it). Desk-link and trainee-captains panels are
  hidden in a coach space.
- **Settings:** the "keep history" choice is hidden; a "Close my coaching"
  danger card (`close_coaching`, confirm) ends the space.
- **Invite page:** an invite with `kind = 'coach'` (`my_captain_invites`)
  says "coach"; accepting when the person already coaches shows
  `already_coach`.
- **Real time:** `requests`, `members`, `workouts`, `plan` refresh the
  Clients page; `workouts`, `members` the This week page.
- **Privacy:** phones and codes are never logged; the code is kept only in
  page state and a leave warning shows while it is on screen. No analytics.
- **Files:** `src/coaching/` (repository, week maths, views, panels, texts),
  `src/pages/ClientsPage.tsx`, `CoachWeekPage.tsx`.
- **Tests:** `test/coaching*.test.ts(x)` and `e2e/coaching.spec.ts`
  (flow, errors, Arabic RTL, axe, hidden routes, normal gym unchanged).

### Check-ins (C2b)
Server: migration 0058 (see [`online_coaching.md`](online_coaching.md) →
"Weekly check-ins"); spec §6.2, §6.5, §9.2, §10.

- **This week** (`CoachWeekView`): "Weekly check-ins" above the "didn't
  train" list. Four counts (Submitted, Waiting, Not yet, Missed) from
  `coach_week_checkins` and one row per active client with its state. A
  submitted row links to the client's Check-ins tab at that week; one the
  coach has not opened shows a dot **and** the word "New" (the seen flag is
  read from `coach_checkins.seen_by_coach_at`; if that read fails the week
  still shows, with no dots). The check-in read fails on its own: the clients
  and the "didn't train" list stay.
- **Client page → Check-ins tab** (coach space, owner, active client only):
  links "Overview" / "Check-ins" under the name. Paths
  `/g/<id>/members/<membership>/checkins` and `.../checkins/<YYYY-MM-DD>`
  (the week; a bad date is dropped). Newest first (12): "Week of <date>",
  mood as a face **and** a word, energy / sleep / hunger as "n of 5",
  adherence %, notes (text, new lines kept, `dir="auto"`), the body numbers
  the client shared (units kg / cm / %, one decimal; only known keys), up to
  three photos, "Logged 3 of 4 planned" for that week (workouts of
  `member_session_stats` in that gym week against the plan's day count), and
  the reply box. Nothing shown for what the client left out or took back.
- **Reply:** 1–1000 characters after trimming, a counter, no control or
  bidi characters (the same rule as `private.checkin_text_ok`, checked
  before the call); errors show inline; a saved reply shows with "Edit
  reply". Opening the tab marks the week the coach came for (else the newest
  unseen one) as seen (`mark_checkin_seen`, fire and forget).
- **Photos:** `createSignedUrls` on bucket `body-photos` for the ids of the
  parsed check-in and its person id only, **60 seconds**, fetched each time a
  card shows and again when a photo is opened large. URLs live only in
  component state and are used as `<img src>` (`referrerpolicy=no-referrer`);
  never a link, never stored or logged. A photo that can't be signed shows
  "Photo can't be shown". The large view is a `Dialog` (Escape, Close, focus
  trap, focus returns to the thumbnail). Pose isn't stored on a check-in, so
  the alt text is "Photo 1/2/3, week of <date>".
- **Check-in day:** a select on the tab (Space default, Saturday … Friday →
  `set_checkin_day`) and, in Settings, "Weekly check-in day"
  (`set_space_checkin_day`). Since C2d (migration 0059) the saved days are read
  with `coach_checkin_days` (the columns stay in no grant): the tab's select
  shows the client's own day or "Space default (Friday)" and Settings selects
  the space's day with a line "Now: Friday". If that read fails the selects
  start on a prompt as before. The tab also shows the weekday of this week's
  `due` date ("Check-ins open on Friday") and the empty state uses it ("The
  first one opens on Friday").
- **Real time:** kind `checkins` reloads This week and the tab (1 s
  debounce, 30 s timer, tab focus).
- **C2d:** **This week** shows the panel "Alerts on this phone" under the
  heading (no weekly-summary switch) for the coach's daily Web Push "Check-ins
  are waiting for your reply — 2 waiting"; see
  [`online_coaching.md`](online_coaching.md) → "Daily alert and saved days".
- **Privacy:** no new data is collected or kept (website/privacy.html needs
  no change). No analytics events. Nothing here logs a URL, path, id or text.
- **Files:** `src/coaching/checkins.ts` (types, parsing, reply rule),
  `coaching.ts` (repository methods), `CheckinsTab.tsx` (data),
  `CheckinsView.tsx` (screen), `SpaceCheckinDayPanel.tsx`,
  `checkinsText.ts`, `src/i18n/checkinsEn.ts` / `checkinsAr.ts`.
- **Tests:** `test/checkins.test.ts`, `test/checkins-ui.test.tsx`,
  `test/coaching-pages.test.tsx`, `e2e/coach-checkins.spec.ts` (desktop +
  phone: counts → open → photos → reply, day selects, errors, hostile text,
  Arabic RTL, axe).

### Messages (C3b)
Spec: [`../handoff/online_coaching_specs/c3b.md`](../handoff/online_coaching_specs/c3b.md); the server is in
[`online_coaching.md`](online_coaching.md) → "Messages, the server (C3a)".

| Path | Page |
|---|---|
| `/g/<id>/members/<membership>/messages` | The client page, **Messages** tab (route `member`, `tab: 'messages'`) |

- **Who sees it:** the owner of a coaching space, on an active client, under the
  same rule as Check-ins (and only when the page has the messages repository).
  Tabs: Overview / Check-ins / Messages. The Messages label shows the unread
  count ("Messages · 3", with "3 unread" for a screen reader) from
  `coach_threads_summary`; a failed summary just leaves the count out.
- **Thread:** the newest 50 messages, oldest at the top, scrolled to the bottom on
  open and when you send. "Show earlier messages" loads older pages with the
  keyset (`created_at` exactly as the server sent it, plus the id) and keeps the
  scroll position. Each line has the sender ("You" or the client's first name),
  the time and the text. My lines sit on the end side, the client's on the start
  side, with a different background **and** the sender label.
- **Plain text only:** the text is rendered as text (`white-space: pre-wrap`,
  `dir="auto"`, never `innerHTML`). **Links are not clickable**, `<img>` or
  `javascript:` stay as typed, direction-control characters are dropped on
  parse. A deleted message shows "Message deleted" in italics.
- **Reading:** opening the tab, and new client lines while it is open and visible,
  call `mark_thread_read`. A hidden line (`aria-live="polite"`) says "New message
  from <name>", never the text. Under my newest message: **Seen** when the
  client's read time is at or after it.
- **Writing:** a box labelled "Message to <name>", 1–2000 characters (counter
  from 1900), Send or Ctrl/⌘+Enter (Enter alone is a new line). The line shows
  at once as pending ("Sending…", clock icon) with a client id made once with
  `crypto.randomUUID()`. Lines go out in order, one at a time. A failed line
  says "Not sent. Try again" (and the reason for `muted` / `rate_limited`) and the
  retry reuses the **same** client id, so a duplicate answer counts as sent. The
  box is cleared when the line is queued; the text stays in the pending line.
  **Offline** the Send button is disabled and "You're offline. Connect to send."
  is shown.
- **Delete:** on my lines younger than 24 hours, a Delete button ("Delete message
  sent at <time>") and a confirm ("The client will see "Message deleted""). After
  24 hours the server says `too_late` ("Messages can only be deleted within 24
  hours").
- **Mute:** "Mute <name>" asks first ("<name> won't be able to send you messages
  until you unmute. They will see that messages are turned off."), then
  `set_thread_muted`. A muted thread shows a "Muted" badge and "Unmute"; the coach
  can still write. A client who left makes the thread read-only ("This client
  left. Messages are read-only."); the coach normally can't open it (`not_found`).
- **Clients list:** each row gets a badge "3 new messages" (plural rules in
  `i18n/plural.ts`, Arabic one/two/few) and "Muted"; with unread the row links to
  the Messages tab. The list reloads the summary on the `messages` signal and
  every 30 s.
- **Real time:** kind `messages` reloads the thread and the Clients list (1 s
  debounce, then every 30 s).
- **Privacy:** no new data is kept in the browser; message text is never logged,
  never put in an error, never sent to analytics (the dashboard has none, so no
  `coach_message_sent` here: that is the app's, C3c).
- **Files:** `src/coaching/messages.ts` (`MessagesRepository`, parsing, text
  rule), `MessagesTab.tsx` (data, queue), `MessagesView.tsx` (screen),
  `messagesText.ts`, `useThreadSummary.ts`, `ClientsView.tsx` (badges),
  `src/i18n/messagesEn.ts` / `messagesAr.ts`.
- **Tests:** `test/messages.test.ts` (parsing, the repository, routes, plurals),
  `test/messages-ui.test.tsx` (every state, pending / failed / retry, order,
  Seen, delete, mute, counter, Ctrl+Enter, offline, hostile text, Arabic, badges,
  the tab count), `e2e/coach-messages.spec.ts` (desktop + phone, en + ar: badge →
  thread → reply → Seen → delete → mute / unmute, failed send, states, axe).

### Payments (C4a2)
Spec: [`../handoff/online_coaching_specs/c4a2.md`](../handoff/online_coaching_specs/c4a2.md); the server is in
[`online_coaching.md`](online_coaching.md) → "Coach fees, the server (C4a1)". The coach records what a client
paid, outside Azm; the app sells nothing.

| Path | Page |
|---|---|
| `/g/<id>/members/<membership>/payments` | The client page, **Payments** tab (route `member`, `tab: 'payments'`) |

- **Who sees it:** the owner of a coaching space, on an active client, under the same rule as Check-ins and
  Messages (and only when the page has the fees repository). Tabs: Overview / Check-ins / Messages / Payments.
- **Top card:** "Monthly fee" (formatted, or "Not set") with **Edit** (a dialog; `0` clears it), and "Paid until
  <date>" with "Due since 3 days" / "Due in 2 days" / "Due today" (from `paid_until` and the summary's `today`, the
  coach's day; plural forms in `i18n/plural.ts`, Arabic one/two/few), or "No payments yet". If the summary fails,
  this browser's date is used.
- **Record payment:** a dialog with the amount (starts at the fee × the months, until it is typed over), the method
  (cash, InstaPay, wallet, bank, other; radios), paid on (a date, from 366 days ago to tomorrow, default today),
  covers (1 to 12 months) and a note (up to 200, counter). The same rules as the server run first; nothing bad is
  sent. The idempotency key (`crypto.randomUUID()`) is made when the dialog opens and reused for every retry, so a
  retry never records twice (a `duplicate` answer counts as recorded). Saving reloads the page and "paid until".
- **Amounts:** typed in EGP (`src/coaching/money.ts`): `1,500`, `1500.50`, Arabic-Indic digits and `٬` `٫` too;
  refused: empty, a sign, letters, more than 2 decimals, zero (except to clear the fee), over 1,000,000. Sent as
  piastres. Shown with `Intl.NumberFormat` of the page language (`EGP 1,500`; Arabic with Western digits, like the
  rest of the page: `1,500 ج.م.`).
- **List:** newest first: date, amount, method, "Covers 3 months", the note (plain text, `dir="auto"`, never
  `innerHTML`, links are not clickable). A voided payment is struck through **and** says "Voided". **Void** asks first
  ("Void this payment? Paid until will be worked out again."). "Show older payments" loads the next page with the
  keyset (`paid_on` + `created_at` as the server sent it); older pages stay on a reload.
- **Offline:** Record, Edit and Void are disabled and "You're offline. Connect to make changes." shows.
- **Real time:** the server signals `person:<client>` (kind `fees`), which the coach's web does not listen to, so
  there is **no signal for the coach**: the tab reloads after each own write and every 30 s (`useAutoRefresh`;
  the `fees` kind is listed so it starts working if a `gym:` signal is added later).
- **This week → "Due to renew":** clients whose state is `due` or `due_soon` in `coach_fees_summary`, oldest "paid
  until" first, each a link to their Payments tab with "Due since 3 days" / "Due in 2 days"; empty: "No renewals due
  this week."; and "Recorded this month: EGP 12,000" (`month_total`). It fails on its own (a banner with retry; the
  rest of the page stays).
- **Clients list:** a "Due" or "Due soon" chip per client (text plus the error / warning token colour); nothing for
  paid or none. The summary reloads every 30 s; unknown (loading or failed) leaves the chips out.
- **Privacy:** nothing is kept in the browser; amounts and notes are never logged, put in an error or sent to
  analytics (the dashboard has none).
- **Files:** `src/coaching/fees.ts` (`FeesRepository`, parsing, payment rules), `money.ts`, `PaymentsTab.tsx` (data),
  `PaymentsView.tsx` (screen, dialogs), `feesText.ts`, `useFeesSummary.ts`, `CoachWeekView.tsx` (Due to renew),
  `ClientsView.tsx` (chips), `src/i18n/feesEn.ts` / `feesAr.ts`.
- **Tests:** `test/fees.test.ts` (money with hostile input, parsing, the rules, the repository, route, plurals),
  `test/fees-ui.test.tsx` (every state, dialogs, validation, key reuse, void, Arabic, This week, chips, the tab),
  `e2e/coach-fees.spec.ts` (desktop + phone, en + ar: fee → record → paid until moves → void, due list, chips, axe,
  offline, failed record with the same key).

### Nutrition (N1c, N2c)
The coach sets a client's daily targets and meals, keeps meal templates, and sees this week's answers. Server:
[`nutrition.md`](nutrition.md) (migrations `0068_nutrition.sql`, `0070_nutrition_meals.sql`).

**Off until launch.** All of it exists only in a build with `VITE_NUTRITION=on`.
No deploy sets it. Launch needs it on the production web build, together with
the app flag `nutrition`. Only the Playwright web build sets it
(`playwright.config.ts`).

| Path | Page |
|---|---|
| `/g/<id>/members/<membership>/nutrition` | The client page, **Nutrition** tab (route `member`, `tab: 'nutrition'`) |
| `/g/<id>/meal-templates` | **Meal templates** (route `meal_templates`; a coaching space's owner, else not found) |

- **Who sees it:** the owner of a coaching space, on an active client, under the same rule as Check-ins. Without the
  switch there is no tab and the path shows the overview. Tabs: Overview / Nutrition / Check-ins / Messages / Payments.
- **Daily targets:** protein, carbs, fat (grams), water (litres) and a note (up to 500). Calories are worked out,
  never stored; the client sees them rounded to 10. Arabic and Persian digits work.
- **Rules (same as the server):** protein and carbs 0 to 1,000, fat 0 to 400, water 0 to 10 L, 1,200 to 6,000 kcal.
  Nothing bad is sent. A save keeps body keys this page does not know. An empty note or water removes it.
- **Meals:** up to 8, each with 1 to 6 options (name up to 60, foods up to 300, the three macros all or none), in a
  table that scrolls in its own box. One dialog per meal; buttons to add, delete, reorder and "Make first". Deleting the
  last meal removes the `meals` key. Unknown keys in a meal or an option are kept. A stored `meals` value this page
  can't read shows a warning and is sent back as it is. The sum of the first options is a hint, never a block.
- **Save plan** and **Discard** cover targets, note and meals. `invalid_nutrition: bad meals` shows its own message.
- **Changed elsewhere:** `plan_changed` keeps the draft until "Load the latest".
- **Templates:** "Use a template" replaces targets and meals and saves at once (the note stays); "Save as template"
  saves them without the note. The Meal templates page lists, makes, edits, duplicates and deletes (50 at most).
  `template_changed` keeps the draft until "Load the latest". The list reloads on the `nutrition` signal and every
  30 s; an open editor is never overwritten.
- **Check-in:** "Nutrition this week" (day counts, dates) from `coach_checkins.nutrition`; the column is selected only
  with the switch on, and a missing or unreadable value shows nothing.
- **This week:** "2 of 4 meals" on a day with ticks ("Not followed" wins). Saturday to today (this browser's date), from the share's start day. Without a share it says so.
  Missed and unlogged days are muted, never red.
- **Refresh:** every 30 s and on the `nutrition` signal. Unsaved changes are never overwritten, and leaving asks first.
- **Offline:** saving is disabled.
- **Privacy:** plain text only; notes, names, foods and numbers are never logged, put in an error or kept in the browser.
- **Files:** `src/coaching/nutrition.ts` (repository, parsing, rules), `meals.ts` (meals, ids, sum), `NutritionTab.tsx`
  (data), `NutritionView.tsx`, `TargetsFields.tsx`, `MealsPanel.tsx`, `TemplateDialogs.tsx`, `nutritionText.ts`,
  `templateText.ts`, `src/pages/MealTemplatesPage.tsx`, `src/i18n/nutritionEn.ts` / `nutritionAr.ts`. Tests:
  `test/nutrition.test.ts`, `test/nutrition-meals.test.ts`, `test/nutrition-ui.test.tsx`, `e2e/coach-nutrition.spec.ts`.

## What's next
All planned phases (D0–D6) are built. Open items are listed in each phase's
"Open points" / "Needs a backend step" and in
[`../designs/plan_templates.md`](../designs/plan_templates.md).

## Review sign-in (Settings, owner of the demo gym)
Spec: [`../designs/review_sign_in.md`](../designs/review_sign_in.md) §5. The
store reviewers sign in to the app's backup with one email and a reusable code;
this section makes that code.

- `src/ui/ReviewSignInPanel.tsx`, shown in Settings for owners **only when
  `review_sign_in_status(p_gym_id)` returns a row** (null, or any error, hides
  it: no placeholder, no message). It shows the review email, the date the code
  last changed (or "Off"), and:
  - **New code** → a confirm box (the old code stops, review sessions are signed
    out, the review account's backup data is erased) → `admin_rotate_review_code`
    → the code appears once in a read-only box with **Copy** and "it won't be
    shown again".
  - **Turn off** → confirm → `admin_disable_review_code`.
- Contracts (migration 0034, `GymSettingsRepository`): `reviewSignInStatus`,
  `rotateReviewCode`, `disableReviewCode`; each refuses a crafted gym id before
  any request.
- The code lives only in the component's state: never logged, never in
  analytics, a URL or storage; it is dropped on Hide, on the next change and
  when the owner leaves the page.
- Strings `rev.*` in `en.ts` and `ar.ts`; the same panel, dialog and button
  styles as the rest of Settings.
- Tests: `test/settings.test.ts` (wrappers), `test/review-sign-in-ui.test.tsx`
  (hidden when null, code once, copy, turn off, offline), and the e2e specs in
  `e2e/progress-settings.spec.ts` (the mock answers the three RPCs).

## Help (in-app guide G4)
The gym top bar has a "?" button (a Help item in the menu on a phone) and the `?` key opens a help search for what this person may do; **Open** goes to the page and outlines the control. A coaching space's owner also finds nutrition, meals and meal templates when the build has `VITE_NUTRITION=on`. No AI, no analytics. See [in_app_guide.md](in_app_guide.md) and [designs/in_app_guide.md](../designs/in_app_guide.md) §15.
