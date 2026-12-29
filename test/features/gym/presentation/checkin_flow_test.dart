import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/body/data/prefs_body_units_store.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_page.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_view.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_view.dart';
import 'package:gym_tracker/features/gym/presentation/profile_view.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_page.dart';

import '../../../helpers/gym_app.dart';
import '../../../helpers/gym_fakes.dart';
import '../../../helpers/memory_body.dart';
import '../../../helpers/memory_nutrition.dart';
import '../../../helpers/pump_app.dart';

class _BodyOn extends BodyFlag {
  @override
  bool build() => true;
}

/// Weekly check-ins on the phone, through the router with fake repositories.
void main() {
  late GymApp app;
  late MemoryBodyRepository body;
  late List<String> syncs;
  late MemoryBodyConsentRemote consent;
  var now = DateTime.utc(2026, 12, 19, 12);
  var online = true;

  setUp(() {
    Dependencies.flagCache = InMemoryFlagCache();
    FeatureFlags.overrides[Flags.onlineCoaching] = true;
    FeatureFlags.overrides[Flags.bodyProgress] = true;
    body = MemoryBodyRepository();
    syncs = [];
    consent = MemoryBodyConsentRemote();
    now = DateTime.utc(2026, 12, 19, 12);
    online = true;
    app = GymApp(session: emailSession);
    app.local
      ..memberships = [coachMember()]
      ..workspace = const GymWorkspace('cm1');
    app.gyms
      ..membershipsResult = Success([coachMember()])
      ..serverRecordsCheckin = true;
  });

  tearDown(FeatureFlags.overrides.clear);

  List<Override> overrides() => [
    clockProvider.overrideWithValue(() => now),
    checkinOnlineProvider.overrideWith((ref) => Stream.value(online)),
    checkinBodySyncProvider.overrideWithValue(() async => syncs.add('sync')),
    bodyRepositoryProvider.overrideWithValue(body),
    bodyEnabledProvider.overrideWith(_BodyOn.new),
    bodyQueueProvider.overrideWithValue(MemoryBodyQueue()),
    bodyRemoteProvider.overrideWithValue(MemoryBodyRemote()),
    bodyConsentRemoteProvider.overrideWithValue(consent),
    bodyUnitsStoreProvider.overrideWithValue(InMemoryBodyUnitsStore()),
  ];

  Future<void> open(WidgetTester tester, {String? at}) => app.pump(
    tester,
    overrides: overrides(),
    at: at ?? AppRoutes.coachCheckin('cm1'),
  );

  void addMeasurement() {
    final t = DateTime.utc(2026, 12, 17, 8);
    body.entries['e1'] = BodyEntry(
      id: '11111111-2222-4333-8444-555555555555',
      measuredAt: t,
      values: const {BodyMetric.weight: 81.4},
      createdAt: t,
      updatedAt: t,
    );
  }

  Future<void> tapBelow(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pump();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  testWidgets('nutrition on and shared: the week shows while filling', (
    tester,
  ) async {
    final nutrition = NutritionFakes();
    nutrition.repo.shared['cm1'] = const NutritionShare(
      membershipId: 'cm1',
      since: '2026-12-01',
    );
    await nutrition.repo.saveDay(
      NutritionDay(
        membershipId: 'cm1',
        day: '2026-12-15',
        answer: NutritionAnswer.followed,
        updatedAt: DateTime.utc(2026, 12, 15),
      ),
    );
    FeatureFlags.overrides[Flags.nutrition] = true;
    await app.pump(
      tester,
      overrides: [...overrides(), ...nutrition.overrides()],
      at: AppRoutes.coachCheckin('cm1'),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('checkin_nutrition_card')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(l10nEn.checkinNutritionTitle), findsOneWidget);
  });

  group('opening it', () {
    testWidgets('from the coach card row', (tester) async {
      await open(tester, at: AppRoutes.profile);
      await tester.scrollUntilVisible(
        find.byKey(const Key('coach_checkin_row')),
        200,
      );
      expect(find.textContaining('Open now'), findsOneWidget);
      // Scrolled into view is not enough: Profile's sign-out button sits
      // over the bottom of the list, so the row is brought fully in first.
      await tapBelow(tester, const Key('coach_checkin_row'));
      expect(find.byType(CheckinView), findsOneWidget);
    });

    testWidgets('flag off: the home screen', (tester) async {
      FeatureFlags.overrides[Flags.onlineCoaching] = false;
      await open(tester);
      expect(find.byType(CheckinView), findsNothing);
      expect(find.byType(NextWorkoutPage), findsOneWidget);
    });

    testWidgets('signed out: the welcome screen, not the check-in', (
      tester,
    ) async {
      app = GymApp();
      await open(tester);
      expect(find.byType(CheckinView), findsNothing);
    });

    testWidgets('an id that is not one of my coaches opens Profile', (
      tester,
    ) async {
      for (final id in [
        'someone-else',
        '..%2F..%2Fprofile',
        '<script>alert(1)</script>',
      ]) {
        await open(tester, at: AppRoutes.coachCheckin(id));
        expect(find.byType(CheckinView), findsNothing, reason: id);
        expect(find.byType(ProfileView), findsOneWidget, reason: id);
      }
    });

    testWidgets('a coach I left opens Profile', (tester) async {
      app.local.memberships = [coachMember(status: MembershipStatus.ended)];
      app.gyms.membershipsResult = Success([
        coachMember(status: MembershipStatus.ended),
      ]);
      await open(tester);
      expect(find.byType(CheckinView), findsNothing);
    });
  });

  group('the form', () {
    testWidgets('fill it, share the measurement, send: Sent', (tester) async {
      addMeasurement();
      await open(tester);
      expect(find.byType(CheckinView), findsOneWidget);

      await tester.tap(find.byKey(const Key('checkin_mood_4')));
      await tester.pump();
      await tapBelow(tester, const Key('checkin_sleep_5'));
      await tester.ensureVisible(find.byKey(const Key('checkin_plan')));
      await tester.drag(
        find.byKey(const Key('checkin_plan')),
        const Offset(80, 0),
      );
      await tester.pump();
      final field = find.descendant(
        of: find.byKey(const Key('checkin_notes')),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(field);
      await tester.enterText(field, '  Felt strong. ');
      await tester.pump();
      await tapBelow(tester, const Key('checkin_share_body'));

      await tester.tap(find.byKey(const Key('checkin_submit')));
      await tester.pumpAndSettle();

      final (membership, draft) = app.gyms.checkinsSent.single;
      expect(membership, 'cm1');
      expect(draft.mood, 4);
      expect(draft.sleep, 5);
      expect(draft.energy, isNull);
      expect(draft.adherence, isNotNull);
      expect(draft.adherence! % 10, 0);
      expect(draft.cleanNotes, 'Felt strong.');
      expect(draft.entryId, '11111111-2222-4333-8444-555555555555');
      expect(syncs, ['sync'], reason: 'the body sync ran before sending');
      expect(find.byKey(const Key('checkin_sent')), findsOneWidget);
    });

    testWidgets('sharing the measurement asks for consent first', (
      tester,
    ) async {
      consent = MemoryBodyConsentRemote.unanswered();
      addMeasurement();
      await open(tester);
      await tester.tap(find.byKey(const Key('checkin_mood_3')));
      await tester.pump();
      await tapBelow(tester, const Key('checkin_share_body'));
      expect(find.byType(BodyConsentPage), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('body_consent_not_now')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('body_consent_not_now')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('checkin_submit')));
      await tester.pumpAndSettle();
      expect(app.gyms.checkinsSent.single.$2.entryId, isNull);
    });

    testWidgets('send is off until a mood is chosen', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('checkin_submit')));
      await tester.pumpAndSettle();
      expect(app.gyms.checkinsSent, isEmpty);
    });

    testWidgets('editing: the sent values are loaded, and send updates', (
      tester,
    ) async {
      app.gyms
        ..checkinStateResult = Success(openCheckinState(submitted: true))
        ..checkinsResult = Success([
          sentCheckin(mood: 2, energy: 5, adherence: 40, notes: 'Sore week'),
        ]);
      await open(tester);
      expect(find.text(l10nEn.checkinSentNote('Sunday')), findsOneWidget);
      expect(find.text(l10nEn.checkinUpdate), findsOneWidget);
      expect(find.text('Sore week'), findsOneWidget);
      expect(find.text(l10nEn.checkinPlanValue(40)), findsOneWidget);
      await tapBelow(tester, const Key('checkin_mood_5'));
      await tester.tap(find.byKey(const Key('checkin_submit')));
      await tester.pumpAndSettle();
      final draft = app.gyms.checkinsSent.single.$2;
      expect(draft.mood, 5);
      expect(draft.energy, 5, reason: 'the old answers go again');
      expect(draft.adherence, 40);
      expect(draft.cleanNotes, 'Sore week');
    });

    testWidgets('invalid_entry: the message, the values are still there', (
      tester,
    ) async {
      addMeasurement();
      app.gyms.submitCheckinResult = const Failed(
        CheckinFailure(CheckinProblem.invalidEntry),
      );
      await open(tester);
      await tester.tap(find.byKey(const Key('checkin_mood_3')));
      await tester.pump();
      await tapBelow(tester, const Key('checkin_share_body'));
      await tester.tap(find.byKey(const Key('checkin_submit')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.checkinErrInvalidEntry), findsOneWidget);
      expect(
        tester
            .widget<Switch>(
              find.descendant(
                of: find.byKey(const Key('checkin_share_body')),
                matching: find.byType(Switch),
              ),
            )
            .value,
        isTrue,
      );
      // After the account has it: Try again works.
      app.gyms.submitCheckinResult = const Success(CheckinReceipt(id: 'c1'));
      await tester.tap(find.byKey(const Key('checkin_submit')));
      await tester.pumpAndSettle();
      expect(app.gyms.checkinsSent, hasLength(2));
      expect(find.byKey(const Key('checkin_sent')), findsOneWidget);
    });

    testWidgets('closed since: the server word is shown', (tester) async {
      app.gyms.submitCheckinResult = const Failed(
        CheckinFailure(CheckinProblem.closed),
      );
      await open(tester);
      await tester.tap(find.byKey(const Key('checkin_mood_3')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('checkin_submit')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.checkinErrClosed), findsOneWidget);
    });

    testWidgets('offline: send is off, the answers stay', (tester) async {
      online = false;
      await open(tester);
      await tester.tap(find.byKey(const Key('checkin_mood_3')));
      await tester.pump();
      expect(find.text(l10nEn.checkinOffline), findsOneWidget);
      await tester.tap(find.byKey(const Key('checkin_submit')));
      await tester.pumpAndSettle();
      expect(app.gyms.checkinsSent, isEmpty);
      expect(find.byKey(const Key('checkin_mood_word')), findsOneWidget);
    });

    testWidgets('no measurement: "add one" opens Body and reads it on return', (
      tester,
    ) async {
      await open(tester);
      await tapBelow(tester, const Key('checkin_add_measurement'));
      expect(find.byType(BodyView), findsOneWidget);
      addMeasurement();
      appRouter.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('checkin_share_body')), findsOneWidget);
    });

    testWidgets('a failed load can be retried', (tester) async {
      app.gyms.checkinStateResult = offline;
      await open(tester);
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
      app.gyms.checkinStateResult = Success(openCheckinState());
      await tester.tap(find.text(l10nEn.retry));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('checkin_mood_card')), findsOneWidget);
    });
  });

  group('outside the window', () {
    testWidgets('before it opens: when, and no form', (tester) async {
      now = DateTime.utc(2026, 12, 15, 12);
      app.gyms.checkinStateResult = Success(openCheckinState(open: false));
      await open(tester);
      expect(find.text(l10nEn.checkinNotYetTitle('Friday')), findsOneWidget);
      expect(find.byKey(const Key('checkin_submit')), findsNothing);
    });

    testWidgets('after it closed: closed, and no form', (tester) async {
      now = DateTime.utc(2026, 12, 22, 12);
      app.gyms.checkinStateResult = Success(openCheckinState(open: false));
      await open(tester);
      expect(find.text(l10nEn.checkinClosedTitle), findsOneWidget);
      expect(find.byKey(const Key('checkin_submit')), findsNothing);
    });
  });

  group('past check-ins', () {
    testWidgets('the coach reply arrives by pull to refresh', (tester) async {
      app.gyms
        ..checkinStateResult = Success(
          openCheckinState(open: false, submitted: true),
        )
        ..checkinsResult = Success([sentCheckin()]);
      now = DateTime.utc(2026, 12, 22, 12);
      await open(tester);
      expect(find.text(l10nEn.checkinCoachReplied), findsNothing);
      app.gyms.checkinsResult = Success([
        sentCheckin(reply: 'Great week, keep it up'),
      ]);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      expect(find.text('Great week, keep it up'), findsOneWidget);
      expect(find.text(l10nEn.checkinCoachReplied), findsOneWidget);
    });

    testWidgets('Stop sharing: asks, then takes the measurement out', (
      tester,
    ) async {
      now = DateTime.utc(2026, 12, 22, 12);
      app.gyms
        ..checkinStateResult = Success(
          openCheckinState(open: false, submitted: true),
        )
        ..checkinsResult = Success([sentCheckin(bodyShared: true)]);
      await open(tester);
      await tapBelow(tester, const Key('checkin_stop_c1'));
      app.gyms.checkinsResult = Success([sentCheckin()]);
      await tester.tap(find.byKey(const Key('checkin_stop_confirm')));
      await tester.pumpAndSettle();
      expect(app.gyms.bodyUnshared, ['c1']);
      expect(find.byKey(const Key('checkin_stop_c1')), findsNothing);
    });

    testWidgets('Stop sharing that fails says so', (tester) async {
      now = DateTime.utc(2026, 12, 22, 12);
      app.gyms
        ..checkinStateResult = Success(
          openCheckinState(open: false, submitted: true),
        )
        ..checkinsResult = Success([sentCheckin(bodyShared: true)])
        ..stopSharingResult = offline;
      await open(tester);
      await tapBelow(tester, const Key('checkin_stop_c1'));
      await tester.tap(find.byKey(const Key('checkin_stop_confirm')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
      expect(find.byKey(const Key('checkin_stop_c1')), findsOneWidget);
      // The toast clears itself after a while.
      await tester.pump(const Duration(seconds: 7));
    });
  });
}
