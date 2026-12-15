import 'package:screen_brightness/screen_brightness.dart';

/// Raises the screen to full brightness while the member's gym card is on
/// screen (a phone screen is scanned at the desk) and puts it back after.
///
/// Only this app's brightness changes, never the system's: no permission is
/// needed (screen_brightness 2.1.12, checked 2026-12-14).
abstract interface class ScreenBrightnessControl {
  /// Full brightness for this app.
  Future<void> raise();

  /// Back to what the phone had before [raise].
  Future<void> restore();
}

/// Never fails the card: a phone that cannot change its brightness just
/// shows the card as it is.
class PluginScreenBrightness implements ScreenBrightnessControl {
  const new();

  @override
  Future<void> raise() async {
    try {
      await ScreenBrightness.instance.setApplicationScreenBrightness(1);
    } on Object {
      return;
    }
  }

  @override
  Future<void> restore() async {
    try {
      await ScreenBrightness.instance.resetApplicationScreenBrightness();
    } on Object {
      return;
    }
  }
}

/// Until `Dependencies.init`, and in tests.
class SilentScreenBrightness implements ScreenBrightnessControl {
  const new();

  @override
  Future<void> raise() async {}

  @override
  Future<void> restore() async {}
}
