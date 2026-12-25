/// What the server says changed, nothing more (docs/designs/realtime.md):
/// the app then reads it again the way it always does. Kinds the phone does
/// not use (the gym's `desk`, `alerts`, `workouts`) are not here.
enum GymSignal {
  /// The gym card or the subscription behind it.
  card,

  /// One of the member's requests was answered or changed.
  requests,

  /// The gym's news.
  news,

  /// The member's plan.
  plan,

  /// The member's membership (ended, role or permissions changed).
  members,

  /// The member's body measurements (the gym added or changed one, or the
  /// sharing changed).
  body,

  /// A coach replied to a check-in of the member, or the check-in changed.
  checkins,

  /// A message in a thread with the member's coach (new, deleted or read).
  messages,

  /// The date the coach recorded as paid until changed.
  fees,

  /// A coach's nutrition plan, a share or the person's own targets changed.
  nutrition;

  /// The signal for a `kind` from the wire; null for anything else (an
  /// unknown kind, another type, a string longer than any kind).
  static GymSignal? fromKind(Object? kind) {
    if (kind is! String || kind.length > 16) return null;
    for (final signal in values) {
      if (signal.name == kind) return signal;
    }
    return null;
  }
}
