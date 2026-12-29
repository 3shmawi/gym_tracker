# Design: consent for measurements and photos

- **Status:** Approved by the project owner, 2026-12-29. D1, D2 and D3 as recommended; D4 answered the same day: Central EU (Frankfurt), Free plan. Screens approved. PR 1 and PR 2 merged. PR 3 built (migration 0082); it waits for the forced app update.
- **Date:** 2026-12-28 (code read at `e224e0ea`)
- **Not reviewed with EGM:** the plugin's commands are not loaded in this session.
- **Not legal advice.** Built from the owner's requirements for Law 151 of 2020; the official text could not be opened from here.

## 1. Why
`body_progress` is on for members. Today the app has general terms ("Before you
start") and switches for backup and sharing. Neither is a separate, recorded
"yes" to keeping health data on our servers, and the general one is only stored
on the phone. With backup on, a new measurement uploads with no question.

## 2. Goals
1. No measurement or progress photo leaves the phone before the member says yes, enforced by the server too.
2. The server keeps what was agreed to: account, choice, version, text fingerprint, language, time.
3. Withdrawing is as easy as agreeing, and deletes the data from our servers.
4. Saying no costs nothing: the Body screen keeps working on the phone.
5. No member loses history because of this change.

**Later, in their own designs:** retention after 12 months without use, export of
a member's data, nutrition (the table is ready for it), captain confidentiality.

## 3. What the member sees

### 3.1 When it asks
Only when something is about to leave the phone:

| Moment | Asks for |
|---|---|
| Saving a measurement while backup is on | Measurements |
| Turning on "Let my gym see and add my measurements" | Measurements |
| Attaching a measurement to a weekly check-in | Measurements |
| Turning on "Back up progress photos" or "Include photos", or attaching photos to a check-in | Photos (and measurements, if not agreed yet) |
| First opening of the Body screen after the update, for someone whose data is already on our servers | What is already there |

Agreeing never turns on backup or sharing. Those stay separate switches.

### 3.2 The screen
A full screen, not a sheet, with two switches that start **off**. Photos can't be
on without measurements, because a photo belongs to a measurement. "Agree" works
only with at least one switch and the age box ticked. "Not now" is a normal
button of the same size.

**English**

> **Your measurements and photos**
> This is health information, so we ask you separately. It's optional: the app works without it.
>
> **What we keep:** weight, body fat, muscle, tape and InBody numbers, their notes, and the progress photos you choose.
> **Why:** to back it up for you, and to show it to a gym or coach you choose. Never for ads.
> **Who sees it:** you, and only a gym or coach you share with. You can stop sharing at any time.
> **Where:** on Supabase, the company that hosts our data, outside Egypt.
> **How long:** until you delete it, withdraw your consent or delete your account.
> **How to withdraw:** Settings → Privacy → Measurements and photos. We then delete it from our servers.
>
> ☐ Keep my **measurements**
> ☐ Keep my **progress photos**
> ☐ I'm 18 or older, or my parent or guardian agrees
>
> [Agree] [Not now] · Privacy policy

**Arabic**

> **قياساتك وصورك**
> دي بيانات صحية، علشان كده بنسألك عنها لوحدها. الموافقة اختيارية، والتطبيق شغال من غيرها.
>
> **بنحفظ إيه:** الوزن والدهون والعضلات ومقاسات الجسم وأرقام InBody وملاحظاتها، وصور التقدم اللي تختارها.
> **ليه:** علشان نعمل لها نسخة احتياطية، ونعرضها للجيم أو المدرب اللي تختاره. مش للإعلانات أبدًا.
> **مين يشوفها:** حضرتك، والجيم أو المدرب اللي تشارك معاه بس. وممكن توقف المشاركة في أي وقت.
> **فين:** على Supabase، الشركة اللي بتستضيف بياناتنا، بره مصر.
> **لحد إمتى:** لحد ما تمسحها أو تسحب موافقتك أو تحذف حسابك.
> **إزاي تسحب الموافقة:** الإعدادات ← الخصوصية ← القياسات والصور. وساعتها بنمسحها من سيرفراتنا.
>
> ☐ احفظوا **قياساتي**
> ☐ احفظوا **صور التقدم**
> ☐ عمري 18 سنة أو أكتر، أو ولي أمري موافق
>
> [موافق] [مش دلوقتي] · سياسة الخصوصية

"Outside Egypt" must be confirmed against the Supabase project's region before
this ships (§8).

### 3.3 After "Not now"
The entry is saved on the phone. The Body screen shows one quiet line, "Only on
this phone", with "Review". It asks again only when the member taps something
from §3.1, except saving with backup on: that asks once, then shows the line.

### 3.4 Members whose data is already on our servers
They get the same screen with a third button, **"Delete it from the servers"**.
"Not now" stops new uploads and deletes nothing. The question returns the next
time they open Body, at most once a day.

### 3.5 Withdrawing
Settings → Privacy shows each choice with its date. Turning one off:
1. Says what goes: the server copy, the copy in check-ins, and gym sharing.
2. If some photos are only on our servers, offers **"Save to this phone first"**.
3. Deletes, then shows the result. If the connection drops half way, it says the deletion isn't finished and continues by itself.

Data on the phone stays. Numbers the gym measured stay on the phone as the
member's own. Withdrawing photos only leaves the measurements.

### 3.6 States
Loading, offline ("You need internet to agree. Your data stays on this phone"),
error with retry, and signed out (nothing uploads, so nothing is asked).

## 4. Server

### 4.1 Tables (new migration)
- `private.consent_texts(version, locale, sha256, published_at)`: one row per language of a published text. Filled by migrations only; a version counts once both languages are there. PR 2 publishes the first one.
- `public.member_consents(id, person_id, kind, action, version, locale, sha256, adult_or_guardian, at)`: `kind` is `body` or `body_photos`; `action` is `agree` or `withdraw`. Rows are added, never changed. The newest row of a kind decides. They go when the account is deleted.

```sql
alter table public.member_consents enable row level security;
revoke all on table public.member_consents from public, anon, authenticated;
grant select on table public.member_consents to authenticated;
create policy "read own consents" on public.member_consents
  for select to authenticated
  using (person_id = (select private.current_person_id()));
```
There is no insert, update or delete policy: only the functions below write.
Gym staff, coaches and the owner console can't read it.

### 4.2 Functions
- `give_body_consent(p_kinds, p_version, p_locale, p_adult_or_guardian)`: refuses a version that isn't the current one, a missing age answer, and photos without measurements. The server looks up the fingerprint itself; the phone never sends it.
- `my_body_consent()`: the version in force, the newest answer for each kind, and how many entries and photos are on the server.
- `withdraw_body_consent(p_kinds)`: in one transaction, writes the withdrawal and deletes. `body` uses the existing `private.delete_body_data` (entries, photo rows, shares, check-in copies) and withdraws photos too. `body_photos` deletes photo rows, check-in photo references and the "Include photos" share.
- `private.has_consent(p_person, p_kind)`: true only if the newest row is `agree`. False on any doubt.

### 4.3 What gets checked
| Path | Without consent |
|---|---|
| `save_body_entries`, `save_body_photos` | A new or changed item is refused with `consent_required`; **deletes always pass** |
| `set_body_share` on | `consent_required`; turning off always passes |
| `submit_checkin` with a measurement or photos | `consent_required`; the answers alone still go |
| `save_body_entry_for` (gym adds an InBody) | `not_shared`, as today |
| `private.can_see_body`, `private.can_see_body_object` | Staff see nothing; the member still sees their own |
| `get_body_entries_for` (dashboard) | `shared: false`; with measurements only, `photos: false` |
| A check-in that holds a copy of a measurement | Hidden from the coach, whole (RLS can't hide one column), until the member says yes. Check-ins with answers only, or whose photos can't be opened, stay |
| Photo file upload | Already needs a live photo row, which can't exist without consent |

### 4.4 Files are really deleted
The rows go first, so staff lose access at once. The phone then removes the
files through the Storage API. If that never finishes, the existing sweep
(`admin_body_photo_sweep`) finishes it. It ran weekly and only covered
deleted accounts. From PR 1 it runs **daily** and also removes files older than
24 hours that have no live photo row.

Database backups made by Supabase keep deleted rows until they expire. The
privacy policy must state that period (§8).

## 5. App
- Data, domain and state follow the `body` feature's layers and Riverpod. No new dependency.
- One gate, `BodyConsent`, is read by `SyncBody`, `UploadForCheckin` and `SetBodyShare`. Without a confirmed yes from the server they send deletes only.
- `consent_required` means "wait", not "broken": the entry isn't marked as a problem, and it uploads after a yes.
- New route `/settings/privacy`, with a deep link test.
- Analytics: `body_consent_answered` with `{choice, via}` and `body_consent_withdrawn` with `{kinds}`. No numbers and no ids.
- The privacy policy gets the new wording, so `ConsentStore.current` moves and everyone sees "Before you start" once more.

**Wording can't drift:** a test computes the fingerprint of the Arabic and
English texts in the app and compares it with the migration. Changing a word
without publishing a new version fails CI.

## 6. Delivery
| PR | Ships | Undo |
|---|---|---|
| 1. Server | Tables, functions, daily sweep. Nothing is refused yet | Nothing calls it; drop it in a new migration |
| 2. App | The screen, the gate, withdrawing, privacy policy | Ship the previous app behaviour; records stay valid |
| 3. Enforcement | The checks in §4.3 | A migration restores the previous functions |

PR 3 waits until the members have the new version. Older versions have no
consent screen: their uploads would be refused and stay on the phone, marked as
a problem. The new version clears that mark after a yes. A forced update for
this version is recommended just before PR 3.

Between PR 2 and PR 3 the rule holds only in the updated app. PR 3 makes it true
for every client.

## 7. Tests
- **pgTAP:** anonymous, another member, captain, coach and gym owner can't read or write consents; a member can't write the table directly; every row of §4.3 with and without consent; deletes pass without consent; withdrawing removes rows, shares and check-in copies; a coach loses access in the same transaction; someone else's data is untouched.
- **Deno:** the sweep keeps files with a row and files newer than 24 hours, and removes the rest.
- **Flutter:** each moment in §3.1, "Not now" uploads nothing, offline, interrupted withdrawal, photos only on the server, `screensUiTests`, and one integration test from agreeing to withdrawing.
- **By hand:** a checklist with two real accounts proving that one can't open the other's rows or photos, with a copied photo link tested after it expires.

## 8. Decisions for the owner (recommendation first)
- **D1 Scope:** measurements and photos now, nutrition right after (recommended), *or* all three together, which takes longer.
- **D2 No answer from an existing member:** their data stays, but staff stop seeing it when PR 3 ships (recommended), *or* delete it after 30 days.
- **D3 Forced update before PR 3:** yes (recommended, few members), *or* wait for everyone to update.
- **D4 Facts (owner, 2026-12-29):** the project is in Central EU (Frankfurt), so "outside Egypt" is right, and on the Free plan. Supabase gives backups from Pro up (7 days; [docs](https://supabase.com/docs/guides/platform/backups), checked 2026-12-29), so the privacy policy states no backup period. Moving to Pro means adding one: deleted data then stays in daily backups for 7 days. Backups never hold Storage files.

## Known limits (PR 2)

- Withdrawing and agreeing again on one phone before a second phone syncs: the
  second phone doesn't notice. Its measurements stay on it, but are not sent
  again until they are edited.
- A photo clean-up still waiting on one phone also removes photos sent from
  another phone after agreeing again. The phones keep their own files.
- Signing out drops a waiting clean-up; the daily "Storage sweeps" job
  finishes it on the server.
