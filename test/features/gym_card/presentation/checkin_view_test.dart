import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym/presentation/scanner_view.dart';
import 'package:gym_tracker/features/gym_card/presentation/checkin_controller.dart';
import 'package:gym_tracker/features/gym_card/presentation/checkin_view.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

CheckinResultView view(CheckinOutcome outcome, {List<String>? calls}) =>
    CheckinResultView(
      outcome: outcome,
      onDone: () => calls?.add('done'),
      onScanAgain: () => calls?.add('again'),
      onShowCard: () => calls?.add('card'),
      onLink: () => calls?.add('link'),
    );

ScannerView scanner(ScannerMode mode, AppLocalizations l10n) => ScannerView(
  mode: mode,
  title: l10n.checkinScanTitle,
  hint: l10n.checkinScanHint,
  busyLabel: l10n.checkinScanSending,
  typeLabel: l10n.checkinShowCard,
  onClose: () {},
  onTypeCode: () {},
  onRetry: () {},
  onOpenSettings: () {},
);

void main() {
  group(CheckinResultView, () {
    final titles = <CheckinOutcome, String>{
      CheckinOutcome.inside: l10nEn.checkinInTitle,
      CheckinOutcome.ended: l10nEn.checkinEndedTitle,
      CheckinOutcome.alreadyIn: l10nEn.checkinAlreadyTitle,
      CheckinOutcome.wrongCode: l10nEn.checkinWrongTitle,
      CheckinOutcome.notMember: l10nEn.checkinNotMemberTitle,
      CheckinOutcome.notLinked: l10nEn.checkinNotLinkedTitle,
      CheckinOutcome.tooMany: l10nEn.checkinTooManyTitle,
      CheckinOutcome.offline: l10nEn.checkinOfflineTitle,
      CheckinOutcome.error: l10nEn.checkinErrorTitle,
    };

    test('every outcome has its words (and they differ)', () {
      expect(titles.keys.toSet(), CheckinOutcome.values.toSet());
      expect(titles.values.toSet(), hasLength(titles.length));
    });

    for (final outcome in CheckinOutcome.values) {
      testWidgets('$outcome says what happened', (tester) async {
        await tester.pumpApp(view(outcome));
        expect(find.text(titles[outcome]!), findsOneWidget);
        expect(find.byKey(const Key('checkin_primary')), findsOneWidget);
      });
    }

    testWidgets('"You\'re in" and its kin end with OK', (tester) async {
      for (final outcome in [
        CheckinOutcome.inside,
        CheckinOutcome.ended,
        CheckinOutcome.alreadyIn,
      ]) {
        final calls = <String>[];
        await tester.pumpApp(view(outcome, calls: calls));
        expect(find.text(l10nEn.commonOk), findsOneWidget);
        await tester.tap(find.byKey(const Key('checkin_primary')));
        expect(calls, ['done'], reason: '$outcome');
      }
    });

    testWidgets('a wrong scan can be scanned again', (tester) async {
      for (final outcome in [
        CheckinOutcome.wrongCode,
        CheckinOutcome.notMember,
        CheckinOutcome.error,
      ]) {
        final calls = <String>[];
        await tester.pumpApp(view(outcome, calls: calls));
        expect(find.text(l10nEn.checkinScanAgain), findsOneWidget);
        await tester.tap(find.byKey(const Key('checkin_primary')));
        expect(calls, ['again'], reason: '$outcome');
      }
    });

    testWidgets('no internet or too many tries: show the card instead', (
      tester,
    ) async {
      for (final outcome in [CheckinOutcome.offline, CheckinOutcome.tooMany]) {
        final calls = <String>[];
        await tester.pumpApp(view(outcome, calls: calls));
        expect(find.text(l10nEn.checkinShowCard), findsOneWidget);
        await tester.tap(find.byKey(const Key('checkin_primary')));
        expect(calls, ['card'], reason: '$outcome');
      }
    });

    testWidgets('not linked: link the card', (tester) async {
      final calls = <String>[];
      await tester.pumpApp(view(CheckinOutcome.notLinked, calls: calls));
      await tester.tap(find.byKey(const Key('checkin_primary')));
      expect(calls, ['link']);
    });

    testWidgets('the close button leaves', (tester) async {
      final calls = <String>[];
      await tester.pumpApp(view(CheckinOutcome.inside, calls: calls));
      await tester.tap(find.byKey(const Key('checkin_close')));
      expect(calls, ['done']);
    });
  });

  group('the scanner with the check-in words', () {
    testWidgets('has its own title and hint, and no "type the code"', (
      tester,
    ) async {
      await tester.pumpApp(scanner(ScannerMode.live, l10nEn));
      expect(find.text(l10nEn.checkinScanTitle), findsOneWidget);
      expect(find.text(l10nEn.checkinScanHint), findsOneWidget);
      expect(find.text(l10nEn.scanTitle), findsNothing);
      expect(find.text(l10nEn.scanTypeInstead), findsNothing);
      expect(find.text(l10nEn.checkinShowCard), findsOneWidget);
    });

    testWidgets('sending says so', (tester) async {
      await tester.pumpApp(scanner(ScannerMode.joining, l10nEn));
      expect(find.text(l10nEn.checkinScanSending), findsOneWidget);
    });

    testWidgets('without a second way in, no button', (tester) async {
      await tester.pumpApp(ScannerView(mode: ScannerMode.live, onClose: () {}));
      expect(find.byKey(const Key('scanner_type_code')), findsNothing);
      await tester.pumpApp(
        ScannerView(mode: ScannerMode.denied, onClose: () {}),
      );
      expect(find.byKey(const Key('scanner_type_code')), findsNothing);
    });
  });

  screensUiTests({
    for (final outcome in CheckinOutcome.values)
      'gym_checkin_${outcome.name}': () => view(outcome),
    'gym_checkin_scanner': () => scanner(ScannerMode.live, l10nEn),
    'gym_checkin_camera_denied': () => scanner(ScannerMode.denied, l10nEn),
  });
}
