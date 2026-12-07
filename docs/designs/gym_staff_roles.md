# Design: captains by email, their permissions and trainees, and the activity log

Status: Approved 2026-12-06. PR 1 shipped (0028, #162); PR 2 shipped (0030, #164, renumbered in #171); PR 3: 0031 activity log.

## 1. Problem
- A captain is added like a trainee (printed code, joins in the app with an
  anonymous account) and must then add an email in the app to sign in to the
  dashboard (`private.i_manage` counts permanent sessions only). That app
  screen is behind the `training_backup` flag (off), so captains can't open
  the dashboard.
- Every captain can do everything: no way to limit a captain, or to limit
  which trainees they see. Nobody sees who changed what.

## 2. Owner's decisions (2026-12-06)
- Four permissions (below). Per captain: **all trainees** or **only these**.
- Activity log: **owner only**. Reads are not logged (only changes).
- Captains join **by email only**; the code path for captains goes away.
- The owner trains with a **separate trainee membership** on the phone.

## 3. What people see
**Permissions** (owner sets them; presets "Plans & exercises only" and "Full
captain" = all four, which is what every captain has today):

| Permission | Lets the captain |
|---|---|
| `templates_exercises` | plan templates (make, edit, delete), exercise pictures, videos, sections |
| `members_view` | see in-scope trainees: list, plan, progress (read only) |
| `members_plans` | change in-scope trainees' plans, apply templates, copy plans (implies `members_view`; may *list* templates) |
| `members_manage` | add trainees, make join codes, change trainee permissions/names, end memberships (implies `members_view`) |

- **Scope**: `all trainees` or a list. A trainee outside the scope does not
  exist for that captain (list, plan, progress, sessions, invites). Trainees a
  scoped captain adds join their list. A trainee may be on several captains'
  lists. The owner edits lists from the captain's page or the trainee's page.
- Every captain (any permission) still sees the **name, role and status** of
  the owner and other captains (needed for "Last saved by …").
- Captains never touch owner or captain rows, never change a role, never
  change permissions or scopes (owner only).
- The **owner's own trainee membership** (Q6) is a normal trainee row: a
  captain with "all trainees" sees it. The trainee page shows "This is a
  staff member's training membership" so the owner can leave it out of
  scopes. (Accepted trade-off; tell the owner in the UI.)

**Adding a captain (no app, no code, no Edge Function):**
1. Owner: Members → Add a captain → name, email, permissions, scope → Save.
2. The dashboard shows a ready message to send by WhatsApp/email: "You were
   added as a captain of {gym}. Open https://azmm-dash.pages.dev and sign in
   with {email}." (copy button; nothing is emailed by us except the sign-in
   code).
3. The captain opens the dashboard, types the email, gets the usual 6-digit
   code (Supabase Magic Link template, already set up), signs in.
4. The dashboard shows **"{gym} added you as a captain — Accept / Decline"**
   (explicit consent; nothing is joined silently). Accept → active captain.
- Pending invites expire after **7 days**; *Resend* (resets the 7 days),
  *Revoke*. Expired ones show as "Invite expired".
- Sign-in change: the dashboard's `signInWithOtp` uses `shouldCreateUser:
  true` (Turnstile CAPTCHA already on), so a new email can get an account. A
  person with no gym and no invite sees the existing "No gym yet" page. This
  is the same as the app's backup sign-in.

**Activity page** (owner only): newest first, 50 per page, filters (person,
kind, member, date), empty/loading/error/offline, both languages. Kept 365 days.

## 4. Backend — one migration per PR
### PR 1 — `0028_staff_permissions.sql`
- Columns on `memberships`: `staff_permissions text[]` and `all_trainees
  boolean`. Check: captains have a non-null array (possibly empty) ⊆ the 4
  values with the implications; non-captains have null / null.
- Trigger `memberships_staff_shape` (BEFORE INSERT/UPDATE): role becomes
  captain with null → all four + `all_trainees = true`; role leaves captain →
  both null and its `captain_trainees` rows deleted.
- Backfill: every captain row (any status) gets all four, `all_trainees =
  true`, *before* the check is validated (`not valid` then `validate`).
- `alter table memberships add unique (gym_id, id)`; table
  `captain_trainees (gym_id, captain_membership_id, trainee_membership_id,
  created_at, primary key (captain_membership_id, trainee_membership_id))`,
  composite FKs `(gym_id, …) → memberships (gym_id, id) on delete cascade`,
  trigger checking roles captain / trainee. RLS on: owner reads/writes; a
  captain reads their own rows. `revoke all … from anon, authenticated`, then
  explicit grants.
- **Column grants on `memberships`**: `revoke select` then `grant select
  (<every existing column>, staff_permissions, all_trainees)`; the staff
  columns are **not** in insert/update grants: the owner changes them with
  `set_staff_access(p_membership uuid, p_permissions text[], p_all_trainees
  boolean, p_trainees uuid[])` (owner only, `22023 invalid_permissions`,
  `42501 forbidden`). All current readers name their columns (checked: app,
  dashboard), so nothing breaks.
- Helpers (security definer, `search_path=''`, executable by authenticated +
  service_role only):
  - `private.can(p_gym uuid, p_perm text)`: permanent session; owner → true;
    active captain → `p_perm = any(staff_permissions)`; unknown `p_perm` →
    raises `22023`.
  - `private.can_for(p_perm text, p_target uuid)`: reads gym and role **from
    the target membership** (never a passed gym id); owner of that gym → true;
    captain → only if the target's role is `trainee`, `can(gym, p_perm)`, and
    (`all_trainees` or a `captain_trainees` row).
  - `private.visible_trainees(p_gym uuid, p_perm text)` returns a set of
    membership ids (used as `membership_id in (select …)` on big tables,
    e.g. `workout_sessions` behind the progress views).
- **Re-pointing table** (every current use of `i_manage`, `i_manage_role`,
  `i_manage_membership`; pgTAP proves none is left, like
  `gym_settings_owner_only.test.sql:47-52`):

| Where (migration:line) | New rule |
|---|---|
| memberships select "managers read gym memberships" (0005:212) | owner: all rows; captain: staff rows (id, name, role, status visible anyway by the column list) + trainees with `can_for('members_view', id)` |
| memberships insert (0005:217) | owner only, `role = 'trainee'` (captains come from `invite_captain`, PR 2); captains add through `add_trainee(...)` RPC |
| memberships update (0005:226) | owner: any; captain: `can_for('members_manage', id)` in USING **and** WITH CHECK `role = 'trainee'` (no role change) |
| `private.i_manage_membership` / invites select (0006:146) | `can_for('members_view', membership_id)` |
| `create_invite` (0006:233) | `join`: `can_for('members_manage')`; `recover`: see §6 |
| `revoke_invite` (0006:287) | `can_for('members_manage')` |
| demo invites (0010:52) | owner only |
| `private.can_read_plan` (0007:33) | self, or `can_for('members_view')` |
| `save_plan` manager branch (0007:221) | `can_for('members_plans')` |
| `private.can_read_member_sessions` (0009:182) | self, or membership in `visible_trainees(gym,'members_view')` (owner: all) |
| progress views (0012, security_invoker) | follow from the rows above; no change |
| `plan_templates` select (0019:95) | `can(templates_exercises) or can(members_plans)`; insert/update/delete: `can(templates_exercises)` |
| `apply_plan_template` (0019:148) | `can_for('members_plans', target)` + template in the same gym |
| `gym_exercise_images` / `set_gym_exercise_images` (0015:137) and `gym_exercise_videos` (0017) | `can(templates_exercises)` (pre-check and policies agree) |
| new `add_trainee(p_gym, p_name, flags…) returns uuid` | `can(members_manage)`; inserts the trainee and, for a scoped captain, the `captain_trainees` row, in one transaction (fixes INSERT…RETURNING being refused by the select policy) |
| new `gym_custom_exercises(p_gym) returns table(id, name_ar, name_en)` | `can(templates_exercises)`; replaces the dashboard reading every plan body (a templates-only captain keeps "written by you" exercises) |

  `i_manage` / `i_manage_role` are dropped at the end of the migration.
- Dashboard (PR 1): `GymsRepository` reads `role, staff_permissions,
  all_trainees`; `ManagedGym.permissions`; menus, buttons and routes follow
  them (missing → not found); landing: Members, else Exercises, else "no
  access yet". Captain page (owner): permissions + scope editor. Errors
  `42703`/`PGRST204`/`42P01` on the new parts → treated as "not there yet"
  (deploy race: Cloudflare and Supabase deploy separately).

### PR 2 — `0030_captain_email_invites.sql`
- `create extension if not exists citext with schema extensions`; columns
  `invited_email extensions.citext`, `invite_sent_at`, `invite_expires_at`
  (set only on pending captain rows; unique `(gym_id, invited_email) where
  status = 'pending'`). **Not** in the select grant.
- `invite_captain(p_gym, p_name, p_email, p_permissions, p_all_trainees,
  p_trainees) returns uuid` — owner only; errors `invalid_email`,
  `invalid_name`, `invalid_permissions` (22023), `already_invited`,
  `already_member` (23505), `too_many_pending_invites` (23514; 20 per gym),
  limit 30 invites/resends per gym per day.
- `captain_invites(p_gym)` — owner only: email, sent, expires.
- `resend_captain_invite(p_membership)`, `revoke_captain_invite(p_membership)`
  (→ `ended`, email nulled).
- `my_captain_invites()` — for the signed-in person: gym name, inviter's
  name, expiry. Reads the email from `auth.users` for `auth.uid()`; requires
  `email_confirmed_at is not null` and `is_anonymous = false`. Never trusts a
  JWT claim or a parameter.
- `answer_captain_invite(p_membership, p_accept boolean)` — same checks;
  creates the `people` row like `ensure_person`; a conflict with an existing
  membership in that gym → `already_member` for that row only.
- Q4: insert policy refuses `role = 'captain'`; `create_invite('join')`
  refuses captain rows (`22023 invalid_membership`); the migration revokes
  unused join codes of pending captain rows. Existing code-joined captains
  (anonymous, can't use the dashboard) stay; the owner may revoke them and
  invite by email.
- Dashboard: Add-a-captain by email, invite message to copy, pending list
  with Resend/Revoke, the Accept/Decline screen after sign-in,
  `shouldCreateUser: true`.
- Before merge: privacy policy and terms (captain emails, the activity log),
  `store_pages_test.dart` updated.

### PR 3 — `<next free number>_gym_activity.sql` (0029–0031 are taken)
- `gym_activity (id bigint identity, gym_id → gyms on delete cascade, at,
  actor_membership_id → memberships on delete set null, actor_role,
  kind text check in (...), target_membership_id → memberships on delete set
  null, details jsonb check (octet_length(details::text) <= 2048))`, index
  `(gym_id, at desc, id desc)`. RLS on, select `private.i_own(gym_id)`;
  `revoke all (incl. truncate) from anon, authenticated`; `grant select` only.
- Kinds and details (ids and counts only, no names, emails or codes):
  `member_added`, `member_ended`, `member_permissions_changed`,
  `staff_access_changed {permissions, all_trainees, trainees_added,
  trainees_removed}`, `captain_invited`, `captain_invite_revoked`,
  `captain_joined`, `plan_saved {days, exercises_changed}`,
  `plan_template_applied {template_id}`, `template_created|updated|deleted`,
  `exercise_pictures_saved {exercise_id, count}`,
  `exercise_video_set|removed {exercise_id}`, `invite_created {kind}`,
  `invite_revoked`, `gym_settings_changed {fields}`.
- Written from the RPCs and statement-level triggers (one row per action, not
  per row): `apply_plan_template` writes one row and suppresses `save_plan`'s
  with `set_config('azm.activity_suppress','on',true)`. No row when there is
  no actor person (service role, nightly demo wipe) or for the demo gym.
  Trainees editing their own plan are **not** logged.
- `purge_gym_activity()` (> 365 days), added to `schedule_maintenance()`;
  release step: run `select public.schedule_maintenance();` again.
- Honest limit: tamper-proof against dashboard users, not against the
  service role.

## 5. Tests
- pgTAP files: `staff_permissions.test.sql`, `captain_trainees_rls.test.sql`,
  `captain_invites.test.sql`, `gym_activity_rls.test.sql`; matrix: 4
  permissions × {without, with, with but trainee out of scope} × every row of
  the table in §4; role transitions; a captain cannot change any `role`, its
  own row, owner or captain rows; scoped `add_trainee` then read back and make
  a code; `select *` on memberships fails; `invited_email` hidden from
  captains, trainees and the invitee before answering; claim refused for
  anonymous and unconfirmed; case-insensitive email; expired; conflict;
  idempotent; activity: one row per action, none for service role/demo,
  set-null after account deletion, owner-only read, nobody writes.
- Dashboard: unit + e2e for permission/scope editor, route guards per
  permission, invite flow, Accept/Decline, Activity page (states, paging,
  filters), axe in English light and Arabic dark.

## 6. Fix now, before this design (security, found by the review)
A **recovery code** moves the whole person (`people.auth_user_id`) to the
phone that redeems it (0010:225-244). For a trainee who added an email in the
app, that person also owns their personal backup and notes, which no gym may
see. Today any captain can make a recovery code for any trainee and redeem it
on their own phone. Fix (separate small PR, migration + pgTAP): `recover`
only for `role = 'trainee'` rows whose auth user is **anonymous**; people with
an email get back in by signing in with that email. Owner and captains with
`members_manage` keep making recovery codes for anonymous trainees.

## 7. Open question
- None blocking. (Q5 answered by default: reads are not logged.)
