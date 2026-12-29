# Deep links

Routing uses go_router; every route in `lib/core/router/app_routes.dart` is
also a deep link.

| Path | Screen |
|---|---|
| `/` | Next workout (home): the workout waiting for the member |
| `/workout` | The workout in progress; with none, an empty state with a way home |
| `/progress` | Progress: every exercise, first → latest weight |
| `/progress/<exerciseId>` | One exercise's history (unknown ids: "not in your plan") |
| `/notes[?exercise=<id>][&compose=1]` | Notes, behind the `notes` flag (off: home). `exercise`: one exercise's thread (an id not matching `^[A-Za-z0-9_-]{1,64}$` is dropped: the whole thread); `compose=1` only opens the keyboard |
| `/body` | Body progress (weight, measurements, charts), behind the `body_progress` flag (off: home). Reads no query values (crafted queries are ignored). Look-alikes (`/body/x`, `/bodyx`) are not found. `azm://body` opens the same |
| `/nutrition` | Nutrition: today's targets, answer and water, behind the `nutrition` flag (off: home). Reads no query values. Look-alikes (`/nutrition/x`, `/nutritionx`) are not found. `azm://nutrition` opens the same |
| `/nutrition/targets` | The person's own targets, behind the `nutrition` flag (off: home). In a coach's space it opens `/nutrition` (the coach sets them). Reads no query values: a link can't fill or save a number |
| `/body/photos` | Body progress photos (grid, viewer, compare), behind the `body_progress` flag (off: home). Reads no query values. Extra segments (`/body/photos/x`) are not found. Photos are read from the phone, never from the link |
| `/profile/card` | The gym card, behind the `gym_card` flag (off or signed out: home). Reads no query values. Look-alikes (`/profile/card/x`) are not found |
| `/profile/card/link` | Link the gym card with a desk code (same gate). The code is typed or scanned, never read from the link |
| `/profile/card/checkin` | Scan the gym's door QR (`azm-checkin:<code>`, not a link) to check in (same gate) |
| `/profile/card/requests` | My requests (renew / freeze), behind the `gym_requests` flag as well as the card gate (flag off: the gym card). Reads no query values; a link can't create or cancel a request. A push `{type: member_request, id, gym_id}` opens it for that gym. Look-alikes (`/profile/card/requests/x`) are not found |
| `/profile/news` | The news the member's gym sent (signed-in people only; no feature flag; `azm://profile/news`). The gym is always the active workspace's: it reads no query values, so a link can't name another gym. Look-alikes (`/profile/news/x`) are not found |
| `/plan` | Plan editor: the days in order (no plan: "Build your plan", an empty plan) |
| `/plan/<dayId>` | One plan day's exercises (unknown ids: "This day isn't in your plan") |
| `/plan/<dayId>/<exerciseId>` | An exercise's names and targets (unknown ids: "not in your plan") |
| `/library?day=<dayId>` | The exercise library, picking an exercise for that plan day (no day or an unknown day: "This day isn't in your plan"; a gym that keeps exercises to the captain: no picker) |
| `/library/<exerciseId>[?day=<dayId>]` | One library exercise: picture and steps (`ex-...` and `gx_...` ids show the gym's own guide when the gym has one; other unknown ids: "isn't in the library"); with a valid day it offers *Add*, otherwise it only reads |
| `/settings` | Settings |
| `/settings/privacy` | Consent for measurements and progress photos, behind the `body_progress` flag (off: home); signed out it only says nothing is uploaded. Reads no query values: a link can't agree or withdraw. Look-alikes (`/settings/privacy/x`) are not found |
| `/move/check` | The pose check, **testers only**: a non-prod build with the `move_games_debug` flag; otherwise home. Opening it never starts the camera (a tap does). Comes before `/move/<exercise>`, so "check" is never an exercise |
| `/move[?from=card\|menu]` | Move games hub, behind the `move_games` flag (off: home). `from` is for analytics only; anything else is "link" |
| `/move/<exercise>[?round=<id>]` | `push_ups` or `plank`. The form tip and "why the camera"; never starts the camera. An unknown exercise → `/move`; an unknown round, or a round of the other exercise, → the exercise's default (push-ups 60 s, plank 30 s; `MoveExercises.kindFor`) |
| `/move/<exercise>/play` | The camera round. **Only the app opens it** (it needs a `MoveLaunch` object a link can't carry): from a link it redirects to `/move/<exercise>`. Extra segments: not found |
| `/move/<exercise>/count[?round=<id>]` | The manual counter (no camera): safe from a link; waits for *Start* |
| `/welcome` | "How do you want to start?" (join a gym / train alone). Behind the `gym_join` flag |
| `/join/scan` | The QR scanner. Reads nothing from its address. Behind the flag |
| `/join/requested` | "Request sent" right after a coach code was accepted for review; opened any other way it goes home. Behind the flag |
| `/coach/messages/<membership id>` | Messages with that coach (online coaching C3c). Same rules as the check-in path: behind the `online_coaching` flag (off → home), signed out → Welcome, an id that is not one of the person's own coach memberships (active, or ended less than 30 days ago) goes to Profile; reads no query values; `/coach/messages` and `/coach/messages/<id>/x` are not found. The `source` analytics value is passed in the app, never by a link |
| `/coach/checkin/<membership id>` | The weekly check-in of that coach (online coaching C2c). Behind the `online_coaching` flag: off → home; signed out → Welcome. An id that is not one of the person's own active coach memberships (unknown, someone else's, traversal, encoded or very long) goes to Profile. Reads no query values. `/coach/checkin` and `/coach/checkin/<id>/x` are not found. The `source` analytics value is passed in the app, never by a link |
| `/join/joined` | "Welcome to <gym>" right after a code was accepted; opened any other way it goes home. Behind the flag |
| `/backup` | Back up my training (email, 6-digit code, done). Behind the `training_backup` flag: off → home. The address carries nothing: no email, no code; a link sends nothing |
| `/profile` | My account. **Signed-in people only**: signed out → `/welcome` (flag off → home) |
| `/profile/delete` | Delete account. Signed-in only, same redirect. A link never deletes: only the button does |

Gym account links (`/welcome`, `/join/scan`, `/join/joined`, `/profile`,
`/profile/delete`) only open screens; a query or fragment changes nothing
(`test/security/deep_link_test.dart` → "gym account screens"). `/join/scan` and
`/join/joined` come before `/join/<code>`, and paths are case sensitive, so
`/join/SCAN` is only a wrong code. There is no `/gym` route: the switcher is a
sheet.

Plan links only open the editor: nothing in a link (query or path) can add,
change or delete anything. Ids are encoded by `AppRoutes.planDay` /
`planExercise`; crafted ids are covered in `test/security/deep_link_test.dart`.

A link whose path, query or fragment has broken percent-encoding (`%FF`) opens
nothing: `LinkGuard` drops it (running app) or starts the app at home (cold
start). See `docs/security.md`.

## Custom scheme (works now)
Scheme `azm://`, registered in `AndroidManifest.xml` and `ios/Runner/Info.plist`
(`CFBundleURLTypes`, `FlutterDeepLinkingEnabled`). Every path above works:
`azm://settings` — test with:
```bash
adb shell am start -a android.intent.action.VIEW -d "azm://settings"
xcrun simctl openurl booted "azm://settings"
```

## https links (Universal Links / App Links)
Host: `azmm.pages.dev` (Cloudflare Pages, Git integration, production branch
`main`, output directory `website/`). **Only `/join/*` opens the app**; every
other https path stays in the browser.

| Path | Behaviour |
|---|---|
| `/join/<code>` | The enter-code screen with the code filled in. A link **never joins**: the member taps Join. A code that is not 6 characters (a gym) or 8 characters (a coach, only with the `online_coaching` flag on) of `A-H J K M N P-Z 2-9` (any case) shows an empty field and "this link has no valid code". An 8-letter code sends a coach request when the person taps Join. |
| `/join/requested` | "Request sent" after a coach code; opened any other way it goes home |
| `/join` (no code) | The same screen, empty (opened by `azm://join` from the web page when it has no code). A query (`?c=…`) is ignored |
| `/join/<code>/…`, `/joinx/…` | Not found |
| scanned QR | Not a link: the in-app scanner takes `https://azmm.pages.dev/join/<code>` (6 or 8 letters), `azm://join/<code>` or the bare code, nothing else (`InviteCode.fromScan`), and joins at once |
| gym check-in QR | Not a link either: it holds `azm-checkin:<code>` (no `http` URL), so a phone camera only shows text and no deep link or app-links change is needed; only Azm's in-app scanner reads it (W6b) |

The whole `/join` family is behind the `gym_join` feature flag (PostHog,
`Flags.gymJoin`): **off, every `/join…` link opens the home screen**, as before
gym accounts. The flag goes on when joining works end to end and Turnstile
is set up (`docs/release.md` → "Gym accounts in the app").

The same links work as `azm://join/<code>` (custom scheme: Flutter maps the
host to the first path segment, like `azm://settings`).

**When the app is not installed** (or the link opened in an in-app browser),
https://azmm.pages.dev/join/<code> is a web page: `website/join.html` (served for
every `/join/*` by `website/_redirects`, a 200 rewrite to `/join`; not to
`/join.html`, which Pages would redirect (308) to `/join`, dropping the code). It reads the code from
the *path* only (never `?c=`), validates it with `^[A-HJKMNP-Z2-9]{6}$`, shows
it as text (`textContent`), and offers "Open in Azm" (`azm://join/<code>`), the
store button for the platform, and a copy button. No script means no code on
screen, but the buttons and both languages still work. It never calls a
backend and has no trackers (CSP `connect-src 'none'`, fonts served from the
same site). Design: boards 8a/8b of the gym accounts design.

