import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/presentation/coach_request_sent_view.dart';
import 'package:gym_tracker/main.dart' as app;

import '../../test/helpers/gym_fakes.dart';
import '../helpers/demo.dart';

/// Online coaching, from the client's phone: type the 8-letter code a coach
/// shared, see "request sent" and give a name, wait in Profile → My coaches,
/// then (the coach accepts) land in the Coach workspace and turn on sharing
/// of the solo history. The server is a fake; screens, router and
/// controllers are the real ones.
///
/// [freshInstall] and [openHomeMenu] come from `app_test.dart`: they are
/// passed in so this file stays free of that one.
Future<void> coachJoinFlow(
  WidgetTester tester, {
  required Future<void> Function(WidgetTester) freshInstall,
  required Future<void> Function(WidgetTester) openHomeMenu,
}) async {
  FeatureFlags.overrides[Flags.gymJoin] = true;
  FeatureFlags.overrides[Flags.onlineCoaching] = true;
  addTearDown(FeatureFlags.overrides.clear);
  await freshInstall(tester);
  await app.main();

  final account = FakeAccountRepository();
  Dependencies.accountRepository = account;
  final gyms = FakeGymRepository()
    ..redeemResult = Success(CoachRequested(coachRequest()))
    ..requestsResult = Success([coachJoinRequest()]);
  Dependencies.gymRepository = gyms;
  await tester.pumpAndSettle();

  // The coach's link opens the join screen; the client types the code.
  await tester.tap(find.byKey(const Key('welcome_skip')));
  await tester.pumpAndSettle();
  account.emit(emailSession);
  await tester.pumpAndSettle();
  appRouter.go('/join');
  await tester.pumpAndSettle();
  await beat(tester);
  await tester.enterText(
    find.descendant(
      of: find.byKey(const Key('join_code')),
      matching: find.byType(TextField),
    ),
    'k7m2qxhj',
  );
  await tester.pump();
  await beat(tester, 1200);
  await tester.tap(find.byKey(const Key('join_adult')));
  await tester.pump();
  await beat(tester);
  await tester.tap(find.byKey(const Key('join_submit')));
  await tester.pumpAndSettle();

  // "Request sent": nothing joined yet. A name tells the coach who it is.
  expect(gyms.redeemed.single.value, 'K7M2QXHJ');
  expect(find.byType(CoachRequestSentView), findsOneWidget);
  await beat(tester, 1500);
  await tester.enterText(find.byKey(const Key('coach_name_field')), 'Mohamed');
  await tester.pump();
  await beat(tester);
  // The keyboard's Done saves. (The Save button is pinned under the field and
  // moves into the page while the keyboard is up, so it is never covered.)
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  expect(gyms.namesSet, [('r1', 'Mohamed')]);
  expect(find.byKey(const Key('coach_name_saved')), findsOneWidget);
  await beat(tester, 1200);
  await tester.tap(find.byKey(const Key('coach_sent_done')));
  await tester.pumpAndSettle();

  // Profile → My coaches: still waiting.
  await openHomeMenu(tester);
  await tester.tap(find.byKey(const Key('home_settings_button')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('settings_account')));
  await tester.pumpAndSettle();
  expect(find.text('My coaches'), findsOneWidget);
  expect(find.text('Waiting for the coach'), findsOneWidget);
  await beat(tester, 2000);

  // The coach accepts; pull to refresh brings the Coach workspace in.
  gyms
    ..requestsResult = Success([
      coachJoinRequest(status: CoachRequestStatus.accepted),
    ])
    ..membershipsResult = Success([coachMember()]);
  await tester.drag(find.byType(ListView).first, const Offset(0, 400));
  await tester.pumpAndSettle();
  expect(find.text('My coaches'), findsNothing);
  expect(find.text('Coach Sara Ali'), findsWidgets);
  await beat(tester, 1500);

  // Switch to the Coach workspace: the coach card, then share solo history.
  await tester.tap(find.byKey(const Key('profile_switch')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('workspace_cm1')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('coach_card')), findsOneWidget);
  await beat(tester, 1500);
  await tester.ensureVisible(find.byKey(const Key('coach_share_solo')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('coach_share_solo')));
  await tester.pumpAndSettle();
  expect(gyms.sharingSet, [('cm1', true)]);
  await beat(tester, 2500);
}
