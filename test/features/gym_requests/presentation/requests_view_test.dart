import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_view.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import '../fakes.dart';

final AppLocalizations l10nAr = lookupAppLocalizations(const Locale('ar'));

Widget view(
  AsyncValue<RequestsLoad> state, {
  VoidCallback? onRetry,
  ValueChanged<MemberRequest>? onCancel,
}) => RequestsView(
  state: state,
  now: sampleNow,
  onRetry: onRetry ?? () {},
  onCancel: onCancel ?? (_) {},
);

AsyncData<RequestsLoad> loaded(
  List<MemberRequest> items, {
  bool fromMemory = false,
  String? cancellingId,
}) => AsyncData(
  RequestsLoad(
    items: items,
    fromMemory: fromMemory,
    cancellingId: cancellingId,
  ),
);

final _all = <MemberRequest>[
  sampleRequest('pending'),
  sampleRequest(
    'checking',
    status: RequestStatus.checking,
    checkingNote: 'We are checking the transfer.',
    at: DateTime.utc(2026, 12, 13, 9),
  ),
  sampleRequest(
    'accepted',
    status: RequestStatus.accepted,
    at: DateTime.utc(2026, 12, 12, 9),
  ),
  sampleRequest(
    'failed',
    status: RequestStatus.failed,
    fail: RequestFail.priceChanged,
    at: DateTime.utc(2026, 12, 11, 9),
  ),
  sampleRequest(
    'declined',
    kind: RequestKind.freeze,
    status: RequestStatus.declined,
    declineReason: 'No transfer arrived on our side.',
    at: DateTime.utc(2026, 11, 10, 9),
  ),
  sampleRequest(
    'done',
    status: RequestStatus.done,
    packageName: 'اشتراك سنوي',
    at: DateTime.utc(2026, 11, 9, 9),
  ),
  sampleRequest(
    'cancelled',
    kind: RequestKind.freeze,
    status: RequestStatus.cancelled,
    at: DateTime.utc(2025, 6, 9, 9),
  ),
];

