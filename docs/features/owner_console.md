# Feature: owner console

A private web app where the owner of Azm manages every gym and coach.
Spec: [designs/owner_console.md](../designs/owner_console.md) (approved 2026-12-27).
It is built in small PRs (spec §14).

> **Status: PR 7 built (adding a gym or a coach, owner invites, acceptance of the terms). The pilot terms
> (`website/gym-terms.html`, version 2026-12-28, migration 0079) are published, so gyms and coaches can be added.** The database, the Edge Function
> `owner_api` and the web app `console/` exist. The [recovery drill](#recovery-drill) is not done yet. Nobody can sign in until the owner has done
> the [setup](#setup-the-owner-once) below.

## What is built

**PR 1, migration `0072_owner_console.sql`.** All of it is in the `private` schema,
with RLS on, no policy and no grant to any API role, `service_role` included.

| Object | What it does |
|---|---|
| `owner_admins` | The admin list. Not linked to `auth.users`. Holds the change block of a recovery |
| `owner_passkeys` | Public keys only. `activated_at` stays empty until a recovery has two new passkeys |
| `owner_sessions` | SHA-256 of the token. `full` (from a passkey) or `enrol` (from a one-time code) |
| `owner_challenges` | One use each. A confirmation is tied to one action and a hash of its parameters |
| `owner_enrol_codes` | SHA-256 of the one-time codes |
| `owner_auth_failures` | Failures without a session: one row per address hash, kind and hour, at most 2,000 rows an hour. Further addresses share one row of zeros, which throttles nobody |
| `owner_audit` | The audit log. Rows are added, never changed or deleted |
| `owner_session_check(token_hash, kind, change)` | The check every owner function starts with: `ok`, `no_session`, `second_passkey` or `blocked` |
| `owner_audit_verify()` | The first broken row (empty = the chain is whole), the last number and the last hash |
| `purge_owner_auth()` | Daily at 04:37 UTC: challenges after 1 day; failures after 2 days; sessions and codes after 30 days. Never the audit log |

- **Limits:** a full session ends after 15 idle minutes or 8 hours, an enrolment after 30 minutes.
- **The audit chain:** a trigger sets the number, the time and both hashes, whatever the insert says. A lock makes writers wait
  for each other. Rows cut from the end leave a whole chain, so the daily email carries the last number and hash, and since 0075
  `owner_audit_verify()` also looks for the row that each daily email of the last 90 days named.

**PR 2, migration `0073_owner_console_sign_in.sql` and Edge Function `owner_api`.**
The function checks the origin, the shape of a request and the passkey signature ([SimpleWebAuthn](https://simplewebauthn.dev) 14.2.1).
The database decides everything else, in one transaction with its audit row. It has 17 `public.owner_console_*` functions,
for `service_role` only, and a new table `private.owner_outbox` for the emails.

- It answers one origin, `https://azm-owner.pages.dev` (RP ID `azm-owner.pages.dev`), and never reads `Authorization`.
- The session token is 32 random bytes in the header `x-owner-session`. The page keeps it in memory only.
- While `OWNER_API_ENABLED` is not `true`, every route answers 404.
- Passkeys need user verification (face, fingerprint or PIN).
- `owner-mail.yml` calls `admin_mail` every hour (the daily audit email and retries). While `OWNER_API_ENABLED` is `true`, the run
  fails when alerts can't go out: a missing secret or URL, a 404, mail values not set, an unsent email or any other error. If the
  daily email can't be made, the waiting alerts are still sent and the run fails.
- A session closes at its 20th refused action. Refusals are written to the audit log (up to 60 an hour per passkey, 0075).
- On the routes that check a signature, the session is looked up first. A made-up token costs no signature check.

**PR 3, the web app `console/`** (Vite + Preact, its own Cloudflare Pages project `azm-owner`). Runtime packages: `preact`
and `@simplewebauthn/browser` 14.2.0, nothing else. Arabic first, with English, light and dark. It imports nothing from
`dashboard/` or `supabase/`; its colours and fonts are copies, and a test compares the colours.

| Screen | What it does |
|---|---|
| Sign in | One button for the passkey; "First setup or recovery" below it |
| Recovery (also first setup) | The one-time code. Says first what a recovery closes and blocks |
| Setup | Names and saves two passkeys, one after the other; then "sign in with one of them" |
| Security | Passkeys (add, revoke), open sessions, sign out everywhere, the last 20 actions with a way to the full log, alert and block banners |
| Gyms and coaches | Where sign-in lands. Every place, by name; search and filters in the page (PR 5, below) |
| A gym or coach | Subscription, Azm Desk, people, recent activity, private notes (PR 5, below) |
| Audit log | The whole log, newest first, 50 at a time; all or only refused and failed; whether the chain is whole, with the last number and hash |
| Session ended | After `no_session`, 15 idle minutes or 8 hours; also "setup time ran out" after 30 minutes |
| Other states | Loading, error with retry, offline, switched off (404), no passkey support, wrong address (asks nothing) |

- The session token is in a variable of the page and nowhere else. A reload, leaving the page or a restore from the
  back-forward cache signs out. Only language and theme are stored (`azm.console.prefs.v1`).
- The page checks the clock itself, also when a hidden tab is shown again, and warns 2 minutes before the end.
- Adding a passkey takes two taps (confirm, then save): browsers want a fresh tap for each passkey prompt.
- The URL never changes. No router, analytics, Sentry, service worker or manifest.
- The build needs `VITE_SUPABASE_URL` and fails on anything but `https://<20 characters>.supabase.co`.
  `npm run dev` also works on localhost, but passkeys and the server accept only the real address.

**PR 4, migration `0074_owner_console_audit.sql` and the audit log screen.** `public.owner_console_audit(token_hash,
before, problems, ip)`, for `service_role` only, with the same session check as Security.

- A page is 50 rows, newest first, older than `before`. `problems` keeps only `refused` and `failed`.
- A row is `id`, `at`, `action`, `result`, `gym`, `reason`, `passkey` (its label) and `about` (a label the action was about).
  Never the address hash, the before or after data, or an admin, passkey or gym id.
- The newest page also carries `chain`: `broken_at` (null while whole), `last_id` and `last_hash`, shown as in the daily email.
  `broken_at` also covers rows cut from the end since the last daily email (0075). Whoever can change the whole database can
  hide that too, so the copy in the mailbox is the last proof.
- Reading writes no audit row and works during a change block.
- Signed-in screens share one frame with the navigation: a side bar, or a bottom bar up to 700px. The URL still never changes.
- On a narrow screen each row of the table is shown as a card.

**PR 5, migration `0076_owner_console_gyms.sql`: the list, a page for each gym or coach, and private notes.** Read-only
except the notes. Payments, adding a place, changing its state, state filters, usage numbers and the dependence level come
in later PRs.

The page folds activities of one kind on one day into one line with a count, and shows six lines until "Show all"
(`core/activity.ts`). Its cards sit in two stacks, so that a long card leaves no gap beside it.

| Object | What it does |
|---|---|
| `private.owner_notes` | One note per gym, 1 to 4,000 characters, with a `version`. RLS on, no policy, no grant to any API role. Deleted with its gym |
| `owner_console_gyms(token_hash, ip)` | Not deleted gyms and coaches by name, at most 500 (`more` when cut), and `alerts_failing` (same rule as Security) |
| `owner_console_gym(token_hash, gym, ip)` | One of them, or `gym_not_found` |
| `owner_console_save_note(token_hash, gym, body, version, ip)` | Saves the note and one audit row `note_saved` (gym id and name, never the text) in one transaction |

- **A row** holds exactly `id`, `name`, `kind`, `demo`, `owner`, `owner_pending`, `license`, `trial_until`, `cloud_until`, `members`
  (active members), `created_at`, `last_activity`. `owner` is the name on the oldest active owner membership, else on a pending
  one. `last_activity` is the newest of a staff action, a finished workout (a future date counts as now) and a record the Desk
  sent. The Desk's `last_seen_at` is not activity.
- **A page** adds `owner_email` (the active owner's account, else the invited address), `staff` (active captains), `desk`
  (`app_version`, `latest_version` = the highest release not blocked, `last_seen_at`, `paired_at`), the newest 20 `activity`
  entries and the `note`.
- **Activity** is a date and a coarse word (members, staff, plans, exercises, invites, settings, desk, coaching, other).
  Body entries are left out. A new kind in `gym_activity` needs a line in `private.owner_activity_word`: a pgTAP test fails until then.
- **Never sent:** member names, phones, message text, body data, workout content, device names, customer data, amounts.
- **The note:** trimmed; empty deletes it; no control characters but tab and newline; a version other than the current one
  saves nothing (`note_changed`); at most 60 saves an hour; blocked during a recovery. A save for an unknown gym is a refusal
  in the audit log.

**The screens.** Search ignores case, Arabic diacritics, tatweel and the spellings أإآ/ا, ى/ي, ة/ه. One filter at a time: all, gyms,
coaches, renews within 30 days (the trial's end for a trial, else Cloud's; passed dates too) or quiet for 14 days (by last
activity, else the day it was added). Demos are hidden until the "Demo" chip is on. The open gym, the search, the filter and the
scroll are kept in the page's memory only, never in the URL or storage. A gym's page warns when the Desk's version differs from
the latest one, or it has not synced for 48 hours. Unsaved note text asks before "back", a tab change or sign-out; when the
session ends it is dropped with everything else. On a narrow screen each row is a card.

**PR 7, migrations `0077_gym_owner_invites.sql` and `0078_owner_console_add_gym.sql`: add a gym or a coach, resend an invite, and the terms.** No payments,
plans, states or enforcement.

| Object | What it does |
|---|---|
| `private.gym_terms` | The published terms versions; the newest is the one in force. 0079 inserts the pilot terms, `2026-12-28`: the "Last updated" date of `website/gym-terms.html`. While it is empty nothing can be added. **A changed text needs a new date and a new row in a new migration** |
| `private.gym_terms_acceptances` | Gym, person, version and time of each acceptance. Rows are never changed or deleted. Both tables: RLS on, no policy, no grant |
| `owner_console_add_place(...)` | Gym or coach space, a trial license (7, 14 or 30 days, the same `cloud_until`) and a pending owner invite for 7 days, in one transaction with its audit row |
| `owner_console_resend_invite(...)` | Another 7 days, to the same or a corrected email |
| `answer_owner_invite(membership, terms)` | The invitee accepts with the version they ticked. `terms_changed` when it is no longer the newest |
| `my_captain_invites()` | Now also lists a gym owner's invite (`kind` `owner`) and has a last column `terms` |

- Both actions need a passkey confirmation bound to what was typed (the server hashes the fields), and are blocked during a recovery.
- **Refusals** (each is in the audit log): `terms_not_ready`, `invalid_place`, `already_coach`, `place_exists` (same kind, name and
  email), `throttled` (20 places added in 24 hours), `gym_not_found`, `no_invite`.
- A gym invite can't be accepted through `answer_captain_invite` (`terms_required`), nor a coach invite once terms are published.
  A gym that already has an active owner takes no other one by invite. Declining works as before.
- No email is sent: the console shows the text, in Arabic or English, and the owner sends it. It names
  `https://azmm-dash.pages.dev`; the built page may contain that address as text only (`check_dist.mjs`), the CSP is unchanged.
- The audit rows hold no email.

**Screens.** Gyms has "Add gym or coach" (also when empty). The form has type, name, owner's email, trial length (14 chosen; a gym
with Azm Desk needs 14) and a preview; without published terms it says so and can't be sent. After adding: the message with Copy,
and "Open the page". A gym's page shows whether the invite waits or has expired, until when, and "Resend invite" (the email can
be corrected). Typed text is kept after a refusal, and leaving with it asks first. The design's plan choice and "No trial" wait
for PR 8 and 8c.

### Security review (2026-12-28)

An independent reviewer read the live sign-in code (PR 1 to 3) and attacked a local copy of the database. **No way in was found**, and nothing
of critical, high or medium severity. Not covered: the live site, the Supabase and Cloudflare settings, real devices.
Migration `0075_owner_console_limits.sql` closes the three smaller points:

| Found | Now |
|---|---|
| A flood of sign-in challenges made each call scan the whole table, which could slow the database | An index finds the old ones, and parallel calls don't wait for each other |
| A stolen passkey could fill the audit log and the mailbox by signing in again and again, because the cap of 20 refusals was per session | From 60 refusals of one passkey in an hour, its sessions close at the first refusal and only the closing is written. At most 10 sign-in emails an hour. Every sign-in stays in the log, and nobody is locked out |
| Rows cut from the end of the log showed only when the owner compared emails | The console and the daily email compare them |

### Routes

All are `POST` with JSON, under `/functions/v1/owner_api/`. "Session" means the header `x-owner-session`.

| Route | Body | Session | Answer besides `ok` |
|---|---|---|---|
| `sign_in_options` | `{}` | no | `options` for `navigator.credentials.get` |
| `sign_in` | `{response}` | no | `token` |
| `redeem` | `{code}` | no | `token`, `recovery` |
| `register_options` | `{}` | enrolment | `options` for `navigator.credentials.create` |
| `add_passkey_options` | `{confirm}` | full | `options` |
| `register` | `{label, response}` | enrolment or full | `done` |
| `confirm_options` | `{action, params}` | full | `options`. Actions: `add_passkey` `{}`, `revoke_passkey` `{passkey_id}`, `sign_out_everywhere` `{}`, `add_place` and `resend_invite` (their body without `confirm`) |
| `revoke_passkey` | `{passkey_id, confirm}` | full | |
| `sign_out_everywhere` | `{confirm}` | full | |
| `sign_out` | `{}` | any | |
| `security` | `{}` | full | `passkeys`, `sessions`, `log`, `blocked`, `blocked_until`, `alerts_failing` |
| `audit` | `{before, problems}`: a positive whole number or `null`, and a boolean | full | `rows`, `more`, `chain` (`null` after the newest page) |
| `gyms` | `{}` | full | `gyms`, `more`, `alerts_failing` |
| `gym` | `{gym_id}` (UUID) | full | the row, `owner_email`, `staff`, `desk`, `activity`, `note` |
| `save_note` | `{gym_id, body, version}`: `version` as read, 0 for none. This route takes 32 KB | full | `note` (`null` when deleted) |
| `add_place` | `{kind, name, email, trial_days, confirm}` | full | `gym_id`, `expires_at`, `terms` |
| `resend_invite` | `{gym_id, email, confirm}`: `email` `null` keeps it | full | `expires_at` |
| `admin_mail` | ignored | `x-desk-admin` | `sent`, `failed`, `mail` (`ready` or `not_configured`) |

Errors are `{ok:false, error}`: `invalid` 400; `no_session`, `refused` 401; `forbidden_origin`, `not_confirmed`, `blocked`,
`second_passkey` 403; `not_found`, `passkey_not_found`, `gym_not_found` 404; 405; `same_passkey`, `too_many`, `last_two`,
`note_changed`, `terms_not_ready`, `already_coach`, `place_exists`, `no_invite` 409; `invalid_note`, `invalid_place` 400; 415; `throttled` 429; `error` 500.

## Setup (the owner, once)

First the server, if not done yet:

1. In [Brevo](https://app.brevo.com), verify a sender address and make an API key.
2. `gh secret set OWNER_MAIL_KEY` (the Brevo key) and `gh secret set OWNER_MAIL_FROM` (the verified sender address).
3. `DESK_ADMIN_TOKEN` is already used by other workflows; `owner-mail.yml` needs it too.

Then the page, in this order (Cloudflare Pages settings as in its
[build configuration](https://developers.cloudflare.com/pages/configuration/build-configuration/) and
[watch paths](https://developers.cloudflare.com/pages/configuration/build-watch-paths/) docs; the menu names could not be
re-checked from the session that wrote this, on 2026-12-27):

1. Cloudflare → Workers & Pages → `azm-owner` → Settings → Variables: `VITE_SUPABASE_URL` for Production, the same public value
   as the dashboard's. No other variable and no secret.
2. Build settings: root directory `console`, build command `npm run build`, output directory `dist`. Node comes from
   `console/.node-version`.
3. Build watch paths: include `console/*`. Preview deployments: **None** (a preview would be under our passkeys' host).
4. Then enable production deployments and deploy.
5. GitHub: `gh variable set OWNER_API_ENABLED --body true`, then run **Supabase deploy**.
6. In the Supabase SQL editor: `select private.owner_new_code('you@example.com');` with your own email. It works once, for
   15 minutes.
7. Open `https://azm-owner.pages.dev` → **First setup or recovery** → paste the code → save two passkeys (the second on a USB
   key or a device with another account) → sign in.

- **After a recovery**, delete the old passkeys from your devices. The date in the passkey's name (`Azm owner 2026-12-27`) tells
  the old ones from the new ones.
- **End a change block** left by an unfinished recovery: `select private.owner_lift_block();`
- **Change the admin email**, in the SQL editor: `update private.owner_admins set email = 'new@example.com';` (lower case).

## Tests

**The page** (`cd console`): `npm test` (Vitest: the API client, code and name checks, the session clock, both languages and
every log action of the migrations, the shape of an audit page, the colours, the headers) and `npm run e2e` (Playwright, desktop and phone). The e2e tests
serve the built site at its real address from `dist/` with its real headers, so CSP and passkeys behave as in production, run
`owner_api`'s real `handler.ts` against an in-memory copy of the database functions (`e2e/fixtures/fakeDb.ts`, keep it in step
with migrations 0073, 0074, 0076 and 0078), and use Chromium's virtual passkeys. Any other request, CSP violation or page error fails them; axe runs
on every screen in Arabic and English, light and dark. `e2e/audit.spec.ts` covers the audit log: paging, the filter, a broken chain,
failures, hostile text and the session ending on that tab. `e2e/gyms.spec.ts` covers the list, the search, each filter, a gym's and a coach's page, the note and leaving with unsaved text.
`e2e/add.spec.ts` covers adding both kinds, the terms gate, each refusal, a cancelled passkey, a double tap, resending, a corrected
email, hostile names and an ended session. `npm run shots` writes a picture of every screen to `console/shots/`.
`PW_CHROMIUM=/path` uses an installed Chromium. `node scripts/check_dist.mjs` checks the built files.
`test/security/console_test.dart` keeps the console apart from every other build.

**The server:** `supabase/functions/owner_api/*.test.ts` (`deno test --frozen --no-prompt`): a software passkey with real signatures runs the real
library against a fake database. `supabase/tests/owner_console_sign_in.test.sql`: who may call the functions, setup, codes, sign-in,
confirmations, recovery, the 20 refusals, the lock order (the admin row first), the audit log, no secret stored as it is, and the
emails. `test/security/supabase_backend_test.dart`: the
static guards of the function.

`supabase/tests/owner_console_audit.test.sql`: who may read the log, the sessions that read nothing, the exact keys of a row,
pages of 50 without gap or repeat, the filter, a whole and a broken chain, and that reading adds no row.

`supabase/tests/owner_console_gyms.test.sql`: who may call the functions or read the notes, the exact keys of every answer, the
counts, owners, last activity, activity words, both sides of every note limit, the audit row without the text, and the cascade.

`supabase/tests/owner_console_limits.test.sql`: the limits of 0075, each on both sides.

`supabase/tests/owner_console_add_gym.test.sql`: who may call and read what, both kinds, every refusal and limit, the
confirmation's hash, resending, accepting and declining through both functions, and the append-only acceptances.

`supabase/tests/owner_console.test.sql`: seven roles against every owner table and function, the chain (changed, removed and forged
rows), each side of every session limit, the change block, the cap of 2,000 failures an hour and the clean-up (failures after 2 days). The lists of tables and functions come from the
database, so a new `owner_` table is tested by default (update the expected count).

## Recovery drill

Do it once on the live console before building past PR 4 (spec §14), and again after any change to sign-in or recovery.
Have two devices for the new passkeys, and note the open sessions first (keep one signed in on a second device).

1. In the Supabase SQL editor: `select private.owner_new_code('you@example.com');` with the admin email.
2. Open the console → **First setup or recovery** → paste the code.
3. Save two new passkeys.
4. Sign in with one of them.
5. Check each:
   - the old passkeys are refused at sign-in;
   - every old session is closed (the second device can't load anything);
   - changes are blocked for 24 hours (Security shows the banner; add and revoke are off);
   - the alert emails arrived (code made, recovery started, passkeys replaced, sign-in);
   - the audit log shows the drill and says the chain is verified.
6. Delete the old passkeys from the devices.

| Date | Devices used | Result | Notes |
|---|---|---|---|
| Not done yet | | | |

## To undo PR 7

Take the `add_place` and `resend_invite` routes out of `owner_api` and hide the two buttons; the by-hand steps still work. A new
migration can drop the two `owner_console_*` functions. Keep `answer_owner_invite`, the terms tables and the acceptances: pending
invites and the record of who accepted need them.

## To undo PR 5

Take "Gyms and coaches" out of the navigation (sign-in lands on Security again) and the `gyms`, `gym` and `save_note` routes out
of `owner_api`. A new migration drops the three `owner_console_*` functions, their helpers and the index; keep
`private.owner_notes` unless the notes are no longer wanted.

## To undo PR 4

Hide the navigation item for the audit log and the "Full log" button. A new migration drops
`public.owner_console_audit`; take the `audit` route out of `owner_api`. 0075 can stay: it changes only limits.

## To undo PR 3

Publish an empty page to `azm-owner` (an `index.html` with nothing in it). **Never delete or rename the Pages project**: every
passkey is tied to its address, and someone else could take the name. Turning `OWNER_API_ENABLED` off also stops the page.

## To undo PR 2

Set the variable `OWNER_API_ENABLED` to `false` and run **Supabase deploy**: every route answers 404. To remove it: delete the
function and `owner-mail.yml`, and add a migration that drops the `owner_console_*` functions, the helpers and `owner_outbox`.

## To undo PR 1

A new migration that drops the seven tables and the functions above, and puts back `schedule_maintenance()` from 0064. Then unschedule
the job: `select cron.unschedule('purge-owner-auth');`. Nothing else uses them.

## Analytics

None, by design (spec §17).

## Demo & post

None. This is a private tool, not a feature for users.
