import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:meta/meta.dart';

/// Who wrote the entry: the member, or their gym's staff.
enum BodySource {
  self,
  gym;

  static BodySource? fromName(Object? name) => switch (name) {
    'self' => BodySource.self,
    'gym' => BodySource.gym,
    _ => null,
  };
}

/// A typed measurement, or an InBody scan.
enum BodyEntryKind {
  manual,
  inbody;

  static BodyEntryKind? fromName(Object? name) => switch (name) {
    'manual' => BodyEntryKind.manual,
    'inbody' => BodyEntryKind.inbody,
    _ => null,
  };
}

/// One measurement day: any of the metrics, in metric units
/// (docs/designs/body_progress.md §3.2).
@immutable
class BodyEntry {
  const new({
    required this.id,
    required this.measuredAt,
    required this.values,
    required this.createdAt,
    required this.updatedAt,
    this.source = BodySource.self,
    this.kind = BodyEntryKind.manual,
    this.note,
    this.deleted = false,
    this.gymId,
  });

  /// UUID v4 made on the phone (the server's id).
  final String id;

  /// UTC.
  final DateTime measuredAt;
  final BodySource source;
  final BodyEntryKind kind;
  final Map<BodyMetric, double> values;
  final String? note;

  /// UTC; changes on every edit.
  final DateTime createdAt;
  final DateTime updatedAt;

  /// A deleted entry waiting for the account to delete it too.
  final bool deleted;
  final String? gymId;

  BodyEntry copyWith({
    DateTime? measuredAt,
    BodyEntryKind? kind,
    Map<BodyMetric, double>? values,
    String? Function()? note,
    DateTime? updatedAt,
  }) => BodyEntry(
    id: id,
    measuredAt: measuredAt ?? this.measuredAt,
    source: source,
    kind: kind ?? this.kind,
    values: values ?? this.values,
    note: note == null ? this.note : note(),
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deleted: deleted,
    gymId: gymId,
  );

  @override
  bool operator ==(Object other) =>
      other is BodyEntry &&
      other.id == id &&
      other.measuredAt == measuredAt &&
      other.source == source &&
      other.kind == kind &&
      _sameValues(other.values, values) &&
      other.note == note &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt &&
      other.deleted == deleted &&
      other.gymId == gymId;

  static bool _sameValues(
    Map<BodyMetric, double> a,
    Map<BodyMetric, double> b,
  ) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (b[e.key] != e.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    id,
    measuredAt,
    source,
    kind,
    Object.hashAllUnordered([
      for (final e in values.entries) Object.hash(e.key, e.value),
    ]),
    note,
    createdAt,
    updatedAt,
    deleted,
    gymId,
  );

  /// Never the numbers or the note: they are health data, and `toString`
  /// ends up in logs and error reports.
  @override
  String toString() => 'BodyEntry($id, ${source.name}, deleted: $deleted)';
}
