import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';
import 'package:gym_tracker/features/gym/presentation/profile_view.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/coach_profile_cards.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import '../../workout/presentation/plan_samples.dart' show SheetHost;

final coachSnapshot = GymSnapshot(memberships: [member(), coachMember()]);

ProfileView view({
  AsyncValue<List<CoachJoinRequest>>? requests,
  ValueChanged<CoachJoinRequest>? onCancel,
  VoidCallback? onRetryRequests,
  Membership? coach,
  AsyncValue<CoachingInfo> coaching = const AsyncData(CoachingInfo()),
  ValueChanged<bool>? onSharing,
  VoidCallback? onLeave,
  VoidCallback? onRetryCoaching,
  AsyncValue<GymSnapshot>? state,
}) => ProfileView(
  session: emailSession,
  state: state ?? AsyncData(coachSnapshot),
  onSwitch: () {},
  onSignOut: () {},
  onDelete: () {},
  onRetry: () {},
  coachRequests: requests,
  onCancelCoachRequest: onCancel,
  onRetryCoachRequests: onRetryRequests,
  coach: coach,
  coaching: coaching,
  onCoachSharing: onSharing,
  onLeaveCoach: onLeave,
  onRetryCoaching: onRetryCoaching,
);

final AsyncValue<List<CoachJoinRequest>> waiting = AsyncData([
  coachJoinRequest(),
  coachJoinRequest(id: 'r2', coachGymId: 'cg2', coachName: 'Omar Hassan'),
]);

