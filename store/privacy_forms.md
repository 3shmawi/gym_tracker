# Store privacy forms: Google Play Data safety and Apple App Privacy

The answers to type into Play Console (**App content → Data safety**) and App
Store Connect (**App Privacy**), worked out from the code on 2026-11-04.
Update this file, `website/privacy.html` and the forms together whenever the
app starts sending something new.

Definitions used (read 2026-11-04):
- Google Play, "Provide information for Google Play's Data safety section"
  (support.google.com/googleplay/android-developer/answer/10787469): data
  processed **ephemerally** (in memory, only to serve the request in real
  time) is declared in the form but not shown on the listing; sending data
  to a **service provider** that processes it on our behalf is not
  "sharing".
- Apple, "App privacy details on the App Store"
  (developer.apple.com/app-store/app-privacy-details/): "collect" means sent
  off the device and kept for longer than needed to serve the request in
  real time; data used for tracking must say so (we track nothing).

## What leaves the phone (the inventory)

| What | When | Where it goes | Kept | Linked to the person |
|---|---|---|---|---|
| Display name (given by the gym), role | joined a gym | Supabase | while the account exists | yes |
| Account id (random) | joined a gym | Supabase | while the account exists | yes |
| Install id (random, made by the app, not a device id) | joined a gym | Supabase (sign-in) | while the account exists | yes |
| Phone number of a coach's client | **only when a coach saves it** for the client in their coach space (online coaching); the client sees it in Profile | Supabase | until the coach space ends or the account is deleted | yes |
| Name typed on a join request to a coach (optional, up to 40 characters) and the request time | the member sends a coach request | Supabase | 90 days after the request is answered | yes |
| Weekly check-in to a coach: how the week felt, energy, sleep, hunger, plan adherence, a note (up to 1000 characters) and, only if the member turns it on, one body measurement from the last 10 days | the member sends a check-in (online coaching C2c) | Supabase | until the coach space ends or the account is deleted | yes |
| Nutrition targets a coach sets (protein, carbs, fat, water) and a note (up to 500 characters) | a coach sets them for a client (behind the flag `nutrition`) | Supabase (`nutrition_plans`) | until the coaching ends or the account is deleted | yes |
| Daily nutrition answers (followed, partly, not today) and water, and the member's own targets | the answers: only with **backup** on or a **share** with the coach on; own targets: only with backup on (behind the flag `nutrition`); a coach sees answers only with the share, from its first day on | Supabase (`nutrition_days`, `personal_nutrition`, `nutrition_shares`) | until the backup is erased or the account is deleted | yes |
| Messages with the coach (text up to 2000 characters, sender, time, read time) and, for a reported message, a copy with the reason | a client and their coach write to each other (online coaching C3c); the member presses Report | Supabase | while the member trains with the coach; read-only 30 days after, then deleted; a report copy 90 days; or until the account is deleted | yes |
| Email | only if the member adds one | Supabase Auth | while the account exists | yes |
| Manager email (captain dashboard, web) | an owner or captain signs in at `azmm-dash.pages.dev` | Supabase Auth (sign-in code email), Cloudflare (hosting) | while the account exists | yes |
| Workouts, plan, best level, chosen day | logged **in a gym**, or the member **turns on backup** (otherwise they stay on the phone) | Supabase | while the account exists | yes |
| Notes the member writes (free text; may mention how they felt or an injury) | only if the member **turns on backup** (otherwise they stay on the phone); **never** sent to or seen by a gym, also not in a gym workspace | Supabase (`personal_notes`) | while the account exists (erase backup or delete account removes them) | yes |
| Failed join attempts with a **hashed** network address | a wrong code | Supabase | 30 days | no |
| Bot check signals (Turnstile) | joining a gym | Cloudflare | Cloudflare's addendum | no |
| Usage events + random analytics id (PostHog anonymous id; `identify` is never called) | always | PostHog | PostHog retention | no |
| Crash reports + performance traces (device model, OS, app version; `sendDefaultPii = false`, no user set) | errors | Sentry | Sentry retention | no |
| Question typed to the AI guide (up to 300 characters), the screen name and the app language | signed in, in a build where `in_app_guide_ai` is on, **only after the person taps Allow** on the consent sheet (Apple 5.1.2(i)); not offered in the EEA, Switzerland, the UK | Supabase Edge Function `guide` → Google Gemini API (free tier: Google may use it to improve its products and people may read it) | **not stored by us** (the function logs one outcome word); a daily count per account, no text, 7 days | no (the count is by account, the text is not kept) |
| Picture search words (exercise/muscle names) | solo member searches pictures | Supabase | not stored by us (request logs only) | no |
| IP address (download) | pictures (Cloudinary), video title/thumbnail and player (YouTube) | Cloudinary, Google | not kept by us | no |
| ML Kit usage metrics: device model and OS, ML accelerators, app package and version, a **per-installation id** (not a device id), latency, API configuration (image format and size), input/output size, event types, error codes | a Move game's camera round (pose detection); the QR scanner on Android (barcode scanning) | Google (ML Kit), as the app's SDK; not shared with third parties | Google's retention | no (no account or person id goes with it) |
| Camera image | scanning a QR code, a Move game's camera round | **never leaves the phone** (analysed frame by frame in memory, then dropped) | — | — |
| Body positions (landmarks) worked out from the camera | a Move game's camera round | **never leave the phone** (not stored, not in analytics, logs or crash reports) | — | — |
| Reps of a Move round | the member taps *Save to my training* | the phone; then like any workout (a gym's upload, backup if on) | like any workout | like any workout |
| Rest notification content | rest timer | **never leaves the phone** | — | — |

## Coach note and target weight (checked 2026-12-22)
No new data type and no new answer: the app **receives** a captain's or coach's
note and target weight as part of the gym or coach plan. A plan save or the
personal backup can carry them back, under types already declared (Fitness
info, Health info, Other user-generated content).

## Notes (added 2026-12-03)
Notes are free text the member writes for themselves. They leave the phone
only when the member turns backup on, go to Supabase (`personal_notes`), and
are never visible to a gym. Declared on both stores after reading the
current definitions (2026-12-03):
- Google Play Data safety: **Other user-generated content** ("for example,
  user bios, notes, or open-ended responses") and **Health info** ("medical
  records or symptoms": a note can say "my knee hurt"). Not "Other in-app
  messages": nobody else reads a note.
- Apple App Privacy: **Other User Content** ("generic free form text
  fields") and **Health** ("any other user provided health or medical
  data"), linked to the user, not used for tracking.

## Move games and Google ML Kit (added 2026-11-13)
Move games count reps with the front camera and Google ML Kit pose detection
(`google_mlkit_pose_detection`, bundled model). The QR scanner already used
ML Kit barcode scanning on Android (`mobile_scanner`; Apple's Vision on iOS),
so ML Kit's metrics were already sent before Move games; this update
declares them for both.

Sources read 2026-11-13:
- ML Kit "Prepare for Google Play's data disclosure requirements"
  (developers.google.com/ml-kit/android-data-disclosure, last modified
  2025-05-14): for **bundled** features ML Kit collects device information,
  application information, **per-installation identifiers that are not
  intended to uniquely identify a user or physical device**, performance
  metrics, API configuration, feature input/output size, feature version,
  event type and error codes, "used for diagnostics and usage analytics",
  encrypted in transit, **not transferred to third parties**. (Only *thin*
  features send a device identifier; pose detection and the scanner's
  model are bundled.)
- ML Kit "Prepare for Apple's App Store data disclosure requirements"
  (developers.google.com/ml-kit/ios-data-disclosure): the same list for all
  iOS features, with per-installation identifiers.
- Apple "App privacy details" (developer.apple.com/app-store/app-privacy-details/):
  *Device ID* is "the device's advertising identifier, or other
  device-level ID"; *Performance Data* is "launch time, hang rate, or energy
  use"; *Other Diagnostic Data* is "any other data collected for the purposes
  of measuring technical diagnostics related to the app".

What changes in the forms:
- **Google Play:** no new data type. *App info and performance →
  Diagnostics* and *Device or other IDs* are already declared (collected,
  not shared, purpose Analytics); ML Kit is one more source. *Videos* stay
  **not collected**: the camera image is processed only on the device, which
  Google's form doesn't count as collection. (Progress photos are declared
  since PR 4 of body progress: see "Photos" in the table below.)
- **Apple:** add **Diagnostics → Other Diagnostic Data** (not linked,
  Analytics) for ML Kit's event types, API configuration and error codes;
  add **Analytics** as a purpose of **Performance Data** (ML Kit's latency).
  ML Kit's per-installation id is not a device-level id by Apple's
  definition; it is still listed under the **Device ID** row we already
  declare (not linked, Analytics), which is the safer reading. Camera and
  body data: nothing to declare (not collected).
- **iOS:** since 2026-11-13 the iOS app has the model and calls ML Kit in
  Move games on a real iPhone (never on the simulator); the answers above
  cover it. The iOS QR scanner still uses Apple's Vision, not ML Kit.

## Captain dashboard (web, managers only)
The captain dashboard (`dashboard/`, https://azmm-dash.pages.dev) is a website
for gym owners and captains, not part of the mobile app. A manager gives an
**email address** to get a one-time sign-in code (Supabase Auth); the session
is kept in their browser. It has no analytics, no tracking and no ads. It is
**not** part of the app's App Privacy / Data safety answers: the app never
asks a trainee for an email (only if they add one in Profile, already listed
above), and the dashboard is a separate web service. It is listed here and in
`website/privacy.html` ("Captain dashboard") so the forms stay accurate: if
the dashboard ever shows up inside the app, or adds analytics, update both
forms. Checked 2026-11-04.

## Google Play: Data safety

**Data collection and security**
- Does your app collect or share any of the required user data types? **Yes**
- Is all of the user data collected by your app encrypted in transit? **Yes**
- Do you provide a way for users to request that their data is deleted?
  **Yes**. In the app (Profile → Delete account), and the URL:
  `https://azmm.pages.dev/delete-account.html`

**Data types**: collected (not shared: every recipient is a service provider
processing on our behalf).

| Category → type | Collected | Shared | Ephemeral | Required / optional | Purposes |
|---|---|---|---|---|---|
| Personal info → **Name** | yes | no | no | optional (gym members, coach clients) | App functionality, Account management |
| Personal info → **Email address** | yes | no | no | optional | Account management |
| Personal info → **Phone number** | yes | no | no | optional (only when a coach saves it for a client) | App functionality |
| Personal info → **User IDs** | yes | no | no | optional (gym members) | App functionality, Account management |
| Health and fitness → **Fitness info** | yes | no | no | optional (gym members; body measurements: weight, body fat, tape, InBody, only with backup or a gym share on; weekly check-ins and a shared body measurement to a coach) | App functionality |
| Health and fitness → **Health info** | yes | no | no | optional (notes, only with backup on; body measurements, only with backup or a gym share on; weekly check-ins to a coach; nutrition targets, daily answers and water) | App functionality |
| Photos and videos → **Photos** | yes | no | no | optional (progress photos, only when "Back up progress photos" and backup are on, or a gym share includes photos) | App functionality |
| Messages → **Other in-app messages** | yes | no | no | optional (only with an online coach) | App functionality |
| App activity → **Other user-generated content** | yes | **yes** (the AI guide question goes to Google Gemini; on the free tier Google may use it for its own products, so Google is not only a processor here) | no (notes are kept with backup; the AI question itself is processed in memory and not stored by us) | optional (notes, only with backup on; the AI question, only when signed in and after Allow) | App functionality |
| App activity → **App interactions** | yes | no | no | required | Analytics |
| App activity → **In-app search history** | yes | no | yes | optional | App functionality |
| App info and performance → **Crash logs** | yes | no | no | required | Analytics |
| App info and performance → **Diagnostics** | yes | no | no | required | Analytics |
| Device or other IDs → **Device or other IDs** | yes | no | no | required | App functionality, Analytics, Fraud prevention, security, and compliance |

Notes for the form:
- Nutrition targets (N1, docs/designs/nutrition.md, checked 2026-12-25): targets,
  daily answers and water are declared as **Health info** (Apple: **Health**),
  already declared, so no new row. Neither Google's nor Apple's definitions
  name food or diet; Health is the careful reading. The coach's note is written
  by the coach. Optional, only the member's own coach sees the answers and only
  with the share on, App functionality, not used for ads or tracking. No new
  SDK, and no amounts or notes in analytics or crash reports.
  **Before the flag `nutrition` goes on:** in Play Console → Health apps, also
  tick **Nutrition and Weight Management** ("Tools for tracking dietary intake,
  planning meals, managing diets…"; Play asks to declare every health feature
  the app offers, one or more).
- Weekly check-ins (online coaching C2c, checked 2026-12-19): the answers and
  the optional shared body measurement go only to the member's own coach, are
  optional, App functionality, and are deleted with the coach space or the
  account. They are covered by Fitness info and Health info; the note is Other
  user-generated content. No new SDK, no location.
- Cardio time and distance (docs/designs/cardio_logging.md, checked
  2026-12-23): typed or timed by the member as part of a workout log, so
  Fitness info, already declared. No location, no health platform.
- Check-in photos (online coaching C2e, checked 2026-12-20): up to 3 of the
  member's progress photos, picked one by one for a check-in, are uploaded to
  the member's own storage folder even with backup off, and only the coach
  named in that check-in can open them (signed link, 60 seconds). Already
  declared as Photos (optional, App functionality, linked to the user, not
  used for tracking); the purpose "shared with the member's coach" is the same
  as the gym share. Deleted with the coach space or the account; the member
  can take them out of the check-in afterwards.
- Messages with the coach (online coaching C3c, checked 2026-12-20, Google's
  Data safety help: Messages → "Other in-app messages" is "instant messages or
  chat content"; Apple: **Other User Content**, linked to the user, not used
  for tracking, App Functionality): text between a client and their own coach.
  Optional, not shared, deleted with the coach space or the account. Never in
  analytics, crash reports or push. No new SDK, no attachments.
- "Phone number" (online coaching, checked 2026-12-18): collected only when a
  coach saves it for a client in their coach space. Optional, not shared
  beyond that coach, App functionality; deleted with the space or the account.
  The name typed on a join request is the "Name" already declared; requests are
  deleted 90 days after they are answered.
- "Device or other IDs" covers the PostHog anonymous id (analytics), the
  install id (sign-in, security) and ML Kit's per-installation id
  (diagnostics), and, on Android, the Firebase Installation ID used as the
  push registration ID for gym news (only when a member turns notifications
  on, W8b; App functionality; not shared, Google only delivers the message).
  All are random ids, not hardware ids.
- "Other financial info" (member requests, D1b): the payer name and transfer
  reference a member types when asking to renew. Optional, not shared (the
  gym's owner and allowed staff see them), App functionality; erased 90 days
  after the request closes. Azm takes no payment, so "Payment info" and
  "Financial features" stay as they are.
- Paid-until date (online coaching C4a3, checked 2026-12-20): a coach records
  on their web page the date a client has paid until, and the client's app
  shows only that date on the coach card ("Paid until 15 Jan" / "Due since 3
  days"). The app collects no financial information from the user, shows no
  amount and takes no payment, so no new row is declared for the app and
  "Financial features" stays none. Coaches bill outside the app.
- "Diagnostics" covers Sentry's performance traces and ML Kit's usage
  metrics (Move games, the QR scanner on Android).
- "Photos" and the body measurements in "Fitness info" / "Health info" (body
  progress, PR 4, checked 2026-12-19 against Play's Data safety help, "Provide
  information for Google Play's Data safety section"): progress photos are
  taken or picked in the app, shrunk and stripped of location and other
  metadata on the phone, and kept on the phone. They are sent to our private
  storage only when the member turns on "Back up progress photos" (with backup
  on) or shares photos with a gym; only staff of a gym the member shared with
  can see them, never other members. Optional, not shared (the gym is the
  service the member chose, as for workouts), not ephemeral, App
  functionality. **Health apps** stays "Activity and fitness" for this feature (Play's wording:
  workout and activity tracking; Azm gives no medical advice). Photos stay out
  of Android and iOS cloud device backups.
- Not declared, because the app doesn't collect them: location, contacts,
  videos (the camera image of the QR scanner and Move games never leaves the
  phone), audio (the microphone is never used), files,
  messages, web history, installed apps.
- **Owner's decision (recorded 2026-11-03, unchanged):** IP addresses seen by
  Cloudinary and YouTube while serving a download are not declared. We don't
  receive or keep them, and Google Play has no "IP address" data type.

### Check before submitting (dashboard settings this repo can't see)
- **PostHog:** by default, PostHog's servers can add a GeoIP (city/country)
  to each event from the phone's IP address. Either turn on **Project
  settings → "Discard client IP data"** (then nothing changes here), or also
  declare **Location → Approximate location** (Analytics) for Google and
  **Location → Coarse Location** (not linked, Analytics) for Apple.
- **Sentry:** `sendDefaultPii` is off in the app. Also turn on **Project
  settings → Security & Privacy → "Prevent storing of IP addresses"**, so
  the answers above stay true.

## Apple: App Privacy

- **Do you or your third-party partners collect data from this app?** Yes
- Body progress (checked 2026-12-19, Apple's App Privacy details page): the photos and measurements are linked to the user and **not used for tracking**; purpose App Functionality only.
- **Tracking:** **No**. Nothing is linked with third-party data for
  advertising, and nothing goes to data brokers. No ATT prompt is needed.

**Data linked to the user** (gym accounts):

| Type | Purposes |
|---|---|
| Contact Info → **Name** | App Functionality |
| Contact Info → **Phone Number** (only when a coach saves it for a client) | App Functionality |
| Contact Info → **Email Address** | App Functionality |
| Identifiers → **User ID** (account id, install id) | App Functionality |
| Health & Fitness → **Fitness** (logged workouts, body measurements; body progress shared in a check-in to a coach) | App Functionality |
| Health & Fitness → **Health** (notes may mention an injury or how the member felt; body measurements: weight, body fat, tape, InBody; only with backup or a gym share on; weekly check-ins to a coach; nutrition targets, daily answers and water) | App Functionality |
| User Content → **Photos or Videos** (progress photos; only with "Back up progress photos" and backup on, or a gym share that includes photos) | App Functionality |
| User Content → **Other User Content** (notes: free text, only with backup on; messages with an online coach) | App Functionality |

**Data not linked to the user:**

| Type | Purposes |
|---|---|
| Identifiers → **Device ID** (PostHog anonymous id; ML Kit's per-installation id) | Analytics |
| Usage Data → **Product Interaction** | Analytics |
| Search History → **Search History** (picture search words) | App Functionality |
| User Content → **Other User Content** (the question typed to the AI guide: sent to Google Gemini, not stored by us; optional, signed in, after the consent sheet) — **not linked to the user, not used for tracking** (we keep no text and no account link for it; the Apple answer is "not linked"). The consent sheet before the first question is Apple Guideline 5.1.2(i): it names Google Gemini and what is sent. | App Functionality |
| Diagnostics → **Crash Data** | App Functionality |
| Diagnostics → **Performance Data** (Sentry; ML Kit latency) | App Functionality, Analytics |
| Diagnostics → **Other Diagnostic Data** (ML Kit event types, API configuration, error codes) | Analytics |
| Other Data → **Other Data Types** (hashed network address of failed join attempts; Turnstile bot check) | App Functionality (fraud and abuse prevention) |

- **Privacy Policy URL:** `https://azmm.pages.dev/privacy.html`
- Pictures (Cloudinary) and how-to videos (YouTube) are served in real time
  and not kept by us, so they're not "collected" by Apple's definition. Both
  are named in the privacy policy.

## In the app (YouTube API Services Developer Policies III.A, checked 2026-11-04)
- The member must agree to the privacy policy **before** using the app
  (`lib/core/legal/`):
  - **New members** see the welcome screen. Under the choices: "By continuing,
    you agree to the Terms of Use, the Privacy Policy and YouTube's Terms of
    Service", with the three links. Choosing join, code or solo records the
    agreement (`acceptTerms(via: welcome)`), with no extra screen.
  - **Everyone else** (members from before, or the welcome screen not
    shown): `ConsentGate` opens a one-time sheet "Before you start" over the
    screen, with the four links (Privacy Policy, Terms of Use, YouTube Terms
    of Service, Google Privacy Policy) and **Agree and continue**. It can't be
    swiped, tapped or backed away. On the welcome screen it waits.
  - Never behind a feature flag or shown only during store review: that would
    be misleading the reviewers (App Store Review Guideline 2.3.1, Google
    Play's Deceptive Behavior policy), and YouTube's rule is for every user.
- The member must agree again when the policy changes:
  `ConsentStore.current` equals the policy's "Last updated" date, and
  `test/security/store_pages_test.dart` fails if they drift apart.
- The policies are always reachable: Settings → About → Privacy Policy /
  Terms of Use.
- The privacy policy names YouTube API Services and links the Google Privacy
  Policy (since 2026-11-03).
