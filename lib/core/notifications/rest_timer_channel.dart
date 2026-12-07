import 'dart:async';

import 'package:flutter/services.dart';

/// The rest between sets, counted down by an Android foreground service
/// (`RestTimerService.kt`) while the app is out of sight, so "Rest over"
/// rings on time with the phone locked and no special permission
/// (docs/designs/rest_timer_service.md).
///
/// Dart only says which rest is running; native code notices that the app
/// left the screen (`MainActivity.onStop`) and starts the service.
abstract interface class RestTimer {
  /// A rest ends at [endsAt]; replaces the one armed before. [title] and
  /// [body] are the "Rest over" notification, [runningText] the countdown
  /// shown meanwhile, [color] an ARGB value.
  Future<void> arm({
    required DateTime endsAt,
    required String title,
    required String body,
    required String runningText,
    required int color,
  });

  /// No rest is running (skipped, finished, discarded).
  Future<void> disarm();

  /// True when the app was started by tapping the "Rest over" notification.
  /// Read once: native clears it.
  Future<bool> openedFromRest();

  /// Android refused to start the service (or to make it a foreground
  /// service): the app falls back to a scheduled notification.
  Stream<void> get refused;

  /// The "Rest over" notification was tapped while the app was running.
  Stream<void> get opened;
}

/// [RestTimer] over the `azm/rest_timer` method channel (MainActivity.kt).
/// Never throws: a phone without it just has no service.
class ChannelRestTimer implements RestTimer {
  new() {
    channel.setMethodCallHandler(_fromNative);
  }

  static const channel = MethodChannel('azm/rest_timer');

  final _refused = StreamController<void>.broadcast();
  final _opened = StreamController<void>.broadcast();

  Future<Object?> _fromNative(MethodCall call) async {
    switch (call.method) {
      case 'refused':
        _refused.add(null);
      case 'opened':
        _opened.add(null);
    }
    return null;
  }

  @override
  Stream<void> get refused => _refused.stream;

  @override
  Stream<void> get opened => _opened.stream;

  @override
  Future<void> arm({
    required DateTime endsAt,
    required String title,
    required String body,
    required String runningText,
    required int color,
  }) => _call('arm', {
    'endsAt': endsAt.millisecondsSinceEpoch,
    'title': title,
    'body': body,
    'runningText': runningText,
    'color': color,
  });

  @override
  Future<void> disarm() => _call('disarm');

  @override
  Future<bool> openedFromRest() async {
    try {
      return await channel.invokeMethod<bool>('openedFromRest') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> _call(String method, [Object? arguments]) async {
    try {
      await channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}

/// Does nothing: iOS, and tests that don't care.
class NoRestTimer implements RestTimer {
  const new();

  @override
  Future<void> arm({
    required DateTime endsAt,
    required String title,
    required String body,
    required String runningText,
    required int color,
  }) async {}

  @override
  Future<void> disarm() async {}

  @override
  Future<bool> openedFromRest() async => false;

  @override
  Stream<void> get refused => const Stream.empty();

  @override
  Stream<void> get opened => const Stream.empty();
}