void main() {
  group('My coaches', () {
    testWidgets('lists the waiting requests with Cancel request', (
      tester,
    ) async {
      await tester.pumpApp(view(requests: waiting));
      expect(find.text(l10nEn.myCoachesTitle), findsOneWidget);
      expect(find.text(l10nEn.coachWorkspaceName('Sara Ali')), findsWidgets);
      expect(
        find.text(l10nEn.coachWorkspaceName('Omar Hassan')),
        findsOneWidget,
      );
      expect(find.text(l10nEn.coachRequestWaiting), findsNWidgets(2));
      await tester.expectAccessible();
    });

    testWidgets('answered requests are not listed', (tester) async {
      await tester.pumpApp(
        view(
          requests: AsyncData([
            coachJoinRequest(status: CoachRequestStatus.declined),
            coachJoinRequest(id: 'r2', status: CoachRequestStatus.accepted),
            coachJoinRequest(id: 'r3', status: CoachRequestStatus.cancelled),
            coachJoinRequest(id: 'r4', status: CoachRequestStatus.expired),
          ]),
        ),
      );
      expect(find.byKey(const Key('my_coaches')), findsNothing);
    });

    testWidgets('nothing waiting: the section is not there', (tester) async {
      await tester.pumpApp(view(requests: const AsyncData([])));
      expect(find.byKey(const Key('my_coaches')), findsNothing);
      expect(find.text(l10nEn.myCoachesTitle), findsNothing);
    });

    testWidgets('flag off (null): nothing at all', (tester) async {
      await tester.pumpApp(view());
      expect(find.byKey(const Key('my_coaches')), findsNothing);
    });

    testWidgets('cancel asks first; confirming cancels that request', (
      tester,
    ) async {
      final cancelled = <String>[];
      await tester.pumpApp(
        view(requests: waiting, onCancel: (r) => cancelled.add(r.id)),
      );
      await tester.ensureVisible(
        find.byKey(const Key('coach_request_cancel_r2')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('coach_request_cancel_r2')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.coachRequestCancelTitle), findsOneWidget);
      expect(cancelled, isEmpty, reason: 'not before the answer');
      await tester.tap(find.byKey(const Key('coach_request_cancel_keep')));
      await tester.pumpAndSettle();
      expect(cancelled, isEmpty);
      await tester.ensureVisible(
        find.byKey(const Key('coach_request_cancel_r2')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('coach_request_cancel_r2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('coach_request_cancel_confirm')));
      await tester.pumpAndSettle();
      expect(cancelled, ['r2']);
    });

    testWidgets('loading shows a spinner row', (tester) async {
      await tester.pumpApp(view(requests: const AsyncLoading()));
      expect(find.byKey(const Key('my_coaches_loading')), findsOneWidget);
    });

    testWidgets('an error says why and retries', (tester) async {
      var retries = 0;
      await tester.pumpApp(
        view(
          requests: const AsyncError(ServerFailure(), StackTrace.empty),
          onRetryRequests: () => retries++,
        ),
      );
      expect(find.text(l10nEn.errorUnknown), findsOneWidget);
      await tester.tap(find.byKey(const Key('coach_retry')));
      expect(retries, 1);
    });

    testWidgets('offline says so', (tester) async {
      await tester.pumpApp(
        view(requests: const AsyncError(NetworkFailure(), StackTrace.empty)),
      );
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
    });
  });

  group('Coach card', () {
    testWidgets('shows the coach, the switch and the note', (tester) async {
      await tester.pumpApp(view(coach: coachMember()));
      expect(find.byKey(const Key('coach_card')), findsOneWidget);
      expect(find.text(l10nEn.coachProfileCardTitle), findsOneWidget);
      expect(find.text(l10nEn.coachShareSolo), findsOneWidget);
      expect(find.text(l10nEn.coachShareSoloNote), findsOneWidget);
      expect(find.byKey(const Key('coach_phone')), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tester.expectAccessible();
    });

    testWidgets('no coach card outside a coach space', (tester) async {
      await tester.pumpApp(view());
      expect(find.byKey(const Key('coach_card')), findsNothing);
    });

    testWidgets('the switch reports its new value', (tester) async {
      final changes = <bool>[];
      await tester.pumpApp(view(coach: coachMember(), onSharing: changes.add));
      await tester.tap(find.byKey(const Key('coach_share_solo')));
      expect(changes, [true]);
    });

    testWidgets('sharing on shows the switch on', (tester) async {
      await tester.pumpApp(
        view(
          coach: coachMember(),
          coaching: AsyncData(
            CoachingInfo(sharesSoloSince: DateTime.utc(2026, 12)),
          ),
        ),
      );
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });

    testWidgets('shows the phone the coach saved', (tester) async {
      await tester.pumpApp(
        view(
          coach: coachMember(),
          coaching: const AsyncData(
            CoachingInfo(contactPhone: '+201001234567'),
          ),
        ),
      );
      expect(
        find.text(l10nEn.coachPhoneSaved('+201001234567')),
        findsOneWidget,
      );
    });

    testWidgets('Leave coach asks first, then leaves', (tester) async {
      var left = 0;
      await tester.pumpApp(view(coach: coachMember(), onLeave: () => left++));
      await tester.ensureVisible(find.byKey(const Key('coach_leave')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('coach_leave')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.coachLeaveTitle('Sara Ali')), findsOneWidget);
      expect(find.text(l10nEn.coachLeaveBody), findsOneWidget);
      await tester.tap(find.byKey(const Key('coach_leave_stay')));
      await tester.pumpAndSettle();
      expect(left, 0);
      await tester.tap(find.byKey(const Key('coach_leave')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('coach_leave_confirm')));
      await tester.pumpAndSettle();
      expect(left, 1);
    });

    testWidgets('loading, error with retry and offline', (tester) async {
      await tester.pumpApp(
        view(coach: coachMember(), coaching: const AsyncLoading()),
      );
      expect(find.byKey(const Key('coach_card_loading')), findsOneWidget);
      expect(find.byKey(const Key('coach_share_solo')), findsNothing);
      var retries = 0;
      await tester.pumpApp(
        view(
          coach: coachMember(),
          coaching: const AsyncError(NetworkFailure(), StackTrace.empty),
          onRetryCoaching: () => retries++,
        ),
      );
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('coach_retry')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('coach_retry')));
      expect(retries, 1);
      // Leaving stays possible when the card could not load.
      expect(find.byKey(const Key('coach_leave')), findsOneWidget);
    });

    testWidgets('the profile names a coach space "Coach <name>"', (
      tester,
    ) async {
      await tester.pumpApp(view(coach: coachMember()));
      expect(find.text(l10nEn.coachWorkspaceName('Sara Ali')), findsWidgets);
      expect(find.text('Sara Ali'), findsNothing);
    });
  });

  screensUiTests({
    'coach_profile_requests': () => view(requests: waiting),
    'coach_profile_requests_loading': () =>
        view(requests: const AsyncLoading()),
    'coach_profile_requests_error': () =>
        view(requests: const AsyncError(ServerFailure(), StackTrace.empty)),
    'coach_profile_requests_offline': () =>
        view(requests: const AsyncError(NetworkFailure(), StackTrace.empty)),
    'coach_profile_requests_empty': () => view(requests: const AsyncData([])),
    'coach_card': () => view(coach: coachMember()),
    'coach_card_sharing_phone': () => view(
      coach: coachMember(),
      coaching: AsyncData(
        CoachingInfo(
          sharesSoloSince: DateTime.utc(2026, 12),
          contactPhone: '+201001234567',
        ),
      ),
    ),
    'coach_card_loading': () =>
        view(coach: coachMember(), coaching: const AsyncLoading()),
    'coach_card_error': () => view(
      coach: coachMember(),
      coaching: const AsyncError(ServerFailure(), StackTrace.empty),
    ),
    'coach_card_offline': () => view(
      coach: coachMember(),
      coaching: const AsyncError(NetworkFailure(), StackTrace.empty),
    ),
    'coach_cancel_request_sheet': () => SheetHost(
      background: view(requests: waiting),
      open: (context) => askCancelCoachRequest(context, coachJoinRequest()),
    ),
    'coach_leave_sheet': () => SheetHost(
      background: view(coach: coachMember()),
      open: (context) => askLeaveCoach(context, coachMember()),
    ),
  });
}
