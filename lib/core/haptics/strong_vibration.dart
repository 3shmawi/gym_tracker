import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gym_tracker/core/monitoring/monitoring.dart';

/// A long, strong vibration the member feels with the phone in a pocket
/// (the "Rest over" chime). Needs no notification permission.
///
/// Android: a pattern through `azm/vibrate` (MainActivity.kt). iOS: three
/// system vibrations (about 0.4 s each, they work in silent mode). Never
/// throws: a missing vibrator is not worth breaking a workout.
class StrongVibration {
  const new({this.wait = Future<void>.delayed});

  /// Replaced in tests so they don't wait.
  final Future<void> Function(Duration) wait;

  static const channel = MethodChannel('azm/vibrate');

  /// Wait, buzz, wait, buzz, wait, buzz (milliseconds).
  static const pattern = <int>[0, 400, 200, 400, 200, 600];

  static const _iosGap = Duration(milliseconds: 600);

  Future<void> buzz() async {
    try {
      switch (defaultTargetPlatform) {
        case TargetPlatform.android:
          await channel.invokeMethod<void>('pattern', pattern);
        case TargetPlatform.iOS:
          for (var i = 0; i < 3; i++) {
            if (i > 0) await wait(_iosGap);
            await HapticFeedback.vibrate();
          }
        case TargetPlatform.fuchsia ||
            TargetPlatform.linux ||
            TargetPlatform.macOS ||
            TargetPlatform.windows:
          break;
      }
    } on MissingPluginException catch (error, stackTrace) {
      unawaited(Monitoring.captureException(error, stackTrace));
    } on PlatformException catch (error, stackTrace) {
      unawaited(Monitoring.captureException(error, stackTrace));
    }
  }
}
