# Design: W8 — gym announcements to members

Status: **Approved** (2026-12-15, r2) under the owner's standing instruction
to accept the recommended answers. Owner: Mohamed. Parent spec:
`docs/designs/gym_desk.md` §6.15 "FCM (members)", D12, and board 9
"OwnerAnnounce" (`https://claude.ai/artifact/8xCPCumXXyYXidA6qKwLy9`).

- **r2** resolves review round 1, which had three independent reviewers:
  design, codebase details and implementation readiness. The changes:
  - roles and statuses as in 0005;
  - soft-deleted gyms;
  - a real app entry point;
  - server-side push draining (the W7 pattern);
  - token ownership on shared devices;
  - `desk_purge` for retention;
  - the existing Firebase env names;
  - exact text rules, RPC contracts and the dashboard wiring.

## 1. Problem

A gym owner has no way to tell members "Closed Friday" or "New hours". Azm
already knows who belongs to which gym:

- `memberships` (0005);
- the gym card link from a desk customer to a trainee (0039).

Board 9 designs an owner "Announcements" page, but it was never built.

## 2. Goals

- The owner writes an announcement in the owner web dashboard: a title and a
  message.
- The owner picks who gets it (board 9):
  - all members;
  - members whose subscription is running;
  - members whose subscription ended in the last 30 days and wasn't renewed.
- Members read it **in the app** (Profile → "Gym news"), with or without
  notifications. In W8b and W8c they also get a **push notification** if
  they allowed it.
- The owner sees the reach for each audience before sending, and the list of
  past announcements.
- Limits that prevent abuse:
  - owner only;
  - 5 a day (was 2 until 2026-12-18);
  - short texts;
  - plain text, with no link that can be tapped.

## 3. Non-goals

- Sending by captains or desk staff.
- Images, links, scheduling, or editing or deleting after sending.
- Read receipts and per-member messages.
- Web Push to members.
- Showing announcements on the desk.
- Any Firebase product other than Cloud Messaging (owner decision,
  2026-12-09).

## 4. What exists (checked 2026-12-15)

**Database and server**

- `memberships` (0005):
  - `role in ('owner','captain','trainee')`;
  - `status in ('pending','active','ended')`;
  - a member who leaves becomes `ended`.
- `gyms.deleted_at` is a **soft delete**. Every 0039 and 0043 query filters on
  it.
- Helpers to reuse:
  - `private.i_own(gym)` (0020) and `private.is_permanent()` (0005);
  - `private.lock_gym(gym)` (0035:684);
  - `private.desk_zone(gym)` (0036);
  - `private.card_person()` (0039);
  - `private.desk_card_summary(gym, customer, today)` (0039:180);
  - `private.desk_followup(gym, today, customer)` (0042), whose `expired`
    list is exactly "ended in the last 30 days, not renewed";
  - `private.desk_purge()` (0035:1794), the daily pg_cron row purge. 0039
    already re-created a 0035 function the same way.
- `push_subscriptions` and `gym_alerts.pushed_at` (0043). Their claim pattern
  is drained by `desk_api` after each batch (`EdgeRuntime.waitUntil`) and by
  the `admin_push` sweep every 10 minutes. The code is in
  `supabase/functions/desk_api/push.ts` and `handler.ts`.
- `scripts/gcp_token.sh` does the service-account JWT → OAuth flow.
- Account deletion is the Edge Function `supabase/functions/delete-account/`.
  Deleting the auth user cascades to `people`, then to `memberships`.

**App**

- `/profile/card` (`gym_card`, behind `_gymCardGate`), `cardGymProvider`, and
  the Profile view's gym-card row.
- `AppRoutes` deliberately keeps gym ids out of paths.
- `LocalNotifications` (`lib/core/notifications/`). W6b's reminders put no
  name and no gym on the lock screen.
- The use cases `SignOut`, `HandleSessionEnded` and `DeleteAccount` are in
  `lib/features/gym/domain/usecases/end_account.dart`.

