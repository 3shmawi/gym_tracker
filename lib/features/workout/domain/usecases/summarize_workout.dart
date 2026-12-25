import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/working_sets.dart';
import 'package:meta/meta.dart';

/// A personal record: heavier than ever before on an exercise, or a cardio
/// round that went further, faster or longer ([kind]).
@immutable
class PersonalRecord {
  const new({
    required this.exerciseId,
    required this.weight,
    required this.reps,
    this.kind = RecordKind.weight,
    this.secs,
    this.meters,
  });

  final String exerciseId;

  /// 0 (and 1 rep) for cardio.
  final double weight;
  final int reps;
  final RecordKind kind;

  /// The cardio round's time and distance; null for weight.
  final int? secs;
  final int? meters;
}

@immutable
class WorkoutSummary {
  const new({
    required this.sets,
    required this.volume,
    required this.records,
    required this.duration,
    this.cardioSecs = 0,
    this.cardioMeters = 0,
    this.hasWeightVolume = false,
  });

  final int sets;

  /// Sum of weight × reps, kg. Only kg exercises count: a plate number or
  /// a reps-only set has no weight to add.
  final double volume;
  final List<PersonalRecord> records;
  final Duration duration;

  /// Sums of today's cardio rounds; 0 when none had the value.
  final int cardioSecs;
  final int cardioMeters;

  /// A kg set added to the [volume] (cardio never does).
  final bool hasWeightVolume;

  bool get hasCardio => cardioSecs > 0 || cardioMeters > 0;
}

/// The short celebration at the end: sets, volume, records.
class SummarizeWorkout {
  const new();

  WorkoutSummary call(
    List<LoggedSet> today,
    List<WorkoutSession> history, {
    required DateTime startedAt,
    required DateTime now,
    Map<String, ExerciseUnit> units = const {},
  }) {
    // Warm-ups count nowhere: not as sets, volume or records.
    final counted = countedSets(today);
    // Cardio by the plan, or because it has a cardio set: its bare sets (an
    // old app) count as done, never as weight (docs/designs/
    // cardio_logging.md).
    final cardioIds = <String>{
      for (final MapEntry(:key, :value) in units.entries)
        if (value == ExerciseUnit.cardio) key,
      for (final session in history)
        for (final s in session.sets)
          if (s.isCardio) s.exerciseId,
      for (final s in today)
        if (s.isCardio) s.exerciseId,
    };
    bool weighs(LoggedSet s) =>
        !s.isCardio && !cardioIds.contains(s.exerciseId);
    bool inKg(LoggedSet s) =>
        weighs(s) &&
        (units[s.exerciseId] ?? ExerciseUnit.kg) == ExerciseUnit.kg;
    final best = <String, double>{};
    for (final session in history) {
      for (final s in countedSets(session.sets)) {
        if (s.reps <= 0 || !weighs(s)) continue;
        final b = best[s.exerciseId];
        if (b == null || s.weight > b) best[s.exerciseId] = s.weight;
      }
    }
    final todayBest = <String, LoggedSet>{};
    for (final s in counted) {
      if (s.reps <= 0 || !weighs(s)) continue;
      final b = todayBest[s.exerciseId];
      if (b == null || s.weight > b.weight) todayBest[s.exerciseId] = s;
    }
    return WorkoutSummary(
      sets: counted.length,
      volume: counted.fold(
        0,
        (sum, s) => inKg(s) ? sum + s.weight * s.reps : sum,
      ),
      hasWeightVolume: counted.any((s) => inKg(s) && s.weight * s.reps > 0),
      cardioSecs: counted.fold(0, (sum, s) => sum + (s.secs ?? 0)),
      cardioMeters: counted.fold(0, (sum, s) => sum + (s.meters ?? 0)),
      duration: now.difference(startedAt),
      // In the order the exercises first appear today.
      records: [
        for (final id in {for (final s in counted) s.exerciseId})
          if (cardioIds.contains(id))
            ?_cardioRecord(id, counted, history)
          // A record needs history to beat; first times aren't records.
          else if (todayBest[id] case final s?
              when best[id] != null && s.weight > best[id]!)
            PersonalRecord(exerciseId: id, weight: s.weight, reps: s.reps),
      ],
    );
  }

  static PersonalRecord? _cardioRecord(
    String id,
    List<LoggedSet> today,
    List<WorkoutSession> history,
  ) {
    final record = Cardio.record(
      [
        for (final s in today)
          if (s.exerciseId == id) s,
      ],
      [for (final session in history) ...session.setsFor(id)],
    );
    if (record == null) return null;
    return PersonalRecord(
      exerciseId: id,
      weight: 0,
      reps: 1,
      kind: record.kind,
      secs: record.round.secs,
      meters: record.round.meters,
    );
  }
}
