import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';
import 'package:gym_tracker/features/gym/presentation/profile_view.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

/// Thursday 17 Dec 2026, before the window of [openCheckinState] opens
/// (Friday 18 Dec 00:00 Cairo = 22:00 UTC on the 17th).
final before = DateTime.utc(2026, 12, 17, 9);
final inside = DateTime.utc(2026, 12, 19, 12);
final after = DateTime.utc(2026, 12, 22, 12);

ProfileView view(
  AsyncValue<CheckinState>? checkin, {
  DateTime? now,
  VoidCallback? onCheckin,
  AsyncValue<CoachFeeStatus?>? coachFee,
}) => ProfileView(
  session: emailSession,
  state: AsyncData(GymSnapshot(memberships: [member(), coachMember()])),
  onSwitch: () {},
  onSignOut: () {},
  onDelete: () {},
  onRetry: () {},
  coach: coachMember(),
  coaching: const AsyncData(CoachingInfo()),
  checkin: checkin,
  onCheckin: onCheckin,
  coachFee: coachFee,
  now: now ?? inside,
);

void main() {
  messagesRowTests();
  coachFeeLineTests();
  group('the coach card check-in row', () {
    testWidgets('no row without the check-in data (flag off)', (tester) async {
      await tester.pumpApp(view(null));
      expect(find.byKey(const Key('coach_checkin_row')), findsNothing);
      expect(find.byKey(const Key('coach_card')), findsOneWidget);
    });

    testWidgets('before the window: Due <weekday>', (tester) async {
      await tester.pumpApp(
        view(AsyncData(openCheckinState(open: false)), now: before),
      );
      expect(find.text(l10nEn.checkinCardTitle), findsOneWidget);
      expect(find.text(l10nEn.checkinRowDue('Friday')), findsOneWidget);
      expect(find.text(l10nEn.checkinBadgeOpen), findsNothing);
    });

    testWidgets('open and not sent: Open now, due by <day>, with a badge', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(openCheckinState())));
      expect(find.text(l10nEn.checkinRowOpenNow('Sunday')), findsOneWidget);
      expect(find.text(l10nEn.checkinBadgeOpen), findsOneWidget);
      await tester.expectAccessible();
    });

    testWidgets('sent: Sent, no badge', (tester) async {
      await tester.pumpApp(view(AsyncData(openCheckinState(submitted: true))));
      expect(find.text(l10nEn.checkinRowSent), findsOneWidget);
      expect(find.text(l10nEn.checkinBadgeOpen), findsNothing);
    });

    testWidgets('after the window and nothing sent: the next one opens', (
      tester,
    ) async {
      await tester.pumpApp(
        view(AsyncData(openCheckinState(open: false)), now: after),
      );
      expect(find.text(l10nEn.checkinRowOpens('Friday')), findsOneWidget);
      expect(find.text(l10nEn.checkinBadgeOpen), findsNothing);
    });

    testWidgets('sent but the window closed since: still Sent', (tester) async {
      await tester.pumpApp(
        view(
          AsyncData(openCheckinState(open: false, submitted: true)),
          now: after,
        ),
      );
      expect(find.text(l10nEn.checkinRowSent), findsOneWidget);
    });

    testWidgets('loading or failed: the row still opens the screen', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpApp(view(const AsyncLoading(), onCheckin: () => taps++));
      await tester.tap(find.byKey(const Key('coach_checkin_row')));
      expect(taps, 1);
      await tester.pumpApp(
        view(
          const AsyncError(NetworkFailure(), StackTrace.empty),
          onCheckin: () => taps++,
        ),
      );
      await tester.tap(find.byKey(const Key('coach_checkin_row')));
      expect(taps, 2);
    });

    testWidgets('tapping the row opens the check-in', (tester) async {
      var taps = 0;
      await tester.pumpApp(
        view(AsyncData(openCheckinState()), onCheckin: () => taps++),
      );
      await tester.tap(find.byKey(const Key('coach_checkin_row')));
      expect(taps, 1);
    });
  });

  screensUiTests({
    'coach_checkin_row_due': () =>
        view(AsyncData(openCheckinState(open: false)), now: before),
    'coach_checkin_row_open': () => view(AsyncData(openCheckinState())),
    'coach_checkin_row_sent': () =>
        view(AsyncData(openCheckinState(submitted: true))),
    'coach_checkin_row_closed': () =>
        view(AsyncData(openCheckinState(open: false)), now: after),
    'coach_checkin_row_loading': () => view(const AsyncLoading()),
    'coach_fee_paid': () => view(
      AsyncData(openCheckinState()),
      coachFee: _fee(DateTime(2027, 1, 15)),
    ),
    'coach_fee_due_1_day': () => view(
      AsyncData(openCheckinState()),
      coachFee: _fee(DateTime(2026, 12, 18)),
    ),
    'coach_fee_due_5_days': () => view(
      AsyncData(openCheckinState()),
      coachFee: _fee(DateTime(2026, 12, 14)),
    ),
  });
}

ProfileView _messagesView({
  AsyncValue<int>? unread,
  VoidCallback? onMessages,
}) => ProfileView(
  session: emailSession,
  state: AsyncData(GymSnapshot(memberships: [member(), coachMember()])),
  onSwitch: () {},
  onSignOut: () {},
  onDelete: () {},
  onRetry: () {},
  coach: coachMember(),
  coaching: const AsyncData(CoachingInfo()),
  messagesUnread: unread,
  onMessages: onMessages,
);

