# Owner console

- **Status: Approved** by the owner on 2026-12-27. The open decisions in §16 block only the PRs named there or in §14.
- **Date:** 2026-12-26
- **Built so far:** PR 1 (tables, audit log), PR 2 (passkey sign-in server, alert emails), PR 3 (`console/`: sign-in,
  setup, recovery and Security screens; it goes live when the owner enables the Pages deployments), PR 4 (the audit
  log screen, and the security review with its fixes; the recovery drill is not done yet) and PR 5 (the list of gyms and
  coaches, a page for each, private notes):
  [features/owner_console.md](../features/owner_console.md)
- **Design:** https://claude.ai/artifact/PteMELZ27RbRzyxWVSW82R (25 screens, each in
  Arabic and English, light and dark, desktop and phone; every name and number in it is a sample)
- **Review:** `.claude/settings.json` turns on the EGM plugin, but its `/egm:` commands
  were not loaded in the session that wrote this. An independent reviewer that saw only
  this file and the code was used instead, twice (§18).

A private web app where the owner of Azm manages every gym and coach. One user.
Gym owners keep the existing dashboard.

## 1. Recommendations in short

1. **Our own passkey check** in a new Edge Function, `owner_api`. Supabase Auth passkeys
   are not used, and no Supabase Auth account can open the console (§4).
2. **Its own free Cloudflare Pages address**, `azm-owner.pages.dev`, decided by the owner on 2026-12-27. Never
   rename or delete the project (§5). No domain means no email from us, so gyms are
   warned in the dashboard and on WhatsApp (§12).
3. **Delete after 90 days at the earliest**, never automatically (§10). The owner confirmed 90 on 2026-12-27.
4. **Nothing changes for a gym that already joined** until it has had written notice and the
   owner has switched that gym on (§9.4).
5. **Two plans** (the owner, 2026-12-27; they replace the pricing in D9): a **subscription** with everything, and **Desk offline**, paid
   once, which never locks but has no Cloud after its first month (§7.1).
6. **Lawyer before enforcement.** Terms, privacy text, and Egypt's data protection law (§10.6).

## 2. Scope

**In:** sign-in, list and page for each gym and coach, adding them, payments recorded by hand,
subscription states, deletion after non-renewal, usage counts, a home page of things to act on.

**Later:** online payments, signing in as a gym, more than one admin, marketing tools.

**Never in the console:** message text, body photos, measurements, health data, a member's
name or workouts. The server has no route that returns them, so this does not depend on the screen.

## 3. What exists today

Checked in the code at `a9b84a0`.

| Piece | Fact that matters here |
|---|---|
| `gyms` (0005) | `kind` is fixed for life; `is_demo`; `deleted_at`. No insert grant. |
| Creating a gym | **No function exists.** The gym row and its first owner are made by hand (`docs/release.md`, `docs/features/dashboard.md` → "Owner bootstrap"). |
| `admin_create_coach_space(email, name)` (0054) | Service role only. Invite lasts 7 days. **It sends no email.** The coach signs in to the dashboard and sees the invite. |
| Pending owner invites | Only for `kind = 'coach'`: `memberships_owner_invite_guard`, `memberships_invite_shape`, `my_captain_invites` and `answer_captain_invite` all need widening for gyms. |
| `gym_licenses` (0035) | No row means allowed. **`trial_until` is read by nothing.** The Desk counts its own 14 days from pairing. |
| Cloud end | `desk_api` answers `402 cloud_expired` to push and uploads. Pull and status still work. An empty `cloud_until` means Cloud without an end. The web dashboard and the app enforce nothing. |
| Desk trial | Any license except `perpetual` goes read-only 14 days after pairing, offline too (`deskState.ts`), **whatever dates the server holds**. A paying subscription or a 30-day trial would lock on day 14. Only `none`, `trial` and `perpetual` exist. |
| Offline Desk, `perpetual` | No limit. Signed offline tokens were left for after the pilot (gym_desk §6.10). |
| `gym_desks` | `last_seen_at`, and `app_version` as of the last update check (0041), so the version can be a little old. |
| `gym_activity` (0031) | Owner and captain actions only, 365 days, no demo gyms. |
| `content_reports` (0060, 0061) | Holds a copy of the reported message. The summary function returns numbers only. |
| `guide_usage` | Per user per day, kept 7 days, not per gym. |
| "Export everything" | **Does not exist.** gym_desk §6.10 promises it. Today there are only separate CSV files. |
| 12-month retention | Only in design docs. No website or app text promises it (§10.5). |
| Domain | Only `azmm.pages.dev` and `azmm-dash.pages.dev`. No custom domain in the repo. |

## 4. Sign-in

### 4.1 Docs read

This session's network blocks `supabase.com` and `developers.cloudflare.com`, so the official
**sources** of those docs were read on GitHub on 2026-12-26. Re-read the live pages before PR 1.

| Source | Version read |
|---|---|
| `supabase/supabase` docs (auth, platform, functions, storage) | `9824607`, 2026-12-25 |
| `supabase/auth` server code | `513f514`, 2026-12-22 (v2.200.0, 2026-12-16) |
| `cloudflare/cloudflare-docs` (Access, Pages, Email Service) | `f49b5fc`, 2026-12-25 |
| `@supabase/auth-js` | we use 2.120.0; latest 2.121.0 (2026-12-21) |
| `@simplewebauthn/server` / `browser` | 14.2.1 (2026-12-15) / 14.2.0 |

### 4.2 Options compared

| | Supabase Auth passkeys | Cloudflare Access | Own check with SimpleWebAuthn |
|---|---|---|---|
| Maturity | Docs: "experimental. The API may change without notice." | Stable | Stable library; the glue is ours to write and test |
| Face or fingerprint enforced | **No.** The server asks for it as `preferred` | Depends on the MFA policy | **Yes**, required by default |
| Email code can lead in | **Yes.** Without a second factor, any signed-in session, even an email-code one, can add a passkey | Depends on the login method | **No.** There is no email route |
| Domain | One RP ID for the whole project; the console would take the one that members may need later | Not tied to ours | Only the console's own host |
| Fresh check for one action | Not tied to the action | No | Yes, bound to the exact action |
| Protects the data | Yes, through the session | **No.** It guards the page, not the Supabase API | Yes |
| Session limits | Project-wide, and Pro only | Yes | Ours, exact |

The two weak points of the first column were read in the server code:
`passkey_webauthn.go` sets `VerificationPreferred`, and `requirePasskeyManagementAAL` asks for a
second factor only when the user already has one.

**Choice: own check.** Cloudflare Access can be added in front as an extra lock. It is optional,
because it would be a second thing to lose access to.

**The cost of this choice:** we own security code. So it stays small, uses the library for all
cryptography, has a security review before release, and ships before any screen that shows data.

### 4.3 How it works

