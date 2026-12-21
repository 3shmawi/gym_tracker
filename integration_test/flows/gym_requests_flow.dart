import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/presentation/scanner_camera.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_view.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_view.dart';
import 'package:gym_tracker/main.dart' as app;

import '../../test/features/gym_card/fakes.dart';
import '../../test/features/gym_requests/fakes.dart'
    show FakeGymRequestsRepository, sampleRequest;
import '../../test/helpers/gym_app.dart' show FakeCamera;
import '../../test/helpers/gym_fakes.dart';
import '../helpers/demo.dart';

/// Renew by transfer: from the gym card, pick a package, copy the pay
/// details, say "I paid", send the request, then see it in My requests.
/// The servers, the camera and the screen are fakes; the screens, router and
/// controllers are the real ones.
///
/// [freshInstall] and [openHomeMenu] come from `app_test.dart`: they are
/// passed in so this file stays free of that one.
Future<void> gymRequestsFlow(
  WidgetTester tester, {
  required Future<void> Function(WidgetTester) freshInstall,
  required Future<void> Function(WidgetTester) openHomeMenu,
}) async {
  FeatureFlags.overrides[Flags.gymJoin] = true;
  FeatureFlags.overrides[Flags.gymCard] = true;
  FeatureFlags.overrides[Flags.gymRequests] = true;
  addTearDown(FeatureFlags.overrides.clear);
  await freshInstall(tester);
  await app.main();

  final camera = FakeCamera();
  scannerCameraOverride = camera.builder;
  addTearDown(() => scannerCameraOverride = null);
  final account = FakeAccountRepository();
  Dependencies.accountRepository = account;
  Dependencies.gymRepository = FakeGymRepository(
    redeemResult: Success(joinedGym()),
    memberships: Success([member()]),
  );
  // Not linked yet: the profile asks the server and gets no card.
  final server = FakeGymCardRepository(fetchResult: const Success(null));
  Dependencies.gymCardRepository = server;
  final requests = FakeGymRequestsRepository();
  Dependencies.gymRequestsRepository = requests;
  Dependencies.gymCardCache = InMemoryGymCardCache();
  Dependencies.gymCardReminders = FakeReminders();
  Dependencies.screenBrightness = FakeBrightness();
  await tester.pumpAndSettle();

  // Joined through the gym's QR, with an email on the account.
  await tester.tap(find.byKey(const Key('welcome_skip')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('welcome_join')));
  await tester.pumpAndSettle();
  camera.scan('https://azmm.pages.dev/join/K7M2QX');
  await tester.pumpAndSettle();
  account.emit(emailSession);
  await tester.pumpAndSettle();
  await beat(tester, 1500);
  await tester.tap(find.byKey(const Key('joined_start')));
  await tester.pumpAndSettle();

  // Profile: the gym card. A fresh install has no linked card yet, so the
  // member links it with the code the desk gave first.
  await openHomeMenu(tester);
  await tester.tap(find.byKey(const Key('home_account_button')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const Key('profile_gym_card')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('profile_gym_card')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.descendant(
      of: find.byKey(const Key('link_code')),
      matching: find.byType(TextField),
    ),
    'K7M2QX',
  );
  await tester.pump();
  await beat(tester, 1000);
  server.fetchResult = Success(sampleCard());
  await tester.tap(find.byKey(const Key('link_submit')));
  await tester.pumpAndSettle();
  expect(find.byType(GymCardView), findsOneWidget);
  await beat(tester, 1200);

  // The card's list is long: scroll to the requests at its end.
  await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('card_renew')), findsOneWidget);
  await beat(tester);
  await tester.tap(find.byKey(const Key('card_renew')));
  await tester.pumpAndSettle();

  // Pick a package, then the pay details.
  await beat(tester);
  await tester.tap(find.byKey(const Key('renew_package_p-quarter')));
  await tester.pump();
  await beat(tester);
  await tester.tap(find.byKey(const Key('renew_continue')));
  await tester.pumpAndSettle();
  await beat(tester, 1500);
  await tester.tap(find.byKey(const Key('renew_method_instapay')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('renew_copy_instapay')));
  await tester.pump();
  await beat(tester, 1200);

  // "I paid", who paid and the transfer reference.
  Future<void> typeInto(String key, String text) async {
    final field = find.descendant(
      of: find.byKey(Key(key)),
      matching: find.byType(TextField),
    );
    await tester.scrollUntilVisible(
      field,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(field, text);
    await tester.pump();
    await beat(tester, 800);
  }

  await tester.scrollUntilVisible(
    find.byKey(const Key('renew_paid')),
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(find.byKey(const Key('renew_paid')));
  await tester.pumpAndSettle();
  await typeInto('renew_payer', 'Ahmed Samir');
  await typeInto('renew_reference', 'TX-2026-1234');
  await tester.tap(find.byKey(const Key('renew_send')));
  await tester.pumpAndSettle();
  expect(requests.renewals, hasLength(1));
  expect(requests.renewals.single.input.payer, 'Ahmed Samir');
  await beat(tester, 2000);

  // Done, back to the card, then My requests shows it.
  await tester.tap(find.byKey(const Key('request_done_button')));
  await tester.pumpAndSettle();
  expect(find.byType(GymCardView), findsOneWidget);
  requests.listResult = Success([sampleRequest('r-new')]);
  await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('card_my_requests')));
  await tester.pumpAndSettle();
  expect(find.byType(RequestsView), findsOneWidget);
  expect(find.byKey(const Key('request_r-new')), findsOneWidget);
  await beat(tester, 2500);
}
