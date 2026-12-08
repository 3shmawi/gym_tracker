# Review sign-in: a reusable login for App Review

> Status: **approved by the owner 2026-12-08** (the owner owns Azm Demo Gym).
> Reviewed by two fresh reviewers (design/security and codebase accuracy);
> their findings are folded in (§12).
> Docs checked 2026-12-08:
> - Google Play Console help "Provide login credentials" (answer 15748846):
>   reviewer sign-in must be reusable, always available, work from any
>   location, and get past one-time codes.
> - Supabase "Test auth flows": fixed codes exist only for test **phone**
>   numbers, never for email.
> - Supabase JS reference: `auth.admin.generateLink` returns
>   `properties.hashed_token`; `auth.verifyOtp({ type, token_hash })`
>   exchanges it for a session.
>
> Re-check all three on the day the build starts.

## 1. Problem

Play rejected 0.75.0 (157): "access restricted, no login details".
- The reviewer reached **Back up my training** (`/backup`, behind
  `training_backup`).
- That screen signs in with an email and a 6-digit code (`sendCode` /
  `verifyCode` in `lib/features/gym/data/repositories/supabase_account_repository.dart`).
- The code goes to an inbox the reviewer can't open, and Supabase can't pin
  a fixed code for an email.
- Our App access answer (`store/play_app_content.json`) covers only solo
  mode and the demo gym invite code.

Apple asks the same (guideline 2.1, demo account), so one fix serves both
stores.

## 2. Goal and non-goals

**Goal:** a reviewer types one email and one code from the review notes and
gets a **real** session. Backup, restore, profile and delete account then
work exactly as they do for users.

**Non-goals:**
- No mock session in the app. Backup must behave as in production, or we
  risk a "misleading app" finding.
- No password sign-in, for anyone.
- No change to the normal email-code flow, and no new screen: the existing
  email and code fields are reused.

## 3. How it works

```
App (/backup)                    Edge Function review_sign_in      Database (SQL)             Supabase Auth
 email typed ── start{email} ──► is it the review email,       ──► review_sign_in_start()
                                  and is a code set?
   ◄── {review:false} ─ normal signInWithOtp (unchanged)
   ◄── {review:true}  ─ no email sent; show the code field
 code typed ── verify{email,code} ─►                           ──► review_sign_in_check()
                                                                   (throttle, HMAC, compare)
                                   match → user id ──────────────────────────────────────► admin.generateLink
                                                                                            → hashed_token
                                                                                            verifyOtp → session
 setSession(refresh token) ◄── {access_token, refresh_token}
```