```
Browser (azm-owner.pages.dev)
   │  passkey assertion, then a session token kept in memory
   ▼
Edge Function owner_api   (verify_jwt = false, like desk_api)
   │  checks origin, passkey signature, request shape
   ▼
Database functions        (service_role only; each checks the session again)
   │
   ▼
Tables in schema private  (no grants to anyone, service_role included)
```

- **Tables** (all in `private`): `owner_admins`, `owner_passkeys`, `owner_challenges`,
  `owner_sessions`, `owner_audit`, `owner_enrol_codes`.
- **Admin list:** one row at first. It is not linked to `auth.users`, so a gym owner's or
  member's token means nothing here. The session token travels in its own header, `x-owner-session`;
  `owner_api` ignores `Authorization`.
- **Sign-in:** challenge from the server, used once, valid 2 minutes. Checked: origin, RP ID,
  user presence and **user verification**, known and active passkey, signature counter.
- **Session:** 256-bit random token. The database keeps only its SHA-256. It lives in page memory,
  never in `localStorage` or a cookie, so a reload asks for the passkey again.
  Ends after **15 minutes idle** or **8 hours** in all.
- **Every action:** the database function takes the token hash, finds an open session of an active
  admin opened with an active passkey, and writes the audit row in the same transaction.
  If the audit row fails, the action fails. A refusal is returned as a result, not raised, so its audit row is kept.
- **Passkey again** for: adding a gym, payment, renewal, freeze, close, reopen, enforcement on a gym,
  the deletion switch, approving a deletion, adding or revoking a passkey, sign out everywhere.
  The server stores the action name and a hash of its exact parameters with the challenge.
  A confirmation for gym A cannot be used for gym B or for another date.
- **Sign out everywhere** closes every session row. It works at once, because no JWT is involved.
- **Rate limits:** per address (stored as an HMAC) and per challenge. A global limit only alerts
  and never locks, so a stranger cannot lock the owner out.

**What this does not cover.** The database cannot check a passkey signature itself, so it trusts
`owner_api` for that. Someone who steals the service-role key, or the Supabase login, already
controls all data. The database's own session check protects against our mistakes, not against that.

### 4.4 Two passkeys, and losing them

- The console shows data only after **two passkeys** are registered. Revoking below two is refused.
- An iPhone and a Mac on one Apple account share **one** synced passkey. The setup screen says so.
  The second should be a USB key or a device with another account. A third, kept in a drawer, is advised.
- **First setup and recovery are the same mechanism:** a one-time code made only in the Supabase SQL editor. No code is kept in
  advance, and email plays no part. The code is 128 bits, stored hashed, valid 15 minutes and used once. Wrong attempts
  are limited per address only: a total limit would let a stranger use up every code, and 128 bits can't be guessed in 15 minutes.
- Redeeming it opens a session that can **only register passkeys**, tied to the browser that redeemed it, for 30 minutes.
- **Old passkeys are replaced only when two new ones are verified**, in one transaction that also closes all old sessions. If setup
  stops half way, the old passkeys still work and a new code is needed.
- **In recovery, redeeming the code** at once sends an alert, cancels every approved deletion, turns the deletion switch off, closes
  open sessions and **blocks every change from every session**, because a thief may hold an old passkey. The block lasts until 24
  hours after the swap. Until then an ordinary session can only read. It can't close the enrolment session or lift the block.
- **An abandoned recovery** keeps the block. It ends by finishing a new one, or with one command in the SQL editor.
- So the Supabase login is the root of trust. **Before PR 2**, the owner turns on MFA there with two
  authenticators and stores the recovery codes on paper.

### 4.5 Audit log

`owner_audit`: time, admin, passkey, action, gym id, gym name at the time, before, after, reason,
address hash, result. Refused actions inside a session are recorded too. Failures without a session go to a separate table,
`owner_auth_failures`, capped per hour and cleared after 2 days, so a stranger can't fill a log that nobody can empty. A session
closes after 20 refusals, for the same reason.

- No update, delete or truncate for any role; triggers refuse them as well.
- Each row holds the hash of the row before it. Appending takes a lock, so two rows can't share a parent. A daily check verifies
  the chain.
- No foreign key to `gyms`, so it survives a deletion.
- **Honest limit:** someone with full database rights can remove triggers and rebuild the chain.
  The daily alert email therefore carries the latest hash, which leaves a copy outside the database.
- Reasons are free text. The screen asks not to write members' names in them.
- The audit log screen filters all, or refused and failed. The design's Subscriptions and Deletion filters come with their
  actions (PR 8, PR 14).

### 4.6 Alerts

An email (§12 says how, without a domain) on every new sign-in, new or revoked passkey, recovery, sign out everywhere, and any change to
the deletion switch. One more email a day carries the latest audit hash (§4.5). Alerts go through an outbox table with retries. A failed alert does not block the
sign-in, but the home page shows it in red.

## 5. Domain

The owner decided on 2026-12-27: a free Cloudflare Pages address, in a **new Pages project** of its own.

- A passkey works only for the domain it was made on (its RP ID). The RP ID is the exact host, `azm-owner.pages.dev`.
- The owner created the project on 2026-12-27 and got exactly this address. It is connected to this repository, with automatic
  production deployments paused until PR 3. Before PR 3: root directory `console`, output `dist`, watch path `console/*`.
