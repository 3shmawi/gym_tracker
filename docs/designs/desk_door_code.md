# Desk door check-in QR

Status: built (migration `0050_desk_door_code.sql`). Part of `gym_desk.md` §6.14.

## Why
Members check in from the Azm app by scanning the gym's QR at the door (`azm-checkin:<code>`, 16
characters from `private.generate_code`). A gym with nothing printed at the door can show the same
QR on the desk's check-in screen instead.

## Decision
The code hangs on a wall, so it is not a strong secret: its only job is "you are in the gym". The desk
may keep it locally. The server still stores only the HMAC (`gym_checkin_codes.code_hash`).

- **Where:** `desk_meta` key `door_code` (SQLite on this PC). Not the keyring (its allow-list stays the
  two names), never logged, never in analytics. The Sentry scrubber removes `azm-checkin:...`
  (`desk/monitoring.ts`). The encrypted backup may contain it.
- **Settings -> "QR الحضور"** (owner, or the owner PIN once for staff): "I have the printed code"
  (typed or scanned; `azm-checkin:` prefix optional, trimmed, upper-cased, 16 chars of the alphabet
  `ABCDEFGHJKMNPQRSTUVWXYZ23456789`; asked with `door_code_check`, saved only on a match) and "Make a
  new code" (confirm: the printed QR stops working; `door_code_rotate`).
- **Check-in screen:** button "Show check-in QR" opens a panel with the QR large and the caption.
  Open/closed is remembered (`door_panel_open`). Escape or Close hides it. No saved code: an empty
  state (the owner gets a button to Settings). When opened online the saved code is re-checked at most
  every 10 minutes (`door_code_checked_at`); a mismatch (the owner rotated on the web) clears it and
  says so.
- **Owner alert:** a rotate from the desk raises `door_code_changed` (check constraint in 0050, push
  text in `_shared/push_text.ts`, owner web label and icon).

## Server
- `public.desk_checkin_code_check(desk, code)` -> `ok | mismatch | none | not_active | throttled`.
  A code that is not shaped like a code is a `mismatch` and is not counted. 10 mismatches in 10 minutes
  per gym -> `throttled` (table `desk_door_code_attempts`, RLS on, no policies).
- `public.desk_checkin_code_rotate(desk)` -> `{result:'ok', code, rotated_at}` or `not_active`.
- service_role only. `desk_api` routes `door_code_check` (200 `{ok, match, none?}`, 403, 429) and
  `door_code_rotate`; the code is never logged.

## Tests
pgTAP `supabase/tests/desk_door_code.test.sql`; Deno `validate.test.ts`, `handler.test.ts`,
`push_text.test.ts`; Vitest `test/desksync/doorCode.test.ts`, `desk-settings`, `desk-checkin`,
`desk-monitoring`; Playwright `desk-settings.spec.ts`, `desk-a11y.spec.ts`.
