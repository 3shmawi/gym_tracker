import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// The bar as the phone draws it: glass (screen tests use the lite bar), on
/// a 320-wide phone with a home indicator.
Future<void> _pumpGlass(
  WidgetTester tester,
  Widget screen, {
  TextDirection direction = TextDirection.ltr,
  TargetPlatform platform = TargetPlatform.android,
}) async {
  tester.view
    ..physicalSize = const Size(960, 1704)
    ..devicePixelRatio = 3
    ..padding = const FakeViewPadding(top: 141, bottom: 102);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppScreenScale(
      builder: (context) => MaterialApp(
        theme: AppTheme.dark.copyWith(platform: platform),
        locale: Locale(direction == TextDirection.rtl ? 'ar' : 'en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen,
      ),
    ),
  );
  await tester.pump();
}

Widget _button(String key, IconData icon) =>
    AppIconButton(key: Key(key), icon: icon, tooltip: key, onPressed: () {});

const _dockKey = Key('dock');

/// A body that ends in a dock padding itself, like the workout screen.
Widget _withDock() => Column(
  children: [
    const Expanded(child: SizedBox.expand()),
    ColoredBox(
      key: _dockKey,
      color: const Color(0xFF101010),
      child: SafeArea(top: false, child: SizedBox(height: AppDimens.xl)),
    ),
  ],
);