- `pages.dev` is on the Public Suffix List (checked 2026-12-27 in two npm copies of it, `psl` 1.15.0 and `tldts` 7.6.10; Cloudflare's
  docs don't mention it). So browsers treat each project as its own site, and no other project can use our passkeys.
- **The name is final.** Cloudflare can't rename a `*.pages.dev` address; the only way is to delete the project and make a new one
  ([known issues](https://developers.cloudflare.com/pages/platform/known-issues/), source `f49b5fc`). That breaks every passkey, and
  someone else might take the old name. To take the console offline, publish an empty page. Never delete the project.
- If the address is ever lost, recovery (§4.4) registers new passkeys on a new one.
- **Previews are a real risk:** `<branch>.azm-owner.pages.dev` is under our host, so a page there may ask for our passkeys. Preview
  deployments are turned off, and `owner_api` accepts exactly one origin, `https://azm-owner.pages.dev`.
- **The Cloudflare account can replace the console's code**, so it is as sensitive as the Supabase login: MFA with two authenticators
  before PR 2, and a deploy token limited to Pages.
- **`azmm.pages.dev` and `azmm-dash.pages.dev` neither host the console nor link to it.** A test searches the website, dashboard, Desk
  and app builds for its address.
- This repository is public, so the address and this design are public too. **Nothing here relies on secrecy**: a stranger who knows
  both still can't get in without a passkey.

## 6. Separate app

- New folder `console/`, own `package.json`, own Cloudflare Pages project. It does not import from
  `dashboard/`. Shared tokens (colours, fonts) are copied, and a test compares them.
- **No secret in the browser.** It holds only the API address and RP ID, both public.
- **CSP:** scripts and styles from itself only, connections only to the Supabase functions address,
  no frames, Trusted Types on. `noindex`, no analytics, no Sentry in version 1, no third-party script.
- **CI:** a marker, `AZM_OWNER_CONSOLE`, must appear in the console build and must not appear in the
  dashboard, Desk or website builds, like the existing check in `dashboard/scripts/check_dist.mjs`.

### Secrets and personal data

| Item | Where it lives | Where it must never go |
|---|---|---|
| Service-role key | Supabase function environment | Browser, repo, logs |
| Email provider key | Function secret `OWNER_MAIL_KEY` | Same |
| Address HMAC key | Function secret | Same |
| Desk license signing key (Ed25519, private) | Function secret; the public half is in the Desk | Same |
| Owner's email | `private.owner_admins` | Repo, PRs, logs, analytics |
| Session token | Page memory; hash in the database | Storage, URL, logs |
| Gym owner's email | Existing auth and invite tables | Audit rows, analytics |
| Payments, private notes | `private` tables | Anywhere a gym can read |

This repository is public, so real names, prices and emails stay out of it.

## 7. Gyms and coaches

**List:** name, type, owner, plan, renewal date, state, members, last activity. Search by name or owner.
Filters: type, plan, state, renewal within 30 days, quiet. Demo spaces are hidden by default.
In PR 5 "quiet" is a plain 14 days without activity, until PR 10 brings the rule of §11; states, and their column and
filter, come in 8a.

**Page:** subscription, payments, usage with trend, dependence level, recent activity (type and date only),
Desk version and last sync, private notes.

**Add a gym or a coach:** name, type, owner's email, plan, trial length.

- New `admin_create_gym` (built as `owner_console_add_place`, PR 7), with the same pattern as the coach one: gym, license row and a pending owner
  invite in one transaction. The four coach-only checks in §3 are widened.
- The owner accepts the terms, including the deletion rule, before the gym opens. The accepted version and
  time are stored. The new terms must therefore be live first (PR 6).
  **Pilot (2026-12-28, the owner's choice):** a one-page version, `website/gym-terms.html`, is used first (migration 0079). The full terms
  of PR 6 replace it before paid subscriptions, advertising or more than a few gyms.
- **A gym with a Desk can't start a paid subscription until its own Desk is on the PR 8b version or later**: an older one would lock
  on day 14. The server checks the version that the Desk reports and refuses.
  Before that, a trial with a Desk is 14 days. This doesn't affect Desk offline, whose license never locks.
  Other lengths work for web-only gyms and coaches.
- The console shows the invite text and link to copy; the owner sends it (§12).
- An owner who already has an Azm account keeps it. One person can own several gyms.

**Payment and renewal** (`private.gym_payments`): amount, currency, method, date, reference, note.

- Saved together with the new end date, in one transaction.
- **New end date:** before the end or in grace, counted from S (§8.1), so frozen and closed days are not lost. After grace, counted
  from today, so a gym does not pay for days when it could not work. The owner can pick another date. The server refuses an end date
  that is not in the future.
- Never edited. A mistake is voided with a reason.
- Rows survive a gym's deletion, without personal data. How long: ask an accountant (decision 4).

### 7.1 The two plans

| | Subscription (the main offer) | Desk offline, paid once |
|---|---|---|
| License | `subscription` | `perpetual`, with `cloud_until` **always set**. Empty would mean Cloud for ever, so the server refuses it |
| Customers, payments, attendance on the PC | Yes | Yes, for ever |
| Backup | On the PC and in Cloud | On the PC and an outside folder (USB) only |
| Web dashboard, members' app, owner alerts | Yes | Only in the free first month of Cloud |
| Updates | While subscribed | One year (`updates_until`), then paid |
| Support | While subscribed | A fixed period, written in the terms |
| When it ends | The states in §8.1 | Cloud ends by §8.1. The Desk never locks |

- **Price:** the owner wants offline to cost about 2 to 3 years of the subscription, so that the subscription stays the better offer.
  This is a starting point, not market data. Real prices stay out of this public repository.
- **Internet** is needed to pair the PC once, and for updates.
- **Security and data-loss fixes** go to every Desk, also after `updates_until`. *Safe choice; the owner can change it.*
- **Outside backup:** a warning stays on the Desk's home screen when no copy has reached the outside folder for 7 days, or none is
  chosen. Today the app has no way to choose that folder, so PR 8c adds it.
- **Moving to a new PC** needs the backup keys. For this plan they are kept with the Desk record (§8.4) even after its Cloud data is
  deleted, and a recovery file can be saved next to the backup.
- **Moving to Cloud later:** paying for Cloud only moves `cloud_until`; the license stays `perpetual`, and the Desk uploads everything
  again. When Cloud ends, the gym is back to the offline Desk it bought.
- **The first month of Cloud** leaves data on our servers. The 90 days and the warnings in §10 apply to it too, and the gym is told
  so when it starts. It can also ask for an earlier deletion.
- The home page doesn't report an offline Desk as "not syncing" once its Cloud has ended.

## 8. Subscription states

### 8.1 The rule

**The end date E** depends on the license:

| License | E |
|---|---|
| No row, or `perpetual` with an empty `cloud_until` | None: always Active. A Desk with no row keeps today's 14 days from pairing |
| `perpetual` with `cloud_until` | `cloud_until` |
| `subscription` (new value) | `cloud_until`; it can't be empty |
| `trial` or `none` | `trial_until`; if empty, creation date + 14 days |

An old `trial_until` on a gym that has since paid is ignored.

**The day count starts at S = the latest of E, `enforce_from` and the end of the last reopen, plus the days spent frozen or closed.**
So a gym whose Cloud ended long ago starts at day 0 of grace when the rules are switched on, a gym paid until December stays Active
after a reopen that ends in April, and a long close never lands a gym in "scheduled for deletion". A renewal sets a new E and clears
the reopen date and the added days, because they are already counted in it.

| State | When | Dashboard | App, members | Desk on Cloud |
|---|---|---|---|---|
| Active | until S − 30 | All works | All works | All works |
| Ending soon | last 30 days | All works, notice | All works | All works, notice |
| Grace period | S to S + 14 | All works, notice | All works | All works, notice |
| Read-only | S + 14 to S + 30 | Read and export | Own data works; nothing new goes to the gym | No new entries |
| Suspended | S + 30 to S + 60 | Renew and export only, owner only | Own data works; gym services paused | Export and local backup |
| Scheduled for deletion | from S + 60 | As suspended, with a countdown | As suspended | As suspended |

Deletion is possible from **S + 90** at the earliest (§10). Coaches follow the same table.

- **The state is computed from dates** on each request, by `private.gym_state(gym)`. No nightly job sets it,
  so a failed job can neither lock a gym nor leave one open.
- **`enforce_from` empty means today's behaviour, unchanged.** That includes today's rule in `desk_api`, which refuses sync once
  `cloud_until` has passed. The new function is used only where the date is set. Otherwise an expired gym would get Cloud back.
- **A gym on either plan (§7.1) gets `enforce_from` when it is created**, the same day, and only with accepted terms. So the state, `desk_api` and
  the Desk's token agree from PR 8b, and Cloud backup goes on during the 14 days of grace. The Desk's own check of `cloud_until`
  before it pushes changes in the same PR.
- **Coaches** get a license row too: `admin_create_coach_space` creates none today, so they would never expire.
- **By hand**, in `private.gym_overrides` (kind, from, until, reason). Each needs a passkey, and works even where
  `enforce_from` is empty. One is active at a time. It wins over the dates:
  1. *Close*: suspended at once, until reopened. The deletion clock stops, and the closed days are added to S.
  2. *Freeze*: read-only at once. The deletion clock stops, and the frozen days are added to S.
  3. *Reopen until a date*: full access. It must be a date. When it passes, the dates decide again. Where `enforce_from` is empty, nothing
     starts by itself.
  4. No override: the dates decide.
- **Recording a renewal** ends a reopen, voids `delete_not_before` and all warnings, returns the gym to Active and cancels any scheduled deletion in the same transaction.
  A freeze or a close stays until it is lifted by hand; the payment screen says so.

### 8.2 Enforcement on the server

- Two helpers: `private.gym_can_write(gym)` and `private.gym_can_read_staff(gym)`.
- Every policy and function that writes **gym** data also needs the first. Every staff read needs the second,
  except the owner's state, export and renewal calls.
- The existing choke points are `my_role_in`, `is_staff`, `can`, `can_for`, `i_manage`, `i_own` and `coach_can_read`.
  They serve both reads and writes today, so they can't simply return false; writes get their own check.
- A pgTAP test lists **every** function and policy that writes a gym table and fails on one that is neither
  guarded nor on a short allowlist with a reason. New code can't forget the check.
- `desk_api` uses the same function where `enforce_from` or an override is set, and its own comparison elsewhere.

### 8.3 Members never lose their workouts or their plan

The owner decided the three plan and history rules below on 2026-12-27.

- `workout_sessions` inserts stay allowed in **every** state. Body entries, notes and personal plans too.
- **A trap found in the code:** the insert policy needs a live gym (`active_membership_matches`). If `deleted_at` is
  set, phones keep retrying gym workouts forever and the member never gets them backed up. So states never touch
  `deleted_at`, and before a deletion the server must accept such a workout as the member's own (§10.3).
- Paused for members in read-only and later: messages to a coach, check-ins to a coach, renewal and freeze requests,
  and door check-in through Cloud. Messages already sent stay readable.
- **The gym plan stays open and usable in every state**, frozen and closed included. The member trains on the last version; staff can't
  change it from read-only on. The plan's read rule (`can_read_plan`) must therefore stay open for the member when the staff guards
  of §8.2 close.
- **From suspended on, the member can copy the gym plan to their own account and edit the copy.** The gym's plan doesn't change. If
  they already have an own plan, the older one moves to `archived_plans` (§10.3), and the app says so before copying. The copy stays
  after a renewal.
- **The gym's "history locked" setting is ignored from suspended on**, by dates or by *Close*. Members whose membership has ended can
  open their old workouts again. After a renewal the setting applies again. The saved value never changes.
- No new members, join codes or join requests from read-only on.
- Members are never told that the gym did not pay.

### 8.4 Azm Desk, including offline

- **On a subscription,** the Desk follows the states in §8.1, on its own PC too. Nothing on the PC is ever deleted by us.
- **Desk offline** (`perpetual`, §7.1) never locks, in any state. Only its sync, cloud backup and web stop.
- **A trap:** today, deleting a gym also deletes its license and Desk key. The Desk would get a 401 and take itself for revoked. So a
  small record of the license and Desk key hash is kept outside the gym's data, and `desk_api` answers `cloud_deleted`. The Desk then
  says that the Cloud data is gone and stays read-only (or keeps working, if `perpetual`), with search, print, backup and export. It
  must ship, with a minimum Desk version, before any deletion.
- **Every Desk that isn't `perpetual`** gets a license token signed by the server (Ed25519): gym, desk, license type, state,
  the dates of the next changes, issue time, and **valid 14 days**. The Desk checks it with a built-in public key.
- The token holds the coming dates, so an offline Desk moves from grace to read-only on the right day.
- Each contact with the server renews the token. Day 10 without contact: a notice. Day 14: read-only until it connects.
- **Wrong clock:** each contact with the server resets the Desk's reference time to the server's, even if that is earlier. Between
  contacts it only moves forward. So turning the clock back gains nothing, and a PC that once started in 2035 recovers when online.
- Search, print, local backup and export work in every state.
- A Desk that is too old to know the token locks 14 days after pairing, paid or not. That is why §7 refuses a subscription for it.
  `desk_update_control` can set a minimum version.
- **Honest limit:** someone with full control of the PC can still get around it. Accepted.

### 8.5 What each person sees

Dates are filled in by the server. In the screens, the owner also gets the buttons to renew and to export.
From suspended on, the member also gets a button to copy the plan: "نسخ الخطة لحسابي" / "Copy plan to my account".

**Active · نشط**

| Who | العربية | English |
|---|---|---|
| Owner, dashboard | مفيش رسالة. التاريخ ظاهر في الإعدادات: "الاشتراك لحد {date}" | No message. Settings shows: "Subscription until {date}" |
| Captain, dashboard | مفيش رسالة | No message |
| Member, app | مفيش رسالة | No message |
| Desk | شغال عادي | Works normally |

**Ending soon · قرب يخلص**

| Who | العربية | English |
|---|---|---|
| Owner, dashboard | الاشتراك هيخلص يوم {date}. التجديد قبلها يخلّي كل حاجة شغالة. | Your subscription ends on {date}. Renew before then and nothing changes. |
| Captain, dashboard | مفيش رسالة | No message |
| Member, app | مفيش رسالة | No message |
| Desk | للمالك بس: الاشتراك هيخلص يوم {date} | Owner only: your subscription ends on {date} |

**Grace period · فترة سماح**

| Who | العربية | English |
|---|---|---|
| Owner, dashboard | الاشتراك خلص يوم {date}. كل حاجة شغالة لحد {ro_date}، وبعدها قراءة بس. | Your subscription ended on {date}. Everything works until {ro_date}, then it becomes read-only. |
| Captain, dashboard | اشتراك المكان محتاج تجديد. المالك عنده التفاصيل. | This gym's subscription needs renewing. The owner has the details. |
| Member, app | مفيش رسالة | No message |
| Desk | الاشتراك خلص. كل حاجة شغالة لحد {ro_date}. | Subscription ended. Everything works until {ro_date}. |

**Read-only · قراءة بس**

| Who | العربية | English |
|---|---|---|
| Owner, dashboard | الحساب قراءة بس. البيانات كلها موجودة وممكن تتصدّر. هتتوقف اللوحة يوم {suspend_date}. | This account is read-only. All data is here and can be exported. The dashboard stops on {suspend_date}. |
| Captain, dashboard | الحساب قراءة بس دلوقتي: الخطط ظاهرة ومش بتتعدّل. | This account is read-only for now: plans can be seen, not changed. |
| Member, app | خطتك زي ما هي وتمارينك بتتسجّل عادي. تعديل الخطة من الكابتن واقف مؤقتًا. | Your plan is unchanged and your workouts are saved as usual. Plan changes by your captain are paused. |
| Desk | قراءة بس: البحث والطباعة والتصدير شغالين، والتسجيل واقف. | Read-only: search, print and export work. New entries are paused. |

**Suspended · موقوف**

| Who | العربية | English |
|---|---|---|
| Owner, dashboard | الحساب موقوف. المتاح: التجديد، و"تصدير كل حاجة". ممكن نحذف بيانات المكان من يوم {delete_date}. | This account is suspended. You can renew or use "Export everything". Gym data may be deleted from {delete_date}. |
| Captain, dashboard | حساب المكان موقوف. المالك عنده التفاصيل. | This gym's account is suspended. The owner has the details. |
| Member, app | خدمات المكان في عزم واقفة دلوقتي. خطتك وتمارينك وسجلك موجودين، والتسجيل شغال. | This gym's services in Azm are paused. Your plan, workouts and history are still here, and logging works. |
| Desk | موقوف: التصدير والنسخة المحلية شغالين. | Suspended: export and local backup still work. |

**Scheduled for deletion · مجدول للحذف**

| Who | العربية | English |
|---|---|---|
| Owner, dashboard | بيانات المكان ممكن تتحذف من يوم {delete_date} (باقي {n} يوم). التجديد يلغي الحذف فورًا. | Gym data may be deleted from {delete_date} ({n} days left). Renewing cancels this at once. |
| Captain, dashboard | حساب المكان هيتقفل يوم {delete_date}. المالك عنده التفاصيل. | This gym's account closes on {delete_date}. The owner has the details. |
| Member, app | حساب المكان هيتقفل يوم {delete_date}. تمارينك وسجلك هيفضلوا معاك، وخطتك هتتنقل لحسابك. | This gym's account closes on {delete_date}. Your workouts and history stay with you, and your plan moves to your own account. |
| Desk | زي الموقوف، مع العد التنازلي للمالك. | As suspended, with the countdown for the owner. |

"Scheduled for deletion" texts say *may be deleted from*, because deletion also needs an approval.
If the deletion switch is off, the gym sees the suspended texts, without the last sentence of the owner's.

## 9. Usage

### 9.1 What can be measured

A nightly job, `gym_usage_daily`, stores one row of counts per gym per day. History starts on the day it ships;
only the exact counts from tables that keep old rows can be filled in for earlier months.

| Number | Source | Quality |
|---|---|---|
| Members by status | `memberships` | Exact |
| Active members (a workout in 30 days) | `workout_sessions.gym_id` | Exact for backed-up workouts. Phone-only ones are invisible |
| Workouts | same | Same |
| Stored files, count and size | Storage metadata by gym folder | Exact for logos, Desk photos and Desk backups |
| Exercise pictures | `gym_pictures.bytes` | Exact for the uploaded size. Cloudinary's own copies are not counted |
| Database rows | Count per gym table | Exact, nightly |
| Database size | Rows × average row size | **Estimate** |
| Coach messages | Count | Exact while kept; daily totals keep the history |
| Notifications | Counter added in the send code | **Estimate**: sent to Google or the browser, not proof of delivery |
| AI questions | Daily sum of `guide_usage` over members | **Estimate**: a person in two gyms counts in both |
| Desk syncs | Counter added to `desk_api` push | Exact from release day |
| Desk days in use | Days with a Desk record | Exact for synced data |
| Cost per gym | — | **Not shown.** Suppliers bill the whole project |

Body photos belong to members and are not counted per gym. Counts under 5 active members show as "fewer than 5",
so a number can't point at a person.

### 9.2 How much a gym depends on Azm

Each signal gives 0, 1 or 2 points over the last 30 days. The level is the average of those that apply.

| Signal | 2 points | 1 point |
|---|---|---|
| Share of members who logged a workout | 65% or more | 35% to 64% |
| Days with owner, captain or coach activity | 20 or more | 8 to 19 |
| Days the Desk was used (gyms with a Desk) | 20 or more | 8 to 19 |

- **High** 1.5 or more, **Medium** 0.75 or more, **Low** below that.
- **Falling** when active members drop 10% or more on the 30 days before, with at least 10 members.
- Under 30 days of data, it says "Too early to tell".
- The reasons are always shown. These limits are a first guess and need checking against real gyms after 3 months.

### 9.3 Privacy

The functions return totals only. A pgTAP test checks the returned column names against a fixed list.
The privacy policy gets one line saying that Azm's operator sees usage counts per gym.

### 9.4 Turning the rules on for a gym

`enforce_from` is a new column on `gym_licenses`.

- **New gyms on either plan** get it on creation (§8.1).
- **Every other gym** has it empty until the owner sets it, with a passkey. The server refuses a date less than 30 days after the
  recorded notice.
- **When PR 11b switches the dashboard and app rules on**, a gym whose S is already past gets that day as its `enforce_from`, so it
  starts at day 0 of grace.
- **Close, freeze and read-only on the web are refused until "Export everything" (PR 11a) is live**, so no gym is ever locked away from
  its data.

## 10. Deleting data after non-renewal

### 10.1 60 or 90 days

**90.** With 60, the 60-day warning would fall on the day the subscription ends. With 90, a gym closed for the summer has
time to return, and the four warnings are spread out. It also matches the 90 days already used for closed member requests.

### 10.2 Timeline and warnings

| Day after S | What happens |
|---|---|
| 30 | Suspended. First warning: 60 days left |
| 60 | Scheduled for deletion. Second warning: 30 days left |
| 83 | Third warning: 7 days left |
| 89 | Last warning: 1 day left |
| 90 | Deletion becomes **possible**. Nothing happens by itself |

- Warnings stay on the dashboard, in both languages, and also go out by the channel chosen in §12.
- **The date moves, never the warnings.** If a warning has no proof (§12), the earliest date moves so that every gap is
  kept. If the owner turns the switch on late, the countdown starts again from 60. The result is stored as `delete_not_before`,
  with one row per delivered warning. The screens, the emails and the deletion check all read that one date.
- A frozen gym's clock stops.
- **"Export everything" is built first (PR 11a).** One zip: members, plans, Desk records, payments, pictures, with a short
  guide. Made on the server, downloaded by the gym's owner after a fresh sign-in code, link valid 24 hours. Available in every
  state until deletion starts. It does not include members' body data or messages.
  It includes the **Desk backup keys** in a recovery file, with a clear warning to keep it safe, because the gym's USB copies can't be
  opened without them once we delete ours. The last warning says so.

### 10.3 What goes and what stays

| Data | At deletion |
|---|---|
| Gym profile, logo, settings, brand | Deleted |
| Gym plans, templates, exercises, notes to members | Deleted |
| Desk data: customers, subscriptions, sales, expenses, check-ins | Deleted |
| Announcements, requests, activity log, staff roles | Deleted |
| Coach messages, check-ins sent to a coach, coach fees | Deleted, as already happens 30 days after a client leaves |
| Files: `gym-logos`, `desk-snapshots`, `desk-photos`, Cloudinary pictures | Deleted through each service's API; rows alone don't remove files |
| Backup keys (`private.gym_backup_keys`) | Deleted with the gym's row, so our left-over copies can't be read. The gym keeps its own in the export. **Desk offline:** first copied to the Desk record, because its PC still needs them |
| **Workouts** | **Kept by the member** |
| **The member's current plan** | **Copied** to their own plan, unless they already copied this version. If they already have an own plan, that one stays in use and the gym's is kept in a new `archived_plans` table that the app can open |
| **Body entries, body photos, own notes, own nutrition** | **Kept.** Sharing with the gym ends |
| **Food and water days logged for a coach** | **Kept**, in a separate read-only archive. They must be copied first, because the table deletes them with the membership. They can't simply become the member's own days: one day per person is allowed, and it would look like a day on own targets |
| **The coach's nutrition plan** | **Copied** to the same archive, so the member can still read it |
| Payments to Azm, audit log | Kept, without members' data |

`personal_plans` allows one plan per person, and `close_coaching` today silently drops the coach's plan when the member already has
one. The new table and its screen in the app ship in PR 11b, because members can copy a plan as soon as a gym is suspended (§8.3). `close_coaching` should use it too.

**Traps in today's schema** that the deletion must handle, each with a test:

1. Workouts get `gym_id = null` when a gym goes, which makes them look like solo workouts. Another coach the member shares
   solo workouts with would then see them. They need a "from a former gym" mark that the sharing policy excludes.
2. `delete_my_backup()` treats null-gym rows as solo, so the mark must be known there too.
3. A gym set to "history locked" hides old workouts. From suspended on the lock is ignored (§8.3). At deletion it ends for good, because the
   workouts belong to the member.
4. Late uploads from phones that were offline must still be accepted as the member's own.
5. `workout_sessions_membership_needs_gym` depends on the order in which rows are removed.
6. The `gym_backup_keys` trigger refuses to remove keys while the gym exists; they go with the gym's row.

### 10.4 Doing it

1. **Switch off** by default. Turning it on needs a passkey and a reason.
2. **Dry run**, always available: counts for every line above and the number and size of files. It only reads. It produces a
   manifest with a hash.
3. **Conditions**, checked by the server: `gym_state` is **scheduled for deletion** now, not a demo, `delete_not_before` passed, four
   warnings delivered **for this same S**, no payment since S, no active freeze, close or reopen, switch on, no recovery block (§4.4).
4. **Approval for one gym:** the screen shows the type, owner, id and creation date, because two gyms may share a name. Type the name,
   give a reason, confirm with a passkey. The passkey covers the gym id and the manifest, which must be under 24 hours old **now**.
5. **24 hours of waiting.** The gym's owner gets a last notice. A renewal or one tap cancels it.
6. **Then it runs**, in steps that can resume:
   1. Save the list of files. Copy what members keep, and compare the counts. Any difference stops it, with nothing deleted.
   2. In **one transaction**: lock the gym, check every condition in step 3 again, copy anything a member logged since, and count again.
      If the gym's data grew since the approved manifest, stop and ask for a new approval. Otherwise delete the gym's rows with its
      keys, and write the register entry and the Desk record (§8.4). **This is the point of no return.**
   3. Delete the files from the saved list, with retries until none is left.
   - A renewal before step 2 cancels everything and loses nothing. After it, the console refuses a renewal and offers a new gym.
7. **Report:** planned against actual counts, in the audit log.

"Never automatic" means that no gym is deleted without its own approval. After approval, step 6 starts by itself.

**Backups.** A deleted gym stays in Supabase's database backups until they expire: 7 days on Pro, 14 on Team, 30 on
Enterprise. Free has none. Files are not in those backups. A small register of deleted gym ids is kept, and after any restore
the deletions are run again before the app reopens. Copies on the gym's PC and downloaded exports are the gym's own.

**Demo spaces** are refused by the database, not only hidden.

### 10.5 The conflict with D9 (12 months)

This spec replaces "12 months" with "90 days, with notice". In the PR that turns it on, change:

| File | Change |
|---|---|
| `docs/designs/gym_desk.md` D9, §6.7 (ops row), §6.10 | 12 months → 90 days; warnings 60, 30, 7 **and 1**; the two plans of §7.1 |
| `docs/designs/gym_desk.md` §6.13 | A gym's own request: after 30 days. Say how it differs from non-renewal |
| `docs/designs/gym_desk.md` §6.5 | `needs_full_upload` after a purge: a deleted gym starts as a new gym; its Desk pairs again |
| `docs/decisions/gym_desk.md`, `docs/features/desk.md` | Add the states, the token and the 90 days |
| `docs/features/dashboard.md`, `docs/release.md` | The by-hand gym creation is replaced; new secrets and jobs |
| `docs/security.md` | New section: console, sessions, audit, deletion |
| `docs/guides/desk_install_ar.md`, `docs/guides/desk_pilot_checklist_ar.md` | What happens at the end of the subscription, in Arabic |
| `website/terms.html` (EN, AR) | **New section.** Today it says nothing about gym subscriptions, non-payment, read-only, deletion or export |
| `website/privacy.html` (EN, AR) | New: what happens to gym data and member data after non-renewal; usage counts; backup expiry. Fix: gym pictures "deleted 30 days after it closes" must match this rule. Check the general retention sentence |
| `website/delete-account.html` | Say that deleting a gym is separate from deleting an account |
| `store/play_app_content.json` | "Deleted with the coach space" answers: check them again |
| Invite text, first-run screen, dashboard settings | The rule from day one, and the countdown |

`gym_picture_sweep` (0064) deletes pictures 30 days after `deleted_at`. States never set `deleted_at`, so it stays harmless,
but the texts must agree.

### 10.6 Gyms that already joined

**None needs it today** (the owner, 2026-12-27): no gym was promised 12 months. The simplest path is to keep it that way: the new
terms (PR 6) go live **before the first gym is added**, and every gym accepts them on joining. Check the list again before PR 11b.
The rules below apply only to a gym that joins before PR 6.

**Such a gym needs notice first.** It would have joined when the terms said nothing, and the approved design said 12 months.

- Send the notice on the dashboard and on WhatsApp, and record when. Ask the owner to accept the new terms.
- Wait at least 30 days before `enforce_from`. The 90 days start no earlier than that date.
- A gym that was promised 12 months in writing keeps 12 months, or agrees to change.
- `perpetual` pilot gyms stay as they are.
- Members get a short notice of the privacy change, under the app's existing consent rule.

**The law.** Egypt's Law 151/2020 has executive regulations, reported as Decree 816 of 2025, with a compliance period that
ended around 1 November 2026, and a licensing system for processing personal data
([Baker McKenzie](https://www.bakermckenzie.com/en/insights/egypt-personal-data-protection-law-update),
[S&P](https://www.shandpartners.com/insights/briefings/telecoms-media-technology/the-issuance-of-the-executive-regulations-of-the-data-protection-law-and-the-establishment-of-the-data-protection-centre/)).
Those are law-firm summaries, seen as search results on 2026-12-26; the official text was not read. A lawyer should confirm
whether Azm needs a licence, whether 90 days is acceptable, and what notice is required. **This may matter before the console does.**

## 11. Home page

Sorted by urgency. Each line opens the place where it can be fixed. The page says when it was last computed.

| Item | Rule |
|---|---|
| Open message reports | Any. Red after 12 hours, because the terms promise an answer within 24 |
| Failed jobs | Last run failed, or no success for twice the normal interval |
| Alerts or warnings not sent | Any failed row in the outbox |
| Renewals due | Within 30 days, or in grace |
| Desk not syncing | No contact for 48 hours, for a gym on Cloud that is not suspended. Never for Desk offline after its Cloud month |
| Gone quiet | No staff activity and no workouts for 3 times the gym's usual gap, at least 5 days |
| New sign-ups | Invite accepted in the last 7 days. Also invites that expired |

**Jobs:** database jobs come from `cron.job_run_details`. The GitHub ones write a heartbeat, so a job that never started is
noticed too.

**Reports:** the console shows count, age and reason, never the text. Reading a reported message stays outside it, as today
(decision 3).

## 12. Email

- Supabase's built-in mail is for sign-in only and allows 2 an hour.
- **Cloudflare Email Service can't be used**: it needs a sending domain of ours, even to write to the owner's own verified address.
- Nothing can be sent from a `pages.dev` address. What that touches:

| Part | Without a domain |
|---|---|
| Owner alerts (§4.6, PR 2) | Through the custom SMTP account that sends sign-in codes; the owner confirmed on 2026-12-27 that it is set up. `owner_api` can't read Supabase's copy, so a key goes in a function secret, `OWNER_MAIL_KEY`. The service is **Brevo**. Edge Functions can't use ports 25 and 587 (Supabase's limits page, source `9824607`), so use [Brevo's HTTP API](https://www.brevo.com/blog/send-email-python/) with its own key. Its free plan is said to allow 300 emails a day, shared with sign-in codes. Without a domain, [Brevo replaces a free sender address](https://help.brevo.com/hc/en-us/articles/14925263522578-Comply-with-Gmail-Yahoo-and-Microsoft-s-requirements-for-email-senders) such as a Gmail one with one of its own, so alerts may land in spam. Seen as search results on 2026-12-27; read the pages before PR 2, which sends a real test alert |
| Invites (PR 7) | The console shows a link to copy, and the owner sends it on WhatsApp |
| Notice to existing gyms (§10.6) | Dashboard notice that the gym's owner must accept, plus a WhatsApp message |
| Deletion warnings (PR 12) | Dashboard and WhatsApp, with proof, see below |

**Deletion warnings need proof that the gym's owner saw them.** The owner chose on 2026-12-27 to start **without email**:

- A warning counts as delivered when the gym's owner taps "I've read this" in the dashboard, or when the console's owner sends the
  prepared WhatsApp message by hand and records the date and the reply. A message with no reply is not proof.
- No proof means that the date moves. **A gym that never answers is never deleted**, only suspended, so its data stays with us.
  The home page lists these gyms.
- **Later, if gyms don't answer:** email with delivery reports. It needs a domain used only for email, at a yearly cost. The console
  and its passkeys stay on `pages.dev`.

Where this document says a warning is emailed, read it as these two channels.

## 13. Tests that must exist

**Nobody else gets in.** One pgTAP file runs the same list for `anon` and for a signed-in gym owner, captain, coach,
member, and a person with no gym:

- select, insert, update, delete on every owner table → refused
- execute on every owner function → refused
- `service_role` directly on the tables → refused; on a function without a valid session → refused

A second test takes the route list from the code, so a new route is tested by default:

- **Session routes** (everything else): no token, each role's real Supabase JWT, an expired, closed, idle and made-up token → the
  same 401, with no hint why.
- **Public routes** (sign-in challenge, sign-in, redeem a code): the only ones allowed without a session. They return no data
  about gyms or about the admin, and are rate limited. The test fails if this list grows.
- An enrolment session can call only the passkey registration routes. With the kill switch on, every route answers 404.

**Passkeys** (with a virtual authenticator): wrong origin, a preview address of our own project, wrong RP ID, no user verification, replayed or expired challenge, revoked key,
only one key, confirmation used for another gym, date or action, two uses at once.

**Also:** no other build links to the console, a deletion is refused while a freeze, close or reopen is active (at approval and again
just before deleting), audit rows can't be changed, a broken chain is noticed, no owner markers in other builds, CSP and headers,
the states on both sides of each boundary, every empty and filled combination of license, `trial_until` and `cloud_until`, a phone that was offline for months, and the hostile-input tests CLAUDE.md asks for.

## 14. PR plan

Small PRs, in order, in two stages agreed with the owner on 2026-12-27:

- **Stage 1, before the first paying gym:** PR 1 to 8, then 8a and 8b before the first subscription
  with a Desk. **Desk offline needs only PR 6, 7, 8 and 8c**, so it can be sold before 8a and 8b.
- **Stage 2, after the first few gyms:** PR 9 to 14, deletion last.

The first change a gym can see is the new terms in PR 6. No gym loses any web access before PR 11b, and then
only by its own dates or the owner's switch. The exception is a Desk on a subscription, which follows its dates from PR 8b.

| PR | Ships | Tests | To undo |
|---|---|---|---|
| **1** | Migration: owner tables, sessions, challenges, audit log. No route yet | pgTAP roles, append-only, chain under parallel writes | Forward migration that drops them |
| **2** | `owner_api`: enrol, sign in, second passkey, sign out everywhere, recovery, alerts, the daily email with the audit hash. **Before it:** the empty Pages project, MFA on both accounts, the mail port | Virtual authenticator, every refusal, interrupted and abandoned recovery, an old passkey during recovery, a flood of wrong codes, rate limits | Turn off `OWNER_API_ENABLED`; every route answers 404 |
| **3** (built) | `console/`: build, headers, sign-in and Security screens, CI marker check | Playwright, axe, RTL, CSP, build markers, no links from other builds | Publish an empty page. **Never delete the project** (§5) |
| **4** (built) | Audit log screen. **Security review and a recovery drill before going on** | Drill written down in the doc | Hide the screen |
| **5** (built) | List and page, read-only, without the state column and filter (they come with 8a); private notes | Column allowlist, no personal data | Turn the routes off |
| **6** | Terms, privacy and D9 texts (§10.5), after the lawyer. A record of notices and acceptances. It also inserts the terms version into `private.gym_terms` by migration, which opens adding | Both languages, links, acceptance stored | Publish the older version again, with a new date |
| **7** (built) | `owner_console_add_place`, owner invites for gyms, the invite text to copy, resend, acceptance of the terms. The design's plan choice waits for PR 8 and 8c | Invite rules for both kinds, taken email, expiry | Turn the route off; by-hand steps still work |
| **8** | Payments, renewal, end dates, `subscription` license. Nothing enforced | Money rules, void, renewal dates | Turn the route off; data stays |
| **8a** | `gym_state`, overrides and the guards, used by nobody yet | Every write is guarded; an expired gym with an empty `enforce_from` still gets 402 | Guard returns true (one function) |
| **8b** | Desk: signed token, server dates, `cloud_deleted` | Clock back and far ahead, 14 days offline, renewal, grace still backs up, old version refused, perpetual never locks | A server flag tells Desks to ignore the state and **allow writes**. Never "today's rules": those lock every paid Desk after day 14 |
| **8c** | Desk offline: the plan in the console, choosing the outside folder, the 7-day warning, the recovery file, `updates_until` | No USB, full USB, folder gone; restore on a new PC with no Cloud data; empty `cloud_until` refused; never locks | Hide the plan; Desks already sold keep working |
| **9** | Nightly counts, usage screens, dependence level | Counts against fixtures, no demo, small numbers hidden | Unschedule the job |
| **10** | Home page, job heartbeats | Each rule on both sides of its limit | Turn the route off |
| **11a** | "Export everything" | Contents, access, no member health data, expiry | Turn the route off |
| **11b** | Dashboard and app notices and read-only screens; freeze, close, reopen; copying the plan and `archived_plans` in the app | Each role in each state; paying or reopening always unlocks; a long close doesn't lead to deletion; members' workouts always saved; the plan opens in every state; copying with and without an own plan; the history lock is ignored from suspended and returns after a renewal | Clear `enforce_from` and end all overrides (one script) |
| **12** | Countdown and warnings, by the channel chosen in §12 | All dates; a warning without proof moves the date | Warnings stop by a flag |
| **13** | Dry run only. No delete code exists yet | Changes no row and no file; counts match | Turn the route off |
| **14** | Deletion, switch off | The full §10.3 table, the traps, a renewed gym with old warnings refused, two gyms with one name, a day logged between copy and delete, cancel and renew at each step, resume, demo refused, restore drill on staging | Before step 2: cancel. **After it: cannot be undone** |

By-hand gym creation goes on as today until PR 7. PR 14 needs an independent review and a rehearsal on staging with
realistic made-up data, and the owner present the first time.

## 15. Risks

| Risk | Answer |
|---|---|
| An offline gym loses its PC and has no outside copy | The 7-day warning, the recovery file, and a clear line in the terms. We can't restore what never reached us |
| Offline is sold cheaply and nobody subscribes | It costs 2 to 3 years of the subscription, and updates are paid after a year |
| A mistake in our own sign-in code | Small surface, known library, second check in the database, review at PR 4 |
| Owner loses all passkeys and the Supabase login | Two authenticators and paper codes. Without them, only Supabase support can help |
| A guard blocks a gym that paid | Empty by default, one gym at a time, one function to turn it all off |
| Deleting a member's data by accident | Copy, verify, then delete; a test for every table with a gym or membership key |
| Phone apps that are too old | Old apps show their own error for refused gym writes; workouts are never refused |
| Another session edits the dashboard's `app.css` | The console has its own styles and never touches that file |

## 16. Decisions for the owner, most important first

**Decided on 2026-12-27:** the address `azm-owner.pages.dev` in its own project, deletion after 90 days, and deletion warnings without
email for now (§12). Custom SMTP is set up. No gym was promised 12 months, and none needs notice today (§10.6). Two plans, a
subscription and Desk offline (§7.1). Our own passkey check (§4). Building in two stages (§14).

1. **Lawyer:** Law 151/2020 licensing, 90 days, terms and notice. *The owner chose the short pilot terms first; the full review comes back before paid subscriptions, advertising, more than a few gyms, or opening body photos.*
2. **Which Supabase plan** are we on? Backups depend on it. *Recommended: Pro before any deletion.*
3. **Reported messages:** where to read the text? *Recommended: keep it out of the console, as today.*
4. **State lengths** (14, 30, 60 days), the prices, the length of support for Desk offline, and how long to keep payment records.
5. **A USB security key** as the second or third passkey. *Recommended: yes.*

## 17. Safe choices made without asking

- No code, migration, production change or deletion was made. This is a document and a design.
- Gyms without a subscription are never affected unless switched on one by one.
- "Close" and "Freeze" stop the deletion clock; only an ended subscription moves it.
- Deletion waits 24 hours after approval.
- Members are told about paused services, never about payment.
- The console has no analytics or error reporting.

## 18. Review

2026-12-26: one independent reviewer read this file against the code. It found 12 problems, and all were fixed here. The main ones:

- Deleting a gym would have locked a Desk that was sold for life (§8.4).
- Switching the rules on could have suspended a gym the same day (§8.1, now S).
- A gym with Cloud without an end could have looked expired (§8.1).
- The Desk already locks non-perpetual licenses after 14 days, whatever the server says (§3, §7).
- A member who already had a plan would have lost the gym's one (§10.3).
- A renewal during a deletion could have left half a gym (§10.4).
- Recovery, refused attempts in the audit log, and the PR order were unclear.

This was one pass by one reviewer, not an EGM review, and the fixes were not reviewed again.

2026-12-27: updated for the owner's two decisions, and a manual close now blocks a deletion.

2026-12-27, second independent pass: no way in for an outsider, but 12 more problems, all fixed here. The main ones:

- A gym could pay or be reopened and still be locked (§7, §8.1).
- Undoing PR 8b would have locked every paid Desk (§14).
- Warnings from an old, already renewed lapse could still have allowed a deletion (§10.4).
- The deletion could never have run, because its manifest was always too old (§10.4).
- A stranger could have used up every recovery code, and a stolen passkey kept its power during recovery (§4.4).
- A gym could have been suspended before "Export everything" existed (§9.4, §14).

These last fixes were checked by their author only. PR 4 and PR 14 each have their own review before release.
