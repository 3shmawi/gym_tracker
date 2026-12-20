import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/gym/data/in_memory_coach_message_store.dart';
import 'package:gym_tracker/features/gym/presentation/coach_messages_view.dart';
import 'package:gym_tracker/main.dart' as app;

import '../../test/helpers/gym_fakes.dart';
import '../../test/helpers/message_fakes.dart';
import '../helpers/demo.dart';

/// Online coaching, messages with the coach, from the client's phone: the
/// coach card shows one new message, open it, read the coach's welcome, write
/// back and send, the coach answers, report that answer and pick a reason.
/// The server is a fake; screens, router and controllers are the real ones.
///
/// [freshInstall] comes from `app_test.dart`: it is passed in so this file
/// stays free of that one.
Future<void> coachMessagesFlow(
  WidgetTester tester, {
  required Future<void> Function(WidgetTester) freshInstall,
}) async {
  FeatureFlags.overrides[Flags.gymJoin] = true;
  FeatureFlags.overrides[Flags.onlineCoaching] = true;
  addTearDown(FeatureFlags.overrides.clear);
  await freshInstall(tester);
  await app.main();

  final account = FakeAccountRepository();
  Dependencies.accountRepository = account;
  Dependencies.gymRepository = FakeGymRepository()
    ..membershipsResult = Success([coachMember()]);
  final messages = FakeCoachMessagesRepository()
    ..unreadResult = const Success(1)
    ..pages = [
      Success(
        threadPage([message('w1', body: 'Welcome! Tell me about your week.')]),
      ),
    ];
  Dependencies.coachMessagesRepository = messages;
  Dependencies.coachMessageStore = InMemoryCoachMessageStore();
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('welcome_skip')));
  await tester.pumpAndSettle();
  account.emit(emailSession);
  await tester.pumpAndSettle();

  // Profile → the Coach workspace: the card has the messages row with a
  // badge. (A fresh install without a plan opens the plan picker, not home.)
  appRouter.go(AppRoutes.profile);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('profile_switch')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('workspace_cm1')));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.byKey(const Key('coach_messages_row')),
    200,
  );
  await tester.ensureVisible(find.byKey(const Key('coach_messages_row')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('coach_messages_badge')), findsOneWidget);
  await beat(tester, 1500);
  await tester.tap(find.byKey(const Key('coach_messages_row')));
  await tester.pumpAndSettle();
  expect(find.byType(CoachMessagesView), findsOneWidget);
  expect(find.text('Welcome! Tell me about your week.'), findsOneWidget);
  await beat(tester, 1500);

  // Write back and send.
  // The key is on the TextField itself (a descendant finder found nothing).
  final composer = find.byKey(const Key('messages_composer'));
  await tester.enterText(composer, 'Great week, trained four times');
  await tester.pump();
  await beat(tester, 1200);
  // Once sent, the thread shows what the server has: the fake answers it
  // with the new message (a sent message leaves the phone's outbox).
  messages.pages = [
    Success(
      threadPage([
        message('m1', body: 'Great week, trained four times', mine: true),
        message('w1', body: 'Welcome! Tell me about your week.', minutesAgo: 5),
      ]),
    ),
  ];
  await tester.tap(find.byKey(const Key('messages_send')));
  await tester.pumpAndSettle();
  expect(messages.sent, hasLength(1));
  expect(messages.sent.single.$1, 'cm1');
  expect(messages.sent.single.$3, 'Great week, trained four times');
  expect(find.text('Great week, trained four times'), findsOneWidget);
  await beat(tester, 1800);

  // The coach answers: leaving and coming back reads the new page.
  messages.pages = [
    Success(
      threadPage([
        message('c2', body: 'Nice! Keep the same plan.'),
        message(
          'm1',
          body: 'Great week, trained four times',
          mine: true,
          minutesAgo: 1,
        ),
        message('w1', body: 'Welcome! Tell me about your week.', minutesAgo: 5),
      ]),
    ),
  ];
  await tester.pageBack();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('coach_messages_row')));
  await tester.pumpAndSettle();
  expect(find.text('Nice! Keep the same plan.'), findsOneWidget);
  await beat(tester, 1800);

  // Report the answer: press and hold, pick a reason, send.
  await tester.longPress(find.text('Nice! Keep the same plan.'));
  await tester.pumpAndSettle();
  await beat(tester, 1200);
  await tester.tap(find.byKey(const Key('report_reason_spam')));
  await tester.pumpAndSettle();
  await beat(tester, 1000);
  await tester.tap(find.byKey(const Key('report_send')));
  await tester.pumpAndSettle();
  expect(messages.reports, hasLength(1));
  expect(messages.reports.single.$1, 'c2');
  await beat(tester, 2000);
}
