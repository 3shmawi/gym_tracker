import 'dart:async';

import 'package:gym_tracker/core/push/push_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [PushService] on Firebase Cloud Messaging, Android and iPhone. Everything
/// that touches Firebase is behind [PushMessagingAdapter], so this class is
/// tested with fakes.
///
/// The phone's registration id (the Firebase Installation ID, the target of a
/// direct HTTP v1 send) is kept in the app's private preferences only to be
/// able to remove it from the server when the person turns notifications off.
/// It is never logged and never goes to analytics.
class FirebasePushService implements PushService {
  new({
    required this._adapter,
    required this._remote,
    required this._notifier,
    required this._prefs,
    this.registrationTimeout = const Duration(seconds: 20),
  });

  final PushMessagingAdapter _adapter;
  final PushTokenRemote _remote;
  final PushNotifier _notifier;
  final SharedPreferences _prefs;
  final Duration registrationTimeout;

  static const enabledKey = 'push_enabled';
  static const tokenKey = 'push_token';

  PushTexts _texts = const PushTexts(channelName: 'Gym news');
  String _lang = 'en';
  final StreamController<PushNewsTap> _taps =
      StreamController<PushNewsTap>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];
  Completer<bool>? _firstToken;

  bool get _wasEnabled => _prefs.get(enabledKey) == true;
  String? get _storedToken {
    final value = _prefs.get(tokenKey);
    return value is String && value.isNotEmpty ? value : null;
  }

  @override
  bool get isAvailable => _adapter.isSupported;

  @override
  Stream<PushNewsTap> get taps => _taps.stream;

  @override
  void useTexts(PushTexts texts) => _texts = texts;

  @override
  Future<bool> isEnabled() async {
    if (!isAvailable || !_wasEnabled) return false;
    return await _notifier.permissionGranted();
  }

  @override
  Future<PushEnableResult> enable({required String lang}) async {
    if (!isAvailable) return PushEnableResult.unavailable;
    _lang = lang;
    try {
      if (!await _notifier.requestPermission()) return PushEnableResult.denied;
      await _adapter.initialize();
      await _notifier.createChannel(_texts);
      final first = _firstToken = Completer<bool>();
      _listen();
      await _adapter.prepare();
      await _adapter.register();
      final ok = await first.future.timeout(
        registrationTimeout,
        onTimeout: () => false,
      );
      if (!ok) {
        await _quietStop(serverToo: false);
        return PushEnableResult.failed;
      }
      await _prefs.setBool(enabledKey, true);
      return PushEnableResult.enabled;
    } on Object {
      await _quietStop(serverToo: false);
      return PushEnableResult.failed;
    } finally {
      _firstToken = null;
    }
  }

  @override
  Future<void> refreshIfEnabled({required String lang}) async {
    if (!isAvailable || !_wasEnabled) return;
    _lang = lang;
    try {
      if (!await _notifier.permissionGranted()) {
        // The phone's settings took the permission away: that is "off".
        await _turnOff(serverToo: true);
        return;
      }
      await _adapter.initialize();
      await _notifier.createChannel(_texts);
      _listen();
      await _adapter.prepare();
      await _adapter.register();
    } on Object {
      // Offline or Firebase unavailable: tried again at the next start.
      return;
    }
  }

  @override
  Future<void> disable() => _turnOff(serverToo: true);

  @override
  Future<void> stopLocal() => _turnOff(serverToo: false);

  @override
  Future<PushNewsTap?> launchTap() async {
    try {
      if (isAvailable && _wasEnabled) {
        final data = await _adapter.initialOpenData();
        final tap = data == null ? null : PushNewsTap.tryParse(data);
        if (tap != null) return tap;
      }
      return await _notifier.launchTap();
    } on Object {
      return null;
    }
  }

  /// The listeners, once: ids, messages that arrive while the app is open and
  /// taps.
  void _listen() {
    if (_subs.isNotEmpty) return;
    _subs
      ..add(_adapter.onRegistered.listen(_onToken))
      ..add(_adapter.onMessage.listen(_onMessage))
      ..add(
        _adapter.onOpened.listen((data) {
          final tap = PushNewsTap.tryParse(data);
          if (tap != null) _taps.add(tap);
        }),
      )
      ..add(_notifier.taps.listen(_taps.add));
  }

  Future<void> _onToken(String token) async {
    var saved = false;
    try {
      saved = await _remote.save(
        token: token,
        platform: _adapter.platform,
        lang: _lang,
      );
    } on Object {
      saved = false;
    }
    if (saved) await _prefs.setString(tokenKey, token);
    final first = _firstToken;
    if (first != null && !first.isCompleted) first.complete(saved);
  }

  Future<void> _onMessage(PushMessage message) async {
    final tap = PushNewsTap.tryParse(message.data);
    if (tap == null) return;
    final title = _cut(message.title ?? '', 140);
    final body = _cut(message.body ?? '', 400);
    if (title.isEmpty && body.isEmpty) return;
    try {
      await _notifier.show(title: title, body: body, texts: _texts, tap: tap);
    } on Object {
      return;
    }
  }

  static String _cut(String text, int max) {
    final points = text.runes.toList(growable: false);
    return points.length <= max ? text : String.fromCharCodes(points.take(max));
  }

  /// Off, for this person's choice, a sign-out, or the phone taking the
  /// permission back. Locally always; on the server when [serverToo] (needs
  /// the session, so a sign-out calls it before the session ends).
  Future<void> _turnOff({required bool serverToo}) async {
    final token = _storedToken;
    if (!_wasEnabled && token == null) return;
    await _quietStop(serverToo: serverToo, token: token);
  }

  Future<void> _quietStop({required bool serverToo, String? token}) async {
    final known = token ?? _storedToken;
    await _prefs.remove(enabledKey);
    await _prefs.remove(tokenKey);
    if (serverToo && known != null) {
      try {
        await _remote.delete(known);
      } on Object {
        // The server drops a dead id by itself (UNREGISTERED, 60 days).
      }
    }
    try {
      await _adapter.initialize();
      await _adapter.unregister();
    } on Object {
      // Offline or already unregistered: the server stops by itself.
    }
    try {
      await _adapter.stop();
    } on Object {
      // Only turns iOS auto-init off; tried again at the next turn-off.
    }
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
  }
}
