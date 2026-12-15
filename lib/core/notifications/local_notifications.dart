import 'dart:async';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// Notifications scheduled on the phone itself (flutter_local_notifications
/// 23.0.4, checked 2026-12-05): nothing goes through a server, no token.
///
/// Asks for nothing at start-up: [requestPermission] is called by a feature
/// at the moment the notification makes sense (Apple: "make the request in
/// a context that helps people understand why").
class LocalNotifications {
  new({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  Future<bool>? _ready;

  /// White silhouette of the logo (`android/app/src/main/res/drawable-*`),
  /// kept from R8 by `res/raw/keep.xml`.
  static const androidIcon = 'ic_stat_rest';

  bool get _android => defaultTargetPlatform == TargetPlatform.android;
  bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  AndroidFlutterLocalNotificationsPlugin? get _androidPlugin => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  IOSFlutterLocalNotificationsPlugin? get _iosPlugin => _plugin
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();

  /// Taps on a notification that carries a payload (the gym news shown while
  /// the app is open), shared by every instance: the plugin keeps only the
  /// last `initialize` callback, so they all pass the same one.
  static final StreamController<String> _taps =
      StreamController<String>.broadcast();

  /// The payloads of tapped notifications (never the rest or card ones: they
  /// have none). The reader validates the text; it is never trusted.
  Stream<String> get taps => _taps.stream;

  static void _onResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload != null && payload.isNotEmpty && payload.length <= 512) {
      _taps.add(payload);
    }
  }

