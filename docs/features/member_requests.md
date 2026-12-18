# Feature: member requests (renew by transfer, freeze from the app)

> Keep this page current. It is how a new developer or AI agent learns the feature.
> Spec: [designs/member_requests.md](../designs/member_requests.md) (D1). **D1a** is the server, desk
> and owner web; **D1b** is the member side in the Flutter app (below).

## What it does
A member of a gym that uses Azm Desk asks, from the app, to **renew** a subscription (they pay the
gym by InstaPay, bank transfer or a mobile wallet outside the app, then send the payer and the
reference) or to **freeze** the running one. Nothing happens until a person accepts: the owner on
the web, or desk staff with the `requests` permission. Accepting a renewal makes the desk sell the
subscription (payment source `app`); accepting a freeze makes it freeze from today.

## User flows
1. Owner: dashboard -> Desk -> "Pay by transfer": InstaPay, wallet number, a note, and the two
   switches that turn renewal and freeze requests on.
2. Member (D1b, app): Profile -> Gym card has "Renew by transfer" and "Ask to freeze" (only when the
   `gym_requests` flag is on and the gym turned the switch on) and "My requests". Renew: pick a package
   (price in EGP) -> pay details with copy buttons (an InstaPay link opens in the browser only when it
   is exactly `https://ipn.eg/...`) -> tick "I paid" -> payer (1 to 60) and reference (0 to 40, letters,
   digits and `-`) -> Send. Freeze: an optional reason (up to 200); it starts on the day the gym applies
   it. My requests (`/profile/card/requests`, route `gym_card_requests`) lists the last 20 with a state
   chip, the gym's decline reason or checking note, "waiting for the gym's desk" once accepted, a failure
   text for a request the desk could not apply, and Cancel while pending or checking. A push for a
   request opens that page for that gym (the same gym switch as gym news).
3. Desk: the Today screen shows a tile with the open count; the Requests page lists them. Accept,
   Decline and Checking need internet and an owner row with the `requests` permission (or the owner PIN).
4. Owner web: Requests (after Alerts, with a count badge). Same answers, plus Close for an accepted
   request that the desk has not applied or could not apply.
5. A push and an alert (`member_request`) tell the owner about a new request and about one that waits too long.

## Architecture
- **App (D1b)**: `lib/features/gym_requests/` (data -> domain -> presentation), wired in
  `core/di/dependencies.dart`; the data source calls the RPCs `my_gym_pay_options`, `member_request_create`,
  `member_request_cancel`, `my_member_requests` through `Backend` with `guard` (create and cancel never
  retry). Every server error word maps to a `MemberRequestFailure` and a localized message
  (`reqErr*` in the ARB files). The card page asks for the pay options and shows the buttons.
  `RenewController`, `FreezeController`, `MyRequestsController` (Notifiers). The renew and freeze
  screens are full pages pushed from the card; My requests is a route.
- **Server** (`supabase/migrations/0048_member_requests.sql`): tables `gym_pay_options` and
  `member_requests` (RLS on, no policies, all grants revoked); owner RPCs `gym_pay_options_get/set`,
  `member_requests_list`, `member_requests_open_count`, `member_request_decide`, `member_request_close`;
  `desk_pull` carries the rows, `desk_apply_tx` step R8 (`DK002`) checks what a request needs;
  `private.member_request_check()` expires old requests and raises the "still waiting" alert;
  `private.desk_purge()` nulls payer and reference 90 days after closing and deletes rows after a year.
- **Edge Functions**: `desk_api` routes `request_decide` and `request_failed`; `notify_members` drains
  the member-request pushes; texts in `_shared/push_text.ts` (EN and AR).
- **Desk** (`dashboard/src/desksync/requests.ts`, `src/desk/Requests*.tsx`, SQLite migration `0010`):
  the pulled table is server-owned; the desk keeps its own `handled_at`, `outcome` and `apply_fail`
  that a pull never overwrites. `recordAcceptedRequests` (an `afterPull` hook) applies accepted
  rows in one transaction and reports a failure to the server, retrying until it arrives.
- **Owner web** (`dashboard/src/desk-owner/RequestsPage.tsx`, `RequestsView.tsx`, `PayOptionsCard.tsx`).
- Routes: `/g/:gymId/requests` (owner only, route name `requests`).

