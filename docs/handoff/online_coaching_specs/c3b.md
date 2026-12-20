# C3b build spec: messages on the coach's web (dashboard)

Repo 3shmawi/gym_tracker, branch `claude/fervent-pascal-xpbi6k` from the latest `origin/main` (has C3a: migration 0060, the message RPCs). Read `CLAUDE.md`, the design `docs/designs/online_coaching.md` §6.3 (with its "As built (C3a)" block), §9.1, §10, §11.3, and `docs/features/online_coaching.md` → "Messages, the server (C3a)" for the exact RPC answers. Also read `docs/features/dashboard.md` → the coaching parts. Do **not** commit or push. Report at the end.

Build on `dashboard/src/coaching/` and follow its patterns exactly:
- `coaching.ts` (`guard` / `Result`, `unwrap`, `rows`, `asRecord`, `uuid`, `CodedError`);
- `CheckinsTab.tsx` + `CheckinsView.tsx` (a thin tab that loads data, and a pure view);
- `pages/MemberPage.tsx` (the client page and its tabs), `ClientsView.tsx` + `pages/ClientsPage.tsx` (the Clients list);
- `app/router.ts` (paths and `pathOf`), `desk-owner/useAutoRefresh.ts` (signals + every 30 s);
- `ui/Dialog.tsx` / `ConfirmDialog`;
- i18n in a new `src/i18n/messagesEn.ts` + `messagesAr.ts`, wired like `checkinsEn.ts` / `checkinsAr.ts`;
- RTL CSS with logical properties only, and the state views (loading, empty, error with retry, offline).

No new dependencies. No analytics: the dashboard has none, so leave out `coach_message_sent`, which is the app's (C3c).

## 1. API (`src/coaching/messages.ts`, new class `MessagesRepository` or methods on `CoachingRepository`; pick one and wire it in `AppServices` the way `coaching` is)
- `page(membershipId, before?: {at: string; id: string})` calls rpc `coach_messages_page(p_membership, p_before_at, p_before_id, p_limit 50)`. It answers `ThreadPage {role, canSend, muted, otherReadAt: Date|null, more, messages: Message[]}`, where a `Message` is `{id, sender: 'coach'|'client', body: string|null, deleted, createdAt: Date, mine, clientId?}`.
  - Validate every field: drop a row with a bad id, sender or date; the body is a string ≤ 2000 or null when deleted.
  - `{ok:false}` maps to the failure kinds the file already uses.
- `send(membershipId, clientId, body)` calls `send_coach_message`. The client id comes from `crypto.randomUUID()`, made **once per message** by the caller and reused when it retries. Trim the body; refuse empty or > 2000 locally (no call).
  - Map `muted`, `rate_limited`, `invalid`, `not_found` to new i18n messages; `duplicate:true` counts as a success.
- `markRead(membershipId)` (fire and forget), `deleteMine(messageId)` (`too_late`, `not_found`), `setMuted(membershipId, muted)`.
- `summary(gymId)` calls `coach_threads_summary`, giving `Map<membershipId, {unread, lastMessageAt, muted}>` (validated).

## 2. Route + tab
- New path `/g/<gym>/members/<member>/messages`, which is the route `member` with `tab: 'messages'`. Add it to the parser (next to `/checkins`), to `pathOf`, and to the router tests (good path; bad ids → not found).
- `MemberPage`: a third tab, "Messages", shown under the same rule as Check-ins (the owner of a coach space on an active trainee). The tab label shows the unread count when > 0: "Messages · 3" with an sr-only "3 unread". Add it to the docs table of paths in `docs/features/dashboard.md`.

## 3. `MessagesTab.tsx` (data) + `MessagesView.tsx` (pure)
**Loading and refreshing.** The tab loads the newest page and marks the thread read. It reloads the newest page quietly on the space's `messages` signal and every 30 s (`useAutoRefresh` with `kinds: ['messages']`), merging by id, and marks it read again when new client messages arrive while the tab is open and the page is visible. "Show earlier messages" at the top loads older pages with the keyset (keep the scroll position).