void main() {
  group(RequestsView, () {
    testWidgets('shows each request with its state', (tester) async {
      await tester.pumpApp(view(loaded(_all)));
      expect(find.text(l10nEn.reqMyRequests), findsOneWidget);
      for (final (id, label) in [
        ('pending', l10nEn.reqStatusPending),
        ('checking', l10nEn.reqStatusChecking),
        ('accepted', l10nEn.reqStatusAccepted),
        ('done', l10nEn.reqStatusDone),
        ('declined', l10nEn.reqStatusDeclined),
        ('cancelled', l10nEn.reqStatusCancelled),
      ]) {
        final badge = find.byKey(Key('request_status_$id'));
        await tester.scrollUntilVisible(badge, 200);
        expect(
          find.descendant(of: badge, matching: find.text(label)),
          findsOneWidget,
          reason: id,
        );
      }
    });

    testWidgets("the gym's texts: decline reason, checking note", (
      tester,
    ) async {
      await tester.pumpApp(view(loaded(_all)));
      expect(
        find.text(l10nEn.reqCheckingNote('We are checking the transfer.')),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('request_decline_declined')),
        200,
      );
      expect(
        find.text(l10nEn.reqDeclineReason('No transfer arrived on our side.')),
        findsOneWidget,
      );
    });

    testWidgets("accepted waits for the gym's desk", (tester) async {
      await tester.pumpApp(view(loaded(_all)));
      expect(find.text(l10nEn.reqWaitingDesk), findsOneWidget);
    });

    testWidgets('a failed request says why, in words', (tester) async {
      await tester.pumpApp(view(loaded(_all)));
      await tester.scrollUntilVisible(
        find.byKey(const Key('request_fail_failed')),
        200,
      );
      expect(find.text(l10nEn.reqFailPriceChanged), findsOneWidget);
      expect(find.text(l10nEn.reqStatusFailed), findsOneWidget);
    });

    testWidgets('every fail code has a text', (tester) async {
      for (final fail in RequestFail.values) {
        await tester.pumpApp(
          view(
            loaded([
              sampleRequest('f', status: RequestStatus.failed, fail: fail),
            ]),
          ),
        );
        expect(find.byKey(const Key('request_fail_f')), findsOneWidget);
      }
    });

    testWidgets('only pending and checking can be cancelled', (tester) async {
      final cancelled = <String>[];
      await tester.pumpApp(
        view(loaded(_all), onCancel: (r) => cancelled.add(r.id)),
      );
      expect(find.byKey(const Key('request_cancel_pending')), findsOneWidget);
      expect(find.byKey(const Key('request_cancel_checking')), findsOneWidget);
      for (final id in [
        'accepted',
        'failed',
        'declined',
        'done',
        'cancelled',
      ]) {
        expect(find.byKey(Key('request_cancel_$id')), findsNothing, reason: id);
      }
      await tester.tap(find.byKey(const Key('request_cancel_pending')));
      expect(cancelled, ['pending']);
    });

    testWidgets('one cancel at a time', (tester) async {
      final cancelled = <String>[];
      await tester.pumpApp(
        view(
          loaded(_all, cancellingId: 'pending'),
          onCancel: (r) => cancelled.add(r.id),
        ),
      );
      await tester.tap(find.byKey(const Key('request_cancel_pending')));
      await tester.tap(find.byKey(const Key('request_cancel_checking')));
      expect(cancelled, isEmpty);
    });

    testWidgets('empty', (tester) async {
      await tester.pumpApp(view(loaded(const [])));
      expect(find.byKey(const Key('requests_empty')), findsOneWidget);
      expect(find.text(l10nEn.reqEmptyTitle), findsOneWidget);
    });

    testWidgets('an old list says it is old and cannot cancel', (tester) async {
      await tester.pumpApp(view(loaded(_all, fromMemory: true)));
      expect(find.byKey(const Key('requests_offline')), findsOneWidget);
      var cancelled = 0;
      await tester.pumpApp(
        view(
          loaded([sampleRequest('p')], fromMemory: true),
          onCancel: (_) => cancelled++,
        ),
      );
      await tester.tap(find.byKey(const Key('request_cancel_p')));
      expect(cancelled, 0);
    });

    testWidgets('error offers a retry', (tester) async {
      var retried = 0;
      await tester.pumpApp(
        view(
          const AsyncError(NetworkFailure(), StackTrace.empty),
          onRetry: () => retried++,
        ),
      );
      await tester.tap(find.text(l10nEn.retry));
      expect(retried, 1);
    });

    testWidgets('loading', (tester) async {
      await tester.pumpApp(view(const AsyncLoading()));
      expect(find.byType(LoadingView), findsOneWidget);
    });

    testWidgets("the gym's text is plain: no markup, no link", (tester) async {
      const text = '<b>not bold</b> https://evil.example.com tel:123';
      await tester.pumpApp(
        view(
          loaded([
            sampleRequest(
              'd',
              status: RequestStatus.declined,
              declineReason: text,
            ),
          ]),
        ),
      );
      expect(find.text(l10nEn.reqDeclineReason(text)), findsOneWidget);
      expect(find.byType(GestureDetector), findsNothing);
    });

    testWidgets('Arabic renders', (tester) async {
      await tester.pumpApp(view(loaded(_all)), locale: const Locale('ar'));
      expect(find.text(l10nAr.reqStatusPending), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('request_package_done')),
        200,
      );
      expect(find.text('اشتراك سنوي'), findsOneWidget);
    });
  });

  screensUiTests({
    'requests_list': () => view(loaded(_all)),
    'requests_open': () => view(loaded([_all[0], _all[1]])),
    'requests_cancelling': () => view(loaded(_all, cancellingId: 'pending')),
    'requests_offline': () => view(loaded(_all, fromMemory: true)),
    'requests_empty': () => view(loaded(const [])),
    'requests_error': () =>
        view(const AsyncError(NetworkFailure(), StackTrace.empty)),
  });
}
