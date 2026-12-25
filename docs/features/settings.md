# Feature: settings (language & theme)

## What it does
Lets the user choose the app language (device default, English, Arabic) and
theme (system, light, dark). Choices apply instantly and are saved on the
device. Arabic switches the whole UI to right-to-left.

Layout (2026-12-21): one row layout for the whole screen and for My account
(docs/design.md → "Settings-style lists"). Every row is an `AppMenuRow` inside
an `AppMenuCard`, under an `AppGroupHeader`; the start is a 40-px tile, the
middle is the label with at most one detail line (it wraps), the end is a
chevron (or nothing). Sections, in order:
1. **Workout**: *Your plan* (detail "Days, exercises and targets", `/plan`, see
   workout.md → Plan editor) and, when the `set_effort` flag is on, the switch
   *Ask for reps left* (on by default, kept on the phone; workout.md → Set
   effort and warm-ups).
2. **Backup** (the `BackupCard`, its own feature, when offered).
3. **Appearance**: *Language* and *Theme* (the detail is the current choice;
   the row opens a sheet, `showSettingsChoice` / `AppChoiceRow`; closing it
   changes nothing) and *Body units* when `body_progress` is on (detail
   `kg · cm` or `lb · in`; the sheet has the "only for body measurements" line
   under its title).
4. **Account**: *My account* when signed in to a gym, else *Join your gym*.
5. **About**: *Version* (an info row: no tap, not greyed; the value reads left
   to right in Arabic: `1.2.3 (45)`), *Privacy*, *Terms*, *Open-source
   licenses* (Flutter's licenses page: the fonts' licenses and the exercise
   pictures' attributions, `features/exercise_images.md`; `SettingsPage` opens
   `showLicensePage`) and, for testers, *Move check*.

## Architecture (layered, state: riverpod)
- Model: `lib/features/settings/domain/entities/app_settings.dart`
- Repository: `lib/features/settings/domain/repositories/settings_repository.dart` (SharedPreferences)
- State holder: `lib/features/settings/presentation/` (Riverpod (Notifier))
- UI: `settings_view.dart` is pure UI (state in, callbacks out);
  `settings_page.dart` connects it to the state holder.
- Route: `/settings` (`AppRoutes.settings`).

## Tests
- Repository: `test/features/settings/data/`
- State holder: `test/features/settings/presentation/`
- View: `test/features/settings/presentation/settings_view_test.dart`
- Integration: `integration_test/app_test.dart` (home → settings)
