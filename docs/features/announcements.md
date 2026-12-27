# Feature: announcements

> Keep this page current — it is how a new developer or AI agent learns the feature.
> Spec: [designs/gym_announcements.md](../designs/gym_announcements.md) (W8a; push is W8b/W8c).

## What it does
A gym owner writes a short piece of news ("Closed on Friday") on the owner web
dashboard and sends it to all members, to running subscriptions or to ended ones.
Members read it in the app under Profile → **Gym news**; a dot on that row shows
news they have not opened yet. On Android and iPhone, with the flag `gym_push` on and Firebase set up, a member can also turn on **notifications** there, so news arrives as a push (W8b; decision: [push_notifications.md](../decisions/push_notifications.md)). iOS push is on too (W8c, below).

**iPhone push (W8c).** Sources checked 2026-12-17: `firebase_messaging` 17.2.0 iOS source and the FCM v1 discovery doc (revision 20261211). `Info.plist` has `FirebaseMessagingInstallationIdEnabled` true (else `register()` fails), `FirebaseMessagingAutoInitEnabled` false, `FirebaseAnalyticsCollectionEnabled` false and `UIBackgroundModes` = `remote-notification`; `Runner.entitlements` has `aps-environment` (the distribution profile sets the real value). Flow at opt-in: permission, then `setAutoInitEnabled(true)` (this registers for APNs), wait for the APNs token (polled every 500 ms, 15 s limit; failure = `failed`, nothing saved), then `register()` and save the id with platform `ios`. Turning off also sets auto-init back to false. The server adds an `apns.payload.aps` alert (title, body, sound, `thread-id: gym_news`) because that payload overrides `notification` on iOS. While the app is open the app shows its own local notification (no foreground presentation options, so no double banner). iOS uses `FIREBASE_IOS_API_KEY` and `FIREBASE_IOS_APP_ID`.

## User flows
1. Owner: dashboard → Announcements → write title and text → pick the audience → preview → confirm. At most 5 announcements per gym in a rolling 24 hours.
1a. Owner, before sending: **Send a test to my phone** pushes the same title and text to the owner's own phones only (the ones signed in to the Azm app with notifications on), so they see how members will get it.
2. Member: Profile shows "Gym news" with a dot → open it → the list, newest first → back: the dot is gone.
3. Offline: the last list of this run of the app is shown with a note; with none, the error view with Retry.

## Architecture
- Layers / main files: `lib/features/announcements/`
  - domain: `Announcement`, `AnnouncementsRepository`, `AnnouncementsSeen`, use cases `LoadAnnouncements` and `UnreadAnnouncements`;
  - data: `SupabaseAnnouncementsRepository` (RPC `my_announcements`), `UnconfiguredAnnouncementsRepository`, `PrefsAnnouncementsSeen`;
  - presentation: `AnnouncementsPage` + `AnnouncementsView`, `announcementsControllerProvider`, `unreadAnnouncementsProvider`.
- State: riverpod (`AsyncNotifier`, autoDispose; the list is asked again every time it opens).
- Data sources: Supabase `gym_announcements` and `announcement_recipients` (migration `0044_gym_announcements.sql`); shared preferences key `announcements_seen_<gymId>` (newest `created_at` seen).
- Routes / deep links: `/profile/news` (`AppRoutes.gymNews`, name `gym_news`), child of `profile` behind the account gate, no flag; `azm://profile/news` ([deep_links.md](../deep_links.md)).
- Owner side: [desk.md → Owner web: Announcements](desk.md).

## Live updates
New news (`news` signal, sent to every active member of the gym) refreshes the
open list silently and clears or sets the dot on Profile. Without the socket:
pull down (also on the empty list), the list reads again when the app comes
back to the front, and opening a news push while the list is open reads it
again. See [realtime](../designs/realtime.md).

