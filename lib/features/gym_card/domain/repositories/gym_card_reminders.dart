import 'package:gym_tracker/features/gym_card/domain/entities/reminder_plan.dart';
import 'package:meta/meta.dart';

/// A reminder with its words.
@immutable
class ReminderNotice {
  const new({
    required this.kind,
    required this.at,
    required this.title,
    required this.body,
  });

  final ReminderKind kind;
  final DateTime at;
  final String title;
  final String body;
}

/// Local notifications for the member's subscription (no server, no token;
/// docs/designs/gym_desk.md §6.15).
abstract interface class GymCardReminders {
  /// Cancels the reminders made before and schedules [notices]. The first
  /// time, with something to schedule, asks for the system permission.
  Future<void> replace(
    List<ReminderNotice> notices, {
    required String channelName,
  });

  /// Cancels all of them (unlink, sign-out, account deletion).
  Future<void> cancelAll();
}

/// Until `Dependencies.init`, and in tests.
class SilentGymCardReminders implements GymCardReminders {
  const new();

  @override
  Future<void> replace(
    List<ReminderNotice> notices, {
    required String channelName,
  }) async {}

  @override
  Future<void> cancelAll() async {}
}
