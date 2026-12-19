import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/presentation/widgets/add_body_entry_sheet.dart';

import '../../../helpers/pump_app.dart';

final DateTime _now = DateTime(2026, 12, 19, 12);

typedef _Saved = ({Map<BodyMetric, double> values, DateTime at, String? note});

void main() {
  final saved = <_Saved>[];
  var deleted = 0;

  setUp(() {
    saved.clear();
    deleted = 0;
  });

  Widget sheet({
    BodyUnits units = BodyUnits.metric,
    BodyEntry? initial,
    AppFailure? failure,
  }) => AppScaffold(
    body: AddBodyEntrySheet(
      units: units,
      now: _now,
      initial: initial,
      onSave: (values, at, note) async {
        saved.add((values: values, at: at, note: note));
        return failure;
      },
      onDelete: initial == null
          ? null
          : () async {
              deleted++;
              return null;
            },
    ),
  );

  Finder field(BodyMetric m) => find.byKey(Key('body_field_${m.name}'));
  Future<void> type(WidgetTester tester, Finder f, String text) async {
    await tester.enterText(
      find.descendant(of: f, matching: find.byType(TextField)),
      text,
    );
    await tester.pump();
  }

  bool canSave(WidgetTester tester) {
    final button = tester.widget<AppPrimaryButton>(
      find.byKey(const Key('body_save')),
    );
    return button.onPressed != null;
  }

  group(AddBodyEntrySheet, () {
    testWidgets('Save waits for a valid weight, then saves it', (tester) async {
      await tester.pumpApp(sheet());
      expect(canSave(tester), isFalse);
      await type(tester, field(BodyMetric.weight), '82.4');
      expect(canSave(tester), isTrue);
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values, {BodyMetric.weight: 82.4});
      expect(saved.single.at, _now);
      expect(saved.single.note, isNull);
    });

    for (final (name, text) in [
      ('letters', 'abc'),
      ('an exponent', '1e9'),
      ('a negative number', '-5'),
      ('two decimal marks', '81.5.5'),
      ('too many digits', '0.12345678'),
      ('markup', '<script>alert(1)</script>'),
      ('an injection-like string', "81'; drop table body_entries;--"),
      ('infinity', 'Infinity'),
      ('not a number', 'NaN'),
      ('above the range', '500'),
      ('below the range', '3'),
    ]) {
      testWidgets('refuses $name in the weight', (tester) async {
        await tester.pumpApp(sheet());
        await type(tester, field(BodyMetric.weight), text);
        expect(canSave(tester), isFalse);
        expect(find.byKey(const Key('body_save_error')), findsNothing);
        expect(saved, isEmpty);
      });
    }

    testWidgets('says why: not a number, too many digits, out of range', (
      tester,
    ) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), 'abc');
      expect(find.text(l10nEn.bodyErrNumber), findsOneWidget);
      await type(tester, field(BodyMetric.weight), '0.12345678');
      expect(find.text(l10nEn.bodyErrTooLong), findsOneWidget);
      await type(tester, field(BodyMetric.weight), '500');
      expect(find.text('Between 20.0 and 400.0'), findsOneWidget);
    });

    testWidgets('accepts Arabic-Indic digits and the Arabic decimal mark', (
      tester,
    ) async {
      await tester.pumpApp(sheet(), locale: const Locale('ar'));
      await type(tester, field(BodyMetric.weight), '٨١٫٥');
      expect(canSave(tester), isTrue);
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values, {BodyMetric.weight: 81.5});
    });

    testWidgets('accepts a comma as the decimal mark', (tester) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '81,5');
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values, {BodyMetric.weight: 81.5});
    });

    testWidgets('pounds are typed and kept as kilograms', (tester) async {
      await tester.pumpApp(sheet(units: BodyUnits.imperial));
      await type(tester, field(BodyMetric.weight), '180');
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values[BodyMetric.weight], 81.647);
    });

    testWidgets('more measurements and InBody numbers open and save', (
      tester,
    ) async {
      await tester.pumpApp(sheet());
      expect(field(BodyMetric.waist), findsNothing);
      await tester.tap(find.byKey(const Key('body_more_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('body_inbody_toggle')));
      await tester.pumpAndSettle();
      for (final m in [...BodyMetricGroupsForTest.all]) {
        expect(field(m), findsOneWidget, reason: m.name);
      }
      await type(tester, field(BodyMetric.waist), '88');
      await type(tester, field(BodyMetric.bodyWater), '45');
      // No weight is needed: any valid number saves.
      expect(canSave(tester), isTrue);
      await tester.ensureVisible(find.byKey(const Key('body_save')));
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values, {
        BodyMetric.waist: 88,
        BodyMetric.bodyWater: 45,
      });
    });

    testWidgets('a whole-number metric refuses decimals', (tester) async {
      await tester.pumpApp(sheet());
      await tester.tap(find.byKey(const Key('body_inbody_toggle')));
      await tester.pumpAndSettle();
      await type(tester, field(BodyMetric.visceralFat), '8.5');
      expect(find.text(l10nEn.bodyErrWhole), findsOneWidget);
      await type(tester, field(BodyMetric.weight), '80');
      expect(canSave(tester), isFalse);
      await type(tester, field(BodyMetric.visceralFat), '8');
      expect(canSave(tester), isTrue);
    });

    testWidgets('one bad field blocks Save even when another is fine', (
      tester,
    ) async {
      await tester.pumpApp(sheet());
      await tester.tap(find.byKey(const Key('body_more_toggle')));
      await tester.pumpAndSettle();
      await type(tester, field(BodyMetric.weight), '80');
      await type(tester, field(BodyMetric.waist), '5');
      expect(canSave(tester), isFalse);
      await type(tester, field(BodyMetric.waist), '88');
      expect(canSave(tester), isTrue);
    });

    testWidgets('a note of ten thousand characters is refused', (tester) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '80');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('body_note_field')),
          matching: find.byType(TextField),
        ),
        'x' * 10000,
      );
      await tester.pump();
      expect(find.text(l10nEn.bodyErrNoteLong), findsOneWidget);
      expect(find.text('10000/200'), findsOneWidget);
      expect(canSave(tester), isFalse);
      expect(saved, isEmpty);
    });

    testWidgets('a note with control characters is refused', (tester) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '80');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('body_note_field')),
          matching: find.byType(TextField),
        ),
        'a\u0000b',
      );
      await tester.pump();
      expect(find.text(l10nEn.bodyErrNoteInvalid), findsOneWidget);
      expect(canSave(tester), isFalse);
    });

    testWidgets('a note is trimmed and sent with the entry', (tester) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '80');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('body_note_field')),
          matching: find.byType(TextField),
        ),
        '  after training  ',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.note, 'after training');
    });

    testWidgets('an earlier day can be picked, a later one cannot', (
      tester,
    ) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '80');
      expect(find.text('Dec 19, 2026'), findsOneWidget);

      // Tomorrow is not selectable: the date stays.
      await tester.tap(find.byKey(const Key('body_date_row')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('20'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Dec 19, 2026'), findsOneWidget);

      // An earlier day is.
      await tester.tap(find.byKey(const Key('body_date_row')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Dec 15, 2026'), findsOneWidget);
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.at, DateTime(2026, 12, 15, 12));
    });

    testWidgets('a failed save shows why and keeps what was typed', (
      tester,
    ) async {
      await tester.pumpApp(sheet(failure: const BodyLimitFailure()));
      await type(tester, field(BodyMetric.weight), '80');
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('body_save_error')), findsOneWidget);
      expect(find.text(l10nEn.bodyLimitReached), findsOneWidget);
      expect(find.byType(AddBodyEntrySheet), findsOneWidget);
      expect(canSave(tester), isTrue);
    });

    testWidgets('edit: shows the entry, keeps a field left alone exact', (
      tester,
    ) async {
      final entry = BodyEntry(
        id: 'a',
        measuredAt: DateTime.utc(2026, 12, 10, 8),
        values: const {BodyMetric.weight: 81.647, BodyMetric.waist: 88},
        note: 'Morning',
        createdAt: DateTime.utc(2026, 12, 10),
        updatedAt: DateTime.utc(2026, 12, 10),
      );
      await tester.pumpApp(sheet(initial: entry));
      expect(find.text(l10nEn.bodyEditMeasurement), findsOneWidget);
      // The groups with values are open.
      expect(field(BodyMetric.waist), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('body_note_field')),
          matching: find.byType(TextField),
        ),
        'Evening',
      );
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('body_save')));
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values, {
        BodyMetric.weight: 81.647,
        BodyMetric.waist: 88,
      });
      expect(saved.single.note, 'Evening');
    });

    testWidgets('edit: Delete asks first, then deletes', (tester) async {
      final entry = BodyEntry(
        id: 'a',
        measuredAt: DateTime.utc(2026, 12, 10, 8),
        values: const {BodyMetric.weight: 81},
        createdAt: DateTime.utc(2026, 12, 10),
        updatedAt: DateTime.utc(2026, 12, 10),
      );
      await tester.pumpApp(sheet(initial: entry));
      await tester.ensureVisible(find.byKey(const Key('body_delete')));
      await tester.tap(find.byKey(const Key('body_delete')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.bodyDeleteTitle), findsOneWidget);
      expect(deleted, 0);
      await tester.tap(find.byKey(const Key('plan_delete_confirm')));
      await tester.pumpAndSettle();
      expect(deleted, 1);
    });

    testWidgets('a new entry has no Delete', (tester) async {
      await tester.pumpApp(sheet());
      expect(find.byKey(const Key('body_delete')), findsNothing);
    });
  });
}

/// Every metric of the "more" and "InBody" groups, for the open-both test.
abstract final class BodyMetricGroupsForTest {
  static const List<BodyMetric> all = [
    BodyMetric.bodyFat,
    BodyMetric.muscle,
    BodyMetric.waist,
    BodyMetric.chest,
    BodyMetric.hips,
    BodyMetric.arm,
    BodyMetric.thigh,
    BodyMetric.neck,
    BodyMetric.bodyWater,
    BodyMetric.visceralFat,
    BodyMetric.bmr,
    BodyMetric.inbodyScore,
  ];
}
