import 'package:meta/meta.dart';

/// What the member answered when asked, at their first rest, whether the
/// app may tell them when a rest is over.
enum RestAlarmAccess {
  /// Notifications on, and they can ring on time.
  allowed,

  /// Notifications off (or the member said no).
  denied,

  /// Notifications on, but Android 14+ needs "Alarms & reminders" turned on
  /// for them to ring on time; until then they ring late (inexact). Only
  /// the fallback needs it on Android since the rest timer service
  /// (docs/designs/rest_timer_service.md), so Android no longer answers
  /// this.
  needsOnTime,

  /// Asked before; nothing to show.
  alreadyAsked,
}

/// Where "Rest over" stands right now, read live from the phone every time
/// (the member can change it in Settings at any moment).
enum RestAlarmStatus {
  /// Notifications are allowed and ring on time.
  on,

  /// Notifications are off: nothing rings with the phone locked.
  off,

  /// Android 12+: notifications are on but "Alarms & reminders" is off, so
  /// the alarm may ring up to an hour late (developer.android.com,
  /// "Schedule alarms"). Android no longer answers this since the rest
  /// timer service: that alarm is only the fallback when the service is
  /// refused.
  late,
}

/// The notification shown when a rest ends while the app isn't on screen.
@immutable
class RestAlarmNotice {
  const new({
    required this.at,
    required this.title,
    required this.body,
    required this.channelName,
    required this.runningText,
    required this.runningChannelName,
  });

  /// When the rest ends.
  final DateTime at;

  /// "Rest over".
  final String title;

  /// "Squat · set 2": the set to do next.
  final String body;

  /// The Android notification channel's name ("Rest timer").
  final String channelName;

  /// "Rest · Squat · set 2": the text of the countdown shown while the
  /// Android rest timer service runs.
  final String runningText;

  /// The Android channel name of that countdown ("Rest countdown").
  final String runningChannelName;

  @override
  bool operator ==(Object other) =>
      other is RestAlarmNotice &&
      other.at == at &&
      other.title == title &&
      other.body == body &&
      other.channelName == channelName &&
      other.runningText == runningText &&
      other.runningChannelName == runningChannelName;

  @override
  int get hashCode => Object.hash(
    at,
    title,
    body,
    channelName,
    runningText,
    runningChannelName,
  );
}

/// Rings when a rest is over while the phone is locked or the app is in the
/// background (on screen, `RestChime` rings instead). Local notifications
/// (nothing leaves the phone); wired in `core/di/dependencies.dart`.
abstract interface class RestAlarm {
  /// Asks for permission the first time only (the first rest, never at
  /// launch); later calls answer [RestAlarmAccess.alreadyAsked].
  Future<RestAlarmAccess> askOnce();

  /// Where "Rest over" stands now; asks the phone every time, never reads
  /// what was stored.
  Future<RestAlarmStatus> status();

  /// Shows the system prompt when the phone still can; when notifications
  /// are still off after it, opens the app's notification settings. Returns
  /// the status afterwards.
  Future<RestAlarmStatus> turnOn();

  /// Opens the system page where "Alarms & reminders" is turned on.
  Future<void> openOnTimeSettings();

  /// Android: creates the notification channels (names from [notice]) once
  /// per app run, before the rest timer service needs them. Nothing
  /// elsewhere.
  Future<void> prepareChannels(RestAlarmNotice notice);

  /// Schedules [notice], replacing the one scheduled before.
  Future<void> schedule(RestAlarmNotice notice);

  /// Removes the scheduled (or shown) notice, if any.
  Future<void> cancel();

  /// True when the app was opened by tapping the notice.
  Future<bool> openedApp();
}

/// Does nothing: before start-up has run, and in tests that don't care.
class SilentRestAlarm implements RestAlarm {
  const new();

  @override
  Future<RestAlarmAccess> askOnce() async => RestAlarmAccess.alreadyAsked;

  @override
  Future<RestAlarmStatus> status() async => RestAlarmStatus.on;

  @override
  Future<RestAlarmStatus> turnOn() async => RestAlarmStatus.on;

  @override
  Future<void> openOnTimeSettings() async {}

  @override
  Future<void> prepareChannels(RestAlarmNotice notice) async {}

  @override
  Future<void> schedule(RestAlarmNotice notice) async {}

  @override
  Future<void> cancel() async {}

  @override
  Future<bool> openedApp() async => false;
}
