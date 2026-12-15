import 'package:gym_tracker/core/notifications/local_notifications.dart';
import 'package:gym_tracker/core/theme/app_colors.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/reminder_plan.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_reminders.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [GymCardReminders] with local notifications (docs/designs/gym_desk.md
/// §6.15): nothing goes through a server, and the text never holds a name.
///
/// The system permission is asked once, the first time there is a reminder
/// to make (the member just opened their card: a place where "tell me
/// before it ends" makes sense). Later, a member who said no simply gets no
/// reminders; the phone's settings are theirs.
class NotificationGymCardReminders implements GymCardReminders {
  const new(this._notifications, this._prefs);

  final LocalNotifications _notifications;
  final SharedPreferences _prefs;

  static const channelId = 'gym_card';
  static const askedKey = 'gym_card.reminders_asked';

  @override
  Future<void> replace(
    List<ReminderNotice> notices, {
    required String channelName,
  }) async {
    await cancelAll();
    if (notices.isEmpty || !await _mayNotify()) return;
    for (final notice in notices) {
      await _notifications.scheduleReminder(
        id: notice.kind.notificationId,
        at: notice.at,
        title: notice.title,
        body: notice.body,
        channelId: channelId,
        channelName: channelName,
        color: AppColors.notificationAccent,
      );
    }
  }

  Future<bool> _mayNotify() async {
    if (await _notifications.notificationsEnabled()) return true;
    // `get`, not `getBool`: a wrong stored type must not throw.
    if (_prefs.get(askedKey) == true) return false;
    await _prefs.setBool(askedKey, true);
    return await _notifications.requestPermission();
  }

  @override
  Future<void> cancelAll() async {
    for (final kind in ReminderKind.values) {
      await _notifications.cancel(kind.notificationId);
    }
  }
}