**The list** (oldest at the top, newest at the bottom, scrolled to the bottom on open and when you send):
- a `<ol>` with `aria-label` "Messages with <name>", and `aria-live="polite"` on a hidden line announcing "New message from <name>" (never the text);
- each item has the sender ("You" or the client's first name), the time (local format like the check-ins), and the text;
- the text is plain: `white-space: pre-wrap`, `dir="auto"`, overflow-wrap anywhere. **Links are not clickable** (render text only, never `innerHTML`; a URL stays plain text);
- my messages sit on the end side, the client's on the start side (logical properties), with a different background from the theme tokens and the sender label so it's not colour alone;
- a deleted message shows "Message deleted" in italics;
- under my newest message: "Seen" when `otherReadAt >= createdAt`.

**Delete.** On my messages younger than 24 h, a "Delete" button (with `aria-label` "Delete message sent at <time>") and a `ConfirmDialog` ("Delete this message? The client will see "Message deleted"."). An error shows inline (`too_late` → "Messages can only be deleted within 24 hours").

**Composer** (shown when `canSend`):
- a textarea labelled "Message to <name>", 1–2000 characters, with a counter from 1900;
- Send (button) and Ctrl/⌘+Enter; Enter alone is a new line;
- disabled offline, with "You're offline. Connect to send." shown.

**Sending:**
- A message appears at once as pending (a clock icon and "Sending…") with its client id.
- When it succeeds, it is replaced by the server row.
- When it fails, it shows "Not sent. Try again", which resends with the **same** client id; `muted` / `rate_limited` show their message.
- The textarea is cleared only when the send is accepted locally (the message is pending); the text stays in the pending item for a retry.
- Several pending messages are sent in order, one at a time.

**Mute** (in a small header row):
- "Mute <name>" calls `ConfirmDialog` ("<name> won't be able to send you messages until you unmute. They will see that messages are turned off.") and then `setMuted(true)`.
- When muted, the header shows a badge "Muted" and the action "Unmute".

**States:**
- loading;
- error with retry;
- empty ("No messages yet. Write the first one.");
- `canSend` false because the client left: "This client left. Messages are read-only." The coach normally can't open it at all (`not_found`), which shows the not-found state.

**Hostile text** must render as text: `<img src=x onerror=alert(1)>`, `javascript:` links, RTL override characters (the server refuses them, but the view must not break), 2000 characters with no spaces, Arabic and emoji.

## 4. Clients list badges
`ClientsPage` also loads `summary(gym.id)` (a failure leaves the badges out; the list still shows) and reloads it on the `messages` signal. `ClientRow` shows a badge "3 new messages" / "رسالة جديدة" (plural rules: use the existing plural helper `src/i18n/plural.ts`) when unread > 0, and "Muted" when muted. The badge links to the client's Messages tab (the row's link already goes to the client; add the badge as text inside it, and change the row's route to the Messages tab when unread > 0).

## 5. i18n (en + ar, Egyptian, same tone as `checkinsAr.ts`)
Add every new string. The Arabic examples: "الرسايل", "اكتب رسالة لـ {name}", "ابعت", "بيتبعت…", "ماتبعتتش. جرّب تاني", "اتشافت", "الرسالة اتمسحت", "امسح", "اكتم {name}", "الغي الكتم", "مكتوم", "مفيش رسايل لسه. ابدأ إنت", "العميل ده ساب. الرسايل للقراية بس", "انت مش متصل. اتصل عشان تبعت", "بعت رسايل كتير. استنى شوية وجرّب تاني", "الرسايل بتتمسح بس في أول 24 ساعة". The English: natural and short.

## 6. Tests
- **vitest:**
  - API parsing: bad rows dropped, deleted → null body, error mapping, `duplicate` counts as ok, no call for empty or long text, the client id is reused on retry.
  - Router paths.
  - The view: every state; pending, failed and retry; order of pending sends; "Seen"; delete within and after 24 h; mute and unmute dialogs; the counter; Ctrl+Enter vs Enter; offline disables send; hostile strings render as text (no `img` element, no `a` element); Arabic + RTL.
  - Clients badges (plural forms in ar) and the tab count.
  - `expectAccessible` / axe as the other coaching view tests do.
- **Playwright** `e2e/coach-messages.spec.ts` (fixture `e2e/fixtures/supabase.ts`: answer the new RPCs with an in-memory thread):
  1. the coach opens Clients and sees "2 new messages";
  2. opens the client and the Messages tab, and reads the messages;
  3. sends a reply and sees it with "Seen" after the fixture marks it read;
  4. deletes it and sees "Message deleted";
  5. mutes, then unmutes.

  Desktop + mobile projects, en + ar, axe check like `coach-checkins.spec.ts`. Save 2–3 screenshots (en and ar, phone width) to `/tmp/claude-0/s/319625931194/scratchpad/c3b_shots/` and describe them in the report.
- **Run** in `dashboard/`:
  - `npm run typecheck`, `npm run lint`, `npx vitest run`;
  - `VITE_SUPABASE_URL=https://abcdefghijklmnopqrst.supabase.co VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_ci_placeholder_key npm run build`;
  - `npx playwright test e2e/coach-messages.spec.ts e2e/coach-checkins.spec.ts e2e/coaching.spec.ts --trace off`. If the browser is missing: `PW_CHROMIUM=$(ls -d /opt/pw-browsers/chromium-*/chrome-linux64/chrome | head -1)`.

## 7. Docs
- `docs/features/dashboard.md`: a "Messages (C3b)" part under coaching (what the coach sees, plain text, links not clickable, mute, delete, Seen, offline) plus the new path.
- `docs/features/online_coaching.md`: the C3b status row.
- Don't touch `docs/handoff/online_coaching.md` (the master does) or `website/`.

## Done when
All the commands in section 6 pass. Report: files, counts, deviations, the screenshots and what they show.
