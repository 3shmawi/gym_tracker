import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/presentation/coach_request_sent_view.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

CoachRequestSentView view({
  String initialName = '',
  bool saving = false,
  bool saved = false,
  AppFailure? failure,
  ValueChanged<String>? onSaveName,
  VoidCallback? onDone,
  VoidCallback? onEdited,
  String coach = 'Sara Ali',
}) => CoachRequestSentView(
  request: coachRequest(coachName: coach),
  initialName: initialName,
  saving: saving,
  saved: saved,
  failure: failure,
  onSaveName: onSaveName ?? (_) {},
  onDone: onDone ?? () {},
  onEdited: onEdited,
);

void main() {
  group(CoachRequestSentView, () {
    testWidgets('says who got the request and what happens next', (
      tester,
    ) async {
      await tester.pumpApp(view());
      expect(
        find.text(l10nEn.coachRequestSentTitle('Sara Ali')),
        findsOneWidget,
      );
      expect(find.text(l10nEn.coachRequestSentBody), findsOneWidget);
      expect(find.text('SA'), findsOneWidget, reason: 'the logo letters');
      await tester.expectAccessible();
    });

    testWidgets('the name field starts from the name the app knows', (
      tester,
    ) async {
      await tester.pumpApp(view(initialName: 'Mohamed'));
      expect(find.text('Mohamed'), findsOneWidget);
    });

    testWidgets('Save name sends the trimmed name; Done goes on', (
      tester,
    ) async {
      final saved = <String>[];
      var done = 0;
      await tester.pumpApp(view(onSaveName: saved.add, onDone: () => done++));
      await tester.enterText(
        find.byKey(const Key('coach_name_field')),
        '  Ali  ',
      );
      await tester.tap(find.byKey(const Key('coach_name_save')));
      await tester.pump();
      expect(saved, ['Ali']);
      await tester.tap(find.byKey(const Key('coach_sent_done')));
      expect(done, 1);
    });

    testWidgets('hostile names are never sent and say why', (tester) async {
      final saved = <String>[];
      await tester.pumpApp(view(onSaveName: saved.add));
      final hostile = <String>['', '   ', 'x' * 41, 'a\u0000b', 'a\u202Eb'];
      for (final name in hostile) {
        await tester.enterText(find.byKey(const Key('coach_name_field')), name);
        await tester.tap(find.byKey(const Key('coach_name_save')));
        await tester.pump();
        expect(
          find.text(l10nEn.coachNameInvalid),
          findsOneWidget,
          reason: name,
        );
      }
      expect(saved, isEmpty);
      // Plain text that only looks like code is a fine name.
      await tester.enterText(
        find.byKey(const Key('coach_name_field')),
        "'; drop table x;--",
      );
      await tester.tap(find.byKey(const Key('coach_name_save')));
      await tester.pump();
      expect(saved, ["'; drop table x;--"]);
    });

    testWidgets('an emoji name is a name', (tester) async {
      final saved = <String>[];
      await tester.pumpApp(view(onSaveName: saved.add));
      await tester.enterText(
        find.byKey(const Key('coach_name_field')),
        '💪 Ali',
      );
      await tester.tap(find.byKey(const Key('coach_name_save')));
      expect(saved, ['💪 Ali']);
    });

    testWidgets('while saving the button is off and says so', (tester) async {
      final saved = <String>[];
      await tester.pumpApp(
        view(initialName: 'Ali', saving: true, onSaveName: saved.add),
      );
      expect(find.text(l10nEn.coachNameSaving), findsOneWidget);
      await tester.tap(find.byKey(const Key('coach_name_save')));
      expect(saved, isEmpty);
    });

    testWidgets('saved shows a quiet confirmation', (tester) async {
      await tester.pumpApp(view(initialName: 'Ali', saved: true));
      expect(find.byKey(const Key('coach_name_saved')), findsOneWidget);
      expect(find.text(l10nEn.coachNameSaved), findsOneWidget);
    });

    testWidgets('a failure shows its message and Save becomes Try again', (
      tester,
    ) async {
      final saved = <String>[];
      await tester.pumpApp(
        view(
          initialName: 'Ali',
          failure: const NetworkFailure(),
          onSaveName: saved.add,
        ),
      );
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
      expect(find.text(l10nEn.coachNameSaved), findsNothing);
      await tester.tap(find.text(l10nEn.retry));
      expect(saved, ['Ali']);
    });

    testWidgets('editing the name tells the page', (tester) async {
      var edits = 0;
      await tester.pumpApp(view(onEdited: () => edits++));
      await tester.enterText(find.byKey(const Key('coach_name_field')), 'A');
      expect(edits, 1);
    });

    testWidgets('a hostile coach name is plain text', (tester) async {
      await tester.pumpApp(view(coach: '<b>Sara</b> ' * 6));
      expect(tester.takeException(), isNull);
    });
  });

  screensUiTests({
    'coach_sent': view,
    'coach_sent_prefilled': () => view(initialName: 'Mohamed Ahmed'),
    'coach_sent_saving': () => view(initialName: 'Mohamed', saving: true),
    'coach_sent_saved': () => view(initialName: 'Mohamed', saved: true),
    'coach_sent_error': () =>
        view(initialName: 'Mohamed', failure: const ServerFailure()),
    'coach_sent_offline': () =>
        view(initialName: 'Mohamed', failure: const NetworkFailure()),
    'coach_sent_invalid_name': () => view(initialName: 'x' * 41),
    'coach_sent_long_coach_name': () =>
        view(coach: 'Coach Abdelrahman El-Sayed Strength'),
  });
}
