import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/notifications/local_notifications.dart';

/// The plugin's method channel, answered like the phone would.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  late List<MethodCall> calls;
  late Map<String, Object?> answers;

  void on(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    FlutterLocalNotificationsPlatform.instance =
        platform == TargetPlatform.android
        ? AndroidFlutterLocalNotificationsPlugin()
        : IOSFlutterLocalNotificationsPlugin();
  }

  setUp(() {
    calls = [];
    answers = {
      'initialize': true,
      'requestNotificationsPermission': true,
      'requestPermissions': true,
      'canScheduleExactNotifications': true,
      'areNotificationsEnabled': true,
      'checkPermissions': {'isEnabled': true},
      'getNotificationAppLaunchDetails': {'notificationLaunchedApp': false},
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

  Future<bool> reminderIn(LocalNotifications n, Duration d) =>
      n.scheduleReminder(
        id: 71001,
        at: DateTime.now().add(d),
        title: 'Ends soon',
        body: 'Renew',
        channelId: 'gym_card',
        channelName: 'Gym reminders',
      );

  Future<bool> scheduleIn(LocalNotifications n, Duration d) => n.schedule(
    id: 1,
    at: DateTime.now().add(d),
    title: 'Rest over',
    body: 'Squat · set 2',
    channelId: 'rest_over',
    channelName: 'Rest timer',
  );

  group('Android', () {
    setUp(() => on(TargetPlatform.android));

    test('initialises once and never asks at start-up', () async {
      final n = LocalNotifications();
      await n.cancel(1);
      await n.cancel(1);
      expect(methods().where((m) => m == 'initialize'), hasLength(1));
      expect(methods(), isNot(contains('requestNotificationsPermission')));
      final init = calls.first.arguments as Map<Object?, Object?>;
      expect(init['defaultIcon'], LocalNotifications.androidIcon);
    });

    test('asks the Android 13+ way', () async {
      expect(await LocalNotifications().requestPermission(), isTrue);
      expect(methods(), contains('requestNotificationsPermission'));
    });

    test('schedules an exact alarm, at the given moment', () async {
      final n = LocalNotifications();
      expect(await scheduleIn(n, const Duration(seconds: 90)), isTrue);
      final call = calls.singleWhere((c) => c.method == 'zonedSchedule');
      final args = call.arguments as Map<Object?, Object?>;
      expect(args['title'], 'Rest over');
      expect(args['body'], 'Squat · set 2');
      final details = args['platformSpecifics']! as Map<Object?, Object?>;
      expect(details['scheduleMode'], 'exactAllowWhileIdle');
      expect(details['channelId'], 'rest_over');
      expect(details['icon'], LocalNotifications.androidIcon);
    });

    test('no exact alarms (Android 14+ default): still rings, inexact '
        '(field test 2026-11-03: it never rang)', () async {
      answers['canScheduleExactNotifications'] = false;
      final n = LocalNotifications();
      expect(await n.canRingOnTime(), isFalse);
      expect(await scheduleIn(n, const Duration(seconds: 90)), isTrue);
      final call = calls.singleWhere((c) => c.method == 'zonedSchedule');
      final args = call.arguments as Map<Object?, Object?>;
      final details = args['platformSpecifics']! as Map<Object?, Object?>;
      expect(details['scheduleMode'], 'inexactAllowWhileIdle');
    });

    test(
      'the background notification is loud: alarm category, pattern',
      () async {
        await scheduleIn(LocalNotifications(), const Duration(seconds: 90));
        final call = calls.singleWhere((c) => c.method == 'zonedSchedule');
        final args = call.arguments as Map<Object?, Object?>;
        final details = args['platformSpecifics']! as Map<Object?, Object?>;
        expect(details['importance'], Importance.max.value);
        expect(details['priority'], Priority.max.value);
        expect(details['category'], AndroidNotificationCategory.alarm.name);
        expect(details['enableVibration'], isTrue);
        expect(details['vibrationPattern'], [0, 400, 200, 400, 200, 600]);
        expect(details['playSound'], isTrue);
        expect(details['autoCancel'], isTrue);
      },
    );

    test('a failed initialisation is tried again', () async {
      answers['initialize'] = false;
      final n = LocalNotifications();
      expect(await n.requestPermission(), isFalse);
      answers['initialize'] = true;
      expect(await n.requestPermission(), isTrue);
      expect(methods().where((m) => m == 'initialize'), hasLength(2));
    });

    test('notificationsEnabled reads the phone live', () async {
      final n = LocalNotifications();
      expect(await n.notificationsEnabled(), isTrue);
      answers['areNotificationsEnabled'] = false;
      expect(await n.notificationsEnabled(), isFalse);
      expect(methods(), isNot(contains('requestNotificationsPermission')));
    });

    test('openNotificationSettings opens the app page', () async {
      await LocalNotifications().openNotificationSettings();
      expect(methods(), contains('openAppNotificationSettings'));
    });

    test("createRestChannels: the loud channel keeps today's settings, the "
        'countdown channel is quiet', () async {
      await LocalNotifications().createRestChannels(
        overName: 'Rest timer',
        runningName: 'Rest countdown',
      );
      final created = [
        for (final c in calls)
          if (c.method == 'createNotificationChannel')
            c.arguments! as Map<Object?, Object?>,
      ];
      expect(created, hasLength(2));
      final over = created.singleWhere((m) => m['id'] == 'rest_over');
      expect(over['name'], 'Rest timer');
      expect(over['importance'], Importance.max.value);
      expect(over['playSound'], isTrue);
      expect(over['enableVibration'], isTrue);
      expect(over['vibrationPattern'], [0, 400, 200, 400, 200, 600]);
      expect(over['showBadge'], isTrue);
      final running = created.singleWhere((m) => m['id'] == 'rest_running');
      expect(running['name'], 'Rest countdown');
      expect(running['importance'], Importance.low.value);
      expect(running['playSound'], isFalse);
      expect(running['enableVibration'], isFalse);
    });

    test('deleteChannels removes old channels', () async {
      await LocalNotifications().deleteChannels(['a', 'b']);
      final deleted = calls.where(
        (c) => c.method == 'deleteNotificationChannel',
      );
      expect(deleted.map((c) => c.arguments), ['a', 'b']);
    });

    test('a moment already past is skipped', () async {
      final n = LocalNotifications();
      expect(await scheduleIn(n, const Duration(seconds: -5)), isFalse);
      expect(methods(), isNot(contains('zonedSchedule')));
    });

    test(
      'a reminder is calm and inexact, and skips a moment gone by',
      () async {
        final n = LocalNotifications();
        expect(await reminderIn(n, const Duration(seconds: -5)), isFalse);
        expect(methods(), isNot(contains('zonedSchedule')));
        expect(await reminderIn(n, const Duration(hours: 5)), isTrue);
        final call = calls.singleWhere((c) => c.method == 'zonedSchedule');
        final args = call.arguments as Map<Object?, Object?>;
        expect(args['id'], 71001);
        final details = args['platformSpecifics']! as Map<Object?, Object?>;
        expect(details['scheduleMode'], 'inexactAllowWhileIdle');
        expect(details['channelId'], 'gym_card');
        expect(details['importance'], isNot(Importance.max.value));
        expect(details['category'], isNull, reason: 'not an alarm');
        expect(methods(), isNot(contains('canScheduleExactNotifications')));
      },
    );

    test('settings, cancel and launch details', () async {
      final n = LocalNotifications();
      await n.openOnTimeSettings();
      await n.cancel(1);
      expect(await n.openedApp(), isFalse);
      answers['getNotificationAppLaunchDetails'] = {
        'notificationLaunchedApp': true,
      };
      expect(await n.openedApp(), isTrue);
      expect(
        methods(),
        containsAll(['requestExactAlarmsPermission', 'cancel']),
      );
    });
  });

  group('Android gym news', () {
    setUp(() => on(TargetPlatform.android));

    test('the channel is "gym_news", made once named by the caller', () async {
      await LocalNotifications().createNewsChannel(name: 'أخبار الجيم');
      final call = calls.singleWhere(
        (c) => c.method == 'createNotificationChannel',
      );
      final args = call.arguments as Map<Object?, Object?>;
      expect(args['id'], LocalNotifications.newsChannelId);
      expect(args['id'], 'gym_news');
      expect(args['name'], 'أخبار الجيم');
    });

    test('a news notification is private on the lock screen', () async {
      await LocalNotifications().showNews(
        id: 91001,
        title: 'Iron House: Closed',
        body: 'We are closed.',
        channelName: 'Gym news',
        payload: '{"type":"announcement"}',
      );
      final call = calls.singleWhere((c) => c.method == 'show');
      final args = call.arguments as Map<Object?, Object?>;
      expect(args['id'], 91001);
      expect(args['payload'], '{"type":"announcement"}');
      final details = args['platformSpecifics']! as Map<Object?, Object?>;
      expect(details['channelId'], 'gym_news');
      expect(details['visibility'], NotificationVisibility.private.index);
    });

    test('the launch payload is only for a launch by a notification', () async {
      final n = LocalNotifications();
      expect(await n.launchPayload(), isNull);
      answers['getNotificationAppLaunchDetails'] = {
        'notificationLaunchedApp': true,
        'notificationResponse': {
          'notificationResponseType': 0,
          'id': 1,
          'payload': 'the-payload',
        },
      };
      expect(await n.launchPayload(), 'the-payload');
    });

    test('a tap on a notification with a payload reaches taps', () async {
      final n = LocalNotifications();
      await n.cancel(1);
      final seen = <String>[];
      final sub = n.taps.listen(seen.add);
      Future<void> tap(Object? payload) async {
        const codec = StandardMethodCodec();
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              codec.encodeMethodCall(
                MethodCall('didReceiveNotificationResponse', {
                  'notificationId': 1,
                  'notificationResponseType': 0,
                  'payload': payload,
                }),
              ),
              (_) {},
            );
      }

      await tap('{"type":"announcement"}');
      await tap(null);
      await tap('');
      await tap('x' * 600);
      await pumpEventQueue();
      expect(seen, ['{"type":"announcement"}']);
      await sub.cancel();
    });
  });

  group('iOS', () {
    setUp(() => on(TargetPlatform.iOS));

    test('rest channels: Android only', () async {
      await LocalNotifications().createRestChannels(
        overName: 'Rest timer',
        runningName: 'Rest countdown',
      );
      expect(methods(), isNot(contains('createNotificationChannel')));
    });

    test('asks for alert and sound, not badge', () async {
      expect(await LocalNotifications().requestPermission(), isTrue);
      final ask = calls.singleWhere((c) => c.method == 'requestPermissions');
      final args = ask.arguments as Map<Object?, Object?>;
      expect(
        (args['alert'], args['sound'], args['badge']),
        (true, true, false),
      );
    });

    test(
      'initialize answering false (nothing asked) is not a failure',
      () async {
        // What iOS really answers when no permission is requested at start-up.
        answers['initialize'] = false;
        final n = LocalNotifications();
        expect(await n.requestPermission(), isTrue);
        expect(await scheduleIn(n, const Duration(seconds: 60)), isTrue);
        expect(await n.notificationsEnabled(), isTrue);
        expect(
          methods(),
          containsAll([
            'requestPermissions',
            'zonedSchedule',
            'checkPermissions',
          ]),
        );
        expect(methods().where((m) => m == 'initialize'), hasLength(1));
      },
    );

    test(
      'the time goes out in whole seconds (iOS reads no microseconds)',
      () async {
        final n = LocalNotifications();
        final at = DateTime.now().add(
          const Duration(seconds: 60, microseconds: 123456),
        );
        await n.schedule(
          id: 1,
          at: at,
          title: 'Rest over',
          body: 'Squat · set 2',
          channelId: 'rest_over',
          channelName: 'Rest timer',
        );
        final call = calls.singleWhere((c) => c.method == 'zonedSchedule');
        final args = call.arguments as Map<Object?, Object?>;
        final iso = args['scheduledDateTimeISO8601']! as String;
        expect(iso, matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.000Z$')));
        final sent = DateTime.parse(iso);
        expect(sent.isBefore(at), isFalse, reason: 'never rings early');
        expect(sent.difference(at), lessThan(const Duration(seconds: 1)));
      },
    );

    test('initialisation asks nothing', () async {
      await LocalNotifications().cancel(1);
      final init = calls.first.arguments as Map<Object?, Object?>;
      expect(init['requestAlertPermission'], isFalse);
      expect(init['requestSoundPermission'], isFalse);
      expect(init['requestBadgePermission'], isFalse);
    });

    test('notificationsEnabled and settings', () async {
      final n = LocalNotifications();
      expect(await n.notificationsEnabled(), isTrue);
      answers['checkPermissions'] = {'isEnabled': false};
      expect(await n.notificationsEnabled(), isFalse);
      await n.openNotificationSettings();
      expect(methods(), contains('openAppNotificationSettings'));
    });

    test('deleteChannels does nothing on iOS', () async {
      await LocalNotifications().deleteChannels(['a']);
      expect(methods(), isNot(contains('deleteNotificationChannel')));
    });

    test('hidden and silent on screen; the chime as its sound', () async {
      await scheduleIn(LocalNotifications(), const Duration(seconds: 60));
      final call = calls.singleWhere((c) => c.method == 'zonedSchedule');
      final args = call.arguments as Map<Object?, Object?>;
      final details = args['platformSpecifics']! as Map<Object?, Object?>;
      expect(
        (
          details['presentAlert'],
          details['presentBanner'],
          details['presentList'],
          details['presentSound'],
        ),
        (false, false, false, false),
      );
      expect(details['sound'], 'rest_over.wav');
    });

    test('a reminder shows on screen and is not time-sensitive', () async {
      await reminderIn(LocalNotifications(), const Duration(hours: 5));
      final call = calls.singleWhere((c) => c.method == 'zonedSchedule');
      final args = call.arguments as Map<Object?, Object?>;
      final details = args['platformSpecifics']! as Map<Object?, Object?>;
      expect(
        (
          details['presentAlert'],
          details['presentBanner'],
          details['presentList'],
        ),
        (true, true, true),
      );
      expect(
        details['interruptionLevel'],
        isNot(InterruptionLevel.timeSensitive.index),
      );
    });

    test('time-sensitive: it breaks through Focus', () async {
      await scheduleIn(LocalNotifications(), const Duration(seconds: 60));
      final call = calls.singleWhere((c) => c.method == 'zonedSchedule');
      final args = call.arguments as Map<Object?, Object?>;
      final details = args['platformSpecifics']! as Map<Object?, Object?>;
      expect(
        details['interruptionLevel'],
        InterruptionLevel.timeSensitive.index,
      );
    });

    test('always on time; no settings page to open', () async {
      final n = LocalNotifications();
      expect(await n.canRingOnTime(), isTrue);
      await n.openOnTimeSettings();
      expect(await scheduleIn(n, const Duration(seconds: 60)), isTrue);
      expect(methods(), isNot(contains('requestExactAlarmsPermission')));
    });
  });

  test('other platforms: does nothing', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final n = LocalNotifications();
    expect(await n.requestPermission(), isFalse);
    expect(await scheduleIn(n, const Duration(seconds: 60)), isFalse);
    expect(await n.openedApp(), isFalse);
    expect(await n.notificationsEnabled(), isFalse);
    await n.openNotificationSettings();
    expect(calls, isEmpty);
  });
}
