/// Every route path in one place. Each path is also a deep link:
/// `azm://<path>`; only `/join/...` also opens from
/// `https://azmm.pages.dev/join/...` (Universal Links / App Links). Document
/// new paths in docs/deep_links.md.
abstract final class AppRoutes {
  static const home = '/';
  static const settings = '/settings';

  /// Consent for measurements and photos (`body_progress` flag; off: opens
  /// the home screen). Deep link `azm://settings/privacy`.
  static const settingsPrivacy = '/settings/privacy';

  /// Invite links: `https://azmm.pages.dev/join/<code>` and
  /// `azm://join/<code>`. They open the enter-code screen with the code filled
  /// in and never join by themselves (behind the `gym_join` flag; off, they
  /// open the home screen). A bare `/join` opens the same screen empty.
  static const join = '/join';

  /// "How do you want to start?": join a gym or train alone.
  static const welcome = '/welcome';

  /// The QR scanner (before `/join/:code`, so "scan" is never a code).
  static const joinScan = '/join/scan';

  /// "Welcome to {gym}" after a code was accepted.
  static const joined = '/join/joined';

  /// "Request sent to the coach": shown right after a coach link sent a join
  /// request (before `/join/:code`, so it is never read as a code).
  static const joinRequested = '/join/requested';

  /// Back up my training: email, 6-digit code, done. Behind the
  /// `training_backup` flag (off: opens the home screen).
  static const backup = '/backup';

  /// My account (signed-in people only).
  static const profile = '/profile';

  /// Delete account (signed-in people only).
  static const deleteAccount = '/profile/delete';

  /// The member's gym card (`gym_card` flag, signed-in people only): the
  /// barcode and QR, the subscription, check in and unlink. The gym is the
  /// active workspace's: no id in the path, so a link can't name another.
  static const gymCard = '/profile/card';

  /// Link the card with the desk's 6-character code (typed or scanned).
  /// Opening it never sends a code.
  static const gymCardLink = '/profile/card/link';

  /// Scan the gym's check-in QR (`azm-checkin:<code>`, not a link).
  static const gymCardCheckin = '/profile/card/checkin';

  /// The member's requests to their gym (`gym_requests` flag, signed-in
  /// trainees only): renewals by transfer and freezes, with their state. The
  /// gym is the active workspace's: no id in the path.
  static const gymCardRequests = '/profile/card/requests';

  /// The news the member's gym sent (signed-in trainees only). The gym is the
  /// active workspace's: no id in the path.
  static const gymNews = '/profile/news';

  /// This week's check-in with a coach (`online_coaching` flag, signed-in
  /// people only). The id is one of the person's own coach memberships; a link
  /// with any other id opens Profile. The id is encoded, so any id is safe.
  static String coachCheckin(String membershipId) =>
      '$coachCheckinBase/${Uri.encodeComponent(membershipId)}';

  /// The path of [coachCheckin] without the id (the route is
  /// `/coach/checkin/:membershipId`).
  static const coachCheckinBase = '/coach/checkin';

  /// The messages with a coach (`online_coaching` flag, signed-in people
  /// only). The id is one of the person's own trainee memberships of a coach
  /// space (active, or ended less than 30 days ago); a link with any other id
  /// opens Profile. The id is encoded, so any id is safe.
  static String coachMessages(String membershipId) =>
      '$coachMessagesBase/${Uri.encodeComponent(membershipId)}';

  /// The path of [coachMessages] without the id (the route is
  /// `/coach/messages/:membershipId`).
  static const coachMessagesBase = '/coach/messages';

  /// The invite link path for a valid code (the code is encoded, so any
  /// text is safe).
  static String joinCode(String code) => '$join/${Uri.encodeComponent(code)}';

  /// The workout in progress (logging sets).
  static const workout = '/workout';

  /// Every exercise with its progress since the first time.
  static const progress = '/progress';

  /// The plan editor: days in order.
  static const plan = '/plan';

  /// One plan day's exercises. Ids are encoded, so any id is safe.
  static String planDay(String dayId) => '$plan/${Uri.encodeComponent(dayId)}';

  /// One exercise's names and targets in a plan day.
  static String planExercise(String dayId, String exerciseId) =>
      '${planDay(dayId)}/${Uri.encodeComponent(exerciseId)}';

  /// The exercise library. With `?day=<dayId>` it picks an exercise for that
  /// plan day (the "Add" buttons); without it, nothing can be added.
  static const library = '/library';

  /// The picker for one plan day. The id is encoded, so any id is safe.
  static String libraryFor(String dayId) =>
      '$library?day=${Uri.encodeQueryComponent(dayId)}';

  /// One library exercise (picture and steps). With [dayId] it also offers to
  /// add the exercise to that day. [exerciseId] and [dayId] are encoded.
  static String libraryExercise(String exerciseId, {String? dayId}) {
    final path = '$library/${Uri.encodeComponent(exerciseId)}';
    return dayId == null
        ? path
        : '$path?day=${Uri.encodeQueryComponent(dayId)}';
  }

  /// The notes thread (`notes` flag). [notesFor] is one exercise's;
  /// [notesCompose] opens with the keyboard up (the home button).
  static const notes = '/notes';
  static const notesCompose = '$notes?compose=1';
  static String notesFor(String exerciseId) =>
      '$notes?exercise=${Uri.encodeComponent(exerciseId)}';

  /// Body progress: weight and measurements over time (`body_progress`
  /// flag; off: opens the home screen). Deep link `azm://body`.
  static const body = '/body';

  /// The progress photos: grid by date, full-screen viewer, compare (same
  /// flag as [body]; off: opens the home screen). Deep link
  /// `azm://body/photos`.
  static const bodyPhotos = '/body/photos';

  /// Daily nutrition targets and answers (`nutrition` flag; off: opens the
  /// home screen). Deep link `azm://nutrition`.
  static const nutrition = '/nutrition';

  /// The person's own targets (same flag). In a coach's space it opens
  /// [nutrition]: the coach sets them. Deep link `azm://nutrition/targets`.
  static const nutritionTargets = '/nutrition/targets';

  /// One exercise's history. [exerciseId] is encoded, so any id is safe.
  static String exerciseHistory(String exerciseId) =>
      '$progress/${Uri.encodeComponent(exerciseId)}';

  /// The pose check for testers (not in prod builds; `move_games_debug`
  /// flag). Opening it never starts the camera: that needs a tap.
  static const moveCheck = '/move/check';

  /// Move games: the hub (the exercises, your best, round length).
  static const move = '/move';

  /// One exercise: the form tip and the "why the camera" screen. Opening
  /// it never starts the camera. [round] is a `RoundKind` id.
  static String moveSetup(String exercise, {String? round}) {
    final path = '$move/${Uri.encodeComponent(exercise)}';
    return round == null
        ? path
        : '$path?round=${Uri.encodeQueryComponent(round)}';
  }

  /// The camera round. Only opens with a `MoveLaunch` from the app (a link
  /// cannot carry one): otherwise it redirects to [moveSetup].
  static String movePlay(String exercise) =>
      '$move/${Uri.encodeComponent(exercise)}/play';

  /// The manual counter (no camera), safe from a link.
  static String moveCount(String exercise, {String? round}) {
    final path = '$move/${Uri.encodeComponent(exercise)}/count';
    return round == null
        ? path
        : '$path?round=${Uri.encodeQueryComponent(round)}';
  }
}