**Dashboard**

- Routes are in `dashboard/src/app/router.ts`, and access in `access.ts`
  (`routeAllowed`).
- The nav is in `ui/Shell.tsx`.
- The data layer is `desk-owner/api.ts`, including `isMissingFunction` →
  `not_deployed`.

**Firebase**

- `scripts/check_env.sh` already names the Firebase env keys:
  - `FIREBASE_PROJECT_ID`
  - `FIREBASE_MESSAGING_SENDER_ID`
  - `FIREBASE_ANDROID_API_KEY`
  - `FIREBASE_ANDROID_APP_ID`
  - `FIREBASE_IOS_API_KEY`
  - `FIREBASE_IOS_APP_ID`
- `test/security/secrets_test.dart` scans `env/` (git-ignored files too) for
  `AIza…`.

## 5. Decision summary

| # | Decision |
|---|---|
| A1 | **Three phases.**<ul><li>**W8a**: announcements stored and shown in the app. No push, no Firebase.</li><li>**W8b**: FCM push on Android.</li><li>**W8c**: FCM push on iOS.</li></ul>Each phase has its own PR. W8b needs the owner's Firebase project, and W8c also needs the owner's Apple steps (§10). |
| A2 | **Recipients**: memberships with `role = 'trainee' and status = 'active'` of a gym with `deleted_at is null`. Anonymous (guest) trainees are included; they can read in the app. Owner and captains never receive. **Audiences** (customers linked through `desk_customer_links` with `unlinked_at is null`, customer not anonymized):<ul><li>`all`: every recipient, linked or not.</li><li>`running`: linked, and `private.desk_card_summary(...)->>'status'` is `active`, `frozen` or `not_started`.</li><li>`ended`: linked, and the customer is in `private.desk_followup(gym, today, null)` with `list = 'expired'`.</li></ul>`today` is `(now() at time zone private.desk_zone(gym))::date`. The per-customer summary runs only for **linked** customers, at most the gym's trainees (the cap in A4). |
| A3 | **Limits**:<ul><li>Owner only (`private.i_own` and `private.is_permanent()`).</li><li>**5 per gym in a rolling 24 hours** (migration 0051; was 2 in 0044). `too_many` returns `retry_at` (the fifth newest announcement of the window plus 24 hours), and the UI shows "You can send again at HH:MM".</li><li>The count runs after `private.lock_gym(gym)`.</li><li>At most 5,000 recipients per announcement (`too_many_recipients`). A safety cap; a real gym is far below it.</li></ul> |
| A4 | **Text rules**, one definition shared by SQL and TS, with test vectors in `supabase/tests/fixtures/announce_text_cases.json` used by both pgTAP and Vitest:<ul><li>Remove `U+0000–U+0008`, `U+000B–U+001F`, `U+007F–U+009F`, `U+061C`, `U+200B–U+200F`, `U+202A–U+202E`, `U+2060`, `U+2066–U+2069` and `U+FEFF`. `\t` becomes a space and `\r` is removed.</li><li>Title: no `\n` (it becomes a space).</li><li>Body: keeps `\n`, collapses 3 or more newlines to 2, and trims every line's trailing spaces.</li><li>Trim both texts.</li><li>Lengths in **code points**: title 1–60, body 1–500. The dashboard counts with `[...s].length`.</li><li>`invalid_text` names the field (`title` or `body`).</li></ul> |
| A5 | **Storage** (0044). See §6.1 for the DDL. Recipients are fixed **at send time**. `my_announcements` also checks that the membership is still `active` and that the gym is not deleted. |
| A6 | **Retention**: `private.desk_purge()` is re-created with its 0035 body plus:<ul><li>delete announcements older than 90 days;</li><li>delete announcements of soft-deleted gyms at once;</li><li>delete push tokens not refreshed for 60 days (W8b).</li></ul>No new cron job. |
| A7 | **The app's entry point**: Profile → "Gym news" row, under the gym-card row, for the current gym (`cardGymProvider`). The route is `/profile/news`, named `gym_news`, a child of `profile` behind `_accountGate`. The path carries no gym id (the `AppRoutes` rule). The deep link is `azm://profile/news`. The list shows for every active trainee, whether or not the gym card is linked. **No feature flag** gates the read-only list. |
| A8 | **Unread dot**: SharedPreferences `announcements_seen_<gymId>` holds the newest `created_at` seen. Opening Profile makes one `my_announcements` call. The dot shows when the newest item is newer than the stored value, and opening the list stores the newest one. |
| A9 | **Push sending** (W8b), the W7 pattern:<ul><li>`gym_announce` leaves `push_claimed_at` null.</li><li>Sending runs **server-side**: the dashboard calls `notify_members`, which uses `EdgeRuntime.waitUntil`. The existing `admin_push` 10-minute sweep also drains rows that are still pending.</li><li>`announce_claim()` (service role) takes rows with `push_claimed_at is null and created_at > now() - interval '1 hour'` using `for update skip locked`, and sets `push_claimed_at`.</li><li>`announce_result(id, sent, failed)` records the counts.</li><li>The UI status is: not claimed → "Sending…"; claimed with no result after 15 minutes → "Push failed"; otherwise "Sent to N phones".</li><li>A row is never sent twice, and nothing is sent once it is more than an hour old.</li></ul> |
| A10 | **Tokens** (W8b): `push_tokens(id, person_id → people on delete cascade, platform, token unique, lang, updated_at)`.<ul><li>`push_token_save` deletes any row with the same token owned by someone else, then upserts. This handles a shared phone (the W7 rule).</li><li>At most 5 per person; the oldest is dropped.</li><li>On sign-out (`SignOut`, before `auth.signOut`): `push_token_delete` on the server, plus the device's own unregister even if the server call failed.</li><li>`DeleteAccount` relies on the cascade and unregisters locally.</li><li>`HandleSessionEnded` unregisters locally.</li></ul> |
| A11 | **Firebase client** (W8b):<ul><li>`Firebase.initializeApp(options:)` from the **existing** env keys in `check_env.sh`. No `google-services.json`, no plist, no gradle plugin.</li><li>Missing keys → push is off and the app works.</li><li>`secrets_test` keeps scanning tracked files for `AIza…`, but lets the git-ignored `env/*.json` hold the two Firebase API keys.</li><li>`check_env.sh` triggers on `firebase_messaging`.</li><li>`env/example.json` gets the keys, empty.</li></ul>**W8b starts with a spike**: confirm the registration API of the `firebase_messaging` version picked (the `register()`/`onRegistered` installation-ID flow from the 2026 docs, or `getToken`/`onTokenRefresh`) and record the page and date. The token column stores whatever the HTTP v1 `message.token` accepts. Auto-init is off. |
| A12 | **Notification text** (W8b/W8c):<ul><li>Android: visibility **private**, with a public version "News from your gym" (no gym, no text) so the lock screen shows nothing personal, keeping the W6b rule. Unlocked, it shows "<gym name>: <title>" and the body cut to 180 code points.</li><li>Data: `{type: "announcement", gym_id, id}`. A tap opens `/profile/news`. If `gym_id` is not the current gym and the person is an active trainee there, the app switches gym first; otherwise it opens Profile.</li><li>A new channel `gym_news`.</li><li>The Android 13+ permission is asked through `LocalNotifications` from the news list ("Get news as notifications" button), never at start, gated by the flag `gym_push`.</li></ul> |
| A13 | **Secret** (W8b): the FCM service-account JSON is the Supabase secret `FCM_SERVICE_ACCOUNT`, set by the owner with `supabase secrets set`; CI never handles it. The OAuth2 JWT (scope `https://www.googleapis.com/auth/firebase.messaging`) is signed with WebCrypto, using the claims of `scripts/gcp_token.sh`, and the token is cached in memory for at most 55 minutes. It is never logged and never returned. |
| A14 | **Stack record** (W8b):<ul><li>The CLAUDE.md line "no Firebase" becomes "Firebase Cloud Messaging only (push)".</li><li>`docs/decisions/push_notifications.md`.</li><li>A security test fails on any Firebase package other than `firebase_core` and `firebase_messaging`, or on a committed Firebase config file.</li></ul> |