  /// Once; never asks for permission (the three iOS flags are false).
  Future<bool> _init() => _ready ??= () async {
    if (!_android && !_ios) return false;
    try {
      final ok = await _plugin.initialize(
        onDidReceiveNotificationResponse: _onResponse,
        settings: const InitializationSettings(
          android: AndroidInitializationSettings(androidIcon),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );
      // iOS answers whether permission was granted, which is always false
      // here: nothing is asked at start-up (the plugin answers NO when no
      // permission is requested). Reading that as a failure stopped every
      // call on iOS: no prompt, nothing scheduled, no Notifications row in
      // Settings (field test 2026-12-06). On iOS, finishing is the success.
      if (_ios || (ok ?? false)) return true;
    } on Object {
      _ready = null; // a later call tries again
      rethrow;
    }
    _ready = null;
    return false;
  }();

  /// Shows the system prompt the first time (iOS; Android 13+), else just
  /// answers. True when notifications may be shown.
  Future<bool> requestPermission() async {
    if (!await _init()) return false;
    if (_android) {
      return await _androidPlugin?.requestNotificationsPermission() ?? false;
    }
    return await _iosPlugin?.requestPermissions(alert: true, sound: true) ??
        false;
  }

  /// True when the phone lets this app show notifications right now (read
  /// live, never asks).
  Future<bool> notificationsEnabled() async {
    if (!await _init()) return false;
    if (_android) {
      return await _androidPlugin?.areNotificationsEnabled() ?? false;
    }
    if (_ios) return (await _iosPlugin?.checkPermissions())?.isEnabled ?? false;
    return false;
  }

  /// Opens this app's notification page in the phone's settings.
  Future<void> openNotificationSettings() async {
    if (!await _init()) return;
    if (_android) {
      await _androidPlugin?.openAppNotificationSettings();
    } else if (_ios) {
      await _iosPlugin?.openAppNotificationSettings();
    }
  }

  /// Android: deletes old channels by [ids] (a channel can't be changed, so
  /// a new one replaces it). Does nothing elsewhere.
  Future<void> deleteChannels(List<String> ids) async {
    if (!_android || !await _init()) return;
    for (final id in ids) {
      await _androidPlugin?.deleteNotificationChannel(channelId: id);
    }
  }

  /// The "Rest over" channel: today's loud settings, and the quiet one the
  /// rest timer service's countdown uses. Android channels can't change
  /// after creation, so Dart owns both (the service only posts to them).
  static const restOverChannelId = 'rest_over';
  static const restRunningChannelId = 'rest_running';

  /// Android: creates both rest channels (names localized by the caller).
  /// Safe to repeat: Android keeps the first settings. Does nothing
  /// elsewhere.
  Future<void> createRestChannels({
    required String overName,
    required String runningName,
  }) async {
    if (!_android || !await _init()) return;
    final android = _androidPlugin;
    if (android == null) return;
    await android.createNotificationChannel(
      AndroidNotificationChannel(
        restOverChannelId,
        overName,
        importance: Importance.max,
        vibrationPattern: Int64List.fromList(vibrationPattern),
      ),
    );
    await android.createNotificationChannel(
      AndroidNotificationChannel(
        restRunningChannelId,
        runningName,
        importance: Importance.low,
        playSound: false,
        enableVibration: false,
      ),
    );
  }

  /// Android 12+: exact alarms need "Alarms & reminders", off by default
  /// for new installs on Android 14+. An inexact alarm can be 10 minutes to
  /// an hour late (developer.android.com, "Schedule alarms"), too late for
  /// a rest. Always true on iOS.
  Future<bool> canRingOnTime() async {
    if (!await _init()) return false;
    if (!_android) return true;
    return await _androidPlugin?.canScheduleExactNotifications() ?? false;
  }

  /// Android: opens "Alarms & reminders" for this app.
  Future<void> openOnTimeSettings() async {
    if (!_android || !await _init()) return;
    await _androidPlugin?.requestExactAlarmsPermission();
  }

  /// Shows [title] / [body] at [at]. Skipped (false) when [at] has passed.
  /// On Android without "Alarms & reminders" it is scheduled inexact
  /// (`inexactAllowWhileIdle`): it may be late, but it still rings, which
  /// beats never ringing (field test 2026-11-03).
  Future<bool> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required String channelId,
    required String channelName,
    Color? color,
  }) async {
    final onTime = await canRingOnTime();
    if (!await _init()) return false;
    final when = tz.TZDateTime.from(wholeSecond(at), tz.UTC);
    if (!when.isAfter(tz.TZDateTime.now(tz.UTC))) return false;
    await _plugin.zonedSchedule(
      id: id,
      scheduledDate: when,
      title: title,
      body: body,
      androidScheduleMode: onTime
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
      notificationDetails: _details(channelId, channelName, color),
    );
    return true;
  }

  /// A calm reminder at [at] (the member's gym subscription, for one): the
  /// default importance, no alarm, no vibration pattern. Skipped (false) when
  /// [at] has passed. Never needs "Alarms & reminders": a reminder that
  /// arrives within the hour is as good as one on the minute, so it is always
  /// inexact.
  Future<bool> scheduleReminder({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required String channelId,
    required String channelName,
    Color? color,
  }) async {
    if (!await _init()) return false;
    final when = tz.TZDateTime.from(wholeSecond(at), tz.UTC);
    if (!when.isAfter(tz.TZDateTime.now(tz.UTC))) return false;
    await _plugin.zonedSchedule(
      id: id,
      scheduledDate: when,
      title: title,
      body: body,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          icon: androidIcon,
          color: color,
          visibility: NotificationVisibility.private,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          threadIdentifier: channelId,
        ),
      ),
    );
    return true;
  }

  /// The notification in the background: loud, with its own vibration
  /// pattern, in the "alarm or timer" category. On screen the app rings by
  /// itself (`RestChime`), so this never has to.
  static NotificationDetails _details(
    String channelId,
    String channelName,
    Color? color,
  ) => NotificationDetails(
    android: AndroidNotificationDetails(
      channelId,
      channelName,
      icon: androidIcon,
      color: color,
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.alarm,
      visibility: NotificationVisibility.public,
      // Vibration, sound and auto-cancel are on by default.
      vibrationPattern: Int64List.fromList(vibrationPattern),
    ),
    // The present* flags only matter while the app is on screen (iOS asks
    // the app then): hidden and silent, the in-app chime rings instead. The
    // sound for a locked phone or another app is [iosSound], set below.
    iOS: DarwinNotificationDetails(
      presentAlert: false,
      presentBanner: false,
      presentList: false,
      presentSound: false,
      sound: iosSound,
      threadIdentifier: channelId,
      // Breaks through Focus and the notification summary: a rest is over
      // now, not later. Needs the Time Sensitive Notifications capability
      // (Runner.entitlements); the member can still turn it off in Settings.
      interruptionLevel: InterruptionLevel.timeSensitive,
    ),
  );

  /// The chime in the iOS app bundle (`ios/Runner/rest_over.wav`, a copy of
  /// `assets/audio/rest_over.wav` made by `scripts/move_sounds.py`): the
  /// same sound on a locked phone as on screen.
  static const iosSound = 'rest_over.wav';

  /// Wait, buzz, wait, buzz, wait, buzz (milliseconds).
  static const vibrationPattern = <int>[0, 400, 200, 400, 200, 600];

  /// [at] rounded up to the next whole second. The plugin sends the time to
  /// iOS as ISO 8601 text, and `DateTime.now()` on iOS carries microseconds
  /// (".123456Z"); iOS's `NSISO8601DateFormatter` reads fractions only to
  /// the millisecond, so the date came out nil and the notice never rang
  /// (field test 2026-12-06). The trigger is to the second anyway; rounding
  /// up never rings early.
  @visibleForTesting
  static DateTime wholeSecond(DateTime at) {
    final ms = at.toUtc().microsecondsSinceEpoch;
    const perSecond = Duration.microsecondsPerSecond;
    final up = (ms + perSecond - 1) ~/ perSecond * perSecond;
    return DateTime.fromMicrosecondsSinceEpoch(up, isUtc: true);
  }

  /// Android: creates the gym news channel (name localized by the caller).
  /// Safe to repeat: Android keeps the first settings. The server names this
  /// channel in every message (`android.notification.channel_id`).
  Future<void> createNewsChannel({required String name}) async {
    if (!_android || !await _init()) return;
    await _androidPlugin?.createNotificationChannel(
      AndroidNotificationChannel(
        newsChannelId,
        name,
        importance: Importance.high,
      ),
    );
  }

  /// The gym news channel (docs/designs/gym_announcements.md §5 A12).
  static const newsChannelId = 'gym_news';

  /// Shows a gym news notification now (a push that arrived while the app was
  /// open; in the background the system shows it). Private on the lock screen.
  /// [payload] comes back from [taps] and [launchPayload].
  Future<void> showNews({
    required int id,
    required String title,
    required String body,
    required String channelName,
    required String payload,
    Color? color,
  }) async {
    if (!await _init()) return;
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      payload: payload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          newsChannelId,
          channelName,
          icon: androidIcon,
          color: color,
          importance: Importance.high,
          priority: Priority.high,
          visibility: NotificationVisibility.private,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          threadIdentifier: newsChannelId,
        ),
      ),
    );
  }

  /// The payload of the notification whose tap launched the app, or null.
  Future<String?> launchPayload() async {
    if (!await _init()) return null;
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return details.notificationResponse?.payload;
  }

  /// Removes notification [id], scheduled or already shown.
  Future<void> cancel(int id) async {
    if (!await _init()) return;
    await _plugin.cancel(id: id);
  }

  /// True when tapping one of this app's notifications opened the app. The
  /// payload is never read, so a notification can't steer the app.
  Future<bool> openedApp() async {
    if (!await _init()) return false;
    final details = await _plugin.getNotificationAppLaunchDetails();
    return details?.didNotificationLaunchApp ?? false;
  }
}
