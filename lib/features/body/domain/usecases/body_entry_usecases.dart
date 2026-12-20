import 'package:gym_tracker/core/ids/uuid.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_entry_rules.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_photo_usecases.dart';

/// Writes a new entry by the rules of `BodyEntryRules`:
/// `ValidationFailure` for data that can't be saved, `BodyLimitFailure` over
/// the cap of [BodyEntryRules.maxLiveEntries].
class AddBodyEntry {
  const new(this._repo, {DateTime Function()? now, String Function()? newId})
    : _now = now ?? DateTime.now,
      _newId = newId ?? Uuid.v4;

  final BodyRepository _repo;
  final DateTime Function() _now;
  final String Function() _newId;

  Future<Result<BodyEntry>> call({
    required Map<BodyMetric, double> values,
    required DateTime measuredAt,
    String? note,
    BodyEntryKind kind = BodyEntryKind.manual,
  }) async {
    final at = _now().toUtc();
    final cleanNote = BodyEntryRules.cleanNote(note);
    if (BodyEntryRules.check(
          values: values,
          measuredAt: measuredAt,
          now: at,
          note: cleanNote,
        ) !=
        null) {
      return const Failed(ValidationFailure());
    }
    switch (await _repo.countLive()) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(:final value) when value >= BodyEntryRules.maxLiveEntries:
        return const Failed(BodyLimitFailure());
      case Success():
    }
    final entry = BodyEntry(
      id: _newId(),
      measuredAt: measuredAt.toUtc(),
      kind: kind,
      values: Map.unmodifiable(values),
      note: cleanNote,
      createdAt: at,
      updatedAt: at,
    );
    return switch (await _repo.upsert(entry)) {
      Success() => Success(entry),
      Failed(:final failure) => Failed(failure),
    };
  }
}

/// Changes an entry the member wrote. The gym's entries refuse
/// (`BodyGymEntryFailure`); a missing one is `NotFoundFailure`.
class EditBodyEntry {
  const new(this._repo, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final BodyRepository _repo;
  final DateTime Function() _now;

  Future<Result<BodyEntry>> call(
    String id, {
    required Map<BodyMetric, double> values,
    required DateTime measuredAt,
    String? note,
    BodyEntryKind? kind,
  }) async {
    final BodyEntry? current;
    switch (await _repo.get(id)) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(:final value):
        current = value;
    }
    if (current == null || current.deleted) {
      return const Failed(NotFoundFailure());
    }
    if (current.source != BodySource.self) {
      return const Failed(BodyGymEntryFailure());
    }
    final at = _now().toUtc();
    final cleanNote = BodyEntryRules.cleanNote(note);
    if (BodyEntryRules.check(
          values: values,
          measuredAt: measuredAt,
          now: at,
          note: cleanNote,
        ) !=
        null) {
      return const Failed(ValidationFailure());
    }
    // A new version, strictly after the old one (a sync in flight keeps the
    // edit queued by comparing versions).
    final updated = at.isAfter(current.updatedAt)
        ? at
        : current.updatedAt.add(const Duration(microseconds: 1));
    final edited = current.copyWith(
      measuredAt: measuredAt.toUtc(),
      kind: kind,
      values: Map.unmodifiable(values),
      note: () => cleanNote,
      updatedAt: updated,
    );
    return switch (await _repo.upsert(edited)) {
      Success() => Success(edited),
      Failed(:final failure) => Failed(failure),
    };
  }
}

/// Deletes an entry (the member's or the gym's).
class DeleteBodyEntry {
  const new(this._repo, [this._files]);

  final BodyRepository _repo;

  /// With the picture files, the entry's photos go with it.
  final BodyPhotoFiles? _files;

  Future<Result<void>> call(String id) async {
    final files = _files;
    if (files != null) {
      switch (await _repo.photosOf(id)) {
        case Failed(:final failure):
          return Failed(failure);
        case Success(:final value):
          for (final photo in value) {
            final gone = await DeleteBodyPhoto(_repo, files)(photo.id);
            if (gone is Failed<void>) return gone;
          }
      }
    }
    return await _repo.markDeleted(id);
  }
}
