# C2b build spec: check-ins on the coach's web (dashboard)

Repo 3shmawi/gym_tracker. Worktree `/home/user/wt-c2b`, branch `claude/coach-c2b-web`, from the latest `origin/main` (has C2a: migration 0058, `coach_checkins`, RPCs). Read `CLAUDE.md`, then `docs/features/dashboard.md` → "Coaching spaces (C1b)" and `docs/features/online_coaching.md` → "Weekly check-ins (C2a, migration 0058)", and the design `docs/designs/online_coaching.md` §6.2, §6.5, §9.2 and §10. Do **not** commit or push. Report at the end.

Build on the C1b code in `dashboard/src/coaching/` (`coaching.ts` API with `guard`/`Result`, `CoachWeekView.tsx`, `ClientsView.tsx`, `week.ts`, `coachingText.ts`) and pages `ClientsPage.tsx`, `CoachWeekPage.tsx`, `MemberPage.tsx` (the client page in a coach space). Follow their patterns exactly (i18n `src/i18n/en.ts` + `ar.ts`, RTL, the state views loading / empty / error with retry / offline, Preact, vitest, Playwright e2e with the Supabase fixture in `e2e/fixtures/supabase.ts`). No new dependencies.

## 1. API (`src/coaching/checkins.ts`, new, or extend `coaching.ts` if it stays readable)
- `weekStates(gymId)` → rpc `coach_week_checkins(p_gym)` rows `{membership_id, week_start, due, state: 'submitted'|'open'|'not_yet'|'missed', checkin_id}`. Validate every row (uuid, date, state word); drop bad rows.
- `clientCheckins(membershipId, limit=12)` → `from('coach_checkins').select(<explicit column list>).eq('membership_id', id).order('week_start', desc).limit(n)`. Validate shapes (mood 1–5 etc.; body jsonb: only known numeric keys, as numbers; photo_ids uuids).
- `reply(checkinId, text)` → `reply_checkin`; `markSeen(checkinId)` → `mark_checkin_seen` (fire and forget when a check-in is opened and `seen_by_coach_at` is null); `setClientDay(membershipId, weekday|null)` → `set_checkin_day`; `setSpaceDay(gymId, weekday)` → `set_space_checkin_day`. Map error words (`not_found`, `invalid`, …) to existing failure kinds/messages; add new i18n messages where needed.
- `photoUrls(personId, photoIds)` → `supabase.storage.from('body-photos').createSignedUrls(['<person>/<photo>.jpg', …], 60)`. Only for ids from a validated check-in row and a validated person id; never log a URL or path; keep URLs in component state only (no cache, no localStorage); refetch on open. On error show a "Photo can't be shown" placeholder per photo.
- Real-time: the space's `gym:` topic kind `checkins` reloads the check-in views (see how C1b listens to `requests` / `members`).

## 2. This week (`CoachWeekView` / `CoachWeekPage`)
Add the check-in state per client and counts at the top: submitted / waiting (open) / not yet / missed. A submitted row links to the client's Check-ins tab opened at that week. Unseen submitted check-ins (seen_by_coach_at null) get a dot + "New" text (not colour alone).

## 3. Client page → "Check-ins" tab (coach space only)
- List newest first: week ("Week of <date>", the space's locale formatting used elsewhere), mood face + label (1–5 words in en/ar, not emoji alone), energy/sleep/hunger, adherence %, notes (text, preserve newlines, `dir="auto"`), body snapshot (weight and the other numbers present, units kg / cm / %; one decimal), photos (0–3 thumbnails from signed URLs, `alt` "Front/side photo, week of …" — pose isn't stored on the check-in, so "Photo 1/2/3"; click opens a larger view in a dialog with Escape/close, focus trap like existing dialogs), "Shared body numbers removed by the client" when entry/body are null but were never…(simply: show nothing when null).
- Planned vs logged workouts of that week: reuse what C1b's This week computes from the plan and `workout_sessions` for that membership (read `week.ts`); show "Logged 3 of 4 planned".
- Reply box under each check-in: textarea 1–1000 characters with a counter, Save; existing reply shown with "Edit". Refuse empty; trim. Show errors inline. Opening the tab marks the newest unseen check-in seen.
- Check-in day: a select (Saturday…Friday, "Space default (<day>)") calling `set_checkin_day`.
- Empty state: "No check-ins yet. The first one opens on <day>."

## 4. Settings (coach space)
"Weekly check-in day" select for the space default (`set_space_checkin_day`), in the coach section C1b added.

## 5. Not in this PR
The coach's daily Web Push count ("3 check-ins waiting") needs the owner-alert machinery, which is tied to desks; leave it for a later step and say so in the docs (`docs/features/online_coaching.md` status: C2b done without it, a C2d row "coach's daily Web Push" next).

## 6. Tests
- vitest: API parsing (bad rows dropped, body keys filtered, wrong types), error mapping, photo URL call only with validated ids and expiry 60, no URL in any log (spy on console), real-time reload, views: counts, states, unseen marker, reply validation (empty, 1001, hostile strings render as text — `<img onerror>`, RTL override chars), day selects, empty/loading/error/offline states, Arabic + RTL rendering.
- Playwright e2e (`e2e/coaching.spec.ts` or a new `e2e/coach-checkins.spec.ts`): coach opens This week → sees counts → opens a client → Check-ins tab → reads a check-in with photos (fixture returns signed URLs to a local image) → replies → sees the reply. Desktop + mobile projects as the other specs.
- Run: `npm run typecheck`, `npm run lint`, `npx vitest run`, `npm run build` (needs `VITE_SUPABASE_URL=https://abcdefghijklmnopqrst.supabase.co VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_ci_placeholder_key`), and the Playwright specs you touched (chromium is preinstalled; `npx playwright test <spec>`). `npm ci` first if `node_modules` is missing.

## 7. Docs
`docs/features/dashboard.md` → a "Check-ins (C2b)" part under the coaching section; `docs/features/online_coaching.md` status rows; `website/privacy.html` only if something new is collected (it isn't: say so in the report).

## Done when
All of the above pass. Report files, counts, deviations, and screenshots you looked at (save 2–3 Playwright screenshots of the new tab in en and ar under the scratchpad `/tmp/claude-0/s/220616256687/scratchpad/c2b_shots/` and describe them).
