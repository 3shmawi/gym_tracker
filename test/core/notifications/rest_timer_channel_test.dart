import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/notifications/rest_timer_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = ChannelRestTimer.channel;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  Object? Function(MethodCall call) answer = (_) => null;

  setUp(() {
    calls = [];
    answer = (_) => null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return answer(call);
    });
  });

  tearDown(() {
    messenger
      ..setMockMethodCallHandler(channel, null)
      ..setMockMessageHandler(channel.name, null);
  });

  test('uses the azm/rest_timer channel', () {
    expect(channel.name, 'azm/rest_timer');
  });

  test('arm sends the rest as plain values', () async {
    final endsAt = DateTime.fromMillisecondsSinceEpoch(1790000000000);
    await ChannelRestTimer().arm(
      endsAt: endsAt,
      title: 'Rest over',
      body: 'Squat · set 2',
      runningText: 'Rest · Squat · set 2',
      color: 0xFF112233,
    );
    expect(calls.single.method, 'arm');
    expect(calls.single.arguments, {
      'endsAt': 1790000000000,
      'title': 'Rest over',
      'body': 'Squat · set 2',
      'runningText': 'Rest · Squat · set 2',
      'color': 0xFF112233,
    });
  });

  test('disarm and openedFromRest', () async {
    answer = (call) => call.method == 'openedFromRest' ? true : null;
    final timer = ChannelRestTimer();
    await timer.disarm();
    expect(await timer.openedFromRest(), isTrue);
    expect([for (final c in calls) c.method], ['disarm', 'openedFromRest']);
  });

  test('a null answer counts as not opened', () async {
    expect(await ChannelRestTimer().openedFromRest(), isFalse);
  });

  test('platform errors are swallowed; openedFromRest is false', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'boom'),
    );
    final timer = ChannelRestTimer();
    await timer.arm(
      endsAt: DateTime(2026),
      title: 't',
      body: 'b',
      runningText: 'r',
      color: 1,
    );
    await timer.disarm();
    expect(await timer.openedFromRest(), isFalse);
  });

  test('a missing plugin (iOS, tests) is swallowed too', () async {
    messenger.setMockMethodCallHandler(channel, null);
    final timer = ChannelRestTimer();
    await timer.disarm();
    expect(await timer.openedFromRest(), isFalse);
  });

  Future<void> fromNative(String method) async {
    final done = Completer<void>();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method)),
      (_) => done.complete(),
    );
    await done.future;
  }

  test('refused and opened arrive as events', () async {
    final timer = ChannelRestTimer();
    var refused = 0;
    var opened = 0;
    final subs = [
      timer.refused.listen((_) => refused++),
      timer.opened.listen((_) => opened++),
    ];
    await fromNative('refused');
    await fromNative('opened');
    await fromNative('opened');
    await fromNative('unknown');
    await Future<void>.delayed(Duration.zero);
    expect((refused, opened), (1, 2));
    for (final s in subs) {
      await s.cancel();
    }
  });

  test('NoRestTimer does nothing', () async {
    const timer = NoRestTimer();
    await timer.arm(
      endsAt: DateTime(2026),
      title: 't',
      body: 'b',
      runningText: 'r',
      color: 1,
    );
    await timer.disarm();
    expect(await timer.openedFromRest(), isFalse);
    expect(await timer.refused.isEmpty, isTrue);
    expect(await timer.opened.isEmpty, isTrue);
    expect(calls, isEmpty);
  });
}
