import 'package:flutter/foundation.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:posthog_flutter/posthog_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remote feature flags (PostHog). Turn features on/off, or roll them out to
/// a percentage of users, from the PostHog dashboard — no release needed.
///
/// Keep flag names in [Flags] so they're easy to find and remove later.
abstract final class FeatureFlags {
  /// Tests set a flag here instead of asking PostHog.
  @visibleForTesting
  static final Map<String, bool> overrides = {};

  static Future<bool> isEnabled(String flag) async {
    final override = overrides[flag];
    if (override != null) return override;
    if (!Analytics.isEnabled) return false;
    return await Posthog().isFeatureEnabled(flag);
  }

  static Future<void> reload() async {
    if (!Analytics.isEnabled) return;
    await Posthog().reloadFeatureFlags();
  }
}

/// The last answer PostHog gave for a flag, kept on the phone. A flag that
/// changes how the app looks is read from here at start, so the app does
/// not open one way and change a moment later.
abstract interface class FlagCache {
  bool? read(String flag);
  Future<void> write(String flag, {required bool value});
}

/// Until `Dependencies.init`, and in tests.
class InMemoryFlagCache implements FlagCache {
  final Map<String, bool> _values = {};

  @override
  bool? read(String flag) => _values[flag];

  @override
  Future<void> write(String flag, {required bool value}) async =>
      _values[flag] = value;
}

class PrefsFlagCache implements FlagCache {
  const new(this._prefs);

  final SharedPreferences _prefs;

  static String keyFor(String flag) => 'flags.$flag';

  @override
  bool? read(String flag) {
    final value = _prefs.get(keyFor(flag));
    return value is bool ? value : null;
  }

  @override
  Future<void> write(String flag, {required bool value}) =>
      _prefs.setBool(keyFor(flag), value);
}

/// All feature flag keys used by the app.
abstract final class Flags {
  static const example = 'example_flag';

  /// `/join` and `/join/<code>` open the enter-code screen. Off: they open
  /// the home screen, as before gym accounts. Turn on in PostHog once
  /// joining works (docs/decisions/gym_accounts.md §13, step 3).
  static const gymJoin = 'gym_join';

  /// A gym's members see the colour its owner chose while that gym is their
  /// workspace. Off: Azm's colours everywhere, even if a colour is saved
  /// (docs/designs/gym_brand_colours.md → Rollout).
  static const gymBrandColours = 'gym_brand_colours';

  /// Backing up a member's training to their account: the offer, the
  /// Settings card and the "I already have an account" link. Off: nothing of
  /// it shows (docs/designs/never_lose_history.md §8).
  static const trainingBackup = 'training_backup';

  /// The pose check (Settings → About): the camera counts push-ups and
  /// shows the model's speed, to measure phones before Move games ship.
  /// Never in prod builds, whatever the flag says
  /// (docs/designs/move_games.md §9).
  static const moveGamesDebug = 'move_games_debug';

  /// Move games: the Move card on Today, the menu row and every `/move`
  /// screen (docs/designs/move_games.md). Off: none of it shows and the
  /// links open the home screen.
  static const moveGames = 'move_games';

  /// After a recovery code, the member's workouts on the server come back
  /// onto the phone. Off: nothing is downloaded
  /// (docs/designs/gym_history_restore.md §6).
  static const gymHistoryRestore = 'gym_history_restore';

  /// A gym's members see its logo on the gym's tiles (profile, switcher,
  /// welcome). Off: no logo is downloaded and the tiles show the gym's
  /// letters (docs/designs/gym_logo.md §7).
  static const gymLogos = 'gym_logos';

  /// Notes: the home button and the Notes screen (later the workout's note
  /// button and the exercise lines). Off: none of it shows and `/notes`
  /// links open the home screen (docs/designs/notes.md §7).
  static const notes = 'notes';

  /// The exercise picker shows the gym's own sections and exercises, and
  /// leaves out the library exercises the gym hid. Off: the picker is the
  /// library alone (docs/designs/exercise_sections.md, Q3). Turn on one gym
  /// at a time in PostHog.
  static const gymExerciseSections = 'gym_exercise_sections';

