import 'package:gym_tracker/features/workout/domain/services/rest_alarm.dart';

/// Records what the app asked of the notification, newest last.
class FakeRestAlarm implements RestAlarm {
  new({
    this.access = RestAlarmAccess.allowed,
    this.current = RestAlarmStatus.on,
  });

  /// What [askOnce] answers the first time.
  RestAlarmAccess access;
  bool opened = false;

  /// What [status] answers (read live, so tests can change it).
  RestAlarmStatus current;
  int turnedOn = 0;

  int asked = 0;
  int openedSettings = 0;
  final calls = <String>[];

  /// The notice waiting to ring; null when none.
  RestAlarmNotice? scheduled;

  @override
  Future<RestAlarmAccess> askOnce() async =>
      asked++ == 0 ? access : RestAlarmAccess.alreadyAsked;

  @override
  Future<RestAlarmStatus> status() async => current;

  @override
  Future<RestAlarmStatus> turnOn() async {
    turnedOn++;
    return current;
  }

  @override
  Future<void> openOnTimeSettings() async => openedSettings++;

  /// How many times the channels were prepared, and for which notice.
  int prepared = 0;

  @override
  Future<void> prepareChannels(RestAlarmNotice notice) async => prepared++;

  @override
  Future<void> schedule(RestAlarmNotice notice) async {
    calls.add('schedule');
    scheduled = notice;
  }

  @override
  Future<void> cancel() async {
    calls.add('cancel');
    scheduled = null;
  }

  @override
  Future<bool> openedApp() async => opened;
}