1. **Start: no PostHog in the path.** `sendCode` first calls
   `review_sign_in` with `{action:'start', email}`.
   - The function answers `{review:true}` only when the email equals the
     stored review email **and** a code is set. Every other case answers
     `{review:false}`, same status, same body shape.
   - `{review:false}`: the app continues with the normal `signInWithOtp`.
     If the function can't be reached, the app also continues normally, so a
     normal user is never blocked.
   - `{review:true}`: no email is sent; the screen moves to the code field
     as it always does.
   - Why not a PostHog flag payload (the first idea): flags are off when
     analytics is declined (`FeatureFlags.isEnabled` returns false when
     `Analytics.isEnabled` is false), fail when PostHog is blocked or slow,
     and support only booleans today. A reviewer who declines analytics
     would get the normal flow and no email: rejected again. The server is
     the one switch: no code set = path off.
   - Cost: one small extra request per sign-in. The review email is already
     public (it's in the store notes), so revealing that it's special is
     accepted.
   - Order in `sendCode`: the review check runs **before** the
     anonymous-member branch (`updateUser`). A reviewer who joined the demo
     gym anonymously first loses that anonymous session when signing in.
     That's fine for a demo.
2. **Verify.** `verifyCode` for a `review:true` email calls
   `{action:'verify', email, code}` instead of `verifyOTP`.
   - The function calls the SQL function
     `public.review_sign_in_check(p_email, p_code, p_ip_hash)` (security
     definer, `service_role` only), built like `redeem_invite_core`
     (`0006_gym_invites.sql`):
     - rejects bodies with email > 254 or code > 64 characters before any
       database work (in `validate.ts`);
     - throttle: 5 wrong codes per hour per IP hash, and 100 wrong codes per
       hour in total. Only failures count, so there is no lockout of the
       real reviewer. The counter insert runs in the same transaction as the
       check;
     - HMAC: `private.hash_invite_code(code)` (HMAC with the database-side
       pepper) compared to the stored `code_hmac`. The pepper never leaves
       the database;
     - returns the stored `user_id` on a match, else a result word.
   - Only after a match, the function looks up that **user id** (never the
     email) with `auth.admin.getUserById`, then calls
     `auth.admin.generateLink({ type: 'magiclink', email: user.email })` →
     `auth.verifyOtp({ type: 'magiclink', token_hash })`.
   - It returns only `{ access_token, refresh_token }`.
   - No code path reaches `generateLink` without a match; a test proves it.
3. **App.** `auth.setSession(refreshToken)`, then the existing after-sign-in
   steps (`gym_after_sign_in.dart`, backup restore) run unchanged.
   `FunctionException`s map to the same failures the code screen already
   shows (wrong code, too many tries, offline).
4. **Responses** follow `redeem_invite`'s shape `{ok:false, error}`:
   - `wrong` and `off`: 401;
   - `throttled`: 429 with `retry-after: 600`;
   - `error` (for example `hashed_token` missing): 500, and reported to
     Sentry without the code, email or token.

## 4. Data and access (migration `0034_review_sign_in.sql`)

**`public.review_sign_in`**, one row:

| column | type | note |
|---|---|---|
| `id` | `boolean primary key default true check (id)` | single row |
| `user_id` | `uuid not null references auth.users` | the review account |
| `email` | `text not null` | lower case; the start check compares to it |
| `code_hmac` | `text` | null = path off |
| `rotated_at` | `timestamptz` | |
| `rotated_by` | `uuid` | audit |

**`public.review_sign_in_attempts`**: `id`, `ip_hash`, `ok`, `at`.
- `invite_attempts` can't be reused: it needs an `auth_user_id` and has no
  session here.
- Purged after 30 days by extending `purge_invite_attempts()`.

**Access**
- Both tables: RLS on, **no** policies, so `anon` and `authenticated`
  can't touch them. Only `service_role` functions read them.
- `private.generate_review_code()`: **12 characters** from the invite
  alphabet (31 symbols, about 59 bits). Invite codes are 6 characters
  (about 30 bits), too short for a code that never expires.
- `public.admin_rotate_review_code()` and `public.admin_disable_review_code()`
  (security definer):
  - allowed only for the **owner** (`private.i_own`, not captains) of the
    gym marked `is_demo`, and never for `review_sign_in.user_id` itself;
  - rotate stores the new HMAC and returns the plain code **once**;
  - both also delete the review user's rows in `auth.sessions` and `auth.refresh_tokens`,
    so old sessions stop working (verify on staging that this signs the
    user out; fallback: the Edge Function calls
    `auth.admin.signOut(user_id, 'global')`);
  - both wipe the review account's backup data (below).

**Wiping the review account's data**
- It happens on rotate, not nightly, so a review that runs for days keeps
  its data.
- It deletes, by the review user's `person_id`:
  - `workout_sessions` where `gym_id is null`;
  - `personal_plans`, `personal_state` and `personal_notes`.
- Its demo-gym data is still wiped nightly by `wipe_demo_data()`
  (02:43 UTC). That job is unchanged.

**Review account**
- A **trainee** of Azm Demo Gym (never owner or captain), created by hand
  once per environment.

**`is_demo`**
- Check that users can't set `is_demo` (the column grants in
  `0005_gym_accounts.sql`); a pgTAP test pins it.

## 5. Rotating the code: owner dashboard

**Settings page** (`dashboard/src/pages/SettingsPage.tsx`): a **Review
sign-in** section, shown only to the owner of the `is_demo` gym. It:
- shows the review email and the last rotation date;
- **New code** → `admin_rotate_review_code()`, shows the code once with
  Copy, and warns that the old code, its sessions and its backup data go;
- **Turn off** → `admin_disable_review_code()`.

**Files**
- `dashboard/src/gyms/settings.ts`: read `is_demo` (add it to the column
  grant if missing) and the two RPC wrappers.
- `dashboard/test/settings.test.ts` and the settings e2e spec.
- Design board: one new board on the dashboard canvas before building.

The code is never stored, logged or sent to analytics by the dashboard.

## 6. Edge Function `review_sign_in`

- Same structure as `redeem_invite`: `index.ts`, `handler.ts` with `Deps`
  injection, `validate.ts`, `readJsonBody`, `deno.json` and `deno.lock`
  with **pinned** supabase-js.
- `supabase/config.toml`: `[functions.review_sign_in] verify_jwt = false`,
  because it's called before any session exists. That makes it a public
  endpoint: hence the size caps and the throttle in SQL.
- CI (`.github/workflows/ci.yml`): add it to the Deno test and deploy loops.
- Add a contract test against local Supabase, which fails if
  `generateLink` stops returning `hashed_token`.
