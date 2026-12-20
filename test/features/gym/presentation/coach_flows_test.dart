import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/coach_request_sent_view.dart';
import 'package:gym_tracker/features/gym/presentation/profile_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_page.dart';
import 'package:gym_tracker/l10n/gen/app_localizations.dart';

import '../../../helpers/gym_app.dart';
import '../../../helpers/gym_fakes.dart';

/// Online coaching on the phone: a coach link, the request, My coaches and
/// the coach workspace, with fake repositories.
final AppLocalizations l10nEn = lookupAppLocalizations(const Locale('en'));

void main() {
  setUp(() => Dependencies.flagCache = InMemoryFlagCache());
  tearDown(FeatureFlags.overrides.clear);

  Finder field() => find.descendant(
    of: find.byKey(const Key('join_code')),
    matching: find.byType(TextField),
  );

  Future<void> type(WidgetTester tester, String code) async {
    await tester.enterText(field(), code);
    await tester.pump();
  }

  // A coach link asks "I'm 18 or older" first (C1d, design Q12).
  Future<void> join(WidgetTester tester) async {
    final adult = find.byKey(const Key('join_adult'));
    if (adult.evaluate().isNotEmpty) {
      await tester.tap(adult);
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('join_submit')));
    await tester.pumpAndSettle();
  }

  group('a coach link', () {
    testWidgets('with the flag on: 8 letters send a request, then name it', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.onlineCoaching] = true;
      final app = GymApp(session: anonymousSession);
      app.gyms.redeemResult = Success(CoachRequested(coachRequest()));
      await app.pump(tester, at: '/join');
      await type(tester, 'k7m2qxhj');
      expect(tester.widget<TextField>(field()).controller!.text, 'K7M2QXHJ');
      await join(tester);

      expect(find.byType(CoachRequestSentView), findsOneWidget);
      expect(
        find.text(l10nEn.coachRequestSentTitle('Sara Ali')),
        findsOneWidget,
      );
      expect(app.gyms.redeemed.single.value, 'K7M2QXHJ');
      expect(app.local.workspace, const SoloWorkspace(), reason: 'not joined');

      await tester.enterText(
        find.byKey(const Key('coach_name_field')),
        ' Ali ',
      );
      await tester.tap(find.byKey(const Key('coach_name_save')));
      await tester.pumpAndSettle();
      expect(app.gyms.namesSet, [('r1', 'Ali')]);
      expect(find.byKey(const Key('coach_name_saved')), findsOneWidget);

      await tester.tap(find.byKey(const Key('coach_sent_done')));
      await tester.pumpAndSettle();
      expect(find.byType(NextWorkoutPage), findsOneWidget);
    });

    testWidgets('a failed name save can be retried', (tester) async {
      FeatureFlags.overrides[Flags.onlineCoaching] = true;
      final app = GymApp(session: anonymousSession);
      app.gyms
        ..redeemResult = Success(CoachRequested(coachRequest()))
        ..setNameResult = offline;
      await app.pump(tester, at: '/join/K7M2QXHJ');
      await join(tester);
      await tester.enterText(find.byKey(const Key('coach_name_field')), 'Ali');
      await tester.tap(find.byKey(const Key('coach_name_save')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);

      app.gyms.setNameResult = const Success(null);
      await tester.tap(find.byKey(const Key('coach_name_save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('coach_name_saved')), findsOneWidget);
    });

    testWidgets('with the flag off an 8-letter code is not valid, never sent', (
      tester,
    ) async {
      final app = GymApp(session: anonymousSession);
      await app.pump(tester, at: '/join');
      await type(tester, 'K7M2QXHJ');
      expect(
        tester.widget<TextField>(field()).controller!.text,
        'K7M2QX',
        reason: 'the field stops at 6',
      );
      await app.pump(tester, at: '/join/K7M2QXHJ');
      expect(find.text(l10nEn.joinLinkIncomplete), findsOneWidget);
      expect(app.gyms.redeemed, isEmpty);
    });

    for (final (problem, text) in [
      (CoachRequestProblem.requestsFull, l10nEn.coachRequestsFull),
      (CoachRequestProblem.tooManyRequests, l10nEn.coachTooManyRequests),
    ]) {
      testWidgets('$problem says so in a sheet', (tester) async {
        FeatureFlags.overrides[Flags.onlineCoaching] = true;
        final app = GymApp(session: anonymousSession);
        app.gyms.redeemResult = Failed(CoachRequestFailure(problem));
        await app.pump(tester, at: '/join/K7M2QXHJ');
        await join(tester);
        expect(find.text(l10nEn.coachJoinFailedTitle), findsOneWidget);
        expect(find.text(text), findsOneWidget);
        expect(find.byType(CoachRequestSentView), findsNothing);
      });
    }
  });

  group('Profile', () {
    testWidgets(
      'My coaches lists a waiting request; cancelling takes it back',
      (tester) async {
        FeatureFlags.overrides[Flags.onlineCoaching] = true;
        final app = GymApp(session: emailSession);
        app.gyms.requestsResult = Success([coachJoinRequest()]);
        await app.pump(tester, at: '/profile');
        expect(find.text(l10nEn.myCoachesTitle), findsOneWidget);
        expect(find.text(l10nEn.coachRequestWaiting), findsOneWidget);

        app.gyms.requestsResult = const Success(<CoachJoinRequest>[]);
        await tester.tap(find.byKey(const Key('coach_request_cancel_r1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('coach_request_cancel_confirm')));
        await tester.pumpAndSettle();
        expect(app.gyms.cancelled, ['r1']);
        expect(find.text(l10nEn.myCoachesTitle), findsNothing);
      },
    );

    testWidgets('a failed cancel says why and keeps the request', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.onlineCoaching] = true;
      final app = GymApp(session: emailSession);
      app.gyms
        ..requestsResult = Success([coachJoinRequest()])
        ..cancelResult = offline;
      await app.pump(tester, at: '/profile');
      await tester.tap(find.byKey(const Key('coach_request_cancel_r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('coach_request_cancel_confirm')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
      expect(find.text(l10nEn.coachRequestWaiting), findsOneWidget);
      AppToast.dismiss();
    });

    testWidgets('the flag off: no My coaches at all, nothing asked', (
      tester,
    ) async {
      final app = GymApp(session: emailSession);
      app.gyms.requestsResult = Success([coachJoinRequest()]);
      await app.pump(tester, at: '/profile');
      expect(find.text(l10nEn.myCoachesTitle), findsNothing);
      expect(app.gyms.requestLoads, 0);
    });

    testWidgets('an accepted request brings the coach space in', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.onlineCoaching] = true;
      final app = GymApp(session: emailSession);
      app.gyms.requestsResult = Success([coachJoinRequest()]);
      await app.pump(tester, at: '/profile');
      expect(find.text(l10nEn.coachRequestWaiting), findsOneWidget);

      // The coach accepts; the phone pulls to refresh.
      app.gyms
        ..requestsResult = Success([
          coachJoinRequest(status: CoachRequestStatus.accepted),
        ])
        ..membershipsResult = Success([coachMember()]);
      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.myCoachesTitle), findsNothing);
      expect(
        find.text(l10nEn.coachWorkspaceName('Sara Ali')),
        findsWidgets,
        reason: 'the coach workspace is in the list',
      );
    });

    testWidgets('in a coach space: the card, sharing on, then leave', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.onlineCoaching] = true;
      final app = GymApp(session: emailSession);
      app.local
        ..memberships = [coachMember()]
        ..workspace = const GymWorkspace('cm1');
      app.gyms
        ..membershipsResult = Success([coachMember()])
        ..coachingResult = const Success(
          CoachingInfo(contactPhone: '+201001234567'),
        );
      await app.pump(tester, at: '/profile');
      expect(find.byKey(const Key('coach_card')), findsOneWidget);
      expect(
        find.text(l10nEn.coachPhoneSaved('+201001234567')),
        findsOneWidget,
      );

      // The check-in row above pushed the switch down the page.
      await tester.ensureVisible(find.byKey(const Key('coach_share_solo')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('coach_share_solo')));
      await tester.pumpAndSettle();
      expect(app.gyms.sharingSet, [('cm1', true)]);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

      await tester.ensureVisible(find.byKey(const Key('coach_leave')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('coach_leave')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('coach_leave_confirm')));
      await tester.pumpAndSettle();
      expect(app.gyms.left, ['cm1']);
      expect(app.local.workspace, const SoloWorkspace());
      expect(find.byKey(const Key('coach_card')), findsNothing);
      expect(find.byType(ProfileView), findsOneWidget);
    });

    testWidgets('a refused sharing change moves the switch back', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.onlineCoaching] = true;
      final app = GymApp(session: emailSession);
      app.local
        ..memberships = [coachMember()]
        ..workspace = const GymWorkspace('cm1');
      app.gyms
        ..membershipsResult = Success([coachMember()])
        ..sharingResult = offline;
      await app.pump(tester, at: '/profile');
      // The check-in row above pushed the switch down the page.
      await tester.ensureVisible(find.byKey(const Key('coach_share_solo')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('coach_share_solo')));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
      AppToast.dismiss();
    });

    testWidgets('a coach space has no gym card or news rows', (tester) async {
      FeatureFlags.overrides[Flags.onlineCoaching] = true;
      FeatureFlags.overrides[Flags.gymCard] = true;
      final app = GymApp(session: emailSession);
      app.local
        ..memberships = [coachMember()]
        ..workspace = const GymWorkspace('cm1');
      app.gyms.membershipsResult = Success([coachMember()]);
      await app.pump(tester, at: '/profile');
      expect(find.byKey(const Key('profile_gym_card')), findsNothing);
      expect(find.byKey(const Key('profile_gym_news')), findsNothing);
    });
  });
}
