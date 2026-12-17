# Design: safe desk pairing (the desk makes its own key)

Status: approved by the owner · 2026-12-17 · extends docs/designs/gym_desk.md §6.2
v1 (a two-step start/confirm) was dropped after review: it needed a new table,
route and state, and a late retry could still delete the only working key.

## 1. Problem

`desk_api` route `pair` makes the desk key on the server and, in one
transaction, marks the code used, retires the gym's active desk, rotates the
backup key and creates the new `gym_desks` row. The new PC saves the key only
*after* the answer arrives. If the answer is lost, the app closes, or the
secret store fails in between:

- the working reception PC is already retired, and
- the new PC holds no key, and a retry says `code_used`.

The gym has no working desk until the owner makes a new code. On 2026-12-17
the Mac test hit this (every code was spent). PR #230 covers only the
secret-store case.

## 2. Goals

- A PC never ends up "paired on the server, keyless on the PC".
- A retry after any failure (lost answer, crash, restart, PC off for days)
  finishes the pairing it started, with the same code. A new code is never
  needed for that.
- Nothing new is allowed to anyone: no new table, route or desk state.
- Installed `desk-v0.1.0` keeps pairing as today.

## 3. Design

### 3.1 The desk makes the key and saves it first

In `desksync/pairing.ts` `pair()`:

1. Refuse when already paired (unchanged).
2. Read `desk_key` from the secret store (this also proves the store works,
   PR #230). If there is none, make one: 32 bytes from
   `crypto.getRandomValues`, base64url (43 chars, the format `desk_api`
   already accepts), and **save it before anything else**. A key left over
   from an unfinished attempt is reused.
3. Call `pair` with `{code, device_name, key_hash}`: the hex SHA-256 of the
   key (`crypto.subtle`). The key itself is never sent during pairing.
4. On success: save `backup_keys` and meta as today, `desk_id` last (the
   "paired" marker).
5. On `409 key_in_use` (see 3.2): delete the key, make a new one, retry once.
6. On every other failure, keep the key. A later try reuses it.
7. If the answer still carries a `desk_key` (a server from before this change), that key is saved instead: the server hashed that one.

Before pairing, nothing reads `desk_key`: the syncer and the API run only
when `desk_id` is set (sync.ts:215/227).

### 3.2 Server: `desk_pair` with a key hash

The handler passes the desk's `key_hash` to `desk_pair` (the function
already takes `p_key_hash`, 0035:1354) and returns no `desk_key`. Without
`key_hash` (old desks) the handler makes the key as today and returns it.

`desk_pair` gets one new check **first**, after the format checks and under
its existing lock:

- **The key hash already belongs to an `active` desk** → return success for
  that desk (`desk_id`, gym, full keyring, `has_snapshot`), whatever the
  code. Nothing is retired, rotated, marked or alerted again. This is a
  retry of a pairing that already happened. A holder of an active desk's key
  can already call `status` and get new keys, so this grants nothing new.
  There is no time limit, so a PC that was off for days still finishes.
- **The key hash belongs to a retired or revoked desk** → `key_in_use`
  (409). The desk makes a fresh key (3.1 step 5). It never brings an old
  desk back.
- Otherwise: today's flow, unchanged (throttle, code checks, retire, rotate,
  insert with the desk's `key_hash`, mark used, alert).

An idempotent success counts as an `ok` attempt for the throttle.

### 3.3 Cases

| What happened | Result |
|---|---|
| Secret store broken | Fails at step 2; nothing spent (as PR #230) |
| Answer lost / app closed after the server paired | Retry (same or any code) → same desk, success |
| Same, PC off for a week | Same: success (no time limit) |
| Wrong / expired / used code, nothing paired | Error as today; the saved key is reused next time |
| Paired with code A (answer lost), then owner makes code B and PC sends B | Success for A's desk; B stays unused and expires |
| Two PCs with the same code | Different keys: the first wins, the second gets `code_used` (as today) |
| Old desk's key from a wiped install | `key_in_use` → new key, normal pairing |

### 3.4 What does not change

The code (8 chars, 10 min, single use, HMAC), the throttle, the owner PIN
step, the restore, routes and desk states (§6.2 table), `desk_revoke`,
alerts and activity kinds, the owner web pairing card and the reports.

## 4. Security and data

- **Secrets**: the desk key never crosses the network during pairing (only
  its hash). It is in the secret store from before the server sees anything.
  It is never logged, and Sentry and analytics get error codes only.
- **Server**: `desk_pair` stays `security definer`, `search_path = ''`,
  executable by `service_role` only. No new table, so no new RLS. One
  migration replaces the function (`create or replace`).
- **Abuse**: the idempotent branch needs a key whose hash is an active
  desk's. Guessing one is guessing 256 random bits. A code holder gains
  nothing new.
- **Key quality**: `crypto.getRandomValues` in WebView2 / WKWebView is a
  CSPRNG. The handler still checks the hash format.

## 5. Tests

- **pgTAP**: a new pair with `key_hash` stores it. A second call with the
  same hash (same code, or another well-formed code, even unknown) returns the same desk
  and does not rotate, retire or alert again. A hash of a retired or revoked
  desk gives `key_in_use`. A legacy call (handler-made key) is unchanged.
  `anon` and `authenticated` still can't execute `desk_pair`.
- **`desk_api` handler**: `key_hash` is passed through and no `desk_key` is
  returned. A malformed hash gives `bad_request`. `key_in_use` maps to 409.
  The legacy body still returns a key.
- **Desk unit**: the key is saved before `pair` is called. A lost answer
  then a retry gives one desk. `key_in_use` makes a new key once. A store
  failure spends nothing. An existing key is reused.
- **Desk UI**: unchanged screens. The retry after `error` / `offline`
  succeeds.

## 6. Rollout

1. Migration `0049_desk_pair_key_hash.sql` + `desk_api` deploy on merge.
   Old desks are unaffected: they send no `key_hash`.
2. The next desk release uses it.
3. Later: drop the server-made-key path once no desk older than that release
   pairs (`gym_desks.app_version`, 0041).

## 7. Open question for the owner

None blocking. Is "a retry with a different code finishes the first pairing"
(3.3 row 5) acceptable? The alternative is to require the same code, which
fails after the retention job deletes it a day later.
