import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/services/rest_alarm.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/rest_alarm_host.dart';
import 'package:gym_tracker/features/workout/presentation/rest_alarm_sync.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/rest_alerts_sheet.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/fake_rest_alarm.dart';
import '../../../helpers/fake_rest_chime.dart';

/// The "Rest over" notification, driven from the real workout screen:
/// router, controller, storage and app lifecycle; only the phone's
/// notification center is faked.
void main() {
  final now = DateTime(2026, 11, 2, 18);
  late FakeRestAlarm alarm;
  late FakeRestChime chime;
  late LocalWorkoutRepository repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = LocalWorkoutRepository(await SharedPreferences.getInstance());
    await repo.savePlan(PlanTemplates.fiveDaySplit);
    // Legs (day 3): the squat rests 120 s.
    await repo.saveDraft(WorkoutDraft(dayId: 'day-3', startedAt: now));
    alarm = FakeRestAlarm();
    chime = FakeRestChime();
    appRouter.go(AppRoutes.workout);
  });

  Future<void> open(WidgetTester tester, {Locale? locale}) async {
    tester.view
      ..physicalSize = const Size(1125, 2436)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workoutRepositoryProvider.overrideWithValue(repo),
          clockProvider.overrideWithValue(() => now),
          restAlarmProvider.overrideWithValue(alarm),
          restChimeProvider.overrideWithValue(chime),
        ],
        child: AppUi.testWrap(
          AppScreenScale(
            builder: (context) => MaterialApp.router(
              routerConfig: appRouter,
              locale: locale,
              theme: AppTheme.light,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              // As in AppShell: the alarm is app-wide.
              builder: (context, child) => RestAlarmHost(child: child!),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ActiveWorkoutView), findsOneWidget);
  }

  Future<void> log(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('log_set_button')));
    await tester.pumpAndSettle();
  }

  Future<void> lifecycle(WidgetTester tester, AppLifecycleState s) async {
    tester.binding.handleAppLifecycleStateChanged(s);
    await tester.pumpAndSettle();
  }

  testWidgets('first rest asks once; nothing rings while on screen', (
    tester,
  ) async {
    await open(tester);
    expect(alarm.asked, 0, reason: 'never at launch');
    await log(tester);
    expect(alarm.asked, 1);
    expect(alarm.scheduled, isNull);
    await tester.tap(find.byKey(const Key('rest_skip')));
    await tester.pumpAndSettle();
    await log(tester);
    expect(alarm.asked, 2, reason: 'asked again, answered alreadyAsked');
    expect(find.byType(RestAlertsSheet), findsNothing);
  });

  testWidgets('locked during a rest: "Rest over · squat · set 2" at its end', (
    tester,
  ) async {
    await open(tester);
    await log(tester);
    await lifecycle(tester, AppLifecycleState.inactive);
    await lifecycle(tester, AppLifecycleState.hidden);
    await lifecycle(tester, AppLifecycleState.paused);
    expect(
      alarm.scheduled,
      RestAlarmNotice(
        at: now.add(const Duration(seconds: 120)),
        title: 'Rest over',
        body: 'Barbell Back Squat · set 2',
        channelName: 'Rest timer',
        runningText: 'Rest · Barbell Back Squat · set 2',
        runningChannelName: 'Rest countdown',
      ),
    );

    // Back on the screen: gone, the countdown is there.
    await lifecycle(tester, AppLifecycleState.hidden);
    await lifecycle(tester, AppLifecycleState.inactive);
    await lifecycle(tester, AppLifecycleState.resumed);
    expect(alarm.scheduled, isNull);
  });

  testWidgets('+15 s moves it, skip removes it', (tester) async {
    await open(tester);
    await log(tester);
    await tester.tap(find.byKey(const Key('rest_add_15')));
    await tester.pumpAndSettle();
    await lifecycle(tester, AppLifecycleState.inactive);
    expect(alarm.scheduled!.at, now.add(const Duration(seconds: 135)));
    await lifecycle(tester, AppLifecycleState.resumed);

    await tester.tap(find.byKey(const Key('rest_skip')));
    await tester.pumpAndSettle();
    await lifecycle(tester, AppLifecycleState.inactive);
    expect(alarm.scheduled, isNull);
  });

  testWidgets('closing the workout mid-rest keeps it (the pill shows it)', (
    tester,
  ) async {
    await open(tester);
    await log(tester);
    await tester.tap(find.byKey(const Key('workout_close')));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveWorkoutView), findsNothing);
    // Locked on another screen: still "Rest over" at the rest's end.
    await lifecycle(tester, AppLifecycleState.paused);
    expect(alarm.scheduled?.at, now.add(const Duration(seconds: 120)));
    expect(alarm.scheduled?.body, 'Barbell Back Squat · set 2');
    // Back in the app: removed, nothing rings twice.
    await lifecycle(tester, AppLifecycleState.resumed);
    expect(alarm.scheduled, isNull);
  });

  testWidgets('in front on another screen: it rings when the rest ends', (
    tester,
  ) async {
    await open(tester);
    await log(tester);
    await tester.tap(find.byKey(const Key('workout_close')));
    await tester.pumpAndSettle();
    expect(chime.rings, 0);
    await tester.pump(const Duration(seconds: 119));
    expect(chime.rings, 0, reason: 'not before the end');
    await tester.pump(const Duration(seconds: 2));
    expect(chime.rings, 1);
    expect(alarm.scheduled, isNull, reason: 'in front: nothing scheduled');
  });

  testWidgets('on the workout screen the screen rings, not the app', (
    tester,
  ) async {
    await open(tester);
    await log(tester);
    // The clock is pinned here, so the rest panel never reaches 0:00 and
    // only the app-wide timer could ring: it must stay quiet on this
    // screen (the panel rings itself, no double sound).
    await tester.pump(const Duration(seconds: 121));
    expect(chime.rings, 0);
  });

  testWidgets('finishing removes it', (tester) async {
    await open(tester);
    await log(tester);
    await tester.tap(find.byKey(const Key('workout_finish_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('finish_confirm')));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveWorkoutView), findsNothing);
    expect(alarm.scheduled, isNull);
    expect(alarm.calls.last, 'cancel');
  });

  testWidgets('Arabic', (tester) async {
    await open(tester, locale: const Locale('ar'));
    await log(tester);
    await lifecycle(tester, AppLifecycleState.paused);
    expect(alarm.scheduled!.title, 'الراحة خلصت');
    expect(alarm.scheduled!.body, 'بار اسكوات حر · مجموعة 2');
    expect(alarm.scheduled!.channelName, 'مؤقت الراحة');
  });

  group('Android 14+: Alarms & reminders off', () {
    setUp(() => alarm.access = RestAlarmAccess.needsOnTime);

    testWidgets('explains, then opens the settings page', (tester) async {
      await open(tester);
      await log(tester);
      expect(find.text('Ring when your rest is over?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('rest_alerts_turn_on')));
      await tester.pumpAndSettle();
      expect(alarm.openedSettings, 1);
      expect(find.byType(RestAlertsSheet), findsNothing);
    });

    testWidgets('Not now: nothing opens, never asked again', (tester) async {
      await open(tester);
      await log(tester);
      await tester.tap(find.byKey(const Key('rest_alerts_later')));
      await tester.pumpAndSettle();
      expect(alarm.openedSettings, 0);
      await tester.tap(find.byKey(const Key('rest_skip')));
      await tester.pumpAndSettle();
      await log(tester);
      expect(find.byType(RestAlertsSheet), findsNothing);
    });
  });

  group('a later workout: the phone is checked live', () {
    setUp(() => alarm.asked = 1); // asked in an earlier workout

    testWidgets('notifications off: sheet once, Turn on asks the phone', (
      tester,
    ) async {
      alarm.current = RestAlarmStatus.off;
      await open(tester);
      await log(tester);
      expect(find.text('Know when your rest is over'), findsOneWidget);
      await tester.tap(find.byKey(const Key('rest_alerts_turn_on')));
      await tester.pumpAndSettle();
      expect(alarm.turnedOn, 1);
      expect(alarm.openedSettings, 0);
      expect(find.byType(RestAlertsSheet), findsNothing);
      // The second rest of the same workout: not nagged again.
      await tester.tap(find.byKey(const Key('rest_skip')));
      await tester.pumpAndSettle();
      await log(tester);
      expect(find.byType(RestAlertsSheet), findsNothing);
    });

    testWidgets('Alarms & reminders off: late sheet opens the settings', (
      tester,
    ) async {
      alarm.current = RestAlarmStatus.late;
      await open(tester);
      await log(tester);
      expect(find.text('Ring when your rest is over?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('rest_alerts_turn_on')));
      await tester.pumpAndSettle();
      expect(alarm.openedSettings, 1);
      expect(alarm.turnedOn, 0);
    });

    testWidgets('on: no sheet', (tester) async {
      await open(tester);
      await log(tester);
      expect(find.byType(RestAlertsSheet), findsNothing);
    });
  });

  testWidgets('denied: the workout goes on, no sheet', (tester) async {
    alarm.access = RestAlarmAccess.denied;
    await open(tester);
    await log(tester);
    expect(find.byType(RestAlertsSheet), findsNothing);
    expect(find.byKey(const Key('rest_countdown')), findsOneWidget);
  });
}
