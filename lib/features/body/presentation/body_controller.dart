import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_entry_usecases.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_photo_usecases.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_series.dart';
import 'package:gym_tracker/features/body/domain/usecases/set_body_share.dart';
import 'package:gym_tracker/features/body/presentation/body_analytics.dart';
import 'package:gym_tracker/features/body/presentation/body_format.dart';
import 'package:gym_tracker/features/body/presentation/body_photo_changes.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// What the Body screen shows: the entries and what is picked.
@immutable
class BodyData {
  const new({
    required this.entries,
    required this.units,
    required this.now,
    this.picked,
    this.range = BodyRange.threeMonths,
    this.pendingCount = 0,
    this.shares = const [],
    this.photoCounts = const {},
  });

  /// Live entries, newest first.
  final List<BodyEntry> entries;
  final BodyUnits units;
  final DateTime now;

  /// What the member tapped; [metric] falls back when it has no data.
  final BodyMetric? picked;
  final BodyRange range;

  /// Entries waiting to reach the account.
  final int pendingCount;

  /// The member's shares with their gyms (the cached copy).
  final List<BodyShare> shares;

  /// Live photos per entry id (entries without photos are not listed).
  final Map<String, int> photoCounts;

  /// The metrics that have data, in the order of [BodyMetric] (weight first).
  List<BodyMetric> get metrics => [
    for (final m in BodyMetric.values)
      if (entries.any((e) => e.values.containsKey(m))) m,
  ];

  /// The metric on the chart: the one picked, else weight, else the first
  /// that has data. Null without entries.
  BodyMetric? get metric {
    final all = metrics;
    if (picked != null && all.contains(picked)) return picked;
    if (all.contains(BodyMetric.weight)) return BodyMetric.weight;
    return all.firstOrNull;
  }

  /// The chart points of [metric] over [range].
  BodySeries get series {
    final m = metric;
    return m == null
        ? const BodySeries(points: [])
        : BodySeries.of(entries, m, range, now);
  }

  /// The newest value of [metric], whatever the range.
  double? latest(BodyMetric metric) {
    for (final e in entries) {
      final v = e.values[metric];
      if (v != null) return v;
    }
    return null;
  }

  bool isShared(String membershipId) =>
      shares.any((s) => s.membershipId == membershipId);

  /// Whether the member also shares photos with this gym.
  bool sharesPhotos(String membershipId) =>
      shares.any((s) => s.membershipId == membershipId && s.photos);

  BodyData copyWith({
    List<BodyEntry>? entries,
    BodyUnits? units,
    DateTime? now,
    BodyMetric? picked,
    BodyRange? range,
    int? pendingCount,
    List<BodyShare>? shares,
    Map<String, int>? photoCounts,
  }) => BodyData(
    entries: entries ?? this.entries,
    units: units ?? this.units,
    now: now ?? this.now,
    picked: picked ?? this.picked,
    range: range ?? this.range,
    pendingCount: pendingCount ?? this.pendingCount,
    shares: shares ?? this.shares,
    photoCounts: photoCounts ?? this.photoCounts,
  );
}

/// The measurements, the chart's pick and the shares. Errors carry an
/// `AppFailure` for `ErrorView`.
final AsyncNotifierProvider<BodyController, BodyData> bodyControllerProvider =
    AsyncNotifierProvider.autoDispose<BodyController, BodyData>(
      BodyController.new,
      retry: (_, _) => null,
    );

class BodyController extends AsyncNotifier<BodyData> {
  @override
  Future<BodyData> build() async {
    final repo = ref.read(bodyRepositoryProvider);
    // A sync that pulled rows, or any other write, shows up here.
    final sub = repo.changes.listen((_) => unawaited(_reload()));
    ref.onDispose(() => unawaited(sub.cancel()));
    ref.listen(bodyUnitsProvider, (_, system) {
      final current = state.value;
      if (current != null) {
        state = AsyncData(current.copyWith(units: BodyUnits(system)));
      }
    });
    final data = await _read();
    _viewed(data);
    unawaited(refreshShares());
    return data;
  }

  Future<void> retry() async {
    ref.invalidateSelf();
    try {
      await future;
    } on Object {
      // The screen shows the error again.
    }
  }