## 6. Design

### 6.1 Server (W8a): `supabase/migrations/0044_gym_announcements.sql`

**DDL**

```sql
create table public.gym_announcements (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  author_id uuid references public.people (id) on delete set null,
  title text not null check (char_length(title) between 1 and 60),
  body text not null check (char_length(body) between 1 and 500),
  audience text not null check (audience in ('all', 'running', 'ended')),
  recipients int not null check (recipients between 0 and 5000),
  created_at timestamptz not null default now(),
  push_claimed_at timestamptz,          -- W8b
  push_sent int check (push_sent >= 0), -- W8b, null = no result yet
  push_failed int check (push_failed >= 0)
);
create index gym_announcements_gym_idx on public.gym_announcements (gym_id, created_at desc, id desc);
create index gym_announcements_created_idx on public.gym_announcements (created_at);
create table public.announcement_recipients (
  announcement_id uuid not null references public.gym_announcements (id) on delete cascade,
  membership_id uuid not null references public.memberships (id) on delete cascade,
  primary key (announcement_id, membership_id)
);
create index announcement_recipients_membership_idx on public.announcement_recipients (membership_id);
```

- RLS is enabled on both tables, with no policies.
- `revoke all` from `anon` and `authenticated`.
- The push columns are added now, so that W8b changes no table.

