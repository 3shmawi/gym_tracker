import 'package:gym_tracker/core/text/plain_text.dart';
import 'package:meta/meta.dart';

/// A name in both languages: exercises and days are known by either
/// ("فراشة" / "Pec Deck").
@immutable
class LocalizedName {
  const new({required this.ar, required this.en});
  factory fromJson(Map<String, Object?> json) =>
      LocalizedName(ar: json['ar']! as String, en: json['en']! as String);

  final String ar;
  final String en;

  /// The name in [languageCode], the other language as fallback.
  String of(String languageCode) => languageCode == 'ar' ? ar : en;

  /// The other language, shown small under the main name.
  String other(String languageCode) => languageCode == 'ar' ? en : ar;

  Map<String, Object?> toJson() => {'ar': ar, 'en': en};

  @override
  bool operator ==(Object other) =>
      other is LocalizedName && other.ar == ar && other.en == en;

  @override
  int get hashCode => Object.hash(ar, en);

  @override
  String toString() => 'LocalizedName($ar, $en)';
}

/// How an exercise is logged (field test 2026-11-03). Stored in the plan as
/// `unit` (`kg`, `plate`, `reps`, `seconds`); missing = [kg], so plans saved
/// before keep working (migrations 0016 and 0025 allow the key on gym
/// plans).
enum ExerciseUnit {
  /// Weight in kg (the default).
  kg,

  /// The plate (pin) number on a machine's weight stack: 1, 2, 3…
  plate,

  /// Reps only (body weight, abs): no weight is asked.
  reps,

  /// A hold (plank), in seconds: no weight; a set's `reps` are the seconds
  /// (docs/designs/plank_hold.md).
  seconds;

  /// A weight (kg) or a plate number is logged with each set.
  bool get hasWeight => this == kg || this == plate;

  /// [kg] for anything missing or unknown.
  static ExerciseUnit parse(Object? value) =>
      values.where((u) => u.name == value).firstOrNull ?? kg;
}

/// One exercise in a plan day, with its targets.
@immutable
class Exercise {
  const new({
    required this.id,
    required this.name,
    this.targetSets = 3,
    this.targetReps = 12,
    this.restSeconds = 90,
    this.weightStep = 2.5,
    this.supersetWithNext = false,
    this.unit = ExerciseUnit.kg,
    this.repsTop,
    this.coachNote,
    this.targetWeight,
  });
  factory fromJson(Map<String, Object?> json) {
    final unit = ExerciseUnit.parse(json['unit']);
    // A coach's hint that breaks its rules is left out, never thrown on:
    // a hint must not make a plan unreadable.
    final note = json['coach_note'];
    final weight = json['target_weight'];
    return Exercise(
      coachNote: note is String && isValidCoachNote(note) ? note : null,
      targetWeight: weight is num && isValidTargetWeight(weight, unit)
          ? weight.toDouble()
          : null,
      id: json['id']! as String,
      name: LocalizedName.fromJson(json['name']! as Map<String, Object?>),
      targetSets: json['sets']! as int,
      targetReps: json['reps']! as int,
      restSeconds: json['rest']! as int,
      weightStep: (json['step']! as num).toDouble(),
      supersetWithNext: json['superset']! as bool,
      unit: unit,
      // A wrong type throws, like a bad 'reps' (docs/designs/rep_ranges.md).
      repsTop: json['top'] as int?,
    );
  }

  /// Longest [coachNote], in characters.
  static const maxCoachNote = 200;

  /// Heaviest [targetWeight], in the exercise's unit.
  static const maxTargetWeight = 1000.0;

  /// The server's rule for a coach's note: plain text of 1 to [maxCoachNote]
  /// characters, neither starting nor ending with white space (`trim` also
  /// takes U+00A0 and U+FEFF).
  static bool isValidCoachNote(String note) =>
      PlainText.isValidUpTo(note, maxCoachNote) && note.trim() == note;

  /// The server's rule for a target weight: kg above 0 up to 1000 with at
  /// most 2 decimals, a whole plate 1 to 1000, none for reps or seconds.
  static bool isValidTargetWeight(num weight, ExerciseUnit unit) {
    if (!weight.isFinite || weight <= 0 || weight > maxTargetWeight) {
      return false;
    }
    switch (unit) {
      case ExerciseUnit.kg:
        final hundredths = weight * 100;
        return (hundredths - hundredths.roundToDouble()).abs() < 1e-7;
      case ExerciseUnit.plate:
        return weight >= 1 && weight == weight.roundToDouble();
      case ExerciseUnit.reps || ExerciseUnit.seconds:
        return false;
    }
  }

  /// Stable id, used to find this exercise's history. Never reused for
  /// another exercise.
  final String id;
  final LocalizedName name;
  final int targetSets;
  final int targetReps;
  final int restSeconds;

  /// Smallest weight change on this machine, in kg.
  final double weightStep;

  /// Done back to back with the next exercise; rest after the pair.
  final bool supersetWithNext;

  /// How its sets are logged.
  final ExerciseUnit unit;

  /// Top of a rep range ("6–10"); null = the fixed target [targetReps].
  /// With a range, [targetReps] is its bottom and the weight follows double
  /// progression (`SuggestWeight`). Stored as `top` (migration 0024).
  final int? repsTop;

