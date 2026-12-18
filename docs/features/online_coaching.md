# Online coaching

Spec (approved 2026-12-18): [`../designs/online_coaching.md`](../designs/online_coaching.md).

A coach without a gym gets a **coaching space** (a `gyms` row with
`kind = 'coach'`): their own clients, a reusable invite link, plans and
templates as gyms have them, and later weekly check-ins, messages and fees.

## Status
| Step | What | State |
|---|---|---|
| C1a | Server: `gyms.kind`, `coach_spaces`, the coach link (`invites.kind = 'coach_link'`, 8 letters), join requests, `coach_clients`, client phone, solo sharing, `coach_can_read` and the "current stay" rule on workouts, `close_coaching`, `redeem_invite` answers `202` for a request (migration 0054) | done (previous PR) |
| C1b | Owner web (dashboard): coach menu, Clients, client page (phone for WhatsApp), invite link card, This week, Settings "Close my coaching", coach wording on the invite page. See [`dashboard.md`](dashboard.md) → "Coaching spaces (C1b)" | this PR |
| C1c | App: join by coach link (and `website/assets/join.js` for 8-letter codes), "Coach <name>" workspace, coach card, leave, sharing switch, `coach_joined` push | next |
| C2–C4 | Check-ins, messages, fees | after C1 (spec §16) |

Nothing is visible to anyone yet: coaching spaces exist only when the
developer creates one with `admin_create_coach_space` (secret key).

## How it works (server, C1a)
The backend reference (tables, RPCs, errors, limits, tests) is in
[`gym_accounts_backend.md`](gym_accounts_backend.md) → "Online coaching".
In short:

1. The developer runs `admin_create_coach_space(email, name)`; the coach
   signs in to the dashboard with that email and accepts the invite
   (`my_captain_invites` shows it with `kind = 'coach'`).
2. The coach makes a link (`create_coach_link`); the code is shown once,
   can be rotated or paused.
3. A person opens `https://azmm.pages.dev/join/<code>` (or types it): the
   `redeem_invite` Edge Function answers `202 {requested: true, request_id,
   coach}` and a join request waits for the coach.
4. The coach accepts (`coach_join_request_decide`): a trainee membership in
   the space, or the old one re-activated for someone who comes back. The
   coach sees only workouts from the current stay.
5. A client can share solo workouts (`set_coach_sharing`, from the moment it
   is turned on) and can leave at any time (`leave_gym`); the coach can't
   leave their own space and uses `close_coaching` instead.

## Privacy and security
- One coach never sees another coach's clients; a gym's staff never see
  coaching data; a client who leaves disappears for the coach at once
  (pgTAP `online_coaching.test.sql`, `coach_spaces_rls`, `coach_join_requests_rls`).
- The phone a coach types for a client (`contact_phone`) is in no grant:
  only `coach_clients` (the coach) returns it. The privacy policy update ships
  with C1b, the first place it can be typed.
- No analytics on the server. App events are listed in the spec §13 and move
  here when C1c is built.

## Decisions & edge cases
See the spec, §5 (D1–D14), §8 (access table) and §15 (review log).
`coach_spaces` replaced the spec r2's `gyms.coach_settings` jsonb (typed
columns, no new grants on `gyms`).

## Analytics events
None yet (C1c adds them).