**Functions**

The definer functions follow 0039:
- `search_path = ''`;
- authorization problems raise `42501`;
- other failures return `{ok:false, error}`.

| Function | Caller | Reply |
|---|---|---|
| `private.announce_clean(text, is_title bool) returns text` | internal | A4 |
| `private.announce_members(gym, audience) returns setof uuid` | internal | membership ids (A2) |
| `gym_announce(p_gym_id, p_title, p_body, p_audience)` | owner, permanent | `{ok:true, id, recipients, created_at}` · `{ok:false, error:'invalid_text', field}` · `{ok:false, error:'invalid_audience'}` · `{ok:false, error:'no_recipients'}` · `{ok:false, error:'too_many', retry_at}` · `{ok:false, error:'too_many_recipients'}`. A missing or deleted gym, or not the owner → 42501. |
| `announce_reach(p_gym_id)` | owner | `{all, running, ended, linked}`. Each is the count A2 would use. `linked` = linked recipients. |
| `gym_announcements_list(p_gym_id, p_before_at timestamptz default null, p_before_id uuid default null)` | owner | `{items:[{id, title, body, audience, recipients, created_at, push:{state:'none'\|'sending'\|'sent'\|'failed', sent, failed}}], more:bool}`. 20 per page, ordered by `(created_at, id)` descending. `push.state` is `none` in W8a (nothing is ever claimed). |
| `my_announcements(p_gym_id)` | any signed-in person | `{items:[{id, title, body, created_at}]}`. The last 30 days, at most 50, newest first. Only where the caller's membership (via `private.card_person()`) is a recipient, still `trainee`/`active`, and the gym is not deleted. Otherwise `{items:[]}` and never an error. |

- `grant execute` on the public functions goes to `authenticated` only.
- `private.desk_purge()` is re-created as described in A6.

**pgTAP**: `supabase/tests/gym_announcements.test.sql`

- **Personas**: `anon`, a guest trainee, a permanent trainee, a pending
  trainee, an ended trainee, a captain, the owner, an anonymous owner
  session, and another gym's owner. Each persona is tested on every RPC, and
  direct table access is denied.
