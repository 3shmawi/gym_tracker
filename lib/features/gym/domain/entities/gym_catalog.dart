import 'package:gym_tracker/features/gym/domain/entities/gym_media.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/usecases/plan_rules.dart';
import 'package:meta/meta.dart';

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// A section (or sub-section) the gym made for its exercises
/// (`gym_exercise_sections`, migration 0032).
@immutable
class GymSection {
  const new({
    required this.id,
    required this.parentId,
    required this.name,
    required this.position,
  });

  static const maxPosition = 1000;

  final String id;

  /// Null: a top-level section. Else the section this one sits in.
  final String? parentId;
  final LocalizedName name;
  final int position;

  /// A row as read; null for any row outside the database's rules.
  static GymSection? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final parent = json['parent_id'];
    final ar = json['name_ar'];
    final en = json['name_en'];
    final position = json['position'];
    if (id is! String ||
        !_uuid.hasMatch(id) ||
        (parent != null && (parent is! String || !_uuid.hasMatch(parent))) ||
        parent == id ||
        ar is! String ||
        en is! String ||
        position is! int ||
        position < 1 ||
        position > maxPosition) {
      return null;
    }
    final name = PlanNames.from(ar: ar, en: en);
    if (name == null) return null;
    return GymSection(
      id: id,
      parentId: parent as String?,
      name: name,
      position: position,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GymSection &&
      other.id == id &&
      other.parentId == parentId &&
      other.name == name &&
      other.position == position;

  @override
  int get hashCode => Object.hash(id, parentId, name, position);
}

/// An exercise the gym wrote (`gym_exercises`): its id (`gx_…`), name and the
/// targets a plan starts it with.
@immutable
class GymOwnExercise {
  const new({
    required this.id,
    required this.sectionId,
    required this.name,
    required this.sets,
    required this.reps,
    required this.restSeconds,
    required this.step,
    required this.unit,
    required this.position,
  });

  static final idPattern = RegExp(r'^gx_[a-z0-9]{6,20}$');
  static const maxPosition = 10000;

  final String id;
  final String sectionId;
  final LocalizedName name;
  final int sets;
  final int reps;
  final int restSeconds;
  final double step;
  final ExerciseUnit unit;
  final int position;

  /// The exercise as a plan starts it.
  Exercise toExercise() => Exercise(
    id: id,
    name: name,
    targetSets: sets,
    targetReps: reps,
    restSeconds: restSeconds,
    weightStep: step,
    unit: unit,
  );

  /// A row as read; null for any row outside the database's rules, and for
  /// an archived one (gone from the picker; plans that use it keep it).
  static GymOwnExercise? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final section = json['section_id'];
    final ar = json['name_ar'];
    final en = json['name_en'];
    final sets = json['sets'];
    final reps = json['reps'];
    final rest = json['rest_seconds'];
    final step = json['step'];
    final unit = json['unit'];
    final position = json['position'];
    if (json['archived_at'] != null ||
        id is! String ||
        !idPattern.hasMatch(id) ||
        section is! String ||
        !_uuid.hasMatch(section) ||
        ar is! String ||
        en is! String ||
        sets is! int ||
        sets < PlanLimits.minSets ||
        sets > PlanLimits.maxSets ||
        reps is! int ||
        reps < PlanLimits.minReps ||
        reps > PlanLimits.maxReps ||
        rest is! int ||
        rest < PlanLimits.minRest ||
        rest > PlanLimits.maxRest ||
        rest % PlanLimits.restStep != 0 ||
        step is! num ||
        !(step > 0 && step <= PlanLimits.maxWeightStep) ||
        unit is! String ||
        position is! int ||
        position < 1 ||
        position > maxPosition) {
      return null;
    }
    final parsedUnit = ExerciseUnit.values
        // A gym's own catalogue has no cardio.
        .where((u) => u.name == unit && u != ExerciseUnit.cardio)
        .firstOrNull;
    final name = PlanNames.from(ar: ar, en: en);
    if (parsedUnit == null || name == null) return null;
    return GymOwnExercise(
      id: id,
      sectionId: section,
      name: name,
      sets: sets,
      reps: reps,
      restSeconds: rest,
      step: step.toDouble(),
      unit: parsedUnit,
      position: position,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GymOwnExercise &&
      other.id == id &&
      other.sectionId == sectionId &&
      other.name == name &&
      other.sets == sets &&
      other.reps == reps &&
      other.restSeconds == restSeconds &&
      other.step == step &&
      other.unit == unit &&
      other.position == position;

  @override
  int get hashCode => Object.hash(
    id,
    sectionId,
    name,
    sets,
    reps,
    restSeconds,
    step,
    unit,
    position,
  );
}

/// A library (or `ex-…`) exercise the gym moved to a section or hid
/// (`gym_exercise_placement`).
@immutable
class GymPlacement {
  const new({
    required this.exerciseId,
    required this.sectionId,
    required this.hidden,
  });

  final String exerciseId;

  /// Null: not moved (it is only hidden).
  final String? sectionId;
  final bool hidden;

  /// A row as read; null for any row outside the database's rules (a `gx_`
  /// id never has a placement; a row is moved or hidden).
  static GymPlacement? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['exercise_id'];
    final section = json['section_id'];
    final hidden = json['hidden'];
    if (id is! String ||
        !GymExercisePicture.exerciseIdPattern.hasMatch(id) ||
        id.startsWith('gx_') ||
        (section != null && (section is! String || !_uuid.hasMatch(section))) ||
        hidden is! bool ||
        (section == null && !hidden)) {
      return null;
    }
    return GymPlacement(
      exerciseId: id,
      sectionId: section as String?,
      hidden: hidden,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GymPlacement &&
      other.exerciseId == exerciseId &&
      other.sectionId == sectionId &&
      other.hidden == hidden;

  @override
  int get hashCode => Object.hash(exerciseId, sectionId, hidden);
}

/// What a gym arranged for its exercise picker.
@immutable
class GymCatalog {
  const new({
    required this.sections,
    required this.exercises,
    required this.placements,
  });

  /// The rows as read, each checked; a bad row is dropped.
  factory fromRows({
    required Iterable<Object?> sections,
    required Iterable<Object?> exercises,
    required Iterable<Object?> placements,
  }) => GymCatalog(
    sections: sections.map(GymSection.tryParse).nonNulls.toList(),
    exercises: exercises.map(GymOwnExercise.tryParse).nonNulls.toList(),
    placements: placements.map(GymPlacement.tryParse).nonNulls.toList(),
  );

  static const empty = GymCatalog(sections: [], exercises: [], placements: []);

  /// The database's page sizes.
  static const maxSections = 50;
  static const maxExercises = 500;
  static const maxPlacements = 1000;

  final List<GymSection> sections;
  final List<GymOwnExercise> exercises;
  final List<GymPlacement> placements;

  bool get isEmpty =>
      sections.isEmpty && exercises.isEmpty && placements.isEmpty;

  /// Ids of the exercises the gym hid (hidden wins over a move).
  Set<String> get hiddenIds => {
    for (final p in placements)
      if (p.hidden) p.exerciseId,
  };
}
