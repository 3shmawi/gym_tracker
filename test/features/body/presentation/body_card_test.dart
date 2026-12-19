import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/presentation/body_controller.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_card.dart';

import '../../../helpers/pump_app.dart';

void main() {
  final now = DateTime.utc(2026, 6, 30, 12);

  BodyEntry weigh(int daysAgo, double kg) {
    final t = now.subtract(Duration(days: daysAgo));
    return BodyEntry(
      id: 'w$daysAgo',
      measuredAt: t,
      values: {BodyMetric.weight: kg},
      createdAt: t,
      updatedAt: t,
    );
  }

  BodyData data(List<BodyEntry> entries) =>
      BodyData(entries: entries, units: BodyUnits.metric, now: now);

  group(BodyCardData, () {
    test('no weight yet: nothing', () {
      expect(BodyCardData.from(data(const [])), isNull);
    });

    test('one weight: the latest, no change', () {
      final d = BodyCardData.from(data([weigh(1, 82)]))!;
      expect(d.latest, 82);
      expect(d.change, isNull);
    });

    test('two weights in 30 days: the change', () {
      final d = BodyCardData.from(data([weigh(1, 81), weigh(20, 83)]))!;
      expect(d.latest, 81);
      expect(d.change, closeTo(-2, 1e-9));
      expect(d.points, hasLength(2));
    });

    test('an old weight does not make a 30-day change', () {
      final d = BodyCardData.from(data([weigh(1, 81), weigh(90, 90)]))!;
      expect(d.change, isNull);
    });
  });

  group(BodyCard, () {
    testWidgets('empty: the invitation; tap reports', (tester) async {
      var taps = 0;
      await tester.pumpApp(
        BodyCard(data: null, units: BodyUnits.metric, onTap: () => taps++),
      );
      expect(find.text(l10nEn.bodyCardEmpty), findsOneWidget);
      await tester.tap(find.byKey(const Key('body_card')));
      expect(taps, 1);
    });

    testWidgets('with data: the latest weight in the member units', (
      tester,
    ) async {
      final d = BodyCardData.from(data([weigh(1, 81), weigh(20, 83)]));
      await tester.pumpApp(
        BodyCard(data: d, units: BodyUnits.imperial, onTap: () {}),
      );
      expect(find.textContaining('178.6'), findsOneWidget);
      expect(find.text(l10nEn.bodyCardEmpty), findsNothing);
    });
  });
}