- **Audiences**: linked running, frozen and not-started customers; a linked
  customer that expired 10 days ago and 40 days ago; renewed; unlinked;
  anonymized; deleted gym.
- **Limits**: the 2-in-24h limit with `retry_at`; the text vectors from the
  shared JSON; hostile text (HTML, `javascript:`, RTL override, 10k
  characters, NULLs); `invalid_audience`; `no_recipients`.
- **Recipients over time**: a member who joins later sees nothing; a member
  who becomes `ended` sees nothing.
- **Retention**: `desk_purge` deletes rows older than 90 days and rows of a
  deleted gym, and keeps the rest.

### 6.2 Dashboard (W8a)

**Wiring**

| File | Change |
|---|---|
| `app/router.ts` | A route `{name:'announcements', gymId}`, path `/g/:gymId/announcements`. Add it to `parse`, `pathOf` and the tests. |
| `app/access.ts` | `case 'announcements': return gym.role === 'owner'` (so a captain gets not found). |
| `ui/Shell.tsx` | A nav item "Announcements" after Alerts (the last item), owner only. |
| `app/App.tsx` | A `case` rendering `AnnouncementsPage`. |
| `desk-owner/api.ts` | `announce`, `announceReach` and `announcementsList` on the existing repository, parsed defensively (bad shape → `bad_reply`), with `not_deployed` through `isMissingFunction`. |
| `desk-owner/announceText.ts` | A4 cleaning and code-point counting, tested against the shared JSON vectors. |
| `desk-owner/AnnouncementsPage.tsx` + `AnnouncementsView.tsx` | The page (state) and the view (data and callbacks). |

**The page** (board 9)

- Title and message fields, with counters in code points.
- The audience radiogroup, with counts from `announce_reach`.
- A preview card: the gym's initial, the gym name, the title, and the body
  up to its first `\n`, cut to 80 code points with `…`.
- The reach line: "Members see it in the Azm app (N members)". In W8b it
  adds "N have notifications on".
- "Send" asks for confirmation first: "Send to {count} members? You can't
  undo it." `{count}` is the reach of the chosen audience.
- After sending, the list is fetched again and the form clears.

**The list**

- Shows the date, the audience, the recipients and the push state, newest
  first, with a "More" button.

**States**

- Loading.
- Empty: "No announcements yet".
- Error with retry.
- Offline: send is disabled.
- `too_many`: "You can send again at HH:MM", in the gym's zone.
- `not_deployed`.

**Text and accessibility**

- All text is rendered as text nodes. Names and texts go inside `<bdi>`.
- Logical CSS properties.
- 48 px targets on a phone.
- Labels on the fields and the radiogroup.

**i18n**

- Keys `ann.*` in EN and AR.

**Tests**

- **Vitest**: the api parsers, the text vectors, the preview cut, and the
  router and access.
- **Playwright + axe**, with a mocked RPC as in the other owner specs:
  - the owner sends;
  - `too_many`;
  - a captain gets not found;
  - Arabic, dark mode, phone width.

### 6.3 App (W8a)

**Layered feature `lib/features/announcements/`**

- **Domain**:
  - entity `Announcement(id, title, body, createdAt)`;
  - repository interface;
  - use cases `LoadAnnouncements` and `UnreadAnnouncements`.
- **Data**:
  - `SupabaseAnnouncementsRepository`, which calls `my_announcements` through
    `Backend` with `guard` and returns `Result`;
  - an unconfigured fallback, like gym_card;
  - `PrefsAnnouncementsSeen`, the A8 store.
- **Presentation**:
  - `AnnouncementsPage` and `AnnouncementsView`;
  - a Riverpod notifier.
- Wired in `core/di/dependencies.dart`.

**Route and entry**

- Route `/profile/news`, named `gym_news`, in `AppRoutes` and `app_router.dart`
  (A7).
- `docs/deep_links.md`, and a case in `test/security/deep_link_test.dart`.
- Profile gets the row "Gym news" with an unread dot. The row is hidden when
  the person has no active trainee membership in the current gym.

