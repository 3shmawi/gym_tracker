import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/working_sets.dart';
import 'package:meta/meta.dart';

/// The cardio stopwatch: the time collected before the last Start and the
/// moment of the last Start (null while stopped). Nothing ticks: the time is
/// worked out from the clock, so it is right after a lock or a kill.
@immutable
class CardioTimer {
  const new({required this.exerciseId, this.collectedMs = 0, this.startedAt});

  /// Null for anything that isn't a timer: never throws.
  static CardioTimer? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['exercise'];
    final collected = json['collected_ms'];
    final started = json['started_at'];
    if (id is! String || id.isEmpty || id.length > 64) return null;
    if (collected is! int || collected < 0 || collected > maxCollectedMs) {
      return null;
    }
    if (started != null && started is! String) return null;
    final at = started == null ? null : DateTime.tryParse(started as String);
    if (started != null && at == null) return null;
    return CardioTimer(exerciseId: id, collectedMs: collected, startedAt: at);
  }

  /// The most the stopwatch counts: 10 hours.
  static const int maxCollectedMs = CardioLimits.maxSecs * 1000;

  final String exerciseId;
  final int collectedMs;
  final DateTime? startedAt;

  bool get running => startedAt != null;

  /// Whole seconds at [now], rounded down. A clock that went backwards never
  /// shows less than the collected time.
  int seconds(DateTime now) {
    final running = startedAt == null
        ? 0
        : now.difference(startedAt!).inMilliseconds;
    final total = collectedMs + (running < 0 ? 0 : running);
    final secs = total ~/ 1000;
    return secs > CardioLimits.maxSecs ? CardioLimits.maxSecs : secs;
  }

  Map<String, Object?> toJson() => {
    'exercise': exerciseId,
    'collected_ms': collectedMs,
    'started_at': ?startedAt?.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is CardioTimer &&
      other.exerciseId == exerciseId &&
      other.collectedMs == collectedMs &&
      other.startedAt == startedAt;

  @override
  int get hashCode => Object.hash(exerciseId, collectedMs, startedAt);
}

/// A workout in progress, saved after every change so a locked phone or a
/// killed app loses nothing.
@immutable
class WorkoutDraft {
  const new({
    required this.dayId,
    required this.startedAt,
    this.sets = const [],
    this.restEndsAt,
    this.focusId,
    this.cardioTimer,
  });

  factory fromJson(Map<String, Object?> json) => WorkoutDraft(
    dayId: readDayId(json),
    startedAt: DateTime.parse(json['started_at']! as String),
    sets: [
      for (final s in json['sets']! as List<Object?>)
        LoggedSet.fromJson(s! as Map<String, Object?>),
    ],
    restEndsAt: json['rest_ends_at'] == null
        ? null
        : DateTime.parse(json['rest_ends_at']! as String),
    focusId: switch (json['focus']) {
      final String id when id.isNotEmpty && id.length <= 64 => id,
      _ => null,
    },
    cardioTimer: CardioTimer.tryParse(json['cardio_timer']),
  );

  /// The plan day being done (`WorkoutDay.id`). That day can't be edited
  /// until the workout is finished or discarded.
  final String dayId;
  final DateTime startedAt;

  /// Every set logged so far, in the order done.
  final List<LoggedSet> sets;

  /// When the current rest ends; null when not resting. A timestamp, not a
  /// countdown, so it survives the app being in the background or killed.
  final DateTime? restEndsAt;

  /// The exercise the member chose to do now, out of the planned order
  /// (`Exercise.id`); null = follow the plan. Kept until another is chosen
  /// or all its sets are logged.
  final String? focusId;

  /// The cardio stopwatch, running or stopped; null when there is none.
  final CardioTimer? cardioTimer;

  List<LoggedSet> setsFor(String exerciseId) => [
    for (final s in sets)
      if (s.exerciseId == exerciseId) s,
  ];

  /// [setsFor] without the warm-ups.
  List<LoggedSet> countedSetsFor(String exerciseId) =>
      countedSets(setsFor(exerciseId));

  WorkoutDraft copyWith({
    List<LoggedSet>? sets,
    DateTime? Function()? restEndsAt,
    String? Function()? focusId,
    CardioTimer? Function()? cardioTimer,
  }) => WorkoutDraft(
    dayId: dayId,
    startedAt: startedAt,
    sets: sets ?? this.sets,
    restEndsAt: restEndsAt == null ? this.restEndsAt : restEndsAt(),
    focusId: focusId == null ? this.focusId : focusId(),
    cardioTimer: cardioTimer == null ? this.cardioTimer : cardioTimer(),
  );

  Map<String, Object?> toJson() => {
    'day_id': dayId,
    'started_at': startedAt.toUtc().toIso8601String(),
    'sets': [for (final s in sets) s.toJson()],
    'rest_ends_at': restEndsAt?.toUtc().toIso8601String(),
    'focus': ?focusId,
    'cardio_timer': ?cardioTimer?.toJson(),
  };
}
