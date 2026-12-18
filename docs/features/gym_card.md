# Gym card (Azm app, W6b)

Server side (migration 0039, the desk and the owner web) is W6a, in
[desk.md](desk.md). Design: [`../designs/gym_desk.md`](../designs/gym_desk.md)
§6.14. Behind the `gym_card` flag.

## What it does
A trainee whose gym uses Azm Desk links their Azm account to their membership
record with a one-time code from the front desk. After that the app shows
their gym card (a Code 128 barcode of the card number and a QR, name, package,
end date, days left, sessions left, status), lets them check in by scanning
the gym's QR, and reminds them on the phone when the subscription is about to
end.

## User flows
1. **Profile -> "Link my gym card"** (`/profile/card/link`). Type the 6
   character code the desk gave, or scan it. Success opens the card.
   If the code was for another gym of the member, the workspace switches to it.
2. **Profile -> "My gym card"** (`/profile/card`). The card on white, with
   the screen at full brightness while it shows; the brightness goes back
   when the member leaves the page, opens the check-in scanner or leaves the
   app. Offline: the phone's copy, with "You're offline. This is your saved card as of ...".
3. **Check in** (`/profile/card/checkin`): scan the QR at the door
   (`azm-checkin:<16 characters>`). Results: "You're in", "Your subscription
   ended" (the front desk decides what happens next), "Already checked in", wrong
   code (never sent), not a member, card not linked, too many tries, no
   internet, error. Every dead end offers the next step (scan again, show
   the card, link the card).
4. **Unlink** (card page, asks first): the server link, the phone's copy and
   the reminders all go.

States: loading, empty (not linked, with "Link my gym card"), error with
retry, offline. **No email**: the card functions need an account with an
email (the server refuses anonymous accounts); those members see "Secure your
account first" with a button to Profile instead of a dead end.

Routes (docs/deep_links.md): `/profile/card`, `/profile/card/link`,
`/profile/card/checkin`. No query values are read. The check-in QR is not a
link, so nothing was added to the app's link handling.