**The list**

- Each item shows the title, the body as plain `Text` (no links detected),
  and a relative date.
- States: loading, empty ("No news from your gym yet"), error with retry,
  offline (the global banner, plus the last list kept in memory for the
  session).
- `AppScaffold` and `AppCard`; icons from `AdaptiveIcons`, adding a
  megaphone icon there; strings in both ARB files.

**Analytics**

- `announcements_viewed {count_bucket: 0 | 1-5 | 6-20 | 21+}`. No text and no
  ids.

**Tests**

- Unit tests: repository, use cases, notifier, the seen store.
- Widget tests with `screensUiTests`.
- An integration test written as a demo: a seeded announcement, the dot,
  opening the list, the dot gone.

### 6.4 Push on Android (W8b, outline; its build spec comes with that PR)

1. The A11 spike.
2. `firebase_core` and `firebase_messaging`, Android only. The iOS code path
   stays off until W8c.
3. `core/push/push_service.dart`.
4. `0045_push_tokens.sql` (A10), with pgTAP, including the shared-device
   switch.
5. `push_token_*` calls in the end-account use cases.
6. Edge Function `notify_members` (`verify_jwt = true` in
   `supabase/config.toml`). Its parts:
   - the `drainPush` worker pool of `desk_api/push.ts`
     (`PARALLEL`, timeouts, `redirect: 'manual'`, count-only logs);
   - `_shared/read_json_body.ts`;
   - `announce_claim` and `announce_result`;
   - `admin_push`, which also drains announcements.
7. Token cleanup on the send result:
   - `UNREGISTERED` (404): delete the token;
   - `INVALID_ARGUMENT` (400): delete the token, but only when our payload is
     known to be valid. An unchanged payload has already succeeded for
     another token in the same run.
8. Deno tests:
   - JWT signing with a test key;
   - claim once;
   - cleanup;
   - a non-owner is refused;
   - the secret appears in no log and no reply.
9. Privacy:
   - `website/privacy.html` (EN + AR);
   - `store/play_app_content.json`;
   - the App Privacy notes;
   - `docs/decisions/push_notifications.md`;
   - the CLAUDE.md stack line.
10. Merging is safe before the owner's Firebase steps: push simply stays off.

### 6.5 Push on iOS (W8c, built 2026-12-17)

**Owner steps first** (`docs/release.md`):

- enable Push Notifications on the App ID;
- regenerate the profiles;
- create an APNs auth key and upload it to Firebase.

**Merge only after these steps.** Signing fails without them.

**Then**:

- the `aps-environment` entitlement;
- Background Modes "Background fetch" and "Remote notifications";
- auto-init off;
- the APNs token is ready before the first FCM registration call;
- the iOS adapter turned on.