## Live updates
An answer to a request (`requests` signal) refreshes My requests while it is
open, silently (the list stays, the new one replaces it; a cancel in progress
keeps its mark). Without the socket: pull down (also on the empty list), and
the list reads again when the app comes back to the front. Opening the "your
request was answered" push while My requests is already open reads it again
too. See [realtime](../designs/realtime.md).

## Analytics events
| Event | When | Properties |
|---|---|---|
| `member_request_created` | the member sent a request | `kind`: `renew` or `freeze` |
| `member_request_cancelled` | the member cancelled one | `kind` |
| `member_requests_viewed` | the member opened their requests | none |

No amounts, names, payers or references in any event. D1a (desk and web) adds none.

## Feature flags
`gym_requests` (app, default off: no buttons, the route opens the gym card, the server is not asked). The two switches in "Pay by transfer" are per gym and default off, so no member can
send a request until the owner turns them on.

## Tests
- App: `test/features/gym_requests/` (entities and hostile input, use cases, the Supabase repository with
  its error words, controllers, renew / freeze / My requests widget tests ending in `screensUiTests`, and
  the whole journey through the real router in `gym_requests_flows_test.dart`); `test/core/push/`
  (the `member_request` tap); `test/security/deep_link_test.dart` (the route),
  `test/security/gym_requests_test.dart` (payer and reference never reach a log, analytics or
  monitoring; links open in one place); demo `integration_test/flows/gym_requests_flow.dart`.
- pgTAP: `supabase/tests/member_requests.test.sql`, `member_requests_rls.test.sql`,
  `gym_pay_options.test.sql`, `gym_pay_options_rls.test.sql`.
- Deno: `supabase/functions/_shared/desk/rules.test.ts`, `desk_api/*.test.ts`, `notify_members/*.test.ts`.
- Desk: `dashboard/test/desksync/requests.test.ts`, `desk-requests.test.tsx`, `desk-today.test.tsx`;
  Playwright `e2e/desk-requests.spec.ts`.
- Owner web: `dashboard/test/requests-ui.test.tsx`, `router.test.ts`, `ui.test.tsx`,
  `desk-owner-alert-text.test.ts`; Playwright `e2e/owner-requests.spec.ts` (en and ar, axe).

## Decisions & edge cases
- Design and decisions: [designs/member_requests.md](../designs/member_requests.md).
- A lost race (two people answer) is not an error: the server answers `already_decided` and the page
  shows what is true now.
- The same reference used before in the gym shows "Reference already used on <date>" (a warning only).
- A price that went up since the member asked is sold at the list price with the difference as a
  discount approved by the owner row; other mismatches (package gone, member renewed meanwhile,
  freeze limit, member removed) become `failed`, are reported to the server and wait for a manual Close.
- The payer and the reference are shown as text only. A `tel:` or `wa.me` link is built from the desk's
  own phone number, never from what the member typed. Only `https://ipn.eg/` links are clickable in the app: the exact host, https, no user info, visible ASCII only (`ipn.eg.evil.com`, `http://ipn.eg` and `https://evil.com/ipn.eg` never open).
- Privacy: the payer and reference are financial info (website privacy page, Play data safety "Other financial info"); the app never logs them or sends them to analytics or Sentry.
- A freeze is not hidden when the card looks inactive: the server answers `not_active` and the app says so.
- Decline, checking and close texts: 1 to 200 characters, plain text; the member sees decline and
  checking texts, not the close note.

## Demo & post
- **Hook**: "A member renews at midnight and the gym sees it the moment it opens."
- **Scenario**: the member opens the gym card, taps Renew by transfer, picks 3 months, copies the InstaPay
  address, ticks "I paid", types the payer and the reference, sends, and sees the request in My requests
  (`integration_test/flows/gym_requests_flow.dart`); then the desk shows the tile, staff accept, the
  subscription appears. Add the `demo` label to the PR to record it.
- **Captions**: EN "Renew without the queue. Pay by InstaPay, the gym confirms in the app." /
  AR (Egyptian) "جدّد من غير طابور. ادفع بإنستا باي والجيم بيأكد من التطبيق."
- **Hashtags**: #Azm #GymApp #Egypt #InstaPay
- The member flow video is the integration demo above.