void messagesRowTests() {
  group('the coach card messages row', () {
    testWidgets('no row without the callback (flag off)', (tester) async {
      await tester.pumpApp(_messagesView(unread: const AsyncData(3)));
      expect(find.byKey(const Key('coach_messages_row')), findsNothing);
    });

    testWidgets('nothing new: the title, no badge', (tester) async {
      await tester.pumpApp(
        _messagesView(unread: const AsyncData(0), onMessages: () {}),
      );
      expect(find.text(l10nEn.messagesCardTitle), findsOneWidget);
      expect(find.text(l10nEn.messagesCardDetail), findsOneWidget);
      expect(find.byKey(const Key('coach_messages_badge')), findsNothing);
    });

    testWidgets('unread: a badge with the count and a spoken label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpApp(
        _messagesView(unread: const AsyncData(3), onMessages: () {}),
      );
      expect(find.byKey(const Key('coach_messages_badge')), findsOneWidget);
      expect(find.text(l10nEn.messagesCardNew(3)), findsOneWidget);
      expect(find.bySemanticsLabel('Messages, 3 unread'), findsOneWidget);
      await tester.expectAccessible();
      handle.dispose();
    });

    testWidgets('loading or failed: no badge, the row still opens', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpApp(
        _messagesView(unread: const AsyncLoading(), onMessages: () => taps++),
      );
      expect(find.byKey(const Key('coach_messages_badge')), findsNothing);
      await tester.tap(find.byKey(const Key('coach_messages_row')));
      expect(taps, 1);
      await tester.pumpApp(
        _messagesView(
          unread: const AsyncError(NetworkFailure(), StackTrace.empty),
          onMessages: () => taps++,
        ),
      );
      expect(find.byKey(const Key('coach_messages_badge')), findsNothing);
      await tester.tap(find.byKey(const Key('coach_messages_row')));
      expect(taps, 2);
    });
  });
}

AsyncValue<CoachFeeStatus?> _fee(DateTime paidUntil) =>
    AsyncData(CoachFeeStatus(paidUntil: paidUntil));

/// Words a store reviewer would read as selling or asking to pay.
final _moneyWords = RegExp(
  r'pay(?!ed)|renew|subscri|buy|purchase|price|EGP|[$£€]|ادفع|سدد|جدد|اشترك|اشتري|جنيه|ج\.م|سعر',
  caseSensitive: false,
);

void coachFeeLineTests() {
  group('the coach card paid-until line', () {
    testWidgets('paid: the date, with its spoken label', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpApp(
        view(
          AsyncData(openCheckinState()),
          coachFee: _fee(DateTime(2027, 1, 15)),
        ),
      );
      expect(find.byKey(const Key('coach_fee_status')), findsOneWidget);
      expect(find.text('Paid until Jan 15'), findsOneWidget);
      expect(
        tester.getSemantics(find.byKey(const Key('coach_fee_status'))).label,
        'Paid until Jan 15',
      );
      await tester.expectAccessible();
      handle.dispose();
    });

    testWidgets('paid until today is still paid', (tester) async {
      await tester.pumpApp(
        view(
          AsyncData(openCheckinState()),
          coachFee: _fee(DateTime(2026, 12, 19)),
        ),
      );
      expect(find.text('Paid until Dec 19'), findsOneWidget);
    });

    testWidgets('due 1 day and due 5 days, in words', (tester) async {
      await tester.pumpApp(
        view(
          AsyncData(openCheckinState()),
          coachFee: _fee(DateTime(2026, 12, 18)),
        ),
      );
      expect(find.text('Due since 1 day'), findsOneWidget);
      await tester.pumpApp(
        view(
          AsyncData(openCheckinState()),
          coachFee: _fee(DateTime(2026, 12, 14)),
        ),
      );
      expect(find.text('Due since 5 days'), findsOneWidget);
    });

    testWidgets('no date, loading, failed, flag off: no line', (tester) async {
      for (final fee in <AsyncValue<CoachFeeStatus?>?>[
        const AsyncData(null),
        const AsyncLoading(),
        const AsyncError(NetworkFailure(), StackTrace.empty),
        null,
      ]) {
        await tester.pumpApp(
          view(AsyncData(openCheckinState()), coachFee: fee),
        );
        expect(find.byKey(const Key('coach_fee_status')), findsNothing);
        expect(find.byKey(const Key('coach_card')), findsOneWidget);
      }
    });

    testWidgets('store guard: no amount, no word about paying, in EN and AR', (
      tester,
    ) async {
      for (final locale in const [Locale('en'), Locale('ar')]) {
        for (final day in [DateTime(2027, 1, 15), DateTime(2026, 12, 14)]) {
          await tester.pumpApp(
            view(AsyncData(openCheckinState()), coachFee: _fee(day)),
            locale: locale,
          );
          final line = tester.widget<Text>(
            find.descendant(
              of: find.byKey(const Key('coach_fee_status')),
              matching: find.byType(Text),
            ),
          );
          final text = line.data!;
          expect(_moneyWords.hasMatch(text), isFalse, reason: text);
          // The only digits are the day and the count of days.
          expect(RegExp(r'\d{3,}').hasMatch(text), isFalse, reason: text);
          expect(find.byType(TextButton), findsNothing);
        }
      }
    });
  });
}
