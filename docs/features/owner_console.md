# Feature: owner console

A private web app where the owner of Azm manages every gym and coach.
Spec: [designs/owner_console.md](../designs/owner_console.md) (approved 2026-12-27).
It is built in small PRs (spec §14).

> **Status: PR 2 built (sign-in server).** The database and the Edge Function
> `owner_api` exist. There is no page and no admin row yet, so nobody can sign in.
> The function is off until the owner turns it on.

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
  for each other. Rows cut from the end leave a whole chain, so the daily email of PR 2 will carry the last number and hash.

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
- A session closes at its 20th refused action. Refusals are written to the audit log.
- On the routes that check a signature, the session is looked up first. A made-up token costs no signature check.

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
| `confirm_options` | `{action, params}` | full | `options`. Actions: `add_passkey` `{}`, `revoke_passkey` `{passkey_id}`, `sign_out_everywhere` `{}` |
| `revoke_passkey` | `{passkey_id, confirm}` | full | |
| `sign_out_everywhere` | `{confirm}` | full | |
| `sign_out` | `{}` | any | |
| `security` | `{}` | full | `passkeys`, `sessions`, `log`, `blocked`, `blocked_until`, `alerts_failing` |
| `admin_mail` | ignored | `x-desk-admin` | `sent`, `failed`, `mail` (`ready` or `not_configured`) |

Errors are `{ok:false, error}`: `invalid` 400; `no_session`, `refused` 401; `forbidden_origin`, `not_confirmed`, `blocked`,
`second_passkey` 403; `not_found`, `passkey_not_found` 404; 405; `same_passkey`, `too_many`, `last_two` 409; 415; `throttled` 429; `error` 500.

## Setup (the owner, once)

1. In [Brevo](https://app.brevo.com), verify a sender address and make an API key.
2. `gh secret set OWNER_MAIL_KEY` (the Brevo key) and `gh secret set OWNER_MAIL_FROM` (the verified sender address).
3. `gh variable set OWNER_API_ENABLED --body true`, then run **Supabase deploy** (Actions → Run workflow).
4. `DESK_ADMIN_TOKEN` is already used by other workflows; `owner-mail.yml` needs it too.

The first one-time code is made after PR 3, because there is no page to type it into yet. It is made in the Supabase SQL editor:
`select private.owner_new_code('you@example.com');` with your own email. It works once, for 15 minutes.

- **After a recovery**, delete the old passkeys from your devices. The date in the passkey's name (`Azm owner 2026-12-27`) tells
  the old ones from the new ones.
- **End a change block** left by an unfinished recovery: `select private.owner_lift_block();`
- **Change the admin email**, in the SQL editor: `update private.owner_admins set email = 'new@example.com';` (lower case).

## Tests

`supabase/functions/owner_api/*.test.ts` (`deno test --frozen --no-prompt`): a software passkey with real signatures runs the real
library against a fake database. `supabase/tests/owner_console_sign_in.test.sql`: who may call the functions, setup, codes, sign-in,
confirmations, recovery, the 20 refusals, the lock order (the admin row first), the audit log, no secret stored as it is, and the
emails. `test/security/supabase_backend_test.dart`: the
static guards of the function.

`supabase/tests/owner_console.test.sql`: seven roles against every owner table and function, the chain (changed, removed and forged
rows), each side of every session limit, the change block, the cap of 2,000 failures an hour and the clean-up (failures after 2 days). The lists of tables and functions come from the
database, so a new `owner_` table is tested by default (update the expected count).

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
