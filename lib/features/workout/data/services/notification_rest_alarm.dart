import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:gym_tracker/core/notifications/local_notifications.dart';
import 'package:gym_tracker/core/notifications/rest_timer_channel.dart';
import 'package:gym_tracker/core/theme/app_colors.dart';
import 'package:gym_tracker/features/workout/domain/services/rest_alarm.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [RestAlarm] with a local notification. Remembers that it asked, so the
/// member sees the system prompt at the first rest only; later problems
/// come from [status], read live.
class NotificationRestAlarm implements RestAlarm {
  new(this._notifications, this._prefs, {this._timer = const NoRestTimer()});

  final LocalNotifications _notifications;
  final SharedPreferences _prefs;
  final RestTimer _timer;
  Future<void>? _cleaned;
  Future<void>? _prepared;

  /// Android rings through the rest timer service; "Alarms & reminders" only
  /// matters for its fallback (docs/designs/rest_timer_service.md).
  bool get _service => defaultTargetPlatform == TargetPlatform.android;

  /// One rest at a time: a new one replaces the old.
  static const notificationId = 1;

  /// A new id: Android channels can't change after creation, and the old
  /// one has no vibration pattern.
  static const String channelId = LocalNotifications.restOverChannelId;

  /// Channels from earlier versions, deleted once per app run.
  static const oldChannelIds = ['rest_timer'];
  static const askedKey = 'rest_alarm.asked';

  @override
  Future<RestAlarmAccess> askOnce() async {
    // `get`, not `getBool`: a wrong stored type must not throw.
    if (_prefs.get(askedKey) == true) return RestAlarmAccess.alreadyAsked;
    await _prefs.setBool(askedKey, true);
    if (!await _notifications.requestPermission()) {
      return RestAlarmAccess.denied;
    }
    if (_service) return RestAlarmAccess.allowed;
    return await _notifications.canRingOnTime()
        ? RestAlarmAccess.allowed
        : RestAlarmAccess.needsOnTime;
  }

  @override
  Future<RestAlarmStatus> status() async {
    if (!await _notifications.notificationsEnabled()) {
      return RestAlarmStatus.off;
    }
    if (_service) return RestAlarmStatus.on;
    return await _notifications.canRingOnTime()
        ? RestAlarmStatus.on
        : RestAlarmStatus.late;
  }

  @override
  Future<RestAlarmStatus> turnOn() async {
    if (!await _notifications.requestPermission()) {
      await _notifications.openNotificationSettings();
    }
    return await status();
  }

  @override
  Future<void> openOnTimeSettings() => _notifications.openOnTimeSettings();

  @override
  Future<void> prepareChannels(RestAlarmNotice notice) =>
      _prepared ??= () async {
        await (_cleaned ??= _notifications.deleteChannels(oldChannelIds));
        await _notifications.createRestChannels(
          overName: notice.channelName,
          runningName: notice.runningChannelName,
        );
      }();

  @override
  Future<void> schedule(RestAlarmNotice notice) async {
    await (_cleaned ??= _notifications.deleteChannels(oldChannelIds));
    await _notifications.schedule(
      id: notificationId,
      at: notice.at,
      title: notice.title,
      body: notice.body,
      channelId: channelId,
      channelName: notice.channelName,
      color: AppColors.notificationAccent,
    );
  }

  @override
  Future<void> cancel() => _notifications.cancel(notificationId);

  @override
  Future<bool> openedApp() async =>
      await _notifications.openedApp() || await _timer.openedFromRest();
}
