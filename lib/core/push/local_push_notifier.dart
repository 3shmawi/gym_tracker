import 'dart:convert';

import 'package:gym_tracker/core/notifications/local_notifications.dart';
import 'package:gym_tracker/core/push/push_service.dart';
import 'package:gym_tracker/core/theme/app_colors.dart';

/// [PushNotifier] on [LocalNotifications]: the permission, the "Gym news"
/// channel and the notification the app makes itself while it is open.
class LocalPushNotifier implements PushNotifier {
  const new(this._notifications);

  final LocalNotifications _notifications;

  @override
  Future<bool> requestPermission() => _notifications.requestPermission();

  @override
  Future<bool> permissionGranted() => _notifications.notificationsEnabled();

  @override
  Future<void> createChannel(PushTexts texts) =>
      _notifications.createNewsChannel(name: texts.channelName);

  @override
  Future<void> show({
    required String title,
    required String body,
    required PushTexts texts,
    required PushNewsTap tap,
  }) => _notifications.showNews(
    id: notificationId(tap),
    title: title,
    body: body,
    channelName: texts.channelName,
    payload: payloadOf(tap),
    color: AppColors.notificationAccent,
  );

  /// One notification per announcement or request: showing it again replaces
  /// it. Kept in
  /// the 91000 range, away from the rest (1) and the card reminders (71xxx).
  static int notificationId(PushNewsTap tap) =>
      91000 +
      ((tap.announcementId.isEmpty ? tap.gymId : tap.announcementId).hashCode &
          0xffff);

  static String payloadOf(PushNewsTap tap) => jsonEncode({
    'type': tap.wireType,
    'gym_id': tap.gymId,
    'id': tap.announcementId,
  });

  /// Reads a payload; null for anything that is not exactly a news payload.
  static PushNewsTap? tapOf(String payload) {
    try {
      final data = jsonDecode(payload);
      if (data is! Map<String, Object?>) return null;
      return PushNewsTap.tryParse(data);
    } on FormatException {
      return null;
    }
  }

  @override
  Stream<PushNewsTap> get taps => _notifications.taps
      .map(tapOf)
      .where((tap) => tap != null)
      .cast<PushNewsTap>();

  @override
  Future<PushNewsTap?> launchTap() async {
    final payload = await _notifications.launchPayload();
    return payload == null ? null : tapOf(payload);
  }
}