  Future<BodyData> _read({BodyMetric? picked, BodyRange? range}) async {
    final listed = await ref.read(bodyRepositoryProvider).list();
    final entries = switch (listed) {
      Success(:final value) => [
        for (final e in value)
          if (!e.deleted) e,
      ]..sort((a, b) => b.measuredAt.compareTo(a.measuredAt)),
      Failed(:final failure) => throw failure,
    };
    final queue = ref.read(bodyQueueProvider);
    final photos = await ref.read(bodyRepositoryProvider).allPhotos();
    final photoCounts = <String, int>{
      if (photos case Success(:final value))
        for (final p in value) p.entryId: 0,
    };
    if (photos case Success(:final value)) {
      for (final p in value) {
        photoCounts[p.entryId] = (photoCounts[p.entryId] ?? 0) + 1;
      }
    }
    return BodyData(
      entries: entries,
      units: BodyUnits(ref.read(bodyUnitsProvider)),
      now: ref.read(clockProvider)().toUtc(),
      picked: picked,
      range: range ?? BodyRange.threeMonths,
      pendingCount: await queue.pendingCount(),
      shares: await queue.cachedShares(),
      photoCounts: photoCounts,
    );
  }

  /// Reads the phone again, keeping the pick and the range. A failure keeps
  /// what is on screen.
  Future<void> _reload() async {
    final current = state.value;
    if (current == null) return;
    try {
      final data = await _read(picked: current.picked, range: current.range);
      if (ref.mounted) state = AsyncData(data);
    } on Object {
      // Keep the screen as it is.
    }
  }

  void _viewed(BodyData data) {
    final metric = data.metric;
    if (metric == null) return;
    unawaited(
      Analytics.capture(
        'body_chart_viewed',
        BodyAnalytics.chartViewed(metric, data.range),
      ),
    );
  }

  void pickMetric(BodyMetric metric) {
    final current = state.value;
    if (current == null) return;
    final next = current.copyWith(picked: metric);
    state = AsyncData(next);
    _viewed(next);
  }

  void pickRange(BodyRange range) {
    final current = state.value;
    if (current == null) return;
    final next = current.copyWith(range: range);
    state = AsyncData(next);
    _viewed(next);
  }

  /// Saves a new measurement; the failure when it couldn't be (the sheet
  /// stays open with what was typed).
  Future<Result<BodyEntry>> add({
    required Map<BodyMetric, double> values,
    required DateTime measuredAt,
    String? note,
    BodyPhotoChanges photos = BodyPhotoChanges.none,
  }) async {
    final repo = ref.read(bodyRepositoryProvider);
    final kind = BodyMetricGroups.kindOf(values.keys);
    // The limits first: the entry and its photos are saved together or not
    // at all.
    if (photos.add.length > BodyPhotoRules.perEntry) {
      return const Failed(BodyPhotoLimitFailure());
    }
    if (photos.add.isNotEmpty) {
      final count = await repo.countLivePhotos();
      if (count case Failed(:final failure)) return Failed(failure);
      if ((count as Success<int>).value + photos.add.length >
          BodyPhotoRules.perPerson) {
        return const Failed(BodyPhotoLimitFailure());
      }
    }
    final result = await AddBodyEntry(repo, now: ref.read(clockProvider))(
      values: values,
      measuredAt: measuredAt,
      note: note,
      kind: kind,
    );
    if (result is Success<BodyEntry>) {
      final saved = await _addPhotos(result.value.id, photos.add);
      if (saved != null) {
        // Back out: no entry without the photos the member chose.
        await DeleteBodyEntry(repo, ref.read(bodyPhotoFilesProvider))(
          result.value.id,
        );
        await _wrote();
        return Failed(saved);
      }
      await _wrote();
      unawaited(
        Analytics.capture(
          'body_entry_added',
          BodyAnalytics.entryAdded(
            kind: kind,
            metricCount: values.length,
            photoCount: photos.add.length,
          ),
        ),
      );
    }
    return result;
  }

  /// Saves [pending] for [entryId]; the failure when one couldn't be (the
  /// ones saved before it are removed again).
  Future<AppFailure?> _addPhotos(
    String entryId,
    List<PendingBodyPhoto> pending,
  ) async {
    final repo = ref.read(bodyRepositoryProvider);
    final files = ref.read(bodyPhotoFilesProvider);
    final saved = <String>[];
    for (final photo in pending) {
      final result = await AddBodyPhoto(
        repo,
        files,
        now: ref.read(clockProvider),
      )(entryId: entryId, pose: photo.pose, jpeg: photo.bytes);
      switch (result) {
        case Success(:final value):
          saved.add(value.id);
        case Failed(:final failure):
          for (final id in saved) {
            await DeleteBodyPhoto(repo, files)(id);
          }
          return failure;
      }
    }
    return null;
  }

