# Feature: member requests (renew by transfer, freeze from the app)

> Keep this page current. It is how a new developer or AI agent learns the feature.
> Spec: [designs/member_requests.md](../designs/member_requests.md) (D1). This change is **D1a**
> (server, desk and owner web). The member side in the Flutter app is **D1b** and is not built yet.

## What it does
A member of a gym that uses Azm Desk asks, from the app, to **renew** a subscription (they pay the
gym by InstaPay, bank transfer or a mobile wallet outside the app, then send the payer and the
reference) or to **freeze** the running one. Nothing happens until a person accepts: the owner on
the web, or desk staff with the `requests` permission. Accepting a renewal makes the desk sell the
subscription (payment source `app`); accepting a freeze makes it freeze from today.

## User flows
1. Owner: dashboard -> Desk -> "Pay by transfer": InstaPay, wallet number, a note, and the two
   switches that turn renewal and freeze requests on.
2. Member (D1b): sees the pay details, pays, sends payer and reference. Pending requests can be cancelled.
3. Desk: the Today screen shows a tile with the open count; the Requests page lists them. Accept,
   Decline and Checking need internet and an owner row with the `requests` permission (or the owner PIN).
4. Owner web: Requests (after Alerts, with a count badge). Same answers, plus Close for an accepted
   request that the desk has not applied or could not apply.
5. A push and an alert (`member_request`) tell the owner about a new request and about one that waits too long.

## Architecture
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

## Analytics events
| Event | When | Properties |
|---|---|---|
| `member_request_created` | the member sent a request (D1b) | `kind`: `renew` or `freeze` |
| `member_request_cancelled` | the member cancelled one (D1b) | `kind` |
| `member_requests_viewed` | the member opened their requests (D1b) | none |

No amounts, names, payers or references in any event. D1a (desk and web) adds none.

## Feature flags
None in D1a. The two switches in "Pay by transfer" are per gym and default off, so no member can
send a request until the owner turns them on.

## Tests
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
  own phone number, never from what the member typed. Only `https://ipn.eg/` links are clickable (D1b).
- Decline, checking and close texts: 1 to 200 characters, plain text; the member sees decline and
  checking texts, not the close note.

## Demo & post
- **Hook**: "A member renews at midnight and the gym sees it the moment it opens."
- **Scenario**: owner sets InstaPay in Pay by transfer; the member sends a renewal (D1b); the desk shows
  the tile; staff accept; the subscription appears.
- **Captions**: EN "Renew without the queue. Pay by InstaPay, the gym confirms in the app." /
  AR (Egyptian) "جدّد من غير طابور. ادفع بإنستا باي والجيم بيأكد من التطبيق."
- **Hashtags**: #Azm #GymApp #Egypt #InstaPay
- The video comes with D1b (the member flow); D1a alone has no demo.