How it is wired:
- `website/.well-known/apple-app-site-association` — `components`:
  `/join/*`, appIDs `9RA43G2P63.com.mohager.azm` and `…azm.stg`.
- `website/.well-known/assetlinks.json` — packages `com.mohager.azm` and
  `com.mohager.azm.stg` with the Play app-signing SHA-256.
- `website/_headers` — serves both files as `application/json` (the AASA file
  has no extension, Pages would send `application/octet-stream`). Both files
  must answer 200 directly, with no redirect.
- iOS: `ios/Runner/Runner.entitlements` (`applinks:azmm.pages.dev`), set as
  `CODE_SIGN_ENTITLEMENTS` for every Runner configuration (both flavors).
- Android: intent filter with `android:autoVerify="true"`, scheme `https`,
  host `azmm.pages.dev`, `android:pathPrefix="/join/"`.
- Guarded by `test/security/well_known_test.dart` and
  `test/security/platform_config_test.dart`.

Manual store steps: `docs/release.md` → "Universal Links / App Links".

Test:
```bash
curl -sI https://azmm.pages.dev/.well-known/apple-app-site-association   # 200, application/json
adb shell pm get-app-links com.mohager.azm                                 # azmm.pages.dev: verified
xcrun simctl openurl booted "https://azmm.pages.dev/join/K7M2QX"
xcrun simctl openurl booted "azm://join/K7M2QX"
```
Docs checked 2026-11-02: Android "Verify Android App Links" (read in full: the
system fetches `/.well-known/assetlinks.json` per host; on Android 15+ changes
can take up to 7 days to reach devices, on 14 and lower they are read at
install/update). Apple's Associated Domains / AASA pages are JavaScript-only
and came back as titles from this session, and `developers.cloudflare.com` is
blocked in it, so those two rest on Apple's documented rules (HTTPS, status
200 without redirects, `application/json`, `components` format, CDN cache)
plus a check of the live site's headers. Re-read them when you next touch this.

## No dead ends

A link, a notification or a `context.go` can open a page with nothing behind
it (`/plan`, `/workout`, `/profile`, …). The user must never be stuck there:

- **Safety net in `AppScaffold`.** A page that can't pop, isn't a root path
  (`/` and `/welcome`) and passes no `leading` of its own gets a back button
  that does `context.go(upOf(path))`; Android's system back does the same
  (`PopScope`) instead of closing the app. `upOf` (`lib/core/router/route_up.dart`)
  drops the last segment; when the parent isn't a screen of its own (or the
  path is top-level, unknown, or a `/join/...` screen) it returns `/`.
  `registeredRoutePatterns` there must list every route (a test checks it
  against the router); add new routes to it.
- **`context.backTo(location)`.** For "Back to …" buttons: if that page is
  below in the stack it pops down to it (keeping the pages under it, so back
  still works); otherwise it `go`es there and the safety net gives that page a
  back button. Never `context.go(<parent>)` from a "back" button.
- Pages with their own `leading` (workout's close, join's back, profile's
  home) are unchanged and must go somewhere sensible themselves.

Tests: `test/core/router/route_up_test.dart`, `no_dead_end_test.dart`.
