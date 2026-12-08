import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/legal/legal_links_row.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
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
      await tester.ensureVisible(find.byKey(const Key('welcome_have_code')));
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
      await tester.ensureVisible(find.byKey(const Key('welcome_have_account')));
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
        int initialPage = 0,
      }) => WelcomeView(
        initialPage: initialPage,
        onLocaleChanged: onLocale ?? (_) {},
        onIntroSkipped: onSkipped,
        onJoin: () {},
        onSolo: () {},
        onHaveCode: () {},
      );

      Future<void> next(WidgetTester tester) async {
        await tester.tap(find.byKey(const Key('welcome_next')));
        await tester.pumpAndSettle();
      }

      testWidgets('four slides, then the choice with no dock', (tester) async {
        await tester.pumpApp(intro());
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.introWelcomeTitle), findsOneWidget);
        expect(find.text(l10nEn.introNext), findsOneWidget);
        await next(tester);
        expect(find.text(l10nEn.introNextTitle), findsOneWidget);
        await next(tester);
        expect(find.text(l10nEn.introLastTitle), findsOneWidget);
        expect(find.text(l10nEn.introNext), findsOneWidget);
        await next(tester);
        expect(find.text(l10nEn.intro4Title), findsOneWidget);
        expect(find.text(l10nEn.introGetStarted), findsOneWidget);
        await next(tester);
        expect(find.byKey(const Key('welcome_join')), findsOneWidget);
        expect(find.byKey(const Key('welcome_skip')), findsNothing);
        expect(find.byKey(const Key('welcome_next')), findsNothing);
        expect(find.byType(AppPageDots), findsNothing);
      });

      testWidgets('page dots say which step it is', (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpApp(intro());
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel(l10nEn.introStep(1, 5)), findsOneWidget);
        await next(tester);
        expect(find.bySemanticsLabel(l10nEn.introStep(2, 5)), findsOneWidget);
        handle.dispose();
      });

      for (final slide in [0, 1, 2, 3]) {
        testWidgets('Skip from slide ${slide + 1} lands on the choice', (
          tester,
        ) async {
          final skipped = <int>[];
          await tester.pumpApp(
            intro(onSkipped: skipped.add, initialPage: slide),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('welcome_skip')));
          await tester.pumpAndSettle();
          expect(skipped, [slide]);
          expect(find.byKey(const Key('welcome_join')), findsOneWidget);
          expect(find.byKey(const Key('welcome_skip')), findsNothing);
        });
      }

      testWidgets('the language pill opens a sheet: English to Arabic', (
        tester,
      ) async {
        final picked = <Locale>[];
        await tester.pumpApp(intro(onLocale: picked.add));
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.languageArabic), findsOneWidget);
        await tester.tap(find.byKey(const Key('welcome_language')));
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.settingsLanguage), findsOneWidget);
        await tester.tap(find.byKey(const Key('settings_choice_1')));
        await tester.pumpAndSettle();
        expect(picked, [const Locale('ar')]);
      });

      testWidgets('the language sheet: Arabic to English', (tester) async {
        final picked = <Locale>[];
        await tester.pumpApp(
          intro(onLocale: picked.add),
          locale: const Locale('ar'),
        );
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.languageEnglish), findsOneWidget);
        await tester.tap(find.byKey(const Key('welcome_language')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings_choice_0')));
        await tester.pumpAndSettle();
        expect(picked, [const Locale('en')]);
      });

      testWidgets('picking the language already used changes nothing', (
        tester,
      ) async {
        final picked = <Locale>[];
        await tester.pumpApp(intro(onLocale: picked.add));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('welcome_language')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings_choice_0')));
        await tester.pumpAndSettle();
        expect(picked, isEmpty);
      });

      testWidgets('the language pill stays on the choice page', (tester) async {
        await tester.pumpApp(intro(initialPage: 4));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('welcome_language')), findsOneWidget);
      });

      testWidgets('the choice cards list their perks', (tester) async {
        await tester.pumpApp(intro(initialPage: 4));
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.welcomeJoinPerkPlan), findsOneWidget);
        expect(find.text(l10nEn.welcomeJoinPerkMedia), findsOneWidget);
        expect(find.text(l10nEn.welcomeSoloPerkPhone), findsOneWidget);
        expect(find.text(l10nEn.welcomeSoloPerkPlan), findsOneWidget);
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

      testWidgets('slide 2 meets accessibility guidelines', (tester) async {
        await tester.pumpApp(intro());
        await tester.pumpAndSettle();
        await next(tester);
        await tester.expectAccessible();
      });

      testWidgets('the choice page meets accessibility guidelines', (
        tester,
      ) async {
        await tester.pumpApp(intro(initialPage: 4));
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
    'welcome_intro_2': () => WelcomeView(
      initialPage: 1,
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
    'welcome_intro_4': () => WelcomeView(
      initialPage: 3,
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
