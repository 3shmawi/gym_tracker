import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/data/body_photo_processor.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_photo_usecases.dart';
import 'package:gym_tracker/features/body/presentation/body_analytics.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// The photos of one measurement day.
@immutable
class BodyPhotoDay {
  const new({required this.day, required this.photos, this.entry});

  /// The local date (midnight) of the measurement.
  final DateTime day;

  /// The measurement the photos belong to (null when this phone doesn't
  /// have it).
  final BodyEntry? entry;
  final List<BodyPhoto> photos;
}

/// What the Photos screen shows.
@immutable
class BodyPhotosData {
  const new({
    required this.photos,
    required this.entries,
    required this.units,
    required this.now,
  });

  /// Live photos, newest first.
  final List<BodyPhoto> photos;
  final Map<String, BodyEntry> entries;
  final BodyUnits units;
  final DateTime now;

  /// The photos grouped by the day they were measured, newest day first.
  List<BodyPhotoDay> get days {
    final groups = <DateTime, List<BodyPhoto>>{};
    final entryOf = <DateTime, BodyEntry?>{};
    for (final p in photos) {
      final entry = entries[p.entryId];
      final at = (entry?.measuredAt ?? p.createdAt).toLocal();
      final day = DateTime(at.year, at.month, at.day);
      (groups[day] ??= []).add(p);
      entryOf[day] ??= entry;
    }
    final keys = groups.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final k in keys)
        BodyPhotoDay(day: k, entry: entryOf[k], photos: groups[k]!),
    ];
  }
}

final AsyncNotifierProvider<BodyPhotosController, BodyPhotosData>
bodyPhotosControllerProvider =
    AsyncNotifierProvider.autoDispose<BodyPhotosController, BodyPhotosData>(
      BodyPhotosController.new,
      retry: (_, _) => null,
    );

/// The photos on this phone and in the account, and what the screen does
/// with them: delete, load one from the account, compare. Errors carry an
/// `AppFailure` for `ErrorView`. No picture, path or URL is ever logged.
class BodyPhotosController extends AsyncNotifier<BodyPhotosData> {
  @override
  Future<BodyPhotosData> build() async {
    final repo = ref.read(bodyRepositoryProvider);
    final sub = repo.changes.listen((_) => unawaited(_reload()));
    ref.onDispose(() => unawaited(sub.cancel()));
    return await _read();
  }

  Future<void> retry() async {
    ref.invalidateSelf();
    try {
      await future;
    } on Object {
      // The screen shows the error again.
    }
  }

  Future<BodyPhotosData> _read() async {
    final repo = ref.read(bodyRepositoryProvider);
    final photos = switch (await repo.allPhotos()) {
      Success(:final value) => value,
      Failed(:final failure) => throw failure,
    };
    final entries = switch (await repo.list()) {
      Success(:final value) => {for (final e in value) e.id: e},
      Failed(:final failure) => throw failure,
    };
    return BodyPhotosData(
      photos: photos,
      entries: entries,
      units: BodyUnits(ref.read(bodyUnitsProvider)),
      now: ref.read(clockProvider)().toUtc(),
    );
  }

  Future<void> _reload() async {
    if (state.value == null) return;
    try {
      final data = await _read();
      if (ref.mounted) state = AsyncData(data);
    } on Object {
      // Keep the screen as it is.
    }
  }

  /// The picture of [id] from this phone or a downloaded copy; null when
  /// neither has it.
  Future<Uint8List?> bytes(String id) async {
    try {
      return await ref.read(bodyPhotoFilesProvider).read(id);
    } on Object {
      return null;
    }
  }

  /// Downloads a photo this phone doesn't have (another phone's) from the
  /// account into the temporary copies. `NotFoundFailure` when the account
  /// has no file for it.
  Future<Result<Uint8List>> download(String id) async {
    final got = await ref.read(bodyRemoteProvider).downloadPhoto(id);
    switch (got) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(:final value):
        // Our own upload is a JPEG of at most 2 MB; anything else is not
        // shown.
        if (value == null) return const Failed(NotFoundFailure());
        if (value.length < 4 ||
            value.length > BodyPhotoLimits.maxOutputBytes ||
            value[0] != 0xFF ||
            value[1] != 0xD8) {
          return const Failed(BodyPhotoInvalidFailure());
        }
        try {
          await ref.read(bodyPhotoFilesProvider).writeCache(id, value);
        } on Object {
          // Still shown this time.
        }
        return Success(value);
    }
  }

  Future<Result<void>> delete(String id) async {
    final result = await DeleteBodyPhoto(
      ref.read(bodyRepositoryProvider),
      ref.read(bodyPhotoFilesProvider),
    )(id);
    if (result is Success<void>) {
      await _reload();
      if (ref.mounted) ref.read(bodySyncProvider).nudge();
      unawaited(Analytics.capture('body_photo_deleted'));
    }
    return result;
  }

  void compared(BodyPose pose) => unawaited(
    Analytics.capture(
      'body_photos_compared',
      BodyAnalytics.photosCompared(pose: pose.name),
    ),
  );
}
