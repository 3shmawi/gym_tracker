import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';

import '../../helpers/pump_app.dart';

const _hint = 'Tap a day to change it';

class _Host extends StatelessWidget {
  const new({this.autoDismiss = const Duration(seconds: 4), this.hint = _hint});

  final String hint;

  final Duration autoDismiss;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        const Positioned(
          left: 100,
          top: 200,
          width: 120,
          height: 48,
          child: ColoredBox(key: Key('target'), color: Colors.green),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: TextButton(
            key: const Key('show'),
            onPressed: () {
              final box = context.findRenderObject()! as RenderBox;
              final rect = (box.localToGlobal(Offset.zero) & box.size).deflate(
                0,
              );
              final target = Rect.fromLTWH(rect.left + 100, 200, 120, 48);
              unawaited(
                showAppSpotlight(
                  context,
                  rect: target,
                  hint: hint,
                  autoDismiss: autoDismiss,
                ),
              );
            },
            child: const Text('show'),
          ),
        ),
      ],
    ),
  );
}

Future<void> _show(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('show')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  group('showAppSpotlight', () {
    testWidgets('shows the hint over the screen', (tester) async {
      await tester.pumpApp(const _Host());
      expect(find.byKey(const Key('app_spotlight')), findsNothing);
      await _show(tester);
      expect(find.byKey(const Key('app_spotlight')), findsOneWidget);
      expect(find.text(_hint), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('appSpotlightUpProvider is true while it is up (the pill '
        'steps aside)', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.listen(appSpotlightUpProvider, (_, _) {});
      expect(container.read(appSpotlightUpProvider), isFalse);
      await tester.pumpApp(const _Host());
      await _show(tester);
      expect(container.read(appSpotlightUpProvider), isTrue);
      await tester.tapAt(const Offset(300, 600));
      await tester.pump();
      expect(container.read(appSpotlightUpProvider), isFalse);
    });

    testWidgets('a tap anywhere dismisses it', (tester) async {
      await tester.pumpApp(const _Host());
      await _show(tester);
      await tester.tapAt(const Offset(300, 600));
      await tester.pump();
      expect(find.byKey(const Key('app_spotlight')), findsNothing);
    });

    testWidgets('dismisses itself after the delay', (tester) async {
      await tester.pumpApp(const _Host());
      await _show(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(find.byKey(const Key('app_spotlight')), findsOneWidget);
      await tester.pump(const Duration(seconds: 1, milliseconds: 100));
      expect(find.byKey(const Key('app_spotlight')), findsNothing);
    });

    testWidgets('a shorter delay is respected', (tester) async {
      await tester.pumpApp(
        const _Host(autoDismiss: Duration(milliseconds: 500)),
      );
      await _show(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('app_spotlight')), findsNothing);
    });

    testWidgets('announces the hint to screen readers', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpApp(const _Host());
      await _show(tester);
      expect(find.bySemanticsLabel(_hint), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      handle.dispose();
    });

    testWidgets('no fade with reduce motion: visible at once', (tester) async {
      await tester.pumpApp(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: _Host(),
        ),
      );
      await tester.tap(find.byKey(const Key('show')));
      await tester.pump();
      final fade = tester.widget<FadeTransition>(
        find.descendant(
          of: find.byKey(const Key('app_spotlight')),
          matching: find.byType(FadeTransition),
        ),
      );
      expect(fade.opacity.value, 1);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('fades in over 200 ms otherwise', (tester) async {
      await tester.pumpApp(const _Host());
      await tester.tap(find.byKey(const Key('show')));
      await tester.pump();
      final fade = tester.widget<FadeTransition>(
        find.descendant(
          of: find.byKey(const Key('app_spotlight')),
          matching: find.byType(FadeTransition),
        ),
      );
      expect(fade.opacity.value, lessThan(1));
      await tester.pump(const Duration(milliseconds: 250));
      expect(fade.opacity.value, 1);
      await tester.pump(const Duration(seconds: 5));
    });

    for (final (lang, rtl) in [('en', false), ('ar', true)]) {
      testWidgets('the bubble lines up with the start edge ($lang)', (
        tester,
      ) async {
        await tester.pumpApp(const _Host(hint: 'Tap'), locale: Locale(lang));
        await _show(tester);
        final bubble = tester.getRect(
          find
              .ancestor(of: find.text('Tap'), matching: find.byType(Material))
              .first,
        );
        final target = tester.getRect(find.byKey(const Key('target')));
        if (rtl) {
          expect(bubble.right, closeTo(target.right + 8, 2));
        } else {
          expect(bubble.left, closeTo(target.left - 8, 2));
        }
        expect(bubble.top, greaterThan(target.bottom));
        await tester.pump(const Duration(seconds: 5));
      });
    }
  });

  group('layoutSpotlight', () {
    const screen = Size(400, 800);
    const bubble = Size(200, 60);

    SpotlightLayout layout(
      Rect target, {
      TextDirection direction = TextDirection.ltr,
    }) => layoutSpotlight(
      target: target,
      screen: screen,
      bubble: bubble,
      direction: direction,
      padding: 8,
      gap: 8,
      margin: 16,
    );

    test('the hole is the target plus padding', () {
      final l = layout(const Rect.fromLTWH(100, 300, 100, 40));
      expect(l.hole, const Rect.fromLTRB(92, 292, 208, 348));
    });

    test('the bubble goes below when it fits', () {
      final l = layout(const Rect.fromLTWH(100, 300, 100, 40));
      expect(l.below, isTrue);
      expect(l.bubble.top, 356);
      expect(l.bubble.left, 92);
    });

    test('the bubble goes above when below does not fit', () {
      final l = layout(const Rect.fromLTWH(100, 740, 100, 40));
      expect(l.below, isFalse);
      expect(l.bubble.bottom, lessThanOrEqualTo(l.hole.top));
      expect(l.bubble.top, greaterThanOrEqualTo(16));
    });

    test('RTL lines up with the right edge of the hole', () {
      final l = layout(
        const Rect.fromLTWH(100, 300, 200, 40),
        direction: TextDirection.rtl,
      );
      expect(l.bubble.right, l.hole.right);
    });

    test('the bubble stays inside the screen margins', () {
      final left = layout(const Rect.fromLTWH(0, 300, 50, 40));
      expect(left.bubble.left, greaterThanOrEqualTo(16));
      final right = layout(const Rect.fromLTWH(350, 300, 50, 40));
      expect(right.bubble.right, lessThanOrEqualTo(384));
      final rtl = layout(
        const Rect.fromLTWH(0, 300, 50, 40),
        direction: TextDirection.rtl,
      );
      expect(rtl.bubble.left, greaterThanOrEqualTo(16));
    });

    test('a target off screen is clipped to the screen', () {
      final l = layout(const Rect.fromLTWH(-50, -50, 100, 100));
      expect(l.hole.left, 0);
      expect(l.hole.top, 0);
    });
  });
}
