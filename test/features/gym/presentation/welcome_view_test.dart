import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/legal/legal_links_row.dart';
import 'package:gym_tracker/features/gym/presentation/welcome_view.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

void main() {
  group(WelcomeView, () {
    testWidgets('three ways forward, each calls its own callback', (
      tester,
    ) async {
      final calls = <String>[];
      await tester.pumpApp(
        WelcomeView(
          showIntro: false,
          onLocaleChanged: (_) {},
          onJoin: () => calls.add('join'),
          onSolo: () => calls.add('solo'),
          onHaveCode: () => calls.add('code'),
        ),
      );
      expect(find.text(l10nEn.welcomeTitle), findsOneWidget);
      await tester.tap(find.byKey(const Key('welcome_join')));
      await tester.tap(find.byKey(const Key('welcome_solo')));
      await tester.tap(find.byKey(const Key('welcome_have_code')));
      expect(calls, ['join', 'solo', 'code']);
    });

    testWidgets('"I already have an account" is there only when offered', (
      tester,
    ) async {
      await tester.pumpApp(
        WelcomeView(
          showIntro: false,
          onLocaleChanged: (_) {},
          onJoin: () {},
          onSolo: () {},
          onHaveCode: () {},
        ),
      );
      expect(find.byKey(const Key('welcome_have_account')), findsNothing);
      var taps = 0;
      await tester.pumpApp(
        WelcomeView(
          showIntro: false,
          onLocaleChanged: (_) {},
          onJoin: () {},
          onSolo: () {},
          onHaveCode: () {},
          onHaveAccount: () => taps++,
        ),
      );
      expect(find.text(l10nEn.backupHaveAccount), findsOneWidget);
      await tester.tap(find.byKey(const Key('welcome_have_account')));
      expect(taps, 1);
      await tester.expectAccessible();
    });

    testWidgets('nothing is chosen for the person', (tester) async {
      final calls = <String>[];
      await tester.pumpApp(
        WelcomeView(
          showIntro: false,
          onLocaleChanged: (_) {},
          onJoin: () => calls.add('join'),
          onSolo: () => calls.add('solo'),
          onHaveCode: () => calls.add('code'),
        ),
      );
      await tester.pump(const Duration(seconds: 5));
      expect(calls, isEmpty);
    });

    testWidgets('meets accessibility guidelines', (tester) async {
      await tester.pumpApp(
        WelcomeView(
          showIntro: false,
          onLocaleChanged: (_) {},
          onJoin: () {},
          onSolo: () {},
          onHaveCode: () {},
        ),
      );
      await tester.expectAccessible();
    });

    testWidgets('choosing how to start is agreeing: the line and links', (
      tester,
    ) async {
      final opened = <String>[];
      await tester.pumpApp(
        WelcomeView(
          showIntro: false,
          onLocaleChanged: (_) {},
          onJoin: () {},
          onSolo: () {},
          onHaveCode: () {},
          legalLinks: legal(opened),
        ),
      );
      expect(find.text(l10nEn.consentByContinuing), findsOneWidget);
      for (final key in ['terms', 'privacy', 'youtube']) {
        await tester.ensureVisible(find.byKey(Key('welcome_$key')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('welcome_$key')));
      }
      expect(opened, ['terms', 'privacy', 'youtube']);
    });

    group('intro', () {
      Widget intro({
        void Function(int)? onSkipped,
        void Function(Locale)? onLocale,
        List<String>? calls,
      }) => WelcomeView(
        onLocaleChanged: onLocale ?? (_) {},
        onIntroSkipped: onSkipped,
        onJoin: () {},
        onSolo: () {},
        onHaveCode: () {},
      );

      testWidgets('three slides, then the choice', (tester) async {
        await tester.pumpApp(intro());
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.introWelcomeTitle), findsOneWidget);
        expect(find.text(l10nEn.introNext), findsOneWidget);
        await tester.tap(find.byKey(const Key('welcome_next')));
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.introNextTitle), findsOneWidget);
        await tester.tap(find.byKey(const Key('welcome_next')));
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.introLastTitle), findsOneWidget);
        expect(find.text(l10nEn.introGetStarted), findsOneWidget);
        await tester.tap(find.byKey(const Key('welcome_next')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('welcome_join')), findsOneWidget);
        expect(find.byKey(const Key('welcome_skip')), findsNothing);
        expect(find.byKey(const Key('welcome_next')), findsNothing);
      });

      testWidgets('Skip lands on the choice and says which slide', (
        tester,
      ) async {
        final skipped = <int>[];
        await tester.pumpApp(intro(onSkipped: skipped.add));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('welcome_skip')));
        await tester.pumpAndSettle();
        expect(skipped, [0]);
        expect(find.byKey(const Key('welcome_join')), findsOneWidget);
        expect(find.byKey(const Key('welcome_skip')), findsNothing);
      });

      testWidgets('the language button offers the other language', (
        tester,
      ) async {
        final picked = <Locale>[];
        await tester.pumpApp(intro(onLocale: picked.add));
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.languageArabic), findsOneWidget);
        await tester.tap(find.byKey(const Key('welcome_language')));
        expect(picked, [const Locale('ar')]);

        await tester.pumpApp(
          intro(onLocale: picked.add),
          locale: const Locale('ar'),
        );
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.languageEnglish), findsOneWidget);
        await tester.tap(find.byKey(const Key('welcome_language')));
        expect(picked.last, const Locale('en'));
      });

      testWidgets('the language button stays on the choice page', (
        tester,
      ) async {
        await tester.pumpApp(intro());
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('welcome_skip')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('welcome_language')), findsOneWidget);
      });

      testWidgets('swiping moves to the next slide', (tester) async {
        await tester.pumpApp(intro());
        await tester.pumpAndSettle();
        await tester.fling(
          find.text(l10nEn.introWelcomeTitle),
          const Offset(-200, 0),
          1000,
        );
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.introNextTitle), findsOneWidget);
      });

      testWidgets('a slide meets accessibility guidelines', (tester) async {
        await tester.pumpApp(intro());
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('welcome_next')));
        await tester.pumpAndSettle();
        await tester.expectAccessible();
      });
    });

    testWidgets('has no back button: it is the first screen', (tester) async {
      await tester.pumpApp(
        WelcomeView(
          showIntro: false,
          onLocaleChanged: (_) {},
          onJoin: () {},
          onSolo: () {},
          onHaveCode: () {},
        ),
      );
      expect(find.byTooltip('Back'), findsNothing);
    });
  });

  screensUiTests({
    'welcome_intro_1': () => WelcomeView(
      onLocaleChanged: (_) {},
      onJoin: () {},
      onSolo: () {},
      onHaveCode: () {},
    ),
    'welcome_intro_3': () => WelcomeView(
      initialPage: 2,
      onLocaleChanged: (_) {},
      onJoin: () {},
      onSolo: () {},
      onHaveCode: () {},
    ),
    'welcome': () => Builder(
      builder: (context) => WelcomeView(
        showIntro: false,
        onLocaleChanged: (_) {},
        onJoin: () {},
        onSolo: () {},
        onHaveCode: () {},
        legalLinks: [
          LegalLink('welcome_terms', context.l10n.legalTerms, () {}),
          LegalLink('welcome_privacy', context.l10n.legalPrivacy, () {}),
          LegalLink('welcome_youtube', context.l10n.legalYouTubeTerms, () {}),
        ],
      ),
    ),
  });
}

List<LegalLink> legal(List<String> opened) => [
  LegalLink('welcome_terms', 'Terms of Use', () => opened.add('terms')),
  LegalLink('welcome_privacy', 'Privacy Policy', () => opened.add('privacy')),
  LegalLink(
    'welcome_youtube',
    'YouTube Terms of Service',
    () => opened.add('youtube'),
  ),
];