- No password fallback: if the shape changes, the function returns `error`
  and we fix it.

## 7. Store texts and docs

- `store/play_app_content.json` → `app_access`: a second instruction set,
  "Back up my training (optional sign-in)": "Settings → Back up my training
  → email `<REVIEW_EMAIL>` → code `<REVIEW_CODE>`".
  - Check that `store/tools/app_content.html` renders two sets.
- `store/ios/review_information/notes.txt`: the same lines, with
  placeholders.
- The real values go only in Play Console and App Store Connect, never in
  the repo, a PR, a chat or a log.
- `docs/release.md` → "Demo gym for App Review": add "rotate the review
  code in the dashboard" to the per-submission steps.
- `docs/security.md`: the endpoint, the throttle and the secrets map (§8).
- `docs/features/backup.md`: the flow and the analytics event.

## 8. Secrets and data map

| Item | Where it lives | Never in |
|---|---|---|
| Review code (plain) | dashboard screen once, the two store consoles | repo, logs, analytics, Sentry, chat, PRs |
| Code HMAC and pepper | database only | the function, the app, logs |
| Review email | review table, store consoles | the app binary |
| Session tokens | function response → the app's session storage | logs, analytics, Sentry |
| Service role key | Edge Function env (Supabase-managed) | app, repo, CI logs |
| IP | only as a hash in `review_sign_in_attempts`, 30 days | anywhere in plain form |

## 9. Analytics and monitoring

- `review_sign_in_attempted`, with `result`: `ok` | `wrong` | `throttled` |
  `off` | `error`. No email and no code.
- The function logs only the result word.
- A weekly check (existing Supabase logs): alert when `throttled` results
  rise.

## 10. Tests

**Unit (app)**
- `review:false` → `signInWithOtp` called.
- `review:true` → no `signInWithOtp`; verify calls the function, then
  `setSession`.
- Function unreachable → normal path.
- The check comes before the anonymous branch.
- Hostile emails (empty, 300 characters, SQL-like text) → normal path.
- Each `FunctionException` maps to the right failure.

**Edge Function (`handler.test.ts`)**
- Non-review email → `review:false`.
- Path off → `review:false` on start, 401 `off` on verify.
- Wrong code → 401 `wrong`; 6th wrong code from one IP in an hour → 429.
- Oversized body → 400 before any database call.
- Right code → 200 with exactly the two tokens.
- `generateLink` never called without a match.
- Missing `hashed_token` → 500 `error`.
- Nothing logged but the result word.

**pgTAP `supabase/tests/review_sign_in.test.sql`**
- `anon` and `authenticated` can't select, insert, update or delete either
  table.
- A captain of the demo gym, the owner of a normal gym, and the review user
  itself can't rotate or disable; the demo gym's owner can.
- The returned code checks against the stored HMAC.
- Rotate clears the review user's sessions and backup rows.
- Users can't set `is_demo`.
- The throttle counts only failures.
- Update `invite_attempts_rls.test.sql` if the purge function changes.

**Security**
- Extend `test/security/gym_account_app_test.dart` (new event and
  property) and `supabase_backend_test.dart` (new table has RLS, function
  registered).
- No review email or code in source, native or website files.

**Integration**
- On staging, **Android and iOS**: Settings → Back up → review email →
  code → signed in → backup on → restore on a fresh install.

## 11. Rollout

1. Merge the migration, function, app and dashboard changes. No code is
   set, so the path is off.
2. Per environment (staging, then prod):
   - create the review account in Supabase Auth;
   - make it a trainee of Azm Demo Gym;
   - insert the table row with its `user_id` and email.
3. Rotate the code from the dashboard. Test it on staging, Android and iOS.
4. Put the email and code in Play Console → App content → App access, and
   in App Store Connect → App Review notes. Resubmit.
5. Rotate before each submission, and turn it off when no review is
   pending.

## 12. Alternatives considered

| Option | Why not |
|---|---|
| Mock sign-in in the app (no Supabase) | Backup would do nothing for the reviewer: "misleading" risk, and Google can test backup. |
| PostHog flag payload for the review email | Off when analytics is declined, and PostHog may be blocked or slow: fails Google's "always available". The server check replaces it. |
| A password on the review account | Needs a password field in the app, plus making sure no other account can use password sign-in. A short password would also rely only on Supabase's own rate limits. The custom path keeps one sign-in screen and our own throttle. |
| Rotating by script (as the demo invite) | Works, but you asked for the dashboard. The RPCs allow the script too if the dashboard is down. |

## 13. Decisions

- The owner of Azm Demo Gym is the app owner, so the dashboard section is theirs (answered 2026-12-08).
