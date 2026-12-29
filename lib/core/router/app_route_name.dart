/// Every route name (the `name:` of each `GoRoute`) in one place. The name is
/// the screen name in analytics and monitoring, so [id] values never change.
/// A test checks this enum against the router, both ways.
enum AppRouteName {
  home('home'),
  welcome('welcome'),
  backup('backup'),
  profile('profile'),
  profileDelete('profile_delete'),
  gymNews('gym_news'),
  gymCard('gym_card'),
  gymCardLink('gym_card_link'),
  gymCardCheckin('gym_card_checkin'),
  gymCardRequests('gym_card_requests'),
  coachCheckin('coach_checkin'),
  coachMessages('coach_messages'),
  join('join'),
  joinScan('join_scan'),
  joinJoined('join_joined'),
  joinRequested('join_requested'),
  joinCode('join_code'),
  workout('workout'),
  progress('progress'),
  exerciseHistory('exercise_history'),
  notes('notes'),
  body('body'),
  bodyPhotos('body_photos'),
  nutrition('nutrition'),
  nutritionTargets('nutrition_targets'),
  plan('plan'),
  planDay('plan_day'),
  planExercise('plan_exercise'),
  exerciseLibrary('exercise_library'),
  libraryExercise('library_exercise'),
  settings('settings'),
  settingsPrivacy('settings_privacy'),
  moveCheck('move_check'),
  move('move'),
  moveSetup('move_setup'),
  movePlay('move_play'),
  moveCount('move_count');

  new(this.id);

  /// The `GoRoute` name (snake_case).
  final String id;
}