  /// Changes an entry the member wrote; a gym's entry refuses
  /// (`BodyGymEntryFailure`).
  Future<Result<BodyEntry>> edit(
    String id, {
    required Map<BodyMetric, double> values,
    required DateTime measuredAt,
    String? note,
    BodyPhotoChanges photos = BodyPhotoChanges.none,
  }) async {
    final repo = ref.read(bodyRepositoryProvider);
    if (!photos.isEmpty) {
      final live = await repo.photosOf(id);
      if (live case Failed(:final failure)) return Failed(failure);
      final kept = (live as Success<List<BodyPhoto>>).value
          .where((p) => !photos.removeIds.contains(p.id))
          .length;
      if (kept + photos.add.length > BodyPhotoRules.perEntry) {
        return const Failed(BodyPhotoLimitFailure());
      }
    }
    final result =
        await EditBodyEntry(
          ref.read(bodyRepositoryProvider),
          now: ref.read(clockProvider),
        )(
          id,
          values: values,
          measuredAt: measuredAt,
          note: note,
          kind: BodyMetricGroups.kindOf(values.keys),
        );
    if (result is Success<BodyEntry>) {
      final files = ref.read(bodyPhotoFilesProvider);
      for (final photoId in photos.removeIds) {
        await DeleteBodyPhoto(repo, files)(photoId);
      }
      final failure = await _addPhotos(id, photos.add);
      await _wrote();
      if (failure != null) return Failed(failure);
      unawaited(Analytics.capture('body_entry_edited'));
    }
    return result;
  }

  /// The live photos of one entry (for the edit sheet).
  Future<List<BodyPhoto>> photosOf(String entryId) async {
    final listed = await ref.read(bodyRepositoryProvider).photosOf(entryId);
    return switch (listed) {
      Success(:final value) => value,
      Failed() => const [],
    };
  }

  Future<Result<void>> delete(String id) async {
    final result = await DeleteBodyEntry(
      ref.read(bodyRepositoryProvider),
      ref.read(bodyPhotoFilesProvider),
    )(id);
    if (result is Success<void>) {
      await _wrote();
      unawaited(Analytics.capture('body_entry_deleted'));
    }
    return result;
  }

  Future<void> _wrote() async {
    await _reload();
    if (ref.mounted) ref.read(bodySyncProvider).nudge();
  }

  /// Turns sharing with a gym on or off; the failure when the account said
  /// no or there is no network (the switch goes back).
  Future<Result<void>> setShare(
    String membershipId, {
    required bool on,
    bool photos = false,
  }) async {
    final result = await SetBodyShare(
      ref.read(bodyRemoteProvider),
      ref.read(bodyQueueProvider),
      ref.read(bodyConsentRemoteProvider),
    )(membershipId, on: on, photos: photos);
    switch (result) {
      case Success(:final value):
        final current = state.value;
        if (ref.mounted && current != null) {
          state = AsyncData(current.copyWith(shares: value));
        }
        unawaited(
          Analytics.capture(
            'body_share_changed',
            BodyAnalytics.shareChanged(on: on, photos: photos),
          ),
        );
        // Photos may leave the phone now (or no longer): sync decides.
        if (ref.mounted) ref.read(bodySyncProvider).nudge();
        return const Success(null);
      case Failed(:final failure):
        return Failed(failure);
    }
  }

  /// Reads the shares from the account, in case another phone changed them.
  /// Offline or signed out: the cached copy stays.
  Future<void> refreshShares() async {
    final queue = ref.read(bodyQueueProvider);
    final shares = await ref.read(bodyRemoteProvider).myShares();
    if (shares case Success(:final value)) {
      await queue.setCachedShares(value);
      if (!ref.mounted) return;
      // Called right after build: wait for the first state.
      final BodyData? current;
      try {
        current = await future;
      } on Object {
        return;
      }
      if (ref.mounted && !listEquals(current.shares, value)) {
        state = AsyncData(state.value?.copyWith(shares: value) ?? current);
      }
    }
  }

  Future<void> setUnits(BodyUnitSystem system) =>
      ref.read(bodyUnitsProvider.notifier).set(system);
}