void main() {
  for (final direction in TextDirection.values) {
    testWidgets('glass bar: start button, title and actions never overlap '
        '(${direction.name})', (tester) async {
      await _pumpGlass(
        tester,
        AppScaffold(
          title: 'A long day name that has to be cut off at the end',
          leading: _button('start', Icons.close),
          actions: [
            _button('a1', Icons.flag_outlined),
            _button('a2', Icons.more_horiz),
          ],
          body: const SizedBox.expand(),
        ),
        direction: direction,
      );
      expect(tester.takeException(), isNull);

      final width = tester.view.physicalSize.width / 3;
      final rects = {
        for (final k in ['start', 'a1', 'a2'])
          k: tester.getRect(
            find.descendant(
              of: find.byKey(Key(k)),
              matching: find.byType(GlassButton),
            ),
          ),
        'title': tester.getRect(find.byType(Text).first),
      };
      for (final MapEntry(key: name, value: r) in rects.entries) {
        expect(r.left, greaterThanOrEqualTo(0), reason: name);
        expect(r.right, lessThanOrEqualTo(width), reason: name);
        if (name != 'title') {
          expect(r.width, AppDimens.minTouchTarget, reason: name);
          expect(r.height, AppDimens.minTouchTarget, reason: name);
        }
      }
      final names = rects.keys.toList();
      for (var i = 0; i < names.length; i++) {
        for (var j = i + 1; j < names.length; j++) {
          final overlap = rects[names[i]]!.intersect(rects[names[j]]!);
          expect(
            overlap.width <= 0 || overlap.height <= 0,
            isTrue,
            reason: '${names[i]} overlaps ${names[j]}',
          );
        }
      }

      // The start button hugs the start edge, the actions the end edge, and
      // the title is really shown between them.
      final pad = AppDimens.md;
      final startRect = rects['start']!;
      final endRect = rects['a2']!;
      final ltrBar = direction == TextDirection.ltr;
      expect(
        ltrBar ? startRect.left : width - startRect.right,
        closeTo(pad, 1),
        reason: 'start button at the start edge',
      );
      expect(
        ltrBar ? width - endRect.right : endRect.left,
        closeTo(pad, 1),
        reason: 'actions at the end edge',
      );
      expect(rects['title']!.width, greaterThan(100), reason: 'title shown');

      // The start button is at the start edge, the actions at the end.
      final ltr = direction == TextDirection.ltr;
      final start = rects['start']!;
      final end = rects['a2']!;
      expect(ltr ? start.left < end.left : start.left > end.left, isTrue);
      final title = rects['title']!;
      expect(
        ltr ? title.left > start.right : title.right < start.left,
        isTrue,
        reason: 'the title follows the start button',
      );
    });
  }

  testWidgets('glass bar: a tappable title (InkWell) has its Material', (
    tester,
  ) async {
    // The home bar's level title is an InkWell: GlassAppBar gives it no
    // Material, and 13 iOS integration tests failed on "No Material widget
    // found" (2026-12-06). Widget tests use the lite bar, which has one.
    var taps = 0;
    await _pumpGlass(
      tester,
      AppScaffold(
        titleWidget: InkWell(
          key: const Key('title'),
          onTap: () => taps++,
          child: const Text('Today'),
        ),
        body: const SizedBox.expand(),
      ),
      platform: TargetPlatform.iOS,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('title')));
    expect(taps, 1);
  });

  testWidgets('glass bar: tappable start and end widgets (InkWell) have '
      'their Material', (tester) async {
    // The welcome screen's language pill is an InkWell at the start edge:
    // GlassAppBar gave it no Material, and every iOS integration test that
    // reached the welcome screen failed on "No Material widget found".
    var taps = 0;
    await _pumpGlass(
      tester,
      AppScaffold(
        leading: InkWell(
          key: const Key('start'),
          onTap: () => taps++,
          child: const SizedBox.square(dimension: 48),
        ),
        actions: [
          InkWell(
            key: const Key('end'),
            onTap: () => taps++,
            child: const SizedBox.square(dimension: 48),
          ),
        ],
        body: const SizedBox.expand(),
      ),
      platform: TargetPlatform.iOS,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('start')));
    await tester.tap(find.byKey(const Key('end')));
    expect(taps, 2);
  });

  testWidgets('glass bar: a page that can pop gets a back button', (
    tester,
  ) async {
    await _pumpGlass(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  const AppScaffold(title: 'Settings', body: SizedBox.expand()),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('Back'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a leading button replaces back', (tester) async {
    await _pumpGlass(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => AppScaffold(
                leading: _button('close', Icons.close),
                body: const SizedBox.expand(),
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('close')), findsOneWidget);
    expect(find.byTooltip('Back'), findsNothing);
  });

  for (final lite in [false, true]) {
    final mode = lite ? 'lite' : 'glass';
    testWidgets('$mode: a self-padding dock reaches the bottom edge', (
      tester,
    ) async {
      final screen = AppScaffold(
        title: 'Workout',
        padBottom: false,
        body: _withDock(),
      );
      await _pumpGlass(tester, lite ? AppUi.testWrap(screen) : screen);
      final height = tester.view.physicalSize.height / 3;
      final dock = tester.getRect(find.byKey(_dockKey));
      expect(dock.bottom, height);
      // …and its content stays above the home indicator (34 pt).
      expect(dock.height, closeTo(AppDimens.xl + 34, .001));
    });

    testWidgets('$mode: by default the body stays above the home indicator', (
      tester,
    ) async {
      final screen = AppScaffold(title: 'Workout', body: _withDock());
      await _pumpGlass(tester, lite ? AppUi.testWrap(screen) : screen);
      final height = tester.view.physicalSize.height / 3;
      expect(tester.getRect(find.byKey(_dockKey)).bottom, height - 34);
    });
  }

  // Changing the language on a pushed page (settings) rebuilds the page
  // below it too; it must not take a back button it doesn't have.
  for (final lite in [false, true]) {
    final mode = lite ? 'lite' : 'glass';
    testWidgets('$mode: the first page keeps its title and no back button '
        'after the language changes on a pushed page', (tester) async {
      final locale = ValueNotifier(const Locale('en'));
      addTearDown(locale.dispose);
      final navigator = GlobalKey<NavigatorState>();
      tester.view
        ..physicalSize = const Size(1125, 2436)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      Widget wrap(Widget child) => lite ? AppUi.testWrap(child) : child;
      await tester.pumpWidget(
        wrap(
          AppScreenScale(
            builder: (context) => ValueListenableBuilder(
              valueListenable: locale,
              builder: (context, value, _) => MaterialApp(
                navigatorKey: navigator,
                locale: value,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Builder(
                  builder: (context) => AppScaffold(
                    title: context.l10n.todayTitle,
                    body: const SizedBox(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              const AppScaffold(title: 'Settings', body: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      locale.value = const Locale('ar');
      await tester.pumpAndSettle();
      navigator.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.text('التمرين الجاي'), findsOneWidget);
      expect(find.byType(AppIconButton), findsNothing, reason: 'no back');
    });
  }

  test('every adaptive icon font ships with the app', () async {
    // CupertinoIcons draws from the cupertino_icons package's font. Without
    // the package every iOS settings / back / check icon was a "?" box.
    final manifest = await rootBundle.loadString('FontManifest.json');
    for (final icon in const [
      CupertinoIcons.settings,
      CupertinoIcons.back,
      CupertinoIcons.check_mark,
    ]) {
      final family = icon.fontPackage == null
          ? icon.fontFamily!
          : 'packages/${icon.fontPackage}/${icon.fontFamily}';
      expect(manifest, contains('"$family"'), reason: family);
    }
  });

  testWidgets('iOS uses the Cupertino icons', (tester) async {
    late IconData settings;
    await _pumpGlass(
      tester,
      Builder(
        builder: (context) {
          settings = AdaptiveIcons.settings(context);
          return const SizedBox.shrink();
        },
      ),
      platform: TargetPlatform.iOS,
    );
    expect(settings.fontPackage, 'cupertino_icons');
  });

  // Regression (2026-12-20): on iOS the forward chevron pointed right in
  // Arabic, away from the reading direction, on the Body card and the coach
  // rows. Both platforms' forward chevron must mirror in RTL, and the iOS one
  // is still the Cupertino glyph.
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('the forward chevron mirrors in Arabic on ${platform.name}', (
      tester,
    ) async {
      late IconData forward;
      await _pumpGlass(
        tester,
        Builder(
          builder: (context) {
            forward = AdaptiveIcons.forward(context);
            return const SizedBox.shrink();
          },
        ),
        platform: platform,
      );
      expect(forward.matchTextDirection, isTrue);
      if (platform == TargetPlatform.iOS) {
        expect(forward.codePoint, CupertinoIcons.chevron_forward.codePoint);
        expect(forward.fontPackage, 'cupertino_icons');
      }
    });
  }

  // Regression: premium glass on every card in a list used too much memory
  // and iOS killed the app while scrolling (Sentry GYM_TRACKER-12).
  testWidgets('cards in a scrolling list use the lightweight glass on iOS', (
    tester,
  ) async {
    await _pumpGlass(
      tester,
      AppScaffold(
        body: ListView(
          children: [
            for (var i = 0; i < 20; i++) AppCard(child: Text('card $i')),
          ],
        ),
      ),
      platform: TargetPlatform.iOS,
    );
    final cards = tester.widgetList<GlassContainer>(
      find.descendant(
        of: find.byType(AppCard),
        matching: find.byType(GlassContainer),
      ),
    );
    expect(cards, isNotEmpty);
    for (final card in cards) {
      expect(card.quality, GlassQuality.standard);
    }
  });

  // Regression: one glass card holding a whole history list grew taller than
  // the screen and iOS killed the app while scrolling it (GYM_TRACKER-12).
  testWidgets('a tall card is drawn flat, without glass, on iOS', (
    tester,
  ) async {
    await _pumpGlass(
      tester,
      AppScaffold(
        body: ListView(
          children: [
            AppCard(
              key: const Key('tall'),
              tall: true,
              child: Column(
                children: [for (var i = 0; i < 60; i++) Text('session $i')],
              ),
            ),
          ],
        ),
      ),
      platform: TargetPlatform.iOS,
    );
    expect(tester.takeException(), isNull);
    final card = find.byKey(const Key('tall'));
    expect(
      find.descendant(of: card, matching: find.byType(AdaptiveGlass)),
      findsNothing,
    );
    final fill = tester.widget<DecoratedBox>(
      find.descendant(of: card, matching: find.byType(DecoratedBox)).first,
    );
    expect(fill.decoration, isA<ShapeDecoration>());
  });

  // Heavy scrolling: a blurred glass card re-blurred the screen behind it on
  // every scroll frame (docs/performance.md). Every card is glass, no blur.
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('a card is glass with no blur on ${platform.name}', (
      tester,
    ) async {
      await _pumpGlass(
        tester,
        AppScaffold(
          body: ListView(
            children: [
              AppCard(
                key: const Key('list'),
                child: Column(
                  children: [for (var i = 0; i < 30; i++) Text('row $i')],
                ),
              ),
            ],
          ),
        ),
        platform: platform,
      );
      expect(tester.takeException(), isNull);
      final glass = tester.widget<GlassContainer>(
        find.descendant(
          of: find.byKey(const Key('list')),
          matching: find.byType(GlassContainer),
        ),
      );
      expect(glass.quality, GlassQuality.standard);
      expect(glass.settings?.blur, 0);
      expect(glass.settings, AppUi.cardSettings);
      expect(glass.settings?.thickness, AppUi.glassThickness);
    });
  }
}
