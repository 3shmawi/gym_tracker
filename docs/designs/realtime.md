# Real-time updates: phone app, owner web, desk (design draft)

## The problem
- Phone: a change made somewhere else (renewal at the desk, a request answered, the captain
  editing the plan, gym news) shows only after leaving the screen and opening it again.
  No pull-to-refresh anywhere.
- Owner web: Money, Today, Requests, Alerts, Follow-up refresh every 30 s; Members, a member,
  Plan, Templates, Exercises, Activity never refresh on their own.
- Desk: syncs 3 s after its own write and every 20 s. That is enough at the counter.

## The approach: a "something changed" signal, then a normal reload
Supabase Realtime **Broadcast from the database**, on private channels:

| Channel | Who can listen (RLS on `realtime.messages`) | Sent when |
|---|---|---|
| `gym:<gym_id>` | active owner / staff / captain of that gym | members, subscriptions, payments, desk requests, alerts, shifts, plans, announcements change |
| `person:<person_id>` | that person only | their membership, gym card, subscription, request, plan, news change |

- A trigger sends only `{table, kind, id}`: **no names, amounts or other data** go over the
  channel. The screen then reloads through the same RPC/API it uses today, with the same
  permission checks. Nothing new to secure on the data side.
- Several changes within 1 s are combined into one reload, so a burst of edits doesn't
  cause a burst of reloads.
- If the socket drops (bad network, app in the background), we fall back to the cases below,
  so nothing depends on the socket alone.

## Always, even without the socket
- **Phone:** pull-to-refresh on every list and card screen. Reload when the app comes back
  to the foreground and when you return to a screen. An open push notification reloads its
  screen.
- **Owner web:** reload when the tab comes back into view. The 30 s timer moves to every
  data page (Members, member, Plan, …), and only runs while the tab is visible.
- **Your own edits never wait for a reload:** the screen updates right away and the save
  goes out in the background (as #249 did for the plan). A reload never overwrites an edit
  still being saved.

## Desk
Unchanged for now: the desk signs in with its own token, not a Supabase user. The 20 s sync
plus the sync right after a write is enough. A web change (a renewal, a request answered)
reaches the desk within 20 s.

## Order of work (one PR each)
1. Server: the two channels, RLS on `realtime.messages`, triggers, pgTAP tests (a member
   can't listen to another person or gym; anon can't listen at all).
2. Owner web: the subscription hook + visibility reload + auto refresh on every page.
3. Phone: pull-to-refresh + resume/return reload + the subscription (gym card, requests,
   news, plan, workouts list).

## Costs and limits
- Free Supabase plan limits, checked 2026-12-22 in the Supabase docs source on GitHub
  (`apps/docs/content/guides/realtime/limits.mdx` and the billing partials): 200 concurrent
  connections, 2 million Realtime messages a month, 100 messages a second, 100 channel joins a
  second, 256 KB broadcast payload. Over the Free quota: an email and a grace period (Fair Use).
- One connection per open app/web tab; messages are tiny. Fine for a few gyms; the ceiling to watch
  is the 200 concurrent connections, in the Supabase dashboard.
- Waiting before a refresh: 1 s, except `messages` at 100 ms (app and web), which still folds a
  burst. A signal that arrives while that read is running makes exactly one more read after it
  (web: every kind). This adds no Realtime messages: the same signals, only earlier reloads.
- Battery: the phone app closes the socket in the background and reopens it on resume.

## Server (0052)
Migration `supabase/migrations/0052_realtime_signals.sql`, tests `supabase/tests/realtime_signals.test.sql`.
Docs checked 2026-12-18 (Supabase Realtime: Broadcast from the database, Authorization).

**Topics and who can listen** (private channels only; checked by `public.realtime_can_listen(topic)`
in an RLS policy on `realtime.messages`, for `select` on `broadcast`):

| Topic | Listener |
|---|---|
| `gym:<gym id>` | active owner or captain of that gym with a permanent (not anonymous) session |
| `members:<gym id>` | any active membership of that gym |
| `person:<person id>` | only the auth user of that person |

Anything malformed, null, longer than 80 characters or with an unknown prefix is `false`
(never an error). Clients never send: there is no insert policy.

**Kinds** (the payload is only `{"kind": ...}`, event `changed`; no ids, names or amounts):

| Kind | Source | Topics |
|---|---|---|
| `desk` | `desk_txs` insert/update (statement) | `gym:` |
| `alerts` | `gym_alerts` insert | `gym:` |
| `requests` | `member_requests` insert/update | `gym:`, `person:` of `person_id` |
| `members` | `memberships` insert/update/delete | `gym:`, `person:` of the membership |
| `plan` | `plans` insert/update | `gym:`, `person:` of the plan's membership |
| `news` | `gym_announcements` insert/update/delete | `gym:`, `members:` |
| `card` | `desk_customer_links` insert/update | `person:` of the linked membership |
| `card` | `desk_subscriptions` insert/update (statement; bulk desk sync) | `members:` (each member re-reads their own card) |
| `workouts` | `workout_sessions` insert (gym workouts only) | `gym:` |
| `body` | `body_entries` / `body_photos` insert/update with `source = 'gym'` (staff wrote it; photos: the entry's source) | `person:` of the member |
| `body` | every `body_entries` / `body_photos` insert/update (also a member deleting a gym entry) | `gym:` of each active membership the person shared with |
| `body` | `body_shares` insert/update/delete | `gym:` of the membership, `person:` of the sharer |
| `nutrition` | `nutrition_plans`, `nutrition_shares` insert/update/delete | `gym:` and `person:` of the membership |
| `nutrition` | `nutrition_days` insert/update, only a day the client shares | `gym:` of the membership |
| `nutrition` | `personal_nutrition` insert/update/delete | `person:` |
| `checkins` | `submit_checkin`, `stop_sharing_checkin` (RPC, not a trigger) | `gym:` of the coaching space |
| `checkins` | `reply_checkin` | `person:` of the client, `gym:` of the space |
| `messages` | `send_coach_message`, `delete_my_message` by the client; `mark_thread_read` by the coach (RPC, not a trigger) | `gym:` of the coaching space |
| `messages` | `send_coach_message`, `delete_my_message` by the coach | `person:` of the client |

The app (C2c) listens to `person:` kind `checkins` (a coach reply): it reloads the check-in card row and, when open, the check-in page.

**Dedupe** (fixed in 0054: the setting name was `azm.rt.<md5>`, and a
name part that starts with a digit is refused by Postgres, so about 10 of 16
topic/kind pairs were silently not sent; it is now `azm.rt.k<md5>`): `public.realtime_signal(topic, kind)` sends once per (topic, kind) per transaction
(a transaction-local setting keyed by `md5(topic:kind)`).

**Failure rule:** a signal never breaks the write. The sender catches every error (for example
no `realtime.messages` partition for today) and the triggers are AFTER triggers.
`realtime_signal` is executable by no client role.

**Owner step:** Supabase dashboard, Realtime, Settings, turn **off** "Allow public access", so
only private channels exist. Clients join with `private: true`.
