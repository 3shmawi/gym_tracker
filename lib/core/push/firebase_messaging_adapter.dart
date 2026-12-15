import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:gym_tracker/core/push/push_service.dart';

/// [PushMessagingAdapter] on `firebase_core 5.3.0` and `firebase_messaging
/// 17.2.0` (pub.dev, checked 2026-12-15). The only file that imports them.
///
/// * No `google-services.json`, no plist, no Gradle plugin: Firebase starts
///   from the four values of [PushConfig], and only when push is turned on.
/// * Registration is by Firebase Installation ID (`register()` and
///   `onRegistered`; AndroidManifest.xml turns it on with
///   `firebase_messaging_installation_id_enabled`), which is what the HTTP v1
///   `message.token` takes.
/// * No background handler: a message that arrives with the app closed is a
///   `notification` message the system shows itself.
class FirebaseMessagingAdapter implements PushMessagingAdapter {
  const new(this._config);

  final PushConfig _config;

  @override
  bool get isSupported =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      _config.isComplete;

  @override
  Future<void> initialize() async {
    if (Firebase.apps.isNotEmpty) return;
    await Firebase.initializeApp(
      options: FirebaseOptions(
        apiKey: _config.apiKey,
        appId: _config.appId,
        messagingSenderId: _config.messagingSenderId,
        projectId: _config.projectId,
      ),
    );
  }

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  @override
  Future<void> register() => _messaging.register();

  @override
  Future<void> unregister() => _messaging.unregister();

  @override
  Stream<String> get onRegistered => _messaging.onRegistered;

  @override
  Stream<PushMessage> get onMessage => FirebaseMessaging.onMessage.map(
    (m) => PushMessage(
      title: m.notification?.title,
      body: m.notification?.body,
      data: Map<String, Object?>.of(m.data),
    ),
  );

  @override
  Stream<Map<String, Object?>> get onOpened => FirebaseMessaging
      .onMessageOpenedApp
      .map((m) => Map<String, Object?>.of(m.data));

  @override
  Future<Map<String, Object?>?> initialOpenData() async {
    final message = await _messaging.getInitialMessage();
    return message == null ? null : Map<String, Object?>.of(message.data);
  }
}
