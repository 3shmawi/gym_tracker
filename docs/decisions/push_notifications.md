# Decision: gym news as push notifications (W8b)

Status: **accepted** (2026-12-15, design: [../designs/gym_announcements.md](../designs/gym_announcements.md)).

## Question
Can the app tell a member "your gym sent news" when the app is closed, without
adding Firebase Analytics, config files with keys, or a second backend?

## Decision
- **Firebase Cloud Messaging only**, on **Android and iPhone** (iOS added 2026-12-17, W8c). Two packages:
  `firebase_core ^5.3.0` and `firebase_messaging ^17.2.0` (pub.dev, checked
  2026-12-15). `test/security/push_config_test.dart` allows no other Firebase
  package. iOS has the `aps-environment` entitlement and an APNs key in Firebase, but still no `GoogleService-Info.plist` (options are built at run time).
- **No `google-services.json`, no Gradle plugin.** The four public values
  (`FIREBASE_PROJECT_ID`, `FIREBASE_MESSAGING_SENDER_ID`,
  `FIREBASE_ANDROID_API_KEY`, `FIREBASE_ANDROID_APP_ID`) come from
  `env/<name>.json` and build `FirebaseOptions` at run time. With any of them
  empty the service is "unavailable" and the screen shows no push offer. The
  Android API key is restricted in Google Cloud (docs/security.md); the
  secret scanner allows its pattern only in git-ignored `env/*.json`.
- **Off until the member turns it on**, from Profile -> Gym news (flag `gym_push`).
  Auto-init and Firebase Analytics collection are off in the manifest.
- **Registration ID = Firebase Installation ID.** Spike result (docs checked
  2026-12-15: `firebase_messaging` 17.2.0 `lib/src/messaging.dart` doc comments,
  CHANGELOG 17.0.0, FCM "Best practices for registration management"):
  `register()` / `onRegistered` return the installation ID, which is the
  `message.token` of HTTP v1 sends. It needs the manifest value
  `firebase_messaging_installation_id_enabled=true`, which turns `getToken` and
  `deleteToken` off. minSdk of the plugin is 24; the app uses 26.
- **Server**: table `push_tokens` (migration `0045`), RLS on and no policy,
  token RPCs for `authenticated`, claim/result RPCs for `service_role` only.
  The `notify_members` Edge Function (service-account OAuth2 JWT with WebCrypto,
  FCM HTTP v1) sends each announcement once; `desk_api/admin_push` (the
  10-minute workflow) also drains announcements that were missed.
- **Content**: "gym name: title" and the first 180 code points of the message, as a
  notification message (the system shows it while the app is closed or in the
  background); data `{type, gym_id, id}`; channel `gym_news`; private on the
  lock screen. Nothing else leaves the server except through FCM.
- **`coach_joined`** (online coaching C1d, migration 0057): title `Coach <coach space name>`, body a fixed
  sentence ("accepted you as a client. Tap to open."), data `{type: coach_joined, id, gym_id}`; same channel and
  privacy. It carries no phone, e-mail or person name. Tap: refresh the memberships, switch to the space, open home.
- **`checkin_due`** (online coaching C2a, migration 0058): title `Coach <coach space name>`, body "Time for your weekly check-in"
  (Arabic "الكوتش <name>" / "وقت المتابعة الأسبوعية"), data `{type: checkin_due, gym_id, id: membership id}`; same channel and
  privacy. Once per week per client at 10:00 local on the due day (claimed in the database, a failed send is not retried), sent by
  `notify_members` and the `admin_push` sweep. The app handles it since C2c: `PushNewsTap.tryParse` accepts the type (both ids must be UUIDs); a tap switches to that coach space and opens `/coach/checkin/<membership id>`, or Profile when the person is no longer an active client of it. No answers are ever in the push.
- **`coach_message`** (online coaching C3a, migration 0060): FCM to the **client**: title `Coach <coach space name>` (Arabic "الكوتش <name>"), body "New message from your coach" (Arabic "رسالة جديدة من الكوتش"), data `{type: coach_message, gym_id}`; never the message text; same channel and privacy as `checkin_due`. At most one per thread per 5 minutes (claimed in the database, a failed send is not retried), sent by `notify_members` and the `admin_push` sweep. The app (C3c) opens the messages on a tap: it is the only kind accepted **without an `id`** (any `id` it carries is ignored; the `gym_id` must still be a UUID), and it opens the active trainee membership of that coach space, or Profile when there is none. The **coach** gets a Web Push alert of kind `coach_message` ("New message from a client", Arabic "رسالة جديدة من عميل", no name, D14), one per client per 5 minutes; a tap opens `/g/<id>/members`.

## Limits and deviations
- Android has no localized "public version" text in FCM or in
  `flutter_local_notifications` 23.0.4, so a private notification shows
  Android's own "Contents hidden" on a locked screen.
- Dead tokens: HTTP 404 with `UNREGISTERED` deletes the token; 400
  `INVALID_ARGUMENT` only when another token of the same run worked (so a wrong
  project never wipes the table). At most 5 tokens per person; a token unused for
  60 days is purged; a claim is valid for one hour.
- No background message handler: the system shows the notification itself when
  the app is not in front; the app shows it (channel `gym_news`) when it is. A
  tap opens the News screen, after switching to that gym when the person is an
  active trainee there.

## Secrets
Only `FCM_SERVICE_ACCOUNT` (a Supabase function secret, set by the owner
locally; never in the repo, CI logs or the app). See docs/security.md and
docs/release.md.