## Push notifications (W8b)
- **Member**: News screen -> "Get news as notifications" -> Android asks permission -> on. Turn off in the same place. Signing out, deleting the account or losing the session removes the registration.
- **Code**: `lib/core/push/` (`PushService`, `FirebasePushService`, the only Firebase import is `firebase_messaging_adapter.dart`), `LocalNotifications` shows a message that arrives while the app is open (channel `gym_news`), `NewsPushHost` (in `AppShell`) opens the News screen on a tap (payload = type, gym id and announcement id, each checked as a UUID).
- **Server**: `push_token_save` / `push_token_delete`, `announce_claim` / `announce_result` (migration `0045_push_tokens.sql`; the claim picks its rows once since `0071_push_claim_limits.sql`); Edge Function `notify_members` (called by the dashboard after sending, fire and forget; it answers CORS for the owner web's origin `https://azmm-dash.pages.dev` only, since the browser blocks the call otherwise; the `admin_push` workflow drains what was missed, but GitHub runs that schedule only every few hours).
- **Owner web**: the reach line adds "N of all members have notifications on" (`with_push` of `announce_reach`).
- **Setup**: owner steps in [release.md](../release.md) -> "Gym news push (W8b)".
- Lock screen: Android shows "Contents hidden" (no localized public version is possible, see the decision).

## Test send (migration 0051)
- Button next to **Send** on the owner web. It is not an announcement: nothing is stored in `gym_announcements`, no recipients, and it does not use the daily limit (5 per gym in a rolling 24 hours, `gym_announce`).
- Call: `functions.invoke('notify_members', { body: { test: { gym_id, title, body } } })`. The function validates and cleans the text with the same rules as `private.announce_clean`, then asks `public.announce_test_tokens(p_user, p_gym_id)` (service role only; migration `0051_announce_limit_test.sql`): the caller must be an active, non-guest owner of a live gym, at most 10 test sends per person per hour (`announce_test_sends`, rows older than a day are deleted), and the answer is the caller's own `push_tokens` and the gym name. One FCM message per token with the same notification, iOS `apns` block and Android channel as a real announcement; `data.type` is `announcement_test`, which the app's tap handler ignores (a tap just opens the app). Dead tokens are dropped like the real drain does.
- Answers: `{ok:true, devices, sent}` or `{ok:false, error}` with `forbidden` (403), `invalid` (400), `throttled` (+ `retry_at`), `no_devices`, `push_off` (200).
- Privacy: titles, texts and tokens are never logged (counts only). The test body may be up to 4 KB; the other request shapes keep the 1 KB limit.
- Analytics: the owner web has no analytics layer, so no event is sent.

## Analytics events
| Event | When | Properties |
|---|---|---|
| `announcements_viewed` | the news list loaded | `count_bucket`: `0`, `1-5`, `6-20` or `21+` |
| `push_enabled` | the member turned notifications on | none |
| `push_enable_failed` | turning on did not work | `reason`: `denied` or `failed` |
| `push_disabled` | the member turned notifications off | none |

## Feature flags
`gym_push` (default off): shows the notifications offer on the News screen. The list itself has no flag (design A7). Push also needs the four `FIREBASE_*` values in the env file; without them the offer never shows.

## Tests
- Unit: `test/features/announcements/` (entity parsing, use cases, repository, seen store, notifier)
- Widget: `test/features/announcements/presentation/` (loaded, empty, error, offline, Arabic; `screensUiTests`), `test/features/gym/presentation/profile_view_test.dart` (the row and the dot)
- Push: `test/core/push/`, `test/features/announcements/presentation/news_push_*_test.dart`, `supabase/tests/push_tokens*.test.sql`, `supabase/functions/notify_members/*.test.ts`
- Security: `test/security/deep_link_test.dart` (`/profile/news`), `test/security/push_config_test.dart`, `supabase/tests/gym_announcements.test.sql`, `supabase/tests/announce_test_sends_rls.test.sql`
- Integration: `integration_test/flows/announcements_flow.dart` (registered in `app_test.dart`; needs a device)

## Decisions & edge cases
- Design and decisions: [designs/gym_announcements.md](../designs/gym_announcements.md).
- Docs checked 2026-12-15 (design §11): FCM HTTP v1 send, FCM registration best practices, the Flutter client setup, `firebase_core 5.3.0` and `firebase_messaging 17.2.0` on pub.dev. W8b uses them (decision above); W8a uses no Firebase.
- The row shows for any active trainee (the gym card does not need to be linked). A captain has no row.
- The server returns at most 50 items from the last 30 days; an item of the wrong shape is dropped, a reply of the wrong shape is a failure.
- A member of two gyms sees the news of the current workspace's gym only.
- The text is plain `Text`: no HTML, markdown or link detection.

## Demo & post
**Hook (first 2 seconds):** Your gym can now tell you "closed Friday" inside the app.
**Scenario (what the integration test shows, with beat() pauses):**
1. Join a gym and open Profile: "Gym news" with a dot.
2. Open it: the news the gym sent, dated today.
3. Go back: the dot is gone.
**Caption (English):** Gym news in Azm: your gym's owner writes it once, you read it in Profile. No more missed WhatsApp messages. #buildinpublic
**Caption (Egyptian Arabic):** أخبار الجيم في `Azm`: صاحب الجيم يكتبها مرة واحدة وإنت تقراها من `Profile`. مفيش رسالة هتفوتك.
**Hashtags:** #flutter #buildinpublic #gym #supabase