## Live updates
A renewal or link at the desk shows on the card without leaving the screen:
the server sends a `card` signal ([design](../designs/realtime.md), "Server
(0052)"), and the open card reads itself again 1 s after the last signal. The
refresh is silent: the card stays on screen, only a newer answer from the
server replaces it (the phone's copy or a failure changes nothing). Without the
socket: pull down on the card (also on the empty state), the card reads again
when the app comes back to the front, and when the renew, freeze, requests,
link or check-in screen closes over it. Details: `lib/features/gym/presentation/live_updates.dart`.

## Reminders (local, on the phone)
At 10:00 local time, only for an active or not-yet-started subscription and
only for moments in the future: "ends in 3 days", "ends tomorrow", and
"2 sessions left" (or 1, at the next 10:00, when the status is active). The
plan is a pure function (`ReminderPlan.of(card, now)`, ids 71001-71003).
Every fresh load from the server cancels the three ids and schedules again;
the phone's old copy never moves them. Unlink, sign-out, session end and
account deletion cancel them all. The text holds no name and no gym. The
notification permission is asked once, the first time there is a reminder to
schedule; if the member says no, nothing else happens. Inexact alarms, so no
exact-alarm permission.

## Architecture (layered)
- `domain/`: `LinkCode`, `CheckinCode` (strict parsers, masked `toString`),
  `GymCard` (cleans name and package, validates the barcode), `CheckinResult`,
  `ReminderPlan`, repository, cache and reminders interfaces, use cases
  (`LinkGymCard`, `LoadGymCard`, `UnlinkGymCard`, `RequestCheckin`).
- `data/`: `SupabaseGymCardRepository` (RPCs `link_gym_card`,
  `unlink_gym_card`, `my_gym_card`, `checkin_request`, all through `guard`),
  `PrefsGymCardCache`, `NotificationGymCardReminders`,
  `UnconfiguredGymCardRepository`.
- `presentation/`: Riverpod controllers (`card`, `link`, `checkin`), pages
  (thin) and views (data and callbacks only), `CardScanner` (the shared
  `ScannerView` with its own words).
- Shared: `GymCardFailure` in `app_failure.dart`, `AdaptiveIcons` additions,
  `AppColors.scanSurface` / `scanInk` (a barcode must be black on white in
  dark mode too), `LocalNotifications.scheduleReminder`,
  `core/screen_brightness/`.

## Decisions & edge cases
- Design and server: [designs/gym_desk.md](../designs/gym_desk.md) §6.14.
- The routes carry no gym id: the card is for the active workspace's gym when
  the member is a trainee there, else the first gym where they are.
- Offline: the last card is kept on the phone (see docs/security.md). It is
  used only for network, timeout and server failures; "not linked" from the
  server deletes it.
- A name or package with control or bidi characters is cleaned; a barcode
  with control characters, empty or over 64 characters is refused (the card
  is not drawn rather than drawn wrong). A barcode with non-ASCII characters
  shows only the QR.
- Arabic names keep their own direction inside the card.
- Not done: Apple/Google Wallet passes, NFC.

- **Linking twice (0053).** Linking the card that is already linked to your
  own membership answers ok and uses the code up (a second phone on the same
  account, or a retry after a lost answer). A card linked to another account
  answers `card_taken` ("ask the front desk to unlink it and give you a new
  code"); a different card while you already have one answers
  `you_have_card`. Old apps still get a message for both.

- **A new phone on the same account.** The Profile row reads the phone's copy
  first; with no copy (a second phone, a fresh install) it asks the server
  once and saves the copy, so a linked card shows "My gym card" there too.
  Offline with no copy it still offers to link.

## Rollout
Off by default. The owner turns the `gym_card` flag on in PostHog for the
pilot gym's members first, then for everyone. With the flag off the Profile
row is hidden and the three routes open home.

## Analytics events
No name, card number, gym or code is ever an event property.
| Event | Properties |
|---|---|
| `gym_card_linked` | `via`: `typed` or `scan` |
| `gym_card_unlinked` | none |
| `gym_card_viewed` | `offline`: bool |
| `gym_checkin_requested` | `result`: `inside`, `ended`, `already_in`, `wrong_code`, `not_member`, `not_linked`, `too_many`, `offline`, `error` (only when a request was sent) |

## Packages (checked 2026-12-14, pub.dev)
`barcode_widget` 2.0.4 (draws Code 128 and QR on the phone, no network, no
permission); `screen_brightness` 2.1.12 (app-level brightness, no permission,
restored by the page).

## Feature flags
`gym_card` (`Flags.gymCard`, kept on the phone by the flag cache).

## Tests
- Unit: `test/features/gym_card/domain/` (codes, card, reminder plan, use
  cases), `data/` (RPC mapping and hostile replies, cache, reminders).
- Widget: `presentation/` (card, link and check-in views with
  `screensUiTests`, controllers, page flows with fake server, camera and
  brightness), Profile row, scanner words.
- Security: `test/security/deep_link_test.dart` (the three routes: flag off,
  signed out, look-alikes, query values ignored).
- Live updates: `test/features/gym/data/supabase_signal_source_test.dart`,
  `test/features/gym/presentation/live_updates_test.dart`,
  `.../pull_to_refresh_test.dart`.
- Integration: `integration_test/flows/gym_card_flow.dart` (needs a device;
  run by the integration job; ends with a pull-to-refresh after a renewal).

## Demo & post
**Hook:** Your gym card lives in your phone now.
**Scenario:** Profile -> "Link my gym card" -> type the code from the desk ->
the card shows with its barcode -> Check in -> scan the door's QR -> "You're in"
-> the desk renews it, pull down and the new card shows.
**Caption (English):** Link your gym card once with the code from the front
desk. Show the barcode at the door, or scan the gym's QR to check in. It
works offline, and it reminds you before your subscription ends.
**Caption (Egyptian Arabic):** اربط كارت الجيم مرة واحدة بالكود اللي بياخده
منك الاستقبال. وريّ الباركود عند الباب أو اسكان الـ QR بتاع الجيم وسجّل حضورك.
شغّال حتى من غير نت، وبيفكّرك قبل ما اشتراكك يخلص.
**Hashtags:** #flutter #buildinpublic #gym #fitness #supabase