  /// The coach's (or captain's) note on this exercise for this person.
  /// Written only by staff, in the web dashboard
  /// (docs/designs/coach_exercise_notes.md).
  final String? coachNote;

  /// The weight (kg) or plate the coach set for every set; it takes the
  /// place of the app's suggestion. Null: none.
  final double? targetWeight;

  bool get hasRange => repsTop != null;

  /// The step the weight stepper and the suggestion use: [weightStep] in
  /// kg, one plate on a stack, none for reps only.
  double get step => switch (unit) {
    ExerciseUnit.kg => weightStep,
    ExerciseUnit.plate => 1,
    ExerciseUnit.reps || ExerciseUnit.seconds => 0,
  };

  Exercise copyWith({
    LocalizedName? name,
    int? targetSets,
    int? targetReps,
    int? restSeconds,
    double? weightStep,
    bool? supersetWithNext,
    ExerciseUnit? unit,
  }) => Exercise(
    id: id,
    name: name ?? this.name,
    targetSets: targetSets ?? this.targetSets,
    targetReps: targetReps ?? this.targetReps,
    restSeconds: restSeconds ?? this.restSeconds,
    weightStep: weightStep ?? this.weightStep,
    supersetWithNext: supersetWithNext ?? this.supersetWithNext,
    unit: unit ?? this.unit,
    repsTop: repsTop,
    coachNote: coachNote,
    // A target is in the old unit: it goes when the unit really changes.
    targetWeight: unit != null && unit != this.unit ? null : targetWeight,
  );

  /// The same exercise with the rep range [top]; null removes the range
  /// ([copyWith] can't, since its null means "unchanged").
  Exercise withRange(int? top) => Exercise(
    id: id,
    name: name,
    targetSets: targetSets,
    targetReps: targetReps,
    restSeconds: restSeconds,
    weightStep: weightStep,
    supersetWithNext: supersetWithNext,
    unit: unit,
    repsTop: top,
    coachNote: coachNote,
    targetWeight: targetWeight,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name.toJson(),
    'sets': targetSets,
    'reps': targetReps,
    'rest': restSeconds,
    'step': weightStep,
    'superset': supersetWithNext,
    // Only when not kg: a kg plan is exactly what it was before 0016.
    if (unit != ExerciseUnit.kg) 'unit': unit.name,
    // Only for a range: other plans are what they were before 0024.
    'top': ?repsTop,
    // Only when the coach set them (0066).
    'coach_note': ?coachNote,
    'target_weight': ?targetWeight,
  };

  @override
  bool operator ==(Object other) =>
      other is Exercise &&
      other.id == id &&
      other.name == name &&
      other.targetSets == targetSets &&
      other.targetReps == targetReps &&
      other.restSeconds == restSeconds &&
      other.weightStep == weightStep &&
      other.supersetWithNext == supersetWithNext &&
      other.unit == unit &&
      other.repsTop == repsTop &&
      other.coachNote == coachNote &&
      other.targetWeight == targetWeight;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    targetSets,
    targetReps,
    restSeconds,
    weightStep,
    supersetWithNext,
    unit,
    repsTop,
    coachNote,
    targetWeight,
  );
}

/// The id a day gets when it was saved before days had ids: its 1-based
/// position then (`day-1` …). Sessions, drafts and the chosen day saved
/// back then stored the position, so they map to the same id.
String legacyDayId(int index) => 'day-${index + 1}';

/// One day of the plan (e.g. "بنش وضهر").
@immutable
class WorkoutDay {
  const new({required this.id, required this.name, required this.exercises});

  /// [fallbackId] is used for days stored before they had ids.
  factory fromJson(Map<String, Object?> json, {required String fallbackId}) =>
      WorkoutDay(
        id: json['id'] as String? ?? fallbackId,
        name: LocalizedName.fromJson(json['name']! as Map<String, Object?>),
        exercises: [
          for (final e in json['exercises']! as List<Object?>)
            Exercise.fromJson(e! as Map<String, Object?>),
        ],
      );

  /// Stable id: finished workouts, the workout in progress and the chosen
  /// day point at it, so days can be reordered or deleted safely.
  final String id;
  final LocalizedName name;
  final List<Exercise> exercises;

  int get totalSets => exercises.fold(0, (sum, e) => sum + e.targetSets);

  WorkoutDay copyWith({LocalizedName? name, List<Exercise>? exercises}) =>
      WorkoutDay(
        id: id,
        name: name ?? this.name,
        exercises: exercises ?? this.exercises,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name.toJson(),
    'exercises': [for (final e in exercises) e.toJson()],
  };
}

/// The member's plan: N days done in order. It advances by finished
/// session, not by calendar day.
@immutable
class WorkoutPlan {
  const new({required this.days});
  factory fromJson(Map<String, Object?> json) => WorkoutPlan(
    days: [
      for (final (i, d) in (json['days']! as List<Object?>).indexed)
        WorkoutDay.fromJson(
          d! as Map<String, Object?>,
          fallbackId: legacyDayId(i),
        ),
    ],
  );

  final List<WorkoutDay> days;

  /// The position of the day with [id], or -1.
  int indexOfDay(String? id) => days.indexWhere((d) => d.id == id);

  WorkoutDay? dayById(String? id) {
    final i = indexOfDay(id);
    return i < 0 ? null : days[i];
  }

  Map<String, Object?> toJson() => {
    'days': [for (final d in days) d.toJson()],
  };
}
