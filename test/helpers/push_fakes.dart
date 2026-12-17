import 'dart:async';

import 'package:gym_tracker/core/push/push_service.dart';

const gymA = '11111111-1111-4111-8111-111111111111';
const annA = '22222222-2222-4222-8222-222222222222';

/// A [PushService] that records what the app asked of it.
class FakePushService implements PushService {
  new({
    this.available = true,
    this.enabled = false,
    this.enableResult = PushEnableResult.enabled,
    this.failDisable = false,
  });

  bool available;
  bool enabled;
  PushEnableResult enableResult;
  bool failDisable;
  final List<String> calls = [];
  PushTexts? texts;
  PushNewsTap? launch;
  final StreamController<PushNewsTap> tapController =
      StreamController<PushNewsTap>.broadcast();

  @override
  bool get isAvailable => available;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<PushEnableResult> enable({required String lang}) async {
    calls.add('enable:$lang');
    if (enableResult == PushEnableResult.enabled) enabled = true;
    return enableResult;
  }

  @override
  Future<void> disable() async {
    calls.add('disable');
    if (failDisable) throw StateError('boom');
    enabled = false;
  }

  @override
  Future<void> stopLocal() async {
    calls.add('stopLocal');
    if (failDisable) throw StateError('boom');
    enabled = false;
  }

  @override
  Future<void> refreshIfEnabled({required String lang}) async =>
      calls.add('refresh:$lang');

  @override
  void useTexts(PushTexts texts) => this.texts = texts;

  @override
  Stream<PushNewsTap> get taps => tapController.stream;

  @override
  Future<PushNewsTap?> launchTap() async => launch;
}

/// The Firebase side, scripted.
class FakeMessagingAdapter implements PushMessagingAdapter {
  new({this.supported = true, this.platform = 'android'});

  bool supported;
  @override
  String platform;
  bool failPrepare = false;
  bool failRegister = false;
  bool failUnregister = false;

  /// What `register()` makes `onRegistered` say (null: nothing).
  String? tokenOnRegister = 'fid-token-0123456789';
  Map<String, Object?>? initial;
  final List<String> calls = [];
  final StreamController<String> registered =
      StreamController<String>.broadcast();
  final StreamController<PushMessage> messages =
      StreamController<PushMessage>.broadcast();
  final StreamController<Map<String, Object?>> opened =
      StreamController<Map<String, Object?>>.broadcast();

  @override
  bool get isSupported => supported;

  @override
  Future<void> initialize() async => calls.add('initialize');

  @override
  Future<void> prepare() async {
    calls.add('prepare');
    if (failPrepare) throw StateError('no_apns_token');
  }

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> register() async {
    calls.add('register');
    if (failRegister) throw StateError('no play services');
    final token = tokenOnRegister;
    if (token != null) scheduleMicrotask(() => registered.add(token));
  }

  @override
  Future<void> unregister() async {
    calls.add('unregister');
    if (failUnregister) throw StateError('offline');
  }

  @override
  Stream<String> get onRegistered => registered.stream;

  @override
  Stream<PushMessage> get onMessage => messages.stream;

  @override
  Stream<Map<String, Object?>> get onOpened => opened.stream;

  @override
  Future<Map<String, Object?>?> initialOpenData() async => initial;
}

class FakeTokenRemote implements PushTokenRemote {
  new();

  bool saveOk = true;
  bool deleteFails = false;
  final List<String> saved = [];
  final List<String> deleted = [];
  final List<String> langs = [];

  @override
  Future<bool> save({
    required String token,
    required String platform,
    required String lang,
  }) async {
    saved.add('$platform:$token');
    langs.add(lang);
    return saveOk;
  }

  @override
  Future<void> delete(String token) async {
    deleted.add(token);
    if (deleteFails) throw StateError('offline');
  }
}

class FakeNotifier implements PushNotifier {
  new();

  bool permission = true;
  bool granted = true;
  final List<String> calls = [];
  final List<String> shown = [];
  PushNewsTap? launch;
  final StreamController<PushNewsTap> tapController =
      StreamController<PushNewsTap>.broadcast();

  @override
  Future<bool> requestPermission() async {
    calls.add('requestPermission');
    if (permission) granted = true;
    return permission;
  }

  @override
  Future<bool> permissionGranted() async => granted;

  @override
  Future<void> createChannel(PushTexts texts) async =>
      calls.add('channel:${texts.channelName}');

  @override
  Future<void> show({
    required String title,
    required String body,
    required PushTexts texts,
    required PushNewsTap tap,
  }) async => shown.add('$title|$body|${tap.gymId}');

  @override
  Stream<PushNewsTap> get taps => tapController.stream;

  @override
  Future<PushNewsTap?> launchTap() async => launch;
}
