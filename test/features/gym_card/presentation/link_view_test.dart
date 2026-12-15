import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/link_code.dart';
import 'package:gym_tracker/features/gym_card/presentation/link_view.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

LinkView view({
  ValueChanged<LinkCode>? onSubmit,
  bool busy = false,
  AppFailure? failure,
  VoidCallback? onEdited,
  VoidCallback? onScan,
  bool needsEmail = false,
  VoidCallback? onOpenAccount,
}) => LinkView(
  gymName: 'Iron House',
  onSubmit: onSubmit ?? (_) {},
  busy: busy,
  failure: failure,
  onEdited: onEdited,
  onScan: onScan ?? () {},
  needsEmail: needsEmail,
  onOpenAccount: onOpenAccount ?? () {},
);

Finder field() => find.descendant(
  of: find.byKey(const Key('link_code')),
  matching: find.byType(TextField),
);

void main() {
  group(LinkView, () {
    testWidgets('shows the gym, what linking means and the hint', (
      tester,
    ) async {
      await tester.pumpApp(view());
      expect(find.text('Iron House'), findsOneWidget);
      expect(find.text(l10nEn.cardLinkBody), findsOneWidget);
      expect(find.text(l10nEn.cardLinkPrivacy), findsOneWidget);
      expect(find.text(l10nEn.cardLinkHint), findsOneWidget);
    });

    testWidgets('Link is off until the six boxes are right', (tester) async {
      await tester.pumpApp(view());
      FilledButton? _;
      bool enabled() {
        final button = tester.widget<Semantics>(
          find
              .descendant(
                of: find.byKey(const Key('link_submit')),
                matching: find.byType(Semantics),
              )
              .first,
        );
        return button.properties.onTap != null ||
            button.properties.enabled == true;
      }

      expect(enabled(), isFalse);
      await tester.enterText(field(), 'K7M2Q');
      await tester.pump();
      expect(enabled(), isFalse);
      await tester.enterText(field(), 'K7M2QX');
      await tester.pump();
      expect(enabled(), isTrue);
    });

    testWidgets('typing is cleaned: capitals, the alphabet, six at most', (
      tester,
    ) async {
      LinkCode? sent;
      await tester.pumpApp(view(onSubmit: (c) => sent = c));
      await tester.enterText(field(), 'k7-m2 qx99');
      await tester.pump();
      await tester.tap(find.byKey(const Key('link_submit')));
      expect(sent?.value, 'K7M2QX');
    });

    testWidgets('a code with letters not in the alphabet cannot be sent', (
      tester,
    ) async {
      LinkCode? sent;
      await tester.pumpApp(view(onSubmit: (c) => sent = c));
      await tester.enterText(field(), 'O0I1LL');
      await tester.pump();
      await tester.tap(
        find.byKey(const Key('link_submit')),
        warnIfMissed: false,
      );
      expect(sent, isNull);
    });

    testWidgets('submitting from the keyboard sends the code', (tester) async {
      LinkCode? sent;
      await tester.pumpApp(view(onSubmit: (c) => sent = c));
      await tester.enterText(field(), 'K7M2QX');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(sent?.value, 'K7M2QX');
    });

    testWidgets('busy: says so, and a second tap does nothing', (tester) async {
      var sent = 0;
      await tester.pumpApp(view(busy: true, onSubmit: (_) => sent++));
      await tester.enterText(field(), 'K7M2QX');
      await tester.pump();
      expect(find.text(l10nEn.cardLinkInProgress), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('link_submit')),
        warnIfMissed: false,
      );
      expect(sent, 0);
    });

    testWidgets('a refusal replaces the hint, in words', (tester) async {
      await tester.pumpApp(
        view(failure: const GymCardFailure(GymCardProblem.expired)),
      );
      expect(find.text(l10nEn.cardErrExpired), findsOneWidget);
      expect(find.text(l10nEn.cardLinkHint), findsNothing);
    });

    testWidgets('every refusal has its own message', (tester) async {
      final seen = <String>{};
      for (final problem in GymCardProblem.values) {
        await tester.pumpApp(view(failure: GymCardFailure(problem)));
        final text = tester.widget<Text>(find.byKey(const Key('link_message')));
        expect(text.data, isNotEmpty);
        seen.add(text.data!);
      }
      expect(seen, hasLength(GymCardProblem.values.length));
    });

    testWidgets('offline is told as "no internet"', (tester) async {
      await tester.pumpApp(view(failure: const NetworkFailure()));
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
    });

    testWidgets('editing the code tells the page', (tester) async {
      var edited = 0;
      await tester.pumpApp(view(onEdited: () => edited++));
      await tester.enterText(field(), 'K');
      await tester.pump();
      expect(edited, 1);
    });

    testWidgets('scan instead', (tester) async {
      var scanned = 0;
      await tester.pumpApp(view(onScan: () => scanned++));
      await tester.tap(find.byKey(const Key('link_scan')));
      expect(scanned, 1);
    });

    testWidgets('an account with no email: nothing to type', (tester) async {
      var opened = 0;
      await tester.pumpApp(
        view(needsEmail: true, onOpenAccount: () => opened++),
      );
      expect(find.text(l10nEn.cardNeedsEmailTitle), findsOneWidget);
      expect(find.byKey(const Key('link_code')), findsNothing);
      await tester.tap(find.byKey(const Key('link_open_account')));
      expect(opened, 1);
    });

    testWidgets('a very long gym name does not break the screen', (
      tester,
    ) async {
      await tester.pumpApp(LinkView(gymName: 'G' * 400, onSubmit: (_) {}));
      expect(tester.takeException(), isNull);
    });
  });

  screensUiTests({
    'gym_card_link': view,
    'gym_card_link_error': () =>
        view(failure: const GymCardFailure(GymCardProblem.alreadyLinked)),
    'gym_card_link_offline': () => view(failure: const NetworkFailure()),
    'gym_card_link_busy': () => view(busy: true),
    'gym_card_link_needs_email': () => view(needsEmail: true),
  });
}
