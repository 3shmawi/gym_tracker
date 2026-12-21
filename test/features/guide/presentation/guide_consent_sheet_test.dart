import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/guide/presentation/guide_consent_sheet.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

Widget _view({VoidCallback? onAllow, VoidCallback? onNotNow}) => AppScaffold(
  body: Align(
    alignment: Alignment.bottomCenter,
    child: GuideConsentView(
      onAllow: onAllow ?? () {},
      onNotNow: onNotNow ?? () {},
    ),
  ),
);

void main() {
  group(GuideConsentView, () {
    testWidgets('says what is sent, to whom, and the warning', (tester) async {
      await tester.pumpApp(_view());
      expect(find.text(l10nEn.guideConsentTitle), findsOneWidget);
      expect(find.text(l10nEn.guideConsentBody), findsOneWidget);
      expect(l10nEn.guideConsentBody, contains('Google Gemini'));
      expect(l10nEn.guideConsentBody, contains("don't type personal"));
    });

    testWidgets('the buttons report', (tester) async {
      var allow = 0;
      var notNow = 0;
      await tester.pumpApp(
        _view(onAllow: () => allow++, onNotNow: () => notNow++),
      );
      await tester.tap(find.byKey(const Key('guide_consent_allow')));
      await tester.tap(find.byKey(const Key('guide_consent_not_now')));
      expect((allow, notNow), (1, 1));
    });

    testWidgets('the sheet pops true or false', (tester) async {
      bool? result;
      await tester.pumpApp(
        Builder(
          builder: (context) => TextButton(
            key: const Key('open'),
            onPressed: () async =>
                result = await showGuideConsentSheet(context),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guide_consent_allow')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guide_consent_not_now')));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    });
  });

  screensUiTests({'guide_consent': _view});
}
