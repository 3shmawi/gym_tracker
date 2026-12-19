import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_series.dart';
import 'package:gym_tracker/features/body/presentation/body_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_share_gyms.dart';
import 'package:gym_tracker/features/body/presentation/body_view.dart';
import 'package:gym_tracker/features/body/presentation/widgets/add_body_entry_sheet.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_sheets.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

final DateTime _now = DateTime.utc(2026, 12, 19, 12);
final DateTime _noon = _now;

BodyEntry _entry(
  String id,
  int daysAgo,
  Map<BodyMetric, double> values, {
  BodySource source = BodySource.self,
  BodyEntryKind kind = BodyEntryKind.manual,
}) {
  final t = _now.subtract(Duration(days: daysAgo));
  return BodyEntry(
    id: id,
    measuredAt: t,
    values: values,
    source: source,
    kind: kind,
    createdAt: t,
    updatedAt: t,
    gymId: source == BodySource.gym ? 'gym-1' : null,
  );
}

final List<BodyEntry> _entries = [
  _entry('e5', 0, {BodyMetric.weight: 81.0, BodyMetric.bodyFat: 22.4}),
  _entry('e4', 10, {BodyMetric.weight: 82.0, BodyMetric.waist: 88}),
  _entry(
    'g1',
    20,
    {BodyMetric.weight: 82.5, BodyMetric.bodyWater: 44},
    source: BodySource.gym,
    kind: BodyEntryKind.inbody,
  ),
  _entry('e3', 40, {BodyMetric.weight: 83.1}),
  _entry('e2', 80, {BodyMetric.weight: 84.2, BodyMetric.bodyFat: 24}),
  _entry('e1', 100, {BodyMetric.weight: 86}),
];

BodyData _data({
  List<BodyEntry>? entries,
  BodyUnits units = BodyUnits.metric,
  BodyMetric? picked,
  BodyRange range = BodyRange.threeMonths,
  int pending = 0,
}) => BodyData(
  entries: entries ?? _entries,
  units: units,
  now: _now,
  picked: picked,
  range: range,
  pendingCount: pending,
);

BodyData _empty() =>
    BodyData(entries: const [], units: BodyUnits.metric, now: _noon);

const _gyms = [
  BodyShareGym(membershipId: 'm1', name: 'Iron Gym', initials: 'IG', on: false),
];

Widget view(
  AsyncValue<BodyData> state, {
  VoidCallback? onAdd,
  VoidCallback? onRetry,
  ValueChanged<BodyEntry>? onOpenEntry,
  ValueChanged<BodyMetric>? onPickMetric,
  ValueChanged<BodyRange>? onPickRange,
  List<BodyShareGym> gyms = const [],
  Future<bool> Function(String id, {required bool on})? onShare,
}) => BodyView(
  state: state,
  onAdd: onAdd ?? () {},
  onRetry: onRetry ?? () {},
  onOpenEntry: onOpenEntry ?? (_) {},
  onPickMetric: onPickMetric ?? (_) {},
  onPickRange: onPickRange ?? (_) {},
  gyms: gyms,
  onShare: onShare,
);

Widget sheetHost(Widget sheet) => AppScaffold(body: sheet);

/// Scrolls the entries list (not the chips) until [finder] shows.
Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

/// A [Text] whose string, without the invisible direction marks that keep
/// numbers left to right, is [expected].
Finder textIs(String expected) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      w.data != null &&
      w.data!.replaceAll(RegExp('[\u2066\u2069]'), '') == expected,
  description: 'text "$expected"',
);

