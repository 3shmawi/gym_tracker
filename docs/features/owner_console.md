# Feature: owner console

A private web app where the owner of Azm manages every gym and coach.
Spec: [designs/owner_console.md](../designs/owner_console.md) (approved 2026-12-27).
It is built in small PRs (spec §14).

> **Status: PR 1 built (database only).** No route, no screen and no admin row
> exist yet, so nobody can sign in.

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
| `owner_auth_failures` | Failures without a session: one row per address hash, kind and hour, at most 20,000 rows |
| `owner_audit` | The audit log. Rows are added, never changed or deleted |
| `owner_session_check(token_hash, kind, change)` | The check every owner function starts with: `ok`, `no_session`, `second_passkey` or `blocked` |
| `owner_audit_verify()` | The first broken row (empty = the chain is whole), the last number and the last hash |
| `purge_owner_auth()` | Daily at 04:37 UTC: challenges after 1 day; sessions, codes and failures after 30 days. Never the audit log |

- **Limits:** a full session ends after 15 idle minutes or 8 hours, an enrolment after 30 minutes.
- **The audit chain:** a trigger sets the number, the time and both hashes, whatever the insert says. A lock makes writers wait
  for each other. Rows cut from the end leave a whole chain, so the daily email of PR 2 will carry the last number and hash.

## Tests

`supabase/tests/owner_console.test.sql`: seven roles against every owner table and function, the chain (changed, removed and forged
rows), each side of every session limit, the change block, the cap and the clean-up. The lists of tables and functions come from the
database, so a new `owner_` table is tested by default (update the expected count).

## To undo PR 1

A new migration that drops the seven tables and the functions above, and puts back `schedule_maintenance()` from 0064. Then unschedule
the job: `select cron.unschedule('purge-owner-auth');`. Nothing else uses them.

## Analytics

None, by design (spec §17).

## Demo & post

None. This is a private tool, not a feature for users.