**Built as**: `aps-environment` entitlement and Info.plist keys (installation id on, auto-init off, `remote-notification` background mode only, no "fetch"); `PushMessagingAdapter.prepare()` turns auto-init on and polls `getAPNSToken()` (500 ms, 15 s) before `register()`, `stop()` turns it off; DI picks the iOS or Android `PushConfig` by platform; the server adds `apns.payload.aps.alert` (it overrides `notification` on iOS); no foreground presentation options (the app's local notification shows foreground news).

The integration test checks the permission flow only.

## 7. Security & privacy

| Data | Personal? | Where | Control |
|---|---|---|---|
| Announcement text | written by the owner; may name people | DB, members' phones, notifications | Owner only, A3/A4 limits, plain text, private on the lock screen, 90-day retention, purged when the gym is deleted |
| Recipient rows | yes (gym membership) | DB | Definer RPCs only, RLS with no policies, cascade |
| Push tokens (W8b) | yes (device id) | DB, FCM | Unique token, own rows, deleted on sign-out, account deletion, `UNREGISTERED` and after 60 stale days. Privacy policy and store answers updated. |
| `FCM_SERVICE_ACCOUNT` | **secret** | Supabase secret only | Never in git, CI, logs or replies |
| Firebase options | public by design | app binary, git-ignored env files | API keys restricted to the package and bundle id |

- No announcement text in analytics, Sentry or logs.
- Hostile input is tested in pgTAP, Vitest and the widget tests.

## 8. Tests

Per phase in §6.

`test/security/` additions:

- **W8a**: the `azm://profile/news` deep link.
- **W8b**: the Firebase package allow-list, no Firebase config file
  committed, and the `AIza` rule in env files.

## 9. Docs to update

**W8a**

- `docs/features/announcements.md` (new, linked from `docs/README.md`), with
  the analytics event and the dates the official docs were checked.
- `docs/features/desk.md`: the owner page.
- `docs/deep_links.md`.
- `docs/security.md`.
- `docs/design.md`: board 9 is built.
- `docs/designs/gym_desk.md` §6.15: a link here.

**W8b**

- `docs/release.md` and `docs/security.md`: the Firebase setup and the secret.
- The privacy policy and the store answers.
- The decision record.

## 10. Phases

| Phase | Content | Owner steps |
|---|---|---|
| W8a | 0044, pgTAP, the dashboard page, the app list, docs | none |
| W8b | Firebase on Android, 0045, `notify_members`, privacy, the decision record | After merge: create the Firebase project and its Android app, add the six `FIREBASE_*` values to `ENV_*_JSON`, run `supabase secrets set FCM_SERVICE_ACCOUNT`, restrict the API keys, and turn on `gym_push` |
| W8c | iOS push | **Before merge**: the App ID's push capability, the profiles, the APNs key |

## 11. Official docs

**Checked 2026-12-15** (the pages show no update date):

- FCM HTTP v1 send:
  - `POST https://fcm.googleapis.com/v1/projects/{id}/messages:send`;
  - the token comes from a service account with the scope
    `firebase.messaging`.
- FCM "Best practices for registration management":
  - `UNREGISTERED`/404 → delete the token;
  - `INVALID_ARGUMENT`/400 → delete only when the payload is valid;
  - a registration is stale after about a month; Android expires it after 270
    days.
- The Flutter client setup:
  - Android 7+;
  - installation-ID registration;
  - the auto-init flags;
  - the iOS APNs key and background modes.
- pub.dev: `firebase_core 5.3.0` and `firebase_messaging 17.2.0` on
  2026-12-15.

**Still to check in W8b**:

- the FCM quotas (the throttling page moved);
- the FlutterFire options-only init;
- the exact API of `firebase_messaging`.

## 12. Edge cases

- A member of two gyms sees each gym's news separately.
- A member who leaves (`ended`) no longer sees old news.
- A soft-deleted gym: its news is hidden at once and purged by the next
  `desk_purge`.
- Two owner tabs send at once: `lock_gym` serialises them, so the limit
  holds.
- The owner switches language: the text is sent exactly as written.
- `notify_members` and the sweep race: `skip locked` and the claim column
  mean only one sends.
- A guest trainee who upgrades their account keeps the same membership, so
  their news stays.

## 13. Owner questions (answered with the recommendation, 2026-12-15)

- Q1. **Limit.** Recommended: 2 a day (board 9), as a rolling 24 hours. **Owner decision 2026-12-18: 5 a day**, plus a test send to the owner's own phone (see "Test send" in [features/announcements.md](../features/announcements.md)).
- Q2. **"Ended" audience.** Recommended: ended 1–30 days ago and not renewed
  (the Follow-up definition).
- Q3. **Unlinked members.** Recommended: they are in "All" only.
- Q4. **Captains.** Recommended: they don't receive.
- Q5. **Phasing.** Recommended: W8a now, W8b after it, W8c after the Apple
  steps.
- Q6. **Lock screen.** Recommended: Android public version "News from your
  gym", with no text.
