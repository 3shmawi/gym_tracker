import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/presentation/rest_alarm_sync.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/rest_alerts_sheet.dart';

import '../../../../helpers/pump_app.dart';
import '../../../../helpers/ui_check.dart';

/// Opens the sheet from a button, like the workout screen does.
class _Opener extends StatelessWidget {
  const new({required this.prompt, required this.onResult});

  final RestAlertPrompt prompt;
  final ValueChanged<bool> onResult;

  @override
  Widget build(BuildContext context) => AppScaffold(
    body: Center(
      child: AppPrimaryButton(
        label: 'Open',
        onPressed: () async =>
            onResult(await showRestAlertsSheet(context, prompt)),
      ),
    ),
  );
}

/// The sheet on a screen-sized surface, as it looks over the workout.
class _Shown extends StatelessWidget {
  const new(this.prompt, {this.focusHint = false});

  final RestAlertPrompt prompt;
  final bool focusHint;

  @override
  Widget build(BuildContext context) => AppScaffold(
    body: Align(
      alignment: AlignmentDirectional.bottomCenter,
      child: Material(
        child: RestAlertsSheet(prompt: prompt, focusHint: focusHint),
      ),
    ),
  );
}

void main() {
  for (final (prompt, title, mention) in [
    (RestAlertPrompt.off, 'Know when your rest is over', 'off'),
    (
      RestAlertPrompt.late,
      'Ring when your rest is over?',
      'Alarms & reminders',
    ),
  ]) {
    for (final (key, expected) in [
      ('rest_alerts_turn_on', true),
      ('rest_alerts_later', false),
    ]) {
      testWidgets('${prompt.name}: $key -> $expected', (tester) async {
        bool? result;
        await tester.pumpApp(
          _Opener(prompt: prompt, onResult: (r) => result = r),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
        expect(find.textContaining(mention), findsOneWidget);
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        expect(result, expected);
      });
    }
  }

  testWidgets('dismissed by dragging down: false', (tester) async {
    bool? result;
    await tester.pumpApp(
      _Opener(prompt: RestAlertPrompt.off, onResult: (r) => result = r),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });

  testWidgets('Arabic: off', (tester) async {
    await tester.pumpApp(
      const _Shown(RestAlertPrompt.off),
      locale: const Locale('ar'),
    );
    expect(find.text('اعرف إمتى الراحة تخلص'), findsOneWidget);
    expect(find.text('شغّل الإشعارات'), findsOneWidget);
    expect(find.text('مش دلوقتي'), findsOneWidget);
  });

  testWidgets('Arabic: late', (tester) async {
    await tester.pumpApp(
      const _Shown(RestAlertPrompt.late),
      locale: const Locale('ar'),
    );
    expect(find.text('نرنّلك لما الراحة تخلص؟'), findsOneWidget);
    expect(find.text('افتح الإعدادات'), findsOneWidget);
  });

  const hint = Key('rest_alerts_focus_hint');

  testWidgets('iOS: the off sheet says how to let it through Focus', (
    tester,
  ) async {
    await tester.pumpApp(
      _Opener(prompt: RestAlertPrompt.off, onResult: (_) {}),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byKey(hint), findsOneWidget);
    expect(find.textContaining('Focus'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Android: no Focus line', (tester) async {
    await tester.pumpApp(
      _Opener(prompt: RestAlertPrompt.off, onResult: (_) {}),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byKey(hint), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('late (Android setting): never the Focus line', (tester) async {
    await tester.pumpApp(const _Shown(RestAlertPrompt.late, focusHint: true));
    expect(find.byKey(hint), findsNothing);
  });

  testWidgets('Arabic: Focus line', (tester) async {
    await tester.pumpApp(
      const _Shown(RestAlertPrompt.off, focusHint: true),
      locale: const Locale('ar'),
    );
    expect(find.textContaining('التركيز'), findsOneWidget);
  });

  screensUiTests({
    'rest_alerts_sheet_off_ios': () =>
        const _Shown(RestAlertPrompt.off, focusHint: true),
    'rest_alerts_sheet_off': () => const _Shown(RestAlertPrompt.off),
    'rest_alerts_sheet_late': () => const _Shown(RestAlertPrompt.late),
  });
}
