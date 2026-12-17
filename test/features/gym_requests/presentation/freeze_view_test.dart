import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym_requests/presentation/freeze_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/freeze_view.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

final AppLocalizations l10nAr = lookupAppLocalizations(const Locale('ar'));

Widget view(
  FreezeState state, {
  ValueChanged<String>? onSubmit,
  VoidCallback? onEdited,
}) => FreezeView(
  state: state,
  onSubmit: onSubmit ?? (_) {},
  onEdited: onEdited ?? () {},
  onDone: () {},
  onSeeRequests: () {},
);

Finder get reason => find.descendant(
  of: find.byKey(const Key('freeze_reason')),
  matching: find.byType(TextField),
);

void main() {
  group(FreezeView, () {
    testWidgets('says the freeze starts when the gym applies it', (
      tester,
    ) async {
      await tester.pumpApp(view(const FreezeState()));
      expect(find.text(l10nEn.reqFreezeBody), findsOneWidget);
      expect(l10nEn.reqFreezeBody, contains('applies'));
    });

    testWidgets('sends the reason as typed, or an empty one', (tester) async {
      final sent = <String>[];
      await tester.pumpApp(view(const FreezeState(), onSubmit: sent.add));
      await tester.tap(find.byKey(const Key('freeze_send')));
      await tester.pump();
      await tester.enterText(reason, 'Travel for work');
      await tester.pump();
      await tester.tap(find.byKey(const Key('freeze_send')));
      await tester.pump();
      expect(sent, ['', 'Travel for work']);
    });

    testWidgets('a reason over 200 characters is told and not sent', (
      tester,
    ) async {
      final sent = <String>[];
      await tester.pumpApp(view(const FreezeState(), onSubmit: sent.add));
      await tester.enterText(reason, 'a' * 201);
      await tester.pump();
      expect(find.text(l10nEn.reqErrReasonLong), findsOneWidget);
      await tester.tap(find.byKey(const Key('freeze_send')));
      await tester.pump();
      expect(sent, isEmpty);
      await tester.enterText(reason, 'a' * 200);
      await tester.pump();
      expect(find.text(l10nEn.reqErrReasonLong), findsNothing);
    });

    testWidgets('hostile text is just text', (tester) async {
      final sent = <String>[];
      await tester.pumpApp(view(const FreezeState(), onSubmit: sent.add));
      const text = "'; DROP TABLE member_requests;-- <script>x</script> \u202E";
      await tester.enterText(reason, text);
      await tester.pump();
      await tester.tap(find.byKey(const Key('freeze_send')));
      await tester.pump();
      expect(sent, [text]);
    });

    testWidgets('editing tells the controller (a refusal goes away)', (
      tester,
    ) async {
      var edited = 0;
      await tester.pumpApp(view(const FreezeState(), onEdited: () => edited++));
      await tester.enterText(reason, 'x');
      expect(edited, 1);
    });

    testWidgets('a refusal shows in words; busy disables Send', (tester) async {
      await tester.pumpApp(
        view(
          const FreezeState(
            failure: MemberRequestFailure(MemberRequestProblem.notActive),
          ),
        ),
      );
      expect(find.text(l10nEn.reqErrNotActive), findsOneWidget);
      var sent = 0;
      await tester.pumpApp(
        view(const FreezeState(busy: true), onSubmit: (_) => sent++),
      );
      await tester.tap(find.byKey(const Key('freeze_send')));
      expect(sent, 0);
      expect(find.text(l10nEn.reqSending), findsOneWidget);
    });

    testWidgets('done: what happens next', (tester) async {
      await tester.pumpApp(view(const FreezeState(done: true)));
      expect(find.byKey(const Key('request_done')), findsOneWidget);
      expect(find.text(l10nEn.reqDoneFreezeBody), findsOneWidget);
    });

    testWidgets('Arabic renders', (tester) async {
      await tester.pumpApp(
        view(const FreezeState()),
        locale: const Locale('ar'),
      );
      expect(find.text(l10nAr.reqFreezeBody), findsOneWidget);
    });
  });

  screensUiTests({
    'freeze_form': () => view(const FreezeState()),
    'freeze_busy': () => view(const FreezeState(busy: true)),
    'freeze_refused': () => view(
      const FreezeState(
        failure: MemberRequestFailure(MemberRequestProblem.limitOpen),
      ),
    ),
    'freeze_done': () => view(const FreezeState(done: true)),
  });
}
