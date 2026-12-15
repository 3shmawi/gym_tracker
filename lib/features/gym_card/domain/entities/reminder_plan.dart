import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:meta/meta.dart';

/// Which reminder (docs/designs/gym_desk.md §6.15, "Member").
enum ReminderKind {
  /// "Your subscription ends in 3 days".
  endsInThreeDays(71001),

  /// "Your subscription ends tomorrow".
  endsTomorrow(71002),

  /// "2 sessions left" (or 1).
  sessionsLow(71003);

  new(this.notificationId);

  /// A fixed id: one of each kind at a time, replaced on every refresh.
  /// Far from the rest alarm's id.
  final int notificationId;
}

/// One local notification to schedule, without its words (the screen
/// localizes them).
@immutable
class ReminderPlan {
  const new({required this.kind, required this.at, this.sessionsLeft});

  final ReminderKind kind;
  final DateTime at;

  /// For [ReminderKind.sessionsLow].
  final int? sessionsLeft;

  /// Every reminder rings at 10:00 local time.
  static const hour = 10;

  /// The sessions count that starts reminding.
  static const lowSessions = 2;

  /// The reminders for [card] as of [now]: only moments still ahead, none
  /// for a subscription that is not running. A pure function of its inputs
  /// (docs/designs/gym_desk.md §6.15: scheduled from the card, replaced on
  /// every refresh, no server).
  static List<ReminderPlan> of(GymCard card, DateTime now) {
    if (card.status != CardStatus.active &&
        card.status != CardStatus.notStarted) {
      return const [];
    }
    final plans = <ReminderPlan>[];
    final end = card.endDate;
    if (end != null) {
      void add(ReminderKind kind, int daysBefore) {
        final at = DateTime(end.year, end.month, end.day - daysBefore, hour);
        if (at.isAfter(now)) plans.add(ReminderPlan(kind: kind, at: at));
      }

      add(ReminderKind.endsInThreeDays, 3);
      add(ReminderKind.endsTomorrow, 1);
    }
    final left = card.sessionsLeft;
    if (card.status == CardStatus.active &&
        left != null &&
        left > 0 &&
        left <= lowSessions) {
      var at = DateTime(now.year, now.month, now.day, hour);
      if (!at.isAfter(now)) {
        at = DateTime(now.year, now.month, now.day + 1, hour);
      }
      plans.add(
        ReminderPlan(
          kind: ReminderKind.sessionsLow,
          at: at,
          sessionsLeft: left,
        ),
      );
    }
    return plans;
  }

  @override
  bool operator ==(Object other) =>
      other is ReminderPlan &&
      other.kind == kind &&
      other.at == at &&
      other.sessionsLeft == sessionsLeft;

  @override
  int get hashCode => Object.hash(kind, at, sessionsLeft);
}