void main() {
  group(BodyView, () {
    testWidgets('shows the latest value, the change, the chart and entries', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(_data())));
      expect(find.text(l10nEn.bodyTitle), findsOneWidget);
      expect(find.byKey(const Key('body_latest')), findsOneWidget);
      expect(find.textContaining('81.0'), findsWidgets);
      expect(textIs('−3.2 kg'), findsOneWidget);
      expect(textIs('3 months · from 84.2 kg'), findsOneWidget);
      expect(find.byKey(const Key('body_chart')), findsOneWidget);
      // Metrics with data only, weight first.
      expect(find.text('Weight'), findsWidgets);
      expect(find.text('Body fat'), findsOneWidget);
      expect(find.text('Waist'), findsOneWidget);
      expect(find.text('Neck'), findsNothing);
      // Entries: up to two values, then the date.
      expect(textIs('81.0 kg · 22.4% fat'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(textIs('82.0 kg · Waist 88.0 cm'), findsOneWidget);
    });

    testWidgets('the change is never a good-or-bad colour', (tester) async {
      await tester.pumpApp(view(AsyncData(_data())));
      final change = tester.widget<Text>(find.byKey(const Key('body_change')));
      final palette = Theme.of(tester.element(find.byType(BodyView)));
      expect(change.style!.color, isNot(palette.colorScheme.error));
    });

    testWidgets('a gym entry shows its badge', (tester) async {
      await tester.pumpApp(view(AsyncData(_data())));
      await scrollTo(tester, find.byKey(const Key('body_entry_g1')));
      expect(textIs('Gym · InBody'), findsOneWidget);
    });

    testWidgets('imperial shows pounds', (tester) async {
      await tester.pumpApp(view(AsyncData(_data(units: BodyUnits.imperial))));
      expect(find.textContaining('lb'), findsWidgets);
      expect(find.textContaining('178.6'), findsWidgets);
    });

    testWidgets('Arabic: title, caption and badges', (tester) async {
      await tester.pumpApp(
        view(AsyncData(_data())),
        locale: const Locale('ar'),
      );
      expect(find.text('الجسم'), findsOneWidget);
      expect(textIs('3 شهور · من 84.2 كجم'), findsOneWidget);
      expect(find.text('الوزن'), findsWidgets);
    });

    testWidgets('empty: asks for the first measurement', (tester) async {
      var added = 0;
      await tester.pumpApp(view(AsyncData(_empty()), onAdd: () => added++));
      expect(find.text(l10nEn.bodyEmptyTitle), findsOneWidget);
      expect(find.text(l10nEn.bodyEmptyDetail), findsOneWidget);
      await tester.tap(find.byKey(const Key('body_add_button')));
      expect(added, 1);
    });

    testWidgets('empty still offers the gym share card', (tester) async {
      await tester.pumpApp(view(AsyncData(_empty()), gyms: _gyms));
      expect(find.byKey(const Key('body_share_m1')), findsOneWidget);
    });

    testWidgets('loading shows the loading view', (tester) async {
      await tester.pumpApp(view(const AsyncLoading()));
      expect(find.byType(LoadingView), findsOneWidget);
    });

    testWidgets('error shows the message and retries', (tester) async {
      var retried = 0;
      await tester.pumpApp(
        view(
          const AsyncError(BodyUnavailableFailure(), StackTrace.empty),
          onRetry: () => retried++,
        ),
      );
      expect(find.text(l10nEn.bodyUnavailable), findsOneWidget);
      await tester.tap(find.text(l10nEn.retry));
      expect(retried, 1);
    });

    testWidgets('waiting entries show the pending banner', (tester) async {
      await tester.pumpApp(view(AsyncData(_data(pending: 3))));
      expect(
        find.text(
          '3 entries are saved on this phone. They will sync when you are '
          'online.',
        ),
        findsOneWidget,
      );
      await tester.pumpApp(view(AsyncData(_data())));
      expect(find.byKey(const Key('body_pending_banner')), findsNothing);
    });

    testWidgets('a range with no points says so', (tester) async {
      await tester.pumpApp(
        view(
          AsyncData(
            _data(
              entries: [
                _entry('old', 200, {BodyMetric.weight: 90}),
              ],
              range: BodyRange.month,
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('body_no_data')), findsOneWidget);
      expect(find.byKey(const Key('body_chart')), findsNothing);
    });

    testWidgets('chips, ranges, entries and the button call back', (
      tester,
    ) async {
      BodyMetric? metric;
      BodyRange? range;
      BodyEntry? opened;
      var added = 0;
      await tester.pumpApp(
        view(
          AsyncData(_data()),
          onPickMetric: (m) => metric = m,
          onPickRange: (r) => range = r,
          onOpenEntry: (e) => opened = e,
          onAdd: () => added++,
        ),
      );
      await tester.tap(find.byKey(const Key('body_metric_bodyFat')));
      expect(metric, BodyMetric.bodyFat);
      await tester.tap(find.byKey(const Key('body_range_year')));
      expect(range, BodyRange.year);
      await tester.tap(find.byKey(const Key('body_entry_e5')));
      expect(opened?.id, 'e5');
      await tester.tap(find.byKey(const Key('body_add_button')));
      expect(added, 1);
    });

    testWidgets('the share switch goes back when the account says no', (
      tester,
    ) async {
      final asked = <bool>[];
      await tester.pumpApp(
        view(
          AsyncData(_data()),
          gyms: _gyms,
          onShare: (id, {required on}) async {
            asked.add(on);
            return false;
          },
        ),
      );
      await scrollTo(tester, find.byKey(const Key('body_share_m1')));
      Switch sw() => tester.widget<Switch>(find.byType(Switch));
      expect(sw().value, isFalse);
      await tester.tap(find.byKey(const Key('body_share_switch')));
      await tester.pump();
      await tester.pump();
      expect(asked, [true]);
      expect(sw().value, isFalse);
    });

    testWidgets('the share switch stays on when the account takes it', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          AsyncData(_data()),
          gyms: [
            const BodyShareGym(
              membershipId: 'm1',
              name: 'Iron Gym',
              initials: 'IG',
              on: false,
            ),
          ],
          onShare: (id, {required on}) async => true,
        ),
      );
      await scrollTo(tester, find.byKey(const Key('body_share_m1')));
      expect(find.text('Let Iron Gym see and add your measurements'), findsOne);
    });
  });

  screensUiTests({
    'body_data': () => view(AsyncData(_data())),
    'body_data_shares': () => view(
      AsyncData(_data(pending: 2, picked: BodyMetric.bodyFat)),
      gyms: _gyms,
    ),
    'body_empty': () => view(AsyncData(_empty())),
    'body_error': () =>
        view(const AsyncError(BodyUnavailableFailure(), StackTrace.empty)),
    'body_add_sheet': () => sheetHost(
      AddBodyEntrySheet(
        units: BodyUnits.metric,
        now: DateTime(2026, 12, 19, 12),
        // The keyboard's selection handle would sit outside the sheet.
        autofocus: false,
        onSave: (_, _, _) async => null,
      ),
    ),
    'body_edit_sheet': () => sheetHost(
      AddBodyEntrySheet(
        units: BodyUnits.imperial,
        now: DateTime(2026, 12, 19, 12),
        initial: _entries[1],
        onSave: (_, _, _) async => null,
        onDelete: () async => null,
      ),
    ),
    'body_gym_entry_sheet': () =>
        sheetHost(BodyGymEntrySheet(onDelete: () async => null)),
    'body_share_question': () => sheetHost(
      BodyShareQuestionSheet(
        gymName: 'Iron Gym',
        onShare: () {},
        onNotNow: () {},
      ),
    ),
  });
}
