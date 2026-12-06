import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/haptics/strong_vibration.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger
      ..setMockMethodCallHandler(StrongVibration.channel, null)
      ..setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('Android sends the pattern on azm/vibrate', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(StrongVibration.channel, (call) async {
      calls.add(call);
      return null;
    });

    await const StrongVibration().buzz();

    expect(calls.single.method, 'pattern');
    expect(calls.single.arguments, [0, 400, 200, 400, 200, 600]);
  });

  test('iOS vibrates three times', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final waits = <Duration>[];
    var buzzes = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') buzzes++;
      return null;
    });

    await StrongVibration(wait: (d) async => waits.add(d)).buzz();

    expect(buzzes, 3);
    expect(waits, hasLength(2));
  });

  test('a channel error does not throw', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(StrongVibration.channel, (_) async {
      throw PlatformException(code: 'boom');
    });

    await expectLater(const StrongVibration().buzz(), completes);
  });

  test('a missing plugin does not throw', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await expectLater(const StrongVibration().buzz(), completes);
  });

  test('other platforms do nothing', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(StrongVibration.channel, (call) async {
      calls.add(call);
      return null;
    });

    await const StrongVibration().buzz();

    expect(calls, isEmpty);
  });
}
