import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/data/prefs_body_units_store.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_series.dart';
import 'package:gym_tracker/features/body/presentation/body_analytics.dart';
import 'package:gym_tracker/features/body/presentation/body_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

import '../../../helpers/memory_body.dart';
import '../helpers.dart';

final DateTime _now = DateTime.utc(2026, 12, 19, 12);

void main() {
  late MemoryBodyRepository repo;
  late MemoryBodyQueue queue;
  late MemoryBodyRemote remote;
  late InMemoryBodyUnitsStore units;

  setUp(() {
    repo = MemoryBodyRepository();
    queue = MemoryBodyQueue();
    remote = MemoryBodyRemote();
    units = InMemoryBodyUnitsStore();
  });

  ProviderContainer app() {
    final c = ProviderContainer(
      overrides: [
        bodyRepositoryProvider.overrideWithValue(repo),
        bodyQueueProvider.overrideWithValue(queue),
        bodyRemoteProvider.overrideWithValue(remote),
        bodyConsentRemoteProvider.overrideWithValue(MemoryBodyConsentRemote()),
        bodyUnitsStoreProvider.overrideWithValue(units),
        clockProvider.overrideWithValue(() => _now),
        bodySyncProvider.overrideWith(FakeBodySync.new),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<(ProviderContainer, BodyController)> open() async {
    final c = app()..listen(bodyControllerProvider, (_, _) {});
    await c.read(bodyControllerProvider.future);
    return (c, c.read(bodyControllerProvider.notifier));
  }

  BodyData data(ProviderContainer c) => c.read(bodyControllerProvider).value!;
  int nudges(ProviderContainer c) =>
      (c.read(bodySyncProvider) as FakeBodySync).nudges;

  /// Puts an entry measured [daysAgo] days ago on the phone.
  BodyEntry put(int daysAgo, Map<BodyMetric, double> values) {
    final t = _now.subtract(Duration(days: daysAgo));
    final e = BodyEntry(
      id: uuid(100 + daysAgo),
      measuredAt: t,
      values: values,
      createdAt: t,
      updatedAt: t,
    );
    repo.entries[e.id] = e;
    return e;
  }

  group(BodyController, () {
    test('loads the entries newest first with weight picked', () async {
      final old = put(40, {BodyMetric.weight: 84.2});
      final newest = put(2, {
        BodyMetric.weight: 81.0,
        BodyMetric.bodyFat: 22.4,
      });
      final mid = put(10, {BodyMetric.waist: 88});
      queue
        ..waiting = 2
        ..shares = [const BodyShare(membershipId: 'm1', photos: false)];
      final (c, _) = await open();
      final d = data(c);
      expect(d.entries.map((e) => e.id), [newest.id, mid.id, old.id]);
      expect(d.metric, BodyMetric.weight);
      expect(d.range, BodyRange.threeMonths);
      expect(d.units.system, BodyUnitSystem.metric);
      expect(d.pendingCount, 2);
      expect(d.isShared('m1'), isTrue);
      expect(d.isShared('m2'), isFalse);
      // Only metrics that have data, weight first.
      expect(d.metrics, [
        BodyMetric.weight,
        BodyMetric.bodyFat,
        BodyMetric.waist,
      ]);
      expect(d.series.points.length, 2);
      expect(d.latest(BodyMetric.weight), 81.0);
    });

    test('without weight the first metric with data is picked', () async {
      put(3, {BodyMetric.waist: 88});
      final (c, _) = await open();
      expect(data(c).metric, BodyMetric.waist);
    });

    test('a picked metric with no data falls back', () async {
      put(3, {BodyMetric.weight: 80});
      final (c, ctrl) = await open();
      ctrl.pickMetric(BodyMetric.neck);
      expect(data(c).metric, BodyMetric.weight);
    });

    test('pickMetric and pickRange change the chart', () async {
      put(200, {BodyMetric.weight: 90, BodyMetric.waist: 95});
      put(2, {BodyMetric.weight: 81, BodyMetric.waist: 88});
      final (c, ctrl) = await open();
      expect(data(c).series.points.length, 1);
      ctrl.pickRange(BodyRange.all);
      expect(data(c).series.points.length, 2);
      expect(data(c).series.change, -9);
      ctrl.pickMetric(BodyMetric.waist);
      expect(data(c).metric, BodyMetric.waist);
      expect(data(c).range, BodyRange.all);
      expect(data(c).series.change, -7);
    });

    test('add stores the entry, reloads and nudges the sync', () async {
      final (c, ctrl) = await open();
      final r = await ctrl.add(
        values: {BodyMetric.weight: 82.4, BodyMetric.waist: 88},
        measuredAt: _now,
        note: '  after the gym  ',
      );
      final saved = (r as Success<BodyEntry>).value;
      expect(saved.kind, BodyEntryKind.manual);
      expect(saved.note, 'after the gym');
      expect(repo.entries[saved.id], saved);
      expect(data(c).entries.single.id, saved.id);
      expect(nudges(c), 1);
    });

    test('an entry with an InBody number is an InBody entry', () async {
      final (_, ctrl) = await open();
      final r = await ctrl.add(
        values: {BodyMetric.weight: 82.4, BodyMetric.bodyWater: 45},
        measuredAt: _now,
      );
      expect((r as Success<BodyEntry>).value.kind, BodyEntryKind.inbody);
    });

    test('add refuses data the rules refuse, without a nudge', () async {
      final (c, ctrl) = await open();
      final r = await ctrl.add(values: const {}, measuredAt: _now);
      expect((r as Failed<BodyEntry>).failure, isA<ValidationFailure>());
      final tooBig = await ctrl.add(
        values: {BodyMetric.weight: 1e9},
        measuredAt: _now,
      );
      expect(tooBig, isA<Failed<BodyEntry>>());
      final future = await ctrl.add(
        values: {BodyMetric.weight: 80},
        measuredAt: _now.add(const Duration(days: 30)),
      );
      expect(future, isA<Failed<BodyEntry>>());
      expect(repo.entries, isEmpty);
      expect(nudges(c), 0);
    });

    test('edit changes the entry and nudges', () async {
      final e = put(1, {BodyMetric.weight: 81});
      final (c, ctrl) = await open();
      final r = await ctrl.edit(
        e.id,
        values: {BodyMetric.weight: 80.5},
        measuredAt: _now,
      );
      expect(r, isA<Success<BodyEntry>>());
      expect(repo.entries[e.id]!.values[BodyMetric.weight], 80.5);
      expect(data(c).latest(BodyMetric.weight), 80.5);
      expect(nudges(c), 1);
    });

    test("the gym's entry can't be edited, only deleted", () async {
      repo.entries[uuid(1)] = entry(1, source: BodySource.gym, at: _now);
      final (c, ctrl) = await open();
      final r = await ctrl.edit(
        uuid(1),
        values: {BodyMetric.weight: 70},
        measuredAt: _now,
      );
      expect((r as Failed<BodyEntry>).failure, isA<BodyGymEntryFailure>());
      expect(repo.entries[uuid(1)]!.values[BodyMetric.weight], 81.5);
      expect(nudges(c), 0);

      expect(await ctrl.delete(uuid(1)), isA<Success<void>>());
      expect(repo.entries, isEmpty);
      expect(data(c).entries, isEmpty);
      expect(nudges(c), 1);
    });

    test('delete removes the entry and nudges', () async {
      final e = put(1, {BodyMetric.weight: 81});
      final (c, ctrl) = await open();
      await ctrl.delete(e.id);
      expect(data(c).entries, isEmpty);
      expect(nudges(c), 1);
    });

    test('a sync that changed the phone shows up', () async {
      final (c, _) = await open();
      expect(data(c).entries, isEmpty);
      put(1, {BodyMetric.weight: 79});
      await repo.upsert(repo.entries.values.single);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(data(c).entries.length, 1);
    });

    test('share on and off keeps the shares the account answers', () async {
      final (c, ctrl) = await open();
      expect(await ctrl.setShare('m1', on: true), isA<Success<void>>());
      expect(data(c).isShared('m1'), isTrue);
      expect(queue.shares.single.photos, isFalse);
      expect(remote.calls.single, (id: 'm1', on: true, photos: false));
      expect(await ctrl.setShare('m1', on: false), isA<Success<void>>());
      expect(data(c).isShared('m1'), isFalse);
    });

    test('a share that fails leaves the shares as they were', () async {
      final (c, ctrl) = await open();
      remote.failWith = const NetworkFailure();
      final r = await ctrl.setShare('m1', on: true);
      expect((r as Failed<void>).failure, isA<NetworkFailure>());
      expect(data(c).isShared('m1'), isFalse);
      expect(queue.shares, isEmpty);
    });

    test('the shares are read from the account when they open', () async {
      remote.shares.add(const BodyShare(membershipId: 'm9', photos: false));
      final (c, _) = await open();
      await Future<void>.delayed(Duration.zero);
      expect(data(c).isShared('m9'), isTrue);
    });

    test('units change the numbers and are kept', () async {
      put(1, {BodyMetric.weight: 81});
      final (c, ctrl) = await open();
      await ctrl.setUnits(BodyUnitSystem.imperial);
      expect(units.system, BodyUnitSystem.imperial);
      expect(data(c).units.isImperial, isTrue);
      expect(c.read(bodyUnitsProvider), BodyUnitSystem.imperial);
    });

    test(
      'a failing store is an error with the failure, and retry works',
      () async {
        repo.failWith = const BodyUnavailableFailure();
        final c = app()..listen(bodyControllerProvider, (_, _) {});
        await expectLater(
          c.read(bodyControllerProvider.future),
          throwsA(isA<BodyUnavailableFailure>()),
        );
        expect(c.read(bodyControllerProvider).hasError, isTrue);
        repo.failWith = null;
        put(1, {BodyMetric.weight: 81});
        await c.read(bodyControllerProvider.notifier).retry();
        expect(data(c).entries.length, 1);
      },
    );
  });

  group(BodyAnalytics, () {
    test('events carry only kinds and counts', () {
      expect(
        BodyAnalytics.entryAdded(kind: BodyEntryKind.inbody, metricCount: 3),
        {
          'source': 'self',
          'kind': 'inbody',
          'metric_count': 3,
          'photo_count': 0,
        },
      );
      expect(
        BodyAnalytics.chartViewed(BodyMetric.bodyFat, BodyRange.threeMonths),
        {'metric': 'bodyFat', 'range': 'threeMonths'},
      );
      expect(BodyAnalytics.shareChanged(on: true), {
        'on': true,
        'photos': false,
      });
      expect(BodyAnalytics.unitsChanged(BodyUnitSystem.imperial), {
        'system': 'imperial',
      });
    });
  });
}
