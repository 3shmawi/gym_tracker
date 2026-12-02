import 'package:meta/meta.dart';

/// One note the member wrote: about the day, or about an exercise
/// (docs/designs/notes.md §1). Plain text only, never parsed.
@immutable
class Note {
  const new({
    required this.id,
    required this.body,
    required this.createdAt,
    required this.updatedAt,
    this.exerciseId,
    this.dayId,
  });

  /// UUID v4 made on the phone (the backup's `client_id`).
  final String id;

  /// What was written: cleaned and checked by `NoteRules`.
  final String body;

  /// The exercise it is about, or null for a note about the day.
  final String? exerciseId;

  /// The plan day it was written on during a workout (display only).
  final String? dayId;

  /// UTC. Notes are shown in this order.
  final DateTime createdAt;

  /// UTC; changes on every edit.
  final DateTime updatedAt;

  Note copyWith({
    String? body,
    String? Function()? exerciseId,
    DateTime? updatedAt,
  }) => Note(
    id: id,
    body: body ?? this.body,
    exerciseId: exerciseId == null ? this.exerciseId : exerciseId(),
    dayId: dayId,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  @override
  bool operator ==(Object other) =>
      other is Note &&
      other.id == id &&
      other.body == body &&
      other.exerciseId == exerciseId &&
      other.dayId == dayId &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode =>
      Object.hash(id, body, exerciseId, dayId, createdAt, updatedAt);

  /// Never the text: a note can hold health details, and `toString` ends up
  /// in logs and error reports.
  @override
  String toString() => 'Note($id, exercise: $exerciseId)';
}
