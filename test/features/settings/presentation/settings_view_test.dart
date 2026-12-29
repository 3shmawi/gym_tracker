import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/settings/domain/entities/app_settings.dart';
import 'package:gym_tracker/features/settings/presentation/settings_view.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../helpers/menu_alignment.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

void main() {
  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'app',
      packageName: 'com.example.app',
      version: '1.2.3',
      buildNumber: '45',
      buildSignature: '',
    );
  });

  group(SettingsView, () {
    testWidgets('shows the app version and build number', (tester) async {
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1.2.3 (45)'), findsOneWidget);
    });

    testWidgets('the path the consent text gives exists: Settings → Privacy → '
        'Measurements and photos', (tester) async {
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
          onOpenBodyPrivacy: () {},
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Privacy', skipOffstage: false), findsOneWidget);
      expect(
        find.text('Measurements and photos', skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('every row ends and starts at the same x', (tester) async {
      for (final scale in [1.0, 2.0]) {
        await tester.pumpApp(
          withTextScale(
            scale,
            SettingsView(
              settings: const AppSettings(),
              onLocaleChanged: (_) {},
              onThemeModeChanged: (_) {},
              onOpenPlan: () {},
              onOpenAccount: () {},
              onOpenLicenses: () {},
              onOpenPrivacy: () {},
              onOpenTerms: () {},
              onOpenMoveCheck: () {},
              bodyUnits: BodyUnitSystem.metric,
              onBodyUnitsChanged: (_) {},
            ),
          ),
        );
        tester.view.physicalSize = const Size(1125, 8000);
        await tester.pumpAndSettle();
        final ends = chevronEnds(tester);
        expect(ends.length, greaterThan(8));
        expect(ends.toSet(), hasLength(1), reason: 'chevrons at x1 $scale');
        expect(tileStarts(tester).toSet(), hasLength(1));
        expect(tileWidths(tester).toSet(), hasLength(1));
      }
    });

    testWidgets('a long language name does not move the chevrons', (
      tester,
    ) async {
      Future<double> endAt(double scale) async {
        await tester.pumpApp(
          withTextScale(
            scale,
            SettingsView(
              settings: const AppSettings(),
              onLocaleChanged: (_) {},
              onThemeModeChanged: (_) {},
              onOpenPlan: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        return chevronEnds(tester).first;
      }

      expect(await endAt(2), await endAt(1));
    });

    testWidgets('reports theme and language choices', (tester) async {
      ThemeMode? themeMode;
      Locale? locale;
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (value) => locale = value,
          onThemeModeChanged: (value) => themeMode = value,
        ),
      );

      // Each row shows its value and opens a sheet to pick (board 4).
      expect(find.text(l10nEn.settingsThemeSystem), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_theme')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10nEn.settingsThemeDark));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_language')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10nEn.languageArabic));
      await tester.pumpAndSettle();

      expect(themeMode, ThemeMode.dark);
      expect(locale, const Locale('ar'));
    });

    testWidgets('the body units row shows only with the flag, and reports', (
      tester,
    ) async {
      BodyUnitSystem? picked;
      Widget settings({BodyUnitSystem? units}) => SettingsView(
        settings: const AppSettings(),
        onLocaleChanged: (_) {},
        onThemeModeChanged: (_) {},
        bodyUnits: units,
        onBodyUnitsChanged: (v) => picked = v,
      );
      await tester.pumpApp(settings());
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.bodyUnitsTitle), findsNothing);

      await tester.pumpApp(settings(units: BodyUnitSystem.metric));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.bodyUnitsTitle), findsOneWidget);
      expect(find.text(l10nEn.bodyUnitsMetric), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_body_units')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.bodyUnitsHelper), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_body_units_imperial')));
      await tester.pumpAndSettle();
      expect(picked, BodyUnitSystem.imperial);
    });

    testWidgets('closing a choice sheet changes nothing', (tester) async {
      var changes = 0;
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(themeMode: ThemeMode.light),
          onLocaleChanged: (_) => changes++,
          onThemeModeChanged: (_) => changes++,
        ),
      );
      expect(find.text(l10nEn.settingsThemeLight), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_theme')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(changes, 0);
    });

    testWidgets('the version reads left to right in Arabic', (tester) async {
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
        ),
        locale: const Locale('ar'),
      );
      await tester.pumpAndSettle();
      final text = tester.widget<Text>(
        find.byKey(const Key('settings_version')),
      );
      expect(text.textDirection, TextDirection.ltr);
    });

    testWidgets('the help row shows only when the guide is on', (tester) async {
      var opened = 0;
      Widget settings({VoidCallback? onOpenHelp}) => SettingsView(
        settings: const AppSettings(),
        onLocaleChanged: (_) {},
        onThemeModeChanged: (_) {},
        onOpenHelp: onOpenHelp,
      );
      await tester.pumpApp(settings());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_help')), findsNothing);

      await tester.pumpApp(settings(onOpenHelp: () => opened++));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10nEn.guideTitle));
      expect(opened, 1);
    });

    testWidgets('the AI answers switch shows only when given, and reports', (
      tester,
    ) async {
      final changes = <bool>[];
      Widget settings({bool? guideAi}) => SettingsView(
        settings: const AppSettings(),
        onLocaleChanged: (_) {},
        onThemeModeChanged: (_) {},
        onOpenHelp: () {},
        guideAi: guideAi,
        onGuideAiChanged: changes.add,
      );
      await tester.pumpApp(settings());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_guide_ai')), findsNothing);

      await tester.pumpApp(settings(guideAi: false));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.settingsGuideAi), findsOneWidget);
      expect(find.text(l10nEn.settingsGuideAiDetail), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_guide_ai')));
      expect(changes, [true]);

      await tester.pumpApp(settings(guideAi: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_guide_ai')));
      expect(changes, [true, false]);
    });

    testWidgets('"Ask for reps left" shows only when given, and reports', (
      tester,
    ) async {
      final changes = <bool>[];
      Widget settings({bool? ask}) => SettingsView(
        settings: const AppSettings(),
        onLocaleChanged: (_) {},
        onThemeModeChanged: (_) {},
        onOpenPlan: () {},
        askEffort: ask,
        onAskEffortChanged: changes.add,
      );
      await tester.pumpApp(settings());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_ask_effort')), findsNothing);

      await tester.pumpApp(settings(ask: true));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.settingsAskEffortDetail), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_ask_effort')));
      expect(changes, [false]);
    });

    testWidgets('the licenses row opens the licenses page', (tester) async {
      var opened = 0;
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
          onOpenLicenses: () => opened++,
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('settings_licenses')));
      await tester.tap(find.text(l10nEn.settingsLicenses));
      expect(opened, 1);
    });

    testWidgets('the pose check row shows only when it is allowed', (
      tester,
    ) async {
      var opened = 0;
      Widget settings({VoidCallback? onOpenMoveCheck}) => SettingsView(
        settings: const AppSettings(),
        onLocaleChanged: (_) {},
        onThemeModeChanged: (_) {},
        onOpenMoveCheck: onOpenMoveCheck,
      );
      await tester.pumpApp(settings());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_move_check')), findsNothing);

      await tester.pumpApp(settings(onOpenMoveCheck: () => opened++));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('settings_move_check')));
      await tester.tap(find.text(l10nEn.settingsMoveCheck));
      expect(opened, 1);
    });

    testWidgets('privacy policy and terms are always one tap away', (
      tester,
    ) async {
      final opened = <String>[];
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
          onOpenPrivacy: () => opened.add('privacy'),
          onOpenTerms: () => opened.add('terms'),
        ),
      );
      await tester.pumpAndSettle();
      for (final key in ['settings_privacy', 'settings_terms']) {
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.tap(find.byKey(Key(key)));
      }
      expect(opened, ['privacy', 'terms']);
    });

    // Regression: in Arabic the "Your plan" arrow pointed right. The chevron
    // mirrors itself in RTL, and the row also swapped it for Arabic: two
    // flips. It must be the self-mirroring chevron_right in both languages,
    // so it points to the end edge (left in Arabic).
    for (final lang in ['en', 'ar']) {
      testWidgets('the "Your plan" arrow points to the end edge ($lang)', (
        tester,
      ) async {
        await tester.pumpApp(
          SettingsView(
            settings: const AppSettings(),
            onLocaleChanged: (_) {},
            onThemeModeChanged: (_) {},
            onOpenPlan: () {},
          ),
          locale: Locale(lang),
        );
        final arrow = find.byIcon(Icons.chevron_right);
        expect(arrow, findsWidgets);
        expect(find.byIcon(Icons.chevron_left), findsNothing);
        expect(Icons.chevron_right.matchTextDirection, isTrue);
        expect(
          Directionality.of(tester.element(arrow.first)),
          lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        );
      });
    }

    testWidgets('no licenses callback: no licenses row', (tester) async {
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
        ),
      );
      expect(find.byKey(const Key('settings_licenses')), findsNothing);
    });

    testWidgets('gym accounts off: no gym section', (tester) async {
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
        ),
      );
      expect(find.text(l10nEn.settingsAccount), findsNothing);
    });

    testWidgets('signed in: "My account"; signed out: "Join your gym"', (
      tester,
    ) async {
      var account = 0;
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
          onOpenAccount: () => account++,
        ),
      );
      await tester.tap(find.byKey(const Key('settings_account')));
      expect(account, 1);
      expect(find.byKey(const Key('settings_join_gym')), findsNothing);

      var joined = 0;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
          onJoinGym: () => joined++,
        ),
      );
      await tester.tap(find.byKey(const Key('settings_join_gym')));
      expect(joined, 1);
    });

    testWidgets('meets accessibility guidelines', (tester) async {
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
        ),
      );
      await tester.expectAccessible();
    });

    testWidgets('marks the current choices as selected', (tester) async {
      await tester.pumpApp(
        SettingsView(
          settings: const AppSettings(themeMode: ThemeMode.light),
          onLocaleChanged: (_) {},
          onThemeModeChanged: (_) {},
        ),
      );

      await tester.tap(find.byKey(const Key('settings_theme')));
      await tester.pumpAndSettle();
      final light = tester.widget<AppChoiceRow>(
        find.widgetWithText(AppChoiceRow, l10nEn.settingsThemeLight),
      );
      final dark = tester.widget<AppChoiceRow>(
        find.widgetWithText(AppChoiceRow, l10nEn.settingsThemeDark),
      );
      expect(light.selected, isTrue);
      expect(dark.selected, isFalse);
    });
  });

  testWidgets('"Your plan" opens the plan editor', (tester) async {
    var opened = 0;
    await tester.pumpApp(
      SettingsView(
        settings: const AppSettings(),
        onLocaleChanged: (_) {},
        onThemeModeChanged: (_) {},
        onOpenPlan: () => opened++,
      ),
    );
    expect(find.text('Workout'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings_plan')));
    expect(opened, 1);
  });

  screensUiTests({
    'settings': () => SettingsView(
      settings: const AppSettings(),
      onLocaleChanged: (_) {},
      onThemeModeChanged: (_) {},
      onOpenPlan: () {},
      onOpenLicenses: () {},
    ),
    'settings_ask_effort': () => SettingsView(
      settings: const AppSettings(),
      onLocaleChanged: (_) {},
      onThemeModeChanged: (_) {},
      onOpenPlan: () {},
      onOpenLicenses: () {},
      askEffort: true,
      onAskEffortChanged: (_) {},
    ),
    'settings_body_privacy': () => SettingsView(
      settings: const AppSettings(),
      onLocaleChanged: (_) {},
      onThemeModeChanged: (_) {},
      onOpenBodyPrivacy: () {},
      onOpenPrivacy: () {},
      onOpenTerms: () {},
    ),
  });
}
