import 'dart:convert';

import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_page.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_view.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import '../../workout/presentation/plan_samples.dart' show SheetHost;
import '../fakes.dart';

GymCardView view({
  AsyncValue<CardLoad>? state,
  GymCard? card,
  bool offline = false,
  bool needsEmail = false,
  List<String>? calls,
}) => GymCardView(
  state:
      state ??
      AsyncData(
        CardLoad.linked(
          card ?? sampleCard(),
          fromCache: offline,
          savedAt: DateTime.utc(2026, 12, 13, 9),
        ),
      ),
  gymName: 'Iron House',
  now: sampleNow,
  needsEmail: needsEmail,
  onOpenAccount: () => calls?.add('account'),
  onRetry: () => calls?.add('retry'),
  onCheckIn: () => calls?.add('check_in'),
  onUnlink: () => calls?.add('unlink'),
  onLink: () => calls?.add('link'),
);

void main() {
  group(GymCardView, () {
    testWidgets('shows the name, the gym, the status and the subscription', (
      tester,
    ) async {
      await tester.pumpApp(view());
      expect(find.text('Ahmed Samir'), findsOneWidget);
      expect(find.text('Iron House'), findsOneWidget);
      expect(find.text(l10nEn.cardStatusActive), findsOneWidget);
      expect(find.text('3 months'), findsOneWidget);
      expect(find.text(l10nEn.cardDaysLeft(58)), findsOneWidget);
      expect(find.text(l10nEn.cardSessionsLeft(21)), findsOneWidget);
      expect(find.byKey(const Key('card_offline')), findsNothing);
      expect(find.text(l10nEn.cardShowAtDoor), findsOneWidget);
    });

    testWidgets('draws the barcode as Code 128 and as a QR, on white', (
      tester,
    ) async {
      await tester.pumpApp(view());
      final code128 = tester.widget<BarcodeWidget>(
        find.byKey(const Key('card_code128')),
      );
      final qr = tester.widget<BarcodeWidget>(find.byKey(const Key('card_qr')));
      expect(utf8.decode(code128.data as List<int>), 'MX-1048-7Q');
      expect(utf8.decode(qr.data as List<int>), 'MX-1048-7Q');
      expect(code128.barcode.name, contains('128'));
      expect(qr.barcode.name.toLowerCase(), contains('qr'));
      expect(code128.backgroundColor, qr.backgroundColor);
      expect(qr.backgroundColor, const Color(0xFFFFFFFF));
    });

    testWidgets('a barcode Code 128 cannot hold is shown as a QR and text', (
      tester,
    ) async {
      await tester.pumpApp(view(card: sampleCard(barcode: 'MX-١٢')));
      expect(find.byKey(const Key('card_code128')), findsNothing);
      expect(find.byKey(const Key('card_qr')), findsOneWidget);
      expect(find.text('MX-١٢'), findsOneWidget);
    });

    testWidgets('has a label for screen readers on both codes', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpApp(view());
      expect(find.bySemanticsLabel(l10nEn.cardBarcodeLabel), findsOneWidget);
      expect(find.bySemanticsLabel(l10nEn.cardQrLabel), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a copy from the phone says so, with its time', (tester) async {
      await tester.pumpApp(view(offline: true));
      expect(find.byKey(const Key('card_offline')), findsOneWidget);
      expect(find.textContaining("You're offline"), findsOneWidget);
      // The card itself is still there, to show at the door.
      expect(find.byKey(const Key('card_qr')), findsOneWidget);
    });

    testWidgets("as of the desk's last sync, or never synced", (tester) async {
      await tester.pumpApp(view());
      expect(find.textContaining('As of'), findsOneWidget);
      await tester.pumpApp(
        view(
          state: const AsyncData(
            CardLoad.linked(GymCard(barcode: 'B1', name: 'A')),
          ),
        ),
      );
      expect(find.text(l10nEn.cardNeverSynced), findsOneWidget);
    });

    testWidgets('a card with nothing to count shows no empty rows', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          card: GymCard(
            barcode: 'B1',
            name: 'A',
            asOf: DateTime.utc(2026, 12, 14),
          ),
        ),
      );
      expect(find.byKey(const Key('card_package')), findsNothing);
      expect(find.byKey(const Key('card_days_left')), findsNothing);
      expect(find.byKey(const Key('card_sessions')), findsNothing);
      expect(find.text(l10nEn.cardStatusNone), findsOneWidget);
    });

    testWidgets('the last day says "ends today"', (tester) async {
      await tester.pumpApp(
        view(card: sampleCard(endDate: DateTime(2026, 12, 14))),
      );
      expect(find.text(l10nEn.cardDaysLeft(0)), findsOneWidget);
    });

    testWidgets('past its end date shows no days left', (tester) async {
      await tester.pumpApp(
        view(
          card: sampleCard(
            endDate: DateTime(2026, 12),
            status: CardStatus.expired,
          ),
        ),
      );
      expect(find.byKey(const Key('card_days_left')), findsNothing);
      expect(find.text(l10nEn.cardStatusExpired), findsOneWidget);
    });

    testWidgets('check in and unlink are two buttons', (tester) async {
      final calls = <String>[];
      await tester.pumpApp(view(calls: calls));
      await tester.tap(find.byKey(const Key('card_check_in')));
      await tester.tap(find.byKey(const Key('card_unlink')));
      expect(calls, ['check_in', 'unlink']);
    });

    testWidgets('not linked: a way to link', (tester) async {
      final calls = <String>[];
      await tester.pumpApp(
        view(state: const AsyncData(CardLoad.notLinked()), calls: calls),
      );
      expect(find.text(l10nEn.cardEmptyTitle), findsOneWidget);
      await tester.tap(find.byKey(const Key('card_link')));
      expect(calls, ['link']);
      expect(find.byKey(const Key('card_check_in')), findsNothing);
    });

    testWidgets('an account with no email is asked to secure it first', (
      tester,
    ) async {
      final calls = <String>[];
      await tester.pumpApp(
        view(
          state: const AsyncData(CardLoad.notLinked()),
          needsEmail: true,
          calls: calls,
        ),
      );
      expect(find.text(l10nEn.cardNeedsEmailTitle), findsOneWidget);
      expect(find.byKey(const Key('card_link')), findsNothing);
      await tester.tap(find.byKey(const Key('card_open_account')));
      expect(calls, ['account']);
    });

    testWidgets('loading', (tester) async {
      await tester.pumpApp(view(state: const AsyncLoading()));
      expect(find.byKey(const Key('card_name')), findsNothing);
      expect(find.byKey(const Key('card_check_in')), findsNothing);
    });

    testWidgets('an error can be retried', (tester) async {
      final calls = <String>[];
      await tester.pumpApp(
        view(
          state: const AsyncError(NetworkFailure(), StackTrace.empty),
          calls: calls,
        ),
      );
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
      await tester.tap(find.text(l10nEn.retry));
      expect(calls, ['retry']);
    });

    testWidgets('hostile text is plain text', (tester) async {
      await tester.pumpApp(
        view(
          card: GymCard.fromJson({
            'customer': {
              'name': '${String.fromCharCode(0x202e)}<b>Evil</b>\n${'x' * 300}',
              'barcode': 'B-1',
            },
            'subscription': {
              'package': '${String.fromCharCode(0x2066)}${'y' * 300}',
              'status': 'active',
            },
          }),
        ),
      );
      expect(find.textContaining('<b>Evil</b>'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('the unlink sheet', () {
    Future<bool?> open(WidgetTester tester, {String? tap}) async {
      bool? answer;
      await tester.pumpApp(
        SheetHost(
          background: view(),
          open: (context) async => answer = await showUnlinkSheet(context),
        ),
      );
      await tester.pumpAndSettle();
      if (tap != null) {
        await tester.tap(find.byKey(Key(tap)));
        await tester.pumpAndSettle();
      }
      return answer;
    }

    testWidgets('explains what unlinking does', (tester) async {
      await open(tester);
      expect(find.text(l10nEn.cardUnlinkTitle), findsOneWidget);
      expect(find.text(l10nEn.cardUnlinkBody), findsOneWidget);
    });

    testWidgets('cancel keeps the card', (tester) async {
      expect(await open(tester, tap: 'unlink_cancel'), isFalse);
    });

    testWidgets('confirm unlinks', (tester) async {
      expect(await open(tester, tap: 'unlink_confirm'), isTrue);
    });
  });

  screensUiTests({
    'gym_card': view,
    'gym_card_offline': () => view(offline: true),
    'gym_card_ended': () => view(
      card: sampleCard(
        status: CardStatus.expired,
        endDate: DateTime(2026, 12),
        sessionsLeft: 0,
      ),
    ),
    'gym_card_frozen_no_package': () => view(
      card: GymCard(
        barcode: 'FZ-22',
        name: 'Mona Adel Mahmoud Al-Sayed Hassan Ibrahim',
        status: CardStatus.frozen,
        asOf: DateTime.utc(2026, 12, 14, 10),
      ),
    ),
    'gym_card_arabic_name': () => view(
      card: sampleCard(name: 'أحمد سمير', packageName: 'باقة ٣ شهور'),
    ),
    'gym_card_not_linked': () =>
        view(state: const AsyncData(CardLoad.notLinked())),
    'gym_card_needs_email': () =>
        view(state: const AsyncData(CardLoad.notLinked()), needsEmail: true),
    'gym_card_error': () =>
        view(state: const AsyncError(NetworkFailure(), StackTrace.empty)),
    'gym_card_unlink_sheet': () =>
        SheetHost(background: view(), open: showUnlinkSheet),
  });
}
