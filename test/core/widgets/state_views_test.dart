import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/offline_banner.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/ui_check.dart';

/// Loading screens loop forever; screenshots and layout checks need a
/// still frame, so they run with Reduce Motion (the static logo).
Widget _still(Widget child) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child,
  ),
);

void main() {
  group(LoadingView, () {
    testWidgets('loops the logo animation with one label, no text', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpApp(const Scaffold(body: LoadingView()));
      final logo = tester.widget<AzmLogoAnimation>(
        find.byType(AzmLogoAnimation),
      );
      expect(logo.loop, isTrue);
      expect(find.bySemanticsLabel(l10nEn.loading), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        find.descendant(
          of: find.byType(LoadingView),
          matching: find.byType(RichText),
        ),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 3));
      expect(tester.hasRunningAnimations, isTrue);
      semantics.dispose();
    });

    testWidgets('sizes: inline < card < screen', (tester) async {
      double sideOf(LoadingSize size) {
        return tester.getSize(find.byType(AzmLogoAnimation)).width;
      }

      final sides = <double>[];
      for (final size in LoadingSize.values) {
        await tester.pumpApp(Scaffold(body: LoadingView(size: size)));
        sides.add(sideOf(size));
      }
      expect(sides, [48, 96, 166]);
    });

    testWidgets('Reduce Motion: the static logo, no motion', (tester) async {
      await tester.pumpApp(_still(const Scaffold(body: LoadingView())));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
      await tester.expectAccessible();
    });
  });

  group(ErrorView, () {
    testWidgets('shows a friendly message and retries', (tester) async {
      var retried = false;
      await tester.pumpApp(
        Scaffold(
          body: ErrorView(
            failure: const NetworkFailure(),
            onRetry: () => retried = true,
          ),
        ),
      );

      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
      await tester.tap(find.text(l10nEn.retry));
      expect(retried, isTrue);
      await tester.expectAccessible();
    });

    testWidgets('never shows technical details', (tester) async {
      await tester.pumpApp(
        Scaffold(
          body: ErrorView(failure: UnknownFailure(StateError('db password'))),
        ),
      );
      expect(find.textContaining('db password'), findsNothing);
      expect(find.text(l10nEn.errorUnknown), findsOneWidget);
    });
  });

  testWidgets('EmptyView and ErrorView show the help under the action', (
    tester,
  ) async {
    await tester.pumpApp(
      const Scaffold(
        body: EmptyView(
          message: 'Nothing',
          action: Text('act'),
          help: Text('helper'),
        ),
      ),
    );
    expect(find.text('helper'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('helper')).dy,
      greaterThan(tester.getTopLeft(find.text('act')).dy),
    );
    await tester.pumpApp(
      Scaffold(
        body: ErrorView(
          failure: const NetworkFailure(),
          onRetry: () {},
          help: const Text('helper'),
        ),
      ),
    );
    expect(find.text('helper'), findsOneWidget);
    await tester.pumpApp(
      const Scaffold(body: ErrorView(failure: NetworkFailure())),
    );
    expect(find.text('helper'), findsNothing);
  });

  testWidgets('EmptyView shows its message', (tester) async {
    await tester.pumpApp(const Scaffold(body: EmptyView(message: 'Nothing')));
    expect(find.text('Nothing'), findsOneWidget);
  });

  group(OfflineBanner, () {
    testWidgets('appears when offline and hides when back online', (
      tester,
    ) async {
      final online = StreamController<bool>();
      addTearDown(online.close);
      await tester.pumpApp(
        OfflineBanner(
          onlineChanges: online.stream,
          child: const Scaffold(body: Text('content')),
        ),
      );

      expect(find.text(l10nEn.offlineBanner), findsNothing);

      online.add(false);
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.offlineBanner), findsOneWidget);

      online.add(true);
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.offlineBanner), findsNothing);
    });

    testWidgets('going offline and back keeps the screen and its state', (
      tester,
    ) async {
      final online = StreamController<bool>();
      addTearDown(online.close);
      await tester.pumpApp(
        OfflineBanner(
          onlineChanges: online.stream,
          child: const Scaffold(body: _Counter()),
        ),
      );
      await tester.tap(find.text('count 0'));
      await tester.pump();
      online.add(false);
      await tester.pumpAndSettle();
      expect(find.text('count 1'), findsOneWidget);
      online.add(true);
      await tester.pumpAndSettle();
      expect(find.text('count 1'), findsOneWidget);
    });

    testWidgets('the strip sits on the page background, not a white bar', (
      tester,
    ) async {
      await tester.pumpApp(
        OfflineBanner(
          onlineChanges: Stream.value(false),
          child: const Scaffold(body: Text('content')),
        ),
      );
      await tester.pumpAndSettle();
      final strip = tester.widget<Material>(
        find.byKey(const Key('offline_banner')),
      );
      expect(strip.type, MaterialType.transparency);
      // Lite in tests, as AppScaffold: the screen's plain surface colour.
      final surface = Theme.of(
        tester.element(find.byKey(const Key('offline_banner'))),
      ).colorScheme.surface;
      final background = find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == surface,
      );
      expect(
        tester
            .getRect(background.first)
            .contains(
              tester.getCenter(find.byKey(const Key('offline_banner'))),
            ),
        isTrue,
      );
    });

    testWidgets('sits at the top and moves the screen down, covering nothing', (
      tester,
    ) async {
      await tester.pumpApp(
        OfflineBanner(
          onlineChanges: Stream.value(false),
          child: const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Text('bottom button'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final banner = tester.getRect(find.byKey(const Key('offline_banner')));
      final screen = tester.getSize(find.byType(MaterialApp));
      expect(banner.top, 0);
      expect(banner.bottom, lessThan(screen.height / 4));
      // The bottom of the screen stays the screen's.
      expect(
        tester.getRect(find.text('bottom button')).bottom,
        lessThanOrEqualTo(screen.height),
      );
      expect(
        tester.getRect(find.text('bottom button')).top,
        greaterThan(banner.bottom),
      );
    });
  });

  screensUiTests({
    'offline_banner': () => OfflineBanner(
      onlineChanges: Stream.value(false),
      child: const AppScaffold(
        title: 'Your plan',
        body: EmptyView(message: 'Nothing'),
      ),
    ),
    'loading_view_screen': () => _still(const Scaffold(body: LoadingView())),
    'loading_view_card': () => _still(
      const Scaffold(
        body: Padding(
          padding: EdgeInsets.all(24),
          child: Card(
            child: SizedBox(
              height: 160,
              child: LoadingView(size: LoadingSize.card),
            ),
          ),
        ),
      ),
    ),
    'loading_view_inline': () => _still(
      const Scaffold(
        body: Center(
          child: SizedBox(
            height: 64,
            child: LoadingView(size: LoadingSize.inline),
          ),
        ),
      ),
    ),
    'error_view': () => Scaffold(
      body: ErrorView(failure: const NetworkFailure(), onRetry: () {}),
    ),
    'empty_view': () =>
        const Scaffold(body: EmptyView(message: 'Nothing here yet')),
  });
}

/// A screen with state of its own: a tap counter.
class _Counter extends StatefulWidget {
  const new();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  var _count = 0;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => _count++),
    child: Text('count $_count'),
  );
}
