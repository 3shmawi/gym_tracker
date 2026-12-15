import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/notifications/local_notifications.dart';
import 'package:gym_tracker/features/gym_card/data/notification_gym_card_reminders.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/reminder_plan.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_reminders.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The plugin's method channel, answered like the phone would.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  late List<MethodCall> calls;
  late Map<String, Object?> answers;
  late SharedPreferences prefs;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    calls = [];
    answers = {
      'initialize': true,
      'requestNotificationsPermission': true,
      'areNotificationsEnabled': true,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return answers[call.method];
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  List<String> methods() => [for (final c in calls) c.method];

  ReminderNotice notice(ReminderKind kind, {int days = 3}) => ReminderNotice(
    kind: kind,
    at: DateTime.now().add(Duration(days: days)),
    title: 'Ends soon',
    body: 'Renew at the front desk',
  );

  NotificationGymCardReminders reminders() =>
      NotificationGymCardReminders(LocalNotifications(), prefs);

  test('replaces: cancels the three, then schedules each notice', () async {
    await reminders().replace([
      notice(ReminderKind.endsInThreeDays),
      notice(ReminderKind.endsTomorrow, days: 5),
    ], channelName: 'Gym reminders');
    final cancels = calls.where((c) => c.method == 'cancel').toList();
    expect(cancels, hasLength(ReminderKind.values.length));
    final scheduled = calls.where((c) => c.method == 'zonedSchedule').toList();
    expect(scheduled, hasLength(2));
    final args = scheduled.first.arguments as Map<Object?, Object?>;
    expect(args['id'], ReminderKind.endsInThreeDays.notificationId);
    expect(args['title'], 'Ends soon');
    expect(args['body'], 'Renew at the front desk');
    expect(
      methods().indexOf('cancel'),
      lessThan(methods().indexOf('zonedSchedule')),
    );
  });

  test('is a calm, inexact reminder: no exact alarm needed', () async {
    await reminders().replace([
      notice(ReminderKind.endsTomorrow),
    ], channelName: 'Gym reminders');
    final call = calls.singleWhere((c) => c.method == 'zonedSchedule');
    final args = call.arguments as Map<Object?, Object?>;
    final android = args['platformSpecifics']! as Map<Object?, Object?>;
    expect(android['scheduleMode'], 'inexactAllowWhileIdle');
    expect(methods(), isNot(contains('canScheduleExactNotifications')));
    expect(android['channelId'], NotificationGymCardReminders.channelId);
    expect(android['channelName'], 'Gym reminders');
  });

  test('nothing to schedule: only cancels, and never asks', () async {
    answers['areNotificationsEnabled'] = false;
    await reminders().replace(const [], channelName: 'x');
    expect(methods(), isNot(contains('requestNotificationsPermission')));
    expect(methods(), isNot(contains('zonedSchedule')));
    expect(prefs.getBool(NotificationGymCardReminders.askedKey), isNull);
  });

  test('asks once, the first time there is something to schedule', () async {
    answers['areNotificationsEnabled'] = false;
    await reminders().replace([
      notice(ReminderKind.endsTomorrow),
    ], channelName: 'x');
    expect(
      methods().where((m) => m == 'requestNotificationsPermission'),
      hasLength(1),
    );
    expect(prefs.getBool(NotificationGymCardReminders.askedKey), isTrue);
  });

  test('said no before: no second prompt, nothing scheduled', () async {
    answers['areNotificationsEnabled'] = false;
    await prefs.setBool(NotificationGymCardReminders.askedKey, true);
    await reminders().replace([
      notice(ReminderKind.endsTomorrow),
    ], channelName: 'x');
    expect(methods(), isNot(contains('requestNotificationsPermission')));
    expect(methods(), isNot(contains('zonedSchedule')));
  });

  test('a prompt answered no schedules nothing', () async {
    answers['areNotificationsEnabled'] = false;
    answers['requestNotificationsPermission'] = false;
    await reminders().replace([
      notice(ReminderKind.endsTomorrow),
    ], channelName: 'x');
    expect(methods(), isNot(contains('zonedSchedule')));
  });

  test('a wrong stored value does not throw', () async {
    answers['areNotificationsEnabled'] = false;
    SharedPreferences.setMockInitialValues({
      NotificationGymCardReminders.askedKey: 'yes',
    });
    prefs = await SharedPreferences.getInstance();
    await reminders().replace([
      notice(ReminderKind.endsTomorrow),
    ], channelName: 'x');
    expect(methods(), contains('requestNotificationsPermission'));
  });

  test('cancelAll cancels each reminder id', () async {
    await reminders().cancelAll();
    final ids = [
      for (final c in calls.where((c) => c.method == 'cancel'))
        (c.arguments as Map<Object?, Object?>)['id'],
    ];
    expect(ids, [for (final k in ReminderKind.values) k.notificationId]);
  });

  test('a moment that has passed is skipped by the plugin layer', () async {
    await reminders().replace([
      ReminderNotice(
        kind: ReminderKind.endsTomorrow,
        at: DateTime.now().subtract(const Duration(hours: 1)),
        title: 't',
        body: 'b',
      ),
    ], channelName: 'x');
    expect(methods(), isNot(contains('zonedSchedule')));
  });
}