  /// The member's gym card: the Profile row and every `/profile/card` screen
  /// (link the card, the card with its barcode, self check-in) and the
  /// reminders made from it. Off, and off when the flag service has no
  /// value: none of it shows and the links open the home screen
  /// (docs/designs/gym_desk.md §6.14). The owner turns it on in PostHog for
  /// the pilot gym.
  static const gymCard = 'gym_card';

  /// "Get gym news as notifications" on the news list (Android): turning push
  /// on. Off, and off when the flag service has no value: the button does not
  /// show (docs/designs/gym_announcements.md §5 A12). A phone that already
  /// turned it on keeps getting its notifications. The owner turns it on in
  /// PostHog once the Firebase project is set up (docs/release.md).
  static const gymPush = 'gym_push';

  /// Renew by transfer and Ask to freeze on the gym card, and the My
  /// requests screen. Off, and off when the flag service has no value: the
  /// buttons do not show and `/profile/card/requests` opens the gym card
  /// (docs/designs/member_requests.md R14). The gym's own switches
  /// (`renew_enabled`, `freeze_enabled`) still apply when this is on.
  static const gymRequests = 'gym_requests';

  /// Body progress: the Body card on Progress, the `/body` screen, the Body
  /// units row in Settings, the share card and the question after joining a
  /// gym. Off, and off when the flag service has no value: none of it shows
  /// and `/body` links open the home screen. Syncing the measurements already
  /// on the phone keeps running, so turning it off never loses data
  /// (docs/designs/body_progress.md §3.10).
  static const bodyProgress = 'body_progress';

  /// Nutrition targets: the card on the home screen, the `/nutrition` screens
  /// and the share switch on the coach's card. Off, and off when the flag
  /// service has no value: none of it shows and the links open the home
  /// screen. Syncing what is already on the phone keeps running
  /// (docs/designs/nutrition.md).
  static const nutrition = 'nutrition';

  /// Online coaching on the phone: an 8-letter coach link sends a join
  /// request, Profile shows "My coaches", and a coach space is a workspace
  /// ("Coach NAME") with the coach card. Off, and off when the flag
  /// service has no value: an 8-letter code is not valid, nothing of it
  /// shows (docs/designs/online_coaching.md §6.1, §13).
  static const onlineCoaching = 'online_coaching';

  /// The coach card's one line "Paid until 15 Jan" / "Due since 3 days": a
  /// date the coach recorded, nothing else (no amount, no way to pay). Shows
  /// only with [onlineCoaching] on as well. Off, and off when the flag
  /// service has no value (docs/designs/online_coaching.md §6.4, §11.1).
  static const coachFeeStatus = 'coach_fee_status';

  /// The in-app guide (PR 1: help search and the spotlight, no AI): a help
  /// icon on the home screen and a "Help" row in Settings open a search of
  /// what the app can do, with a button that opens the right screen and points
  /// at the control (docs/designs/in_app_guide.md §5). Off, and off when the
  /// flag service has no value: neither entry point shows.
  static const inAppGuide = 'in_app_guide';

  /// AI answers in the help sheet (docs/designs/in_app_guide.md §8): an
  /// "Ask the AI guide" button sends the question to the `guide` function,
  /// after the person allows it. Needs [inAppGuide] too. Off, and off when
  /// the flag service has no value: the sheet is search only.
  static const inAppGuideAi = 'in_app_guide_ai';

  /// Cardio: **adding** it in the app (the library's Cardio group, "Add" on a
  /// cardio exercise's page, the "Cardio" choice in the name sheet). Off, and
  /// off when the flag service has no value. Reading, logging, showing and
  /// editing targets never depend on it, so a coach's plan always works
  /// (docs/designs/cardio_logging.md).
  static const cardio = 'cardio';

  /// Entering effort and warm-ups on the workout screen (the "reps left"
  /// row, the "Warm-up set" switch and the "Ask for reps left" setting).
  /// Off, and off when the flag service has no value: none of it shows.
  /// Showing stored values never depends on it
  /// (docs/designs/set_effort.md).
  static const setEffort = 'set_effort';
}
