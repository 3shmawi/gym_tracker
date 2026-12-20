# C1d: the 18+ question on the join screen (design Q12)

Owner asked 2026-12-20. Design `docs/designs/online_coaching.md` §14 Q12:
"18 to join a coach (body photos, health data, money), asked once on the
join screen and stated in the terms." The terms already say it (C3c,
`website/terms.html`). This step adds the question in the app. App only:
no server, no migration, no new route.

## Behaviour
- `JoinView` (`lib/features/gym/presentation/join_view.dart`): when the
  parsed code is a **coach link** (`_code?.isCoachLink == true`, so only
  while `coachLinks` is on), show one `AppCheckRow` (from
  `lib/core/ui/app_controls.dart`) under the message slot, key
  `Key('join_adult')`:
  - label `joinAdultLabel`: "I'm 18 or older" / "عندي 18 سنة أو أكتر"
  - detail `joinAdultDetail`: "Online coaching is for adults only (see the
    terms)." / "التدريب أونلاين للي عندهم 18 سنة أو أكتر بس (زي ما في
    الشروط)."
- The Join button (`join_submit`) stays off for a coach link until the box
  is ticked. A 6-letter gym code never shows the row and never needs it
  (gyms enrol minors under the gym's own responsibility, terms §gyms).
- The tick lives in the view's state. It resets to off whenever the code
  changes to a different coach link or stops being one (a different code
  is a different decision). Not stored anywhere, never sent to the server,
  never in analytics.
- "Asked once": it is part of the join screen, not a separate sheet or
  step. Coming back to the screen asks again (nothing stored).
- Busy: the row is disabled (`onChanged: null`) while `busy`.
- Semantics come from `AppCheckRow` (merged label + checkbox).

## Tests
- `test/features/gym/presentation/join_view_test.dart`:
  - a 6-letter code: no `join_adult`, Join enabled as today;
  - an 8-letter coach link with `coachLinks: true`: row shown, Join off,
    tap the row → Join on → tap Join calls `onSubmit` with the code;
  - edit the code to another coach link → the tick resets, Join off;
  - `coachLinks: false` + 8 letters: no row (as today, not a code);
  - busy: row disabled;
  - add the coach-link-unticked and ticked states to the file's existing
    `screensUiTests({...})` call (one call per file).
- `integration_test/flows/coach_join_flow.dart`: tick `join_adult` before
  tapping Join (with a `beat(tester)`).
- l10n: both keys in `app_en.arb` and `app_ar.arb` (with `@` descriptions
  in en), run `flutter gen-l10n`.

## Docs (same PR)
- `docs/features/online_coaching.md`: a status row "C1d — 18+ question on
  the join screen (Q12)" and a line in "The app (C1c)" flow.
- `docs/handoff/online_coaching.md`: mark Q12 (the 18+ check) done in the
  owner-decisions list; add the C1d row.

## Checks
`flutter analyze`, `dart format .`, `flutter test test/features/gym
test/l10n test/security`.
