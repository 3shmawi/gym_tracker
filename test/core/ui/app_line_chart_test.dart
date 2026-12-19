import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';

import '../../helpers/pump_app.dart';

List<AppChartPoint> series(List<double> values, {int stepDays = 7}) => [
  for (final (i, v) in values.indexed)
    AppChartPoint(DateTime.utc(2026, 11).add(Duration(days: i * stepDays)), v),
];

void main() {
  group('chartLayout', () {
    const box = Size(300, 100);

    test('no points: nothing', () {
      final g = chartLayout(points: const [], size: box, rtl: false);
      expect(g.offsets, isEmpty);
    });

    test('one point sits in the centre, in both directions', () {
      for (final rtl in [false, true]) {
        final g = chartLayout(points: series([80]), size: box, rtl: rtl);
        expect(g.offsets.single.dx, 150);
        expect(g.offsets.single.dy, inInclusiveRange(0, 100));
      }
    });

    test('time runs to the right, newest last', () {
      final g = chartLayout(
        points: series([80, 79, 78]),
        size: box,
        rtl: false,
        inset: 10,
      );
      expect(g.offsets.first.dx, 10);
      expect(g.offsets.last.dx, 290);
      expect(g.offsets[1].dx, 150);
      // A lower value is lower on the screen.
      expect(g.offsets.last.dy, greaterThan(g.offsets.first.dy));
    });

    test('right to left mirrors the time axis: oldest at the right', () {
      final points = series([80, 79, 78]);
      final ltr = chartLayout(points: points, size: box, rtl: false, inset: 10);
      final rtl = chartLayout(points: points, size: box, rtl: true, inset: 10);
      for (var i = 0; i < points.length; i++) {
        expect(rtl.offsets[i].dx, box.width - ltr.offsets[i].dx);
        expect(rtl.offsets[i].dy, ltr.offsets[i].dy);
      }
      expect(rtl.offsets.first.dx, 290);
      expect(rtl.offsets.last.dx, 10);
    });

    test('x follows the time between points, not the index', () {
      final g = chartLayout(
        points: [
          AppChartPoint(DateTime.utc(2026), 1),
          AppChartPoint(DateTime.utc(2026, 1, 2), 2),
          AppChartPoint(DateTime.utc(2026, 1, 11), 3),
        ],
        size: const Size(100, 10),
        rtl: false,
      );
      expect(g.offsets[1].dx, closeTo(10, 0.001));
    });

    test('a flat series has a padded range and finite positions', () {
      final g = chartLayout(
        points: series([80, 80, 80]),
        size: box,
        rtl: false,
      );
      expect(g.yMax, greaterThan(g.yMin));
      for (final o in g.offsets) {
        expect(o.dx.isFinite && o.dy.isFinite, isTrue);
        expect(o.dy, 50);
      }
    });

    test('points at the same moment share the centre', () {
      final t = DateTime.utc(2026);
      final g = chartLayout(
        points: [AppChartPoint(t, 1), AppChartPoint(t, 2)],
        size: box,
        rtl: false,
      );
      expect(g.offsets.map((o) => o.dx), [150, 150]);
    });
  });

  group('nearestChartIndex', () {
    test('picks the closest x', () {
      const offsets = [Offset.zero, Offset(100, 0), Offset(300, 0)];
      expect(nearestChartIndex(offsets, 10), 0);
      expect(nearestChartIndex(offsets, 160), 1);
      expect(nearestChartIndex(offsets, 290), 2);
      expect(nearestChartIndex(const [], 5), -1);
    });
  });

  group(AppLineChart, () {
    Widget chart(List<AppChartPoint> points, {bool compact = false}) => Padding(
      padding: const EdgeInsets.all(16),
      child: AppLineChart(
        points: points,
        semanticsLabel: 'Weight, 3 months',
        formatValue: (v) => '${v.toStringAsFixed(1)} kg',
        compact: compact,
      ),
    );

    for (final (name, values) in [
      ('no points', <double>[]),
      ('one point', [80.0]),
      ('two points', [80.0, 79.0]),
      ('a flat series', [80.0, 80.0, 80.0]),
      ('many points', [for (var i = 0; i < 200; i++) 80 + (i % 7) * 0.3]),
    ]) {
      testWidgets('paints $name without errors', (tester) async {
        await tester.pumpApp(
          Scaffold(body: chart(series(values, stepDays: 1))),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpApp(
          Scaffold(body: chart(series(values, stepDays: 1), compact: true)),
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('paints $name in Arabic without errors', (tester) async {
        await tester.pumpApp(
          Scaffold(body: chart(series(values))),
          locale: const Locale('ar'),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('no points draw nothing', (tester) async {
      await tester.pumpApp(Scaffold(body: chart(const [])));
      expect(find.byKey(const Key('chart_touch')), findsNothing);
    });

    testWidgets('a tap selects the nearest point and shows its value', (
      tester,
    ) async {
      await tester.pumpApp(
        Scaffold(body: chart(series([84.2, 82.0, 81.0], stepDays: 30))),
      );
      final box = tester.getRect(find.byKey(const Key('chart_touch')));
      // Near the right end: the last point.
      await tester.tapAt(box.centerRight - const Offset(12, 0));
      await tester.pump();
      expect(find.byKey(const Key('chart_selected')), findsOneWidget);
      expect(find.textContaining('81.0 kg'), findsOneWidget);
      // Near the left end: the first.
      await tester.tapAt(box.centerLeft + const Offset(12, 0));
      await tester.pump();
      expect(find.textContaining('84.2 kg'), findsOneWidget);
      expect(find.textContaining('81.0 kg'), findsNothing);
    });

    testWidgets('right to left: the right end is the oldest point', (
      tester,
    ) async {
      await tester.pumpApp(
        Scaffold(body: chart(series([84.2, 82.0, 81.0], stepDays: 30))),
        locale: const Locale('ar'),
      );
      final box = tester.getRect(find.byKey(const Key('chart_touch')));
      await tester.tapAt(box.centerRight - const Offset(12, 0));
      await tester.pump();
      expect(find.textContaining('84.2 kg'), findsOneWidget);
    });

    testWidgets('the compact chart has no touch and no labels', (tester) async {
      await tester.pumpApp(
        Scaffold(body: chart(series([84.2, 82.0]), compact: true)),
      );
      expect(find.byKey(const Key('chart_touch')), findsNothing);
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('the whole chart is one labelled element', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpApp(Scaffold(body: chart(series([84.2, 82.0]))));
      expect(find.bySemanticsLabel('Weight, 3 months'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('three dates show under the chart', (tester) async {
      await tester.pumpApp(Scaffold(body: chart(series([84.2, 82.0, 81.0]))));
      expect(find.text('Nov 1'), findsOneWidget);
      expect(find.text('Nov 8'), findsOneWidget);
      expect(find.text('Nov 15'), findsOneWidget);
    });
  });
}
