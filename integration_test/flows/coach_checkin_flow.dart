import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/body/presentation/body_photo_picker.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_view.dart';
import 'package:gym_tracker/main.dart' as app;
import 'package:image/image.dart' as img;

import '../../test/helpers/gym_fakes.dart';
import '../../test/helpers/memory_body.dart';
import '../helpers/demo.dart';

/// A plain JPEG the fake photo library hands over.
Uint8List _photo() {
  final image = img.Image(width: 240, height: 320);
  img.fill(image, color: img.ColorRgb8(90, 120, 170));
  return Uint8List.fromList(img.encodeJpg(image));
}

class _FakeLibrary implements BodyPhotoPicker {
  @override
  Future<Uint8List?> pick(BodyPhotoSource source) async => _photo();
}

/// Online coaching, the weekly check-in, from the client's phone: the coach
/// card says "Open now", fill the faces, sleep, the plan slider and a note,
/// add a measurement with a photo, share both, send, see "Sent", then the
/// coach's reply arrives. The server is a fake; screens, router and
/// controllers are the real ones.
///
/// [freshInstall] comes from `app_test.dart`: it is passed in so this file
/// stays free of that one.
Future<void> coachCheckinFlow(
  WidgetTester tester, {
  required Future<void> Function(WidgetTester) freshInstall,
}) async {
  FeatureFlags.overrides[Flags.gymJoin] = true;
  FeatureFlags.overrides[Flags.onlineCoaching] = true;
  FeatureFlags.overrides[Flags.coachFeeStatus] = true;
  FeatureFlags.overrides[Flags.bodyProgress] = true;
  addTearDown(FeatureFlags.overrides.clear);
  bodyPhotoPickerOverride = _FakeLibrary();
  addTearDown(() => bodyPhotoPickerOverride = null);
  await freshInstall(tester);
  await app.main();
  // The account takes what a check-in puts on it (the real one needs a
  // backend).
  Dependencies.bodyRemote = MemoryBodyRemote();
  // Already agreed: the flow is about the check-in (body_consent_flow asks).
  Dependencies.bodyConsentRemote = MemoryBodyConsentRemote();

  // The window is open "now": built from the phone's own clock.
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  CheckinState window({bool submitted = false}) => CheckinState(
    weekStart: today.subtract(const Duration(days: 6)),
    due: today,
    opens: now.subtract(const Duration(hours: 12)),
    closes: now.add(const Duration(days: 2)),
    open: true,
    submitted: submitted,
    checkinId: submitted ? 'c1' : null,
  );

  final account = FakeAccountRepository();
  Dependencies.accountRepository = account;
  final gyms = FakeGymRepository()
    ..membershipsResult = Success([coachMember()])
    ..checkinStateResult = Success(window())
    // The date the coach recorded: ten days ahead of the phone's clock.
    ..coachFeeResult = Success(
      CoachFeeStatus(paidUntil: today.add(const Duration(days: 10))),
    )
    ..serverRecordsCheckin = true;
  Dependencies.gymRepository = gyms;
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('welcome_skip')));
  await tester.pumpAndSettle();
  account.emit(emailSession);
  await tester.pumpAndSettle();

  // Profile → the Coach workspace: the card has the check-in row.
  // A fresh install without a plan opens the plan picker, not home: go to
  // Profile directly.
  appRouter.go(AppRoutes.profile);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('profile_switch')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('workspace_cm1')));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.byKey(const Key('coach_checkin_row')),
    200,
  );
  // The tab bar covers the bottom of the list: bring the row to the top.
  await tester.ensureVisible(find.byKey(const Key('coach_checkin_row')));
  await tester.pumpAndSettle();
  expect(find.textContaining('Open now'), findsOneWidget);
  // The coach card's date line: a date only, nothing to tap.
  expect(find.byKey(const Key('coach_fee_status')), findsOneWidget);
  expect(find.textContaining('Paid until'), findsOneWidget);
  await beat(tester, 1500);
  await tester.tap(find.byKey(const Key('coach_checkin_row')));
  await tester.pumpAndSettle();
  expect(find.byType(CheckinView), findsOneWidget);
  await beat(tester, 1500);

  Future<void> tap(String key, [int pause = 700]) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await beat(tester, pause);
  }

  // How was the week: a face, then the optional ones.
  await tap('checkin_mood_4', 1200);
  await tap('checkin_energy_3');
  await tap('checkin_sleep_5');
  await tap('checkin_hunger_skip');

  // How closely the plan was followed.
  await tester.ensureVisible(find.byKey(const Key('checkin_plan')));
  await tester.pumpAndSettle();
  await tester.drag(find.byKey(const Key('checkin_plan')), const Offset(90, 0));
  await tester.pumpAndSettle();
  await beat(tester, 1000);

  // A note: the keyboard is up and the button stays reachable.
  final notes = find.descendant(
    of: find.byKey(const Key('checkin_notes')),
    matching: find.byType(TextField),
  );
  await tester.ensureVisible(notes);
  await tester.pumpAndSettle();
  await tester.enterText(notes, 'Felt strong, slept well');
  await tester.pump();
  await beat(tester, 1200);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();

  // No measurement in the last 10 days: add one, then share it.
  await tap('checkin_add_measurement', 1200);
  await tap('body_add_button', 1200);
  await tester.enterText(find.byKey(const Key('body_field_weight')), '82.4');
  await tester.pump();
  await beat(tester, 1000);
  // A progress photo with it (the fake library), to send with the check-in.
  await tap('body_add_photo', 1200);
  await tester.tap(find.text('Choose from library'));
  await tester.pumpAndSettle();
  await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
  await tester.pumpAndSettle();
  await tap('body_save', 1500);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.pageBack();
  await tester.pumpAndSettle();
  await tap('checkin_share_body', 1200);
  // Pick the photo for the coach.
  await tap('checkin_photo_0', 1200);

  // Send.
  await tap('checkin_submit', 1500);
  final (membership, sent) = gyms.checkinsSent.single;
  expect(membership, 'cm1');
  expect(sent.mood, 4);
  expect(sent.sleep, 5);
  expect(sent.hunger, isNull);
  expect(sent.entryId, isNotNull);
  expect(sent.photoIds, hasLength(1));
  expect(find.byKey(const Key('checkin_sent')), findsOneWidget);
  await beat(tester, 2000);

  // The coach answers: pull to refresh brings the reply in.
  gyms.checkinsResult = Success([
    sentCheckin(
      sleep: 5,
      notes: 'Felt strong, slept well',
      bodyShared: true,
      reply: 'Great week. Keep the same plan.',
    ),
  ]);
  // Profile stays mounted under this page: pull this page's own list. The
  // pull only refreshes when it starts at the very top, so get there first.
  final list = find.descendant(
    of: find.byType(CheckinView),
    matching: find.byType(SingleChildScrollView),
  );
  await tester.drag(list, const Offset(0, 3000));
  await tester.pumpAndSettle();
  await tester.drag(list, const Offset(0, 500));
  await tester.pumpAndSettle();
  // The page has more than one scrollable: scroll the reply's own one.
  await tester.ensureVisible(find.text('Great week. Keep the same plan.'));
  await tester.pumpAndSettle();
  expect(find.text('Great week. Keep the same plan.'), findsOneWidget);
  await beat(tester, 2500);
}
