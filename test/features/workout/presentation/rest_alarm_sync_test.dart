import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/workout/domain/services/rest_alarm.dart';
import 'package:gym_tracker/features/workout/presentation/rest_alarm_sync.dart';

import '../../../helpers/fake_rest_alarm.dart';
import '../../../helpers/fake_rest_chime.dart';

class _Failing extends FakeRestAlarm {
  @override
  Future<void> schedule(RestAlarmNotice notice) => Future.error('platform');

  @override
  Future<RestAlarmAccess> askOnce() => Future.error('platform');

  @override
  Future<RestAlarmStatus> turnOn() => Future.error('platform');
}

void main() {
  final now = DateTime(2026, 11, 2, 18);
  RestAlarmNotice notice({int seconds = 90, String body = 'Squat · set 2'}) =>
      RestAlarmNotice(
        at: now.add(Duration(seconds: seconds)),
        title: 'Rest over',
        body: body,
        channelName: 'Rest timer',
      );

  late FakeRestAlarm alarm;
  late FakeRestChime chime;
  late RestAlarmSync sync;
  setUp(() {
    alarm = FakeRestAlarm();
    chime = FakeRestChime();
    sync = RestAlarmSync(alarm, chime, now: () => now);
  });

  test('in front: nothing rings (the screen counts down itself)', () async {
    sync
      ..lifecycle(AppLifecycleState.resumed)
      ..rest(notice());
    await sync.idle;
    expect(alarm.scheduled, isNull);
  });

  group('iOS: scheduled as soon as the rest starts', () {
    // iOS suspends the app right after it leaves the screen, before a
    // schedule call made then could land (field test 2026-12-06).
    late RestAlarmSync ios;
    setUp(
      () => ios = RestAlarmSync(
        alarm,
        chime,
        now: () => now,
        scheduleInFront: true,
      ),
    );

    test('on screen, the notice is already waiting', () async {
      ios
        ..lifecycle(AppLifecycleState.resumed)
        ..rest(notice());
      await ios.idle;
      expect(alarm.scheduled, notice());
    });

    test('locking the phone sends nothing more', () async {
      ios
        ..lifecycle(AppLifecycleState.resumed)
        ..rest(notice());
      await ios.idle;
      final before = alarm.calls.length;
      ios
        ..lifecycle(AppLifecycleState.inactive)
        ..lifecycle(AppLifecycleState.paused);
      await ios.idle;
      expect(alarm.calls.length, before);
      expect(alarm.scheduled, notice());
    });

    test('+15 s moves it; skip removes it; the chime still rings', () async {
      var clock = now;
      final screen =
          RestAlarmSync(alarm, chime, now: () => clock, scheduleInFront: true)
            ..lifecycle(AppLifecycleState.resumed)
            ..rest(notice())
            ..rest(notice(seconds: 105));
      await screen.idle;
      expect(alarm.scheduled, notice(seconds: 105));
      clock = now.add(const Duration(seconds: 105, milliseconds: 250));
      screen.rest(null);
      await screen.idle;
      expect(alarm.scheduled, isNull);
      expect(chime.rings, 1);
    });

    test('closed: nothing waits', () async {
      ios
        ..lifecycle(AppLifecycleState.resumed)
        ..rest(notice());
      await ios.close();
      expect(alarm.scheduled, isNull);
    });
  });

  group('the rest ends on screen', () {
    test('rings right away (field test 2026-11-03)', () async {
      var clock = now;
      final screen = RestAlarmSync(alarm, chime, now: () => clock)
        ..lifecycle(AppLifecycleState.resumed)
        ..rest(notice());
      clock = now.add(const Duration(seconds: 90, milliseconds: 250));
      screen.rest(null);
      await screen.idle;
      expect(chime.rings, 1);
    });

    test('skipped early: silent', () async {
      var clock = now;
      final screen = RestAlarmSync(alarm, chime, now: () => clock)
        ..lifecycle(AppLifecycleState.resumed)
        ..rest(notice());
      clock = now.add(const Duration(seconds: 30));
      screen.rest(null);
      await screen.idle;
      expect(chime.rings, 0);
    });

    test('over long ago (it rang in the background): silent', () async {
      var clock = now;
      final screen = RestAlarmSync(alarm, chime, now: () => clock)
        ..rest(notice())
        ..lifecycle(AppLifecycleState.paused);
      clock = now.add(const Duration(minutes: 5));
      screen
        ..lifecycle(AppLifecycleState.resumed)
        ..rest(null);
      await screen.idle;
      expect(chime.rings, 0);
    });

    test('a new rest (a set logged) does not ring', () async {
      var clock = now;
      final screen = RestAlarmSync(alarm, chime, now: () => clock)
        ..lifecycle(AppLifecycleState.resumed)
        ..rest(notice());
      clock = now.add(const Duration(seconds: 91));
      screen.rest(notice(seconds: 200));
      await screen.idle;
      expect(chime.rings, 0);
    });

    test('closed screen: silent', () async {
      var clock = now;
      final screen = RestAlarmSync(alarm, chime, now: () => clock)
        ..lifecycle(AppLifecycleState.resumed)
        ..rest(notice());
      clock = now.add(const Duration(seconds: 90));
      await screen.close();
      expect(chime.rings, 0);
    });
  });

  group('ringInFront (another screen than the workout)', () {
    test('rings while in front', () async {
      sync
        ..lifecycle(AppLifecycleState.resumed)
        ..ringInFront(notice());
      await sync.idle;
      expect(chime.rings, 1);
    });

    test('silent in the background (the notification does it)', () async {
      sync
        ..lifecycle(AppLifecycleState.paused)
        ..ringInFront(notice());
      await sync.idle;
      expect(chime.rings, 0);
    });

    test('silent once closed', () async {
      sync.lifecycle(AppLifecycleState.resumed);
      await sync.close();
      sync.ringInFront(notice());
      await sync.idle;
      expect(chime.rings, 0);
    });
  });

  test('locked or in the background during a rest: scheduled', () async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      sync
        ..lifecycle(AppLifecycleState.resumed)
        ..rest(notice())
        ..lifecycle(state);
      await sync.idle;
      expect(alarm.scheduled, notice(), reason: '$state');
    }
  });

  test('back in front: removed', () async {
    sync
      ..rest(notice())
      ..lifecycle(AppLifecycleState.paused)
      ..lifecycle(AppLifecycleState.resumed);
    await sync.idle;
    expect(alarm.scheduled, isNull);
  });

  test('+15 s moves it; skip, log or finish remove it', () async {
    sync
      ..lifecycle(AppLifecycleState.paused)
      ..rest(notice())
      ..rest(notice(seconds: 105));
    await sync.idle;
    expect(alarm.scheduled!.at, now.add(const Duration(seconds: 105)));

    sync.rest(null);
    await sync.idle;
    expect(alarm.scheduled, isNull);
  });

  test('an edit that changes the next set updates the text', () async {
    sync
      ..lifecycle(AppLifecycleState.paused)
      ..rest(notice())
      ..rest(notice(body: 'Squat · set 3'));
    await sync.idle;
    expect(alarm.scheduled!.body, 'Squat · set 3');
  });

  test('the same notice twice is sent once', () async {
    sync
      ..lifecycle(AppLifecycleState.paused)
      ..rest(notice())
      ..rest(notice())
      ..lifecycle(AppLifecycleState.hidden);
    await sync.idle;
    expect(alarm.calls, ['cancel', 'schedule']);
  });

  test('first update cancels what a killed app left behind', () async {
    sync.lifecycle(AppLifecycleState.resumed);
    await sync.idle;
    expect(alarm.calls, ['cancel']);
  });

  test('a rest already over is not scheduled', () async {
    sync
      ..lifecycle(AppLifecycleState.paused)
      ..rest(notice(seconds: -1));
    await sync.idle;
    expect(alarm.scheduled, isNull);
  });

  test('closing the screen removes it, even when in the background', () async {
    sync
      ..lifecycle(AppLifecycleState.paused)
      ..rest(notice());
    await sync.close();
    expect(alarm.scheduled, isNull);
    expect(alarm.calls.last, 'cancel');

    sync.rest(notice());
    await sync.idle;
    expect(alarm.scheduled, isNull, reason: 'closed for good');
  });

  group('first rest of a workout', () {
    final started = DateTime(2026, 11, 2, 17, 30);
    final later = DateTime(2026, 11, 4, 17, 30);

    test('the very first time: asks; allowed says nothing', () async {
      expect(
        await sync.firstRest(workoutStartedAt: started),
        RestAlertPrompt.none,
      );
      expect(alarm.asked, 1);
    });

    test('the very first time: denied is not nagged in that workout', () async {
      alarm
        ..access = RestAlarmAccess.denied
        ..current = RestAlarmStatus.off;
      expect(
        await sync.firstRest(workoutStartedAt: started),
        RestAlertPrompt.none,
      );
      expect(
        await sync.firstRest(workoutStartedAt: started),
        RestAlertPrompt.none,
      );
    });

    test('the very first time: needs on time says late', () async {
      alarm.access = RestAlarmAccess.needsOnTime;
      expect(
        await sync.firstRest(workoutStartedAt: started),
        RestAlertPrompt.late,
      );
    });

    test('off: reminded once per workout, again in the next', () async {
      await sync.firstRest(workoutStartedAt: started); // the first ask
      alarm.current = RestAlarmStatus.off;
      expect(
        await sync.firstRest(workoutStartedAt: later),
        RestAlertPrompt.off,
      );
      expect(
        await sync.firstRest(workoutStartedAt: later),
        RestAlertPrompt.none,
      );
      expect(
        await sync.firstRest(workoutStartedAt: DateTime(2026, 11, 6)),
        RestAlertPrompt.off,
      );
    });

    test('late: reminded once per workout', () async {
      await sync.firstRest(workoutStartedAt: started);
      alarm.current = RestAlarmStatus.late;
      expect(
        await sync.firstRest(workoutStartedAt: later),
        RestAlertPrompt.late,
      );
      expect(
        await sync.firstRest(workoutStartedAt: later),
        RestAlertPrompt.none,
      );
    });

    test('on: never reminded, and re-checked live at the next rest', () async {
      await sync.firstRest(workoutStartedAt: started);
      expect(
        await sync.firstRest(workoutStartedAt: later),
        RestAlertPrompt.none,
      );
      alarm.current = RestAlarmStatus.off;
      expect(
        await sync.firstRest(workoutStartedAt: later),
        RestAlertPrompt.off,
      );
    });

    test('turnOn asks the phone and returns the new status', () async {
      alarm.current = RestAlarmStatus.on;
      expect(await sync.turnOn(), RestAlarmStatus.on);
      expect(alarm.turnedOn, 1);
    });

    test('openOnTimeSettings goes to the phone', () async {
      await sync.openOnTimeSettings();
      expect(alarm.openedSettings, 1);
    });
  });

  test('platform errors never reach the workout', () async {
    final failing = RestAlarmSync(_Failing(), chime, now: () => now)
      ..lifecycle(AppLifecycleState.paused)
      ..rest(notice());
    await expectLater(failing.idle, completes);
    expect(
      await failing.firstRest(workoutStartedAt: now),
      RestAlertPrompt.none,
    );
    expect(await failing.turnOn(), RestAlarmStatus.off);
  });
}
