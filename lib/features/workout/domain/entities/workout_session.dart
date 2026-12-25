import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:meta/meta.dart';

/// One logged set.
@immutable
class LoggedSet {
  const new({
    required this.exerciseId,
    required this.weight,
    required this.reps,
    this.secs,
    this.meters,
    this.rir,
    this.warmup = false,
  });

  /// One round of cardio: weight 0 and 1 rep, neutral for every reader
  /// (docs/designs/cardio_logging.md).
  const new cardio({required this.exerciseId, this.secs, this.meters})
    : weight = 0,
      reps = 1,
      rir = null,
      warmup = false;

  factory fromJson(Map<String, Object?> json) {
    final effort = readEffort(json);
    return LoggedSet(
      exerciseId: json['exercise']! as String,
      weight: (json['weight']! as num).toDouble(),
      reps: json['reps']! as int,
      secs: json['secs'] as int?,
      meters: json['meters'] as int?,
      rir: effort.rir,
      warmup: effort.warmup,
    );
  }

  /// Highest [rir]; it means "this many or more".
  static const maxRir = 5;

  /// The `rir` and `warmup` of a stored set. A bad value is dropped, never
  /// thrown on: a hint must not make a workout unreadable. A warm-up has no
  /// [rir], a cardio set has neither.
  static ({int? rir, bool warmup}) readEffort(Map<String, Object?> json) {
    if (json['secs'] != null || json['meters'] != null) {
      return (rir: null, warmup: false);
    }
    if (json['warmup'] == true) return (rir: null, warmup: true);
    final rir = json['rir'];
    return (
      rir: rir is int && rir >= 0 && rir <= maxRir ? rir : null,
      warmup: false,
    );
  }

  final String exerciseId;

  /// kg.
  final double weight;
  final int reps;

  /// Cardio only: the time of the round, seconds.
  final int? secs;

  /// Cardio only: the distance of the round, metres.
  final int? meters;

  /// Reps left in reserve, 0 to [maxRir]; null = not said.
  final int? rir;

  /// A warm-up set.
  final bool warmup;

  /// A set with a time or a distance, whatever the plan says.
  bool get isCardio => secs != null || meters != null;

  Map<String, Object?> toJson() => {
    'exercise': exerciseId,
    'weight': weight,
    'reps': reps,
    'secs': ?secs,
    'meters': ?meters,
    'rir': ?rir,
    if (warmup) 'warmup': true,
  };

  @override
  bool operator ==(Object other) =>
      other is LoggedSet &&
      other.exerciseId == exerciseId &&
      other.weight == weight &&
      other.reps == reps &&
      other.secs == secs &&
      other.meters == meters &&
      other.rir == rir &&
      other.warmup == warmup;

  @override
  int get hashCode =>
      Object.hash(exerciseId, weight, reps, secs, meters, rir, warmup);
}

/// A finished workout: which plan day, when, and every set.
@immutable
class WorkoutSession {
  const new({
    required this.dayId,
    required this.finishedAt,
    required this.sets,
    this.membershipId,
    this.startedAt,
  });
  factory fromJson(Map<String, Object?> json) => WorkoutSession(
    dayId: readDayId(json),
    finishedAt: DateTime.parse(json['finished_at']! as String),
    sets: [
      for (final s in json['sets']! as List<Object?>)
        LoggedSet.fromJson(s! as Map<String, Object?>),
    ],
    membershipId: json['membership_id'] as String?,
    startedAt: switch (json['started_at']) {
      final String s => DateTime.tryParse(s),
      _ => null,
    },
  );

  /// The day id of a Move games round (docs/designs/move_games.md §8): not a
  /// plan day. Plan day ids are `day-…`, so they never collide with it.
  static const moveDayId = 'move';

  /// The plan day done ([WorkoutDay.id]), or [moveDayId].
  final String dayId;

  /// A Move games round, saved as its own session: it never moves the plan
  /// on and counts for the level only in part (`GetLevel`).
  bool get isMove => dayId == moveDayId;
  final DateTime finishedAt;
  final List<LoggedSet> sets;

  /// The gym membership it was logged in (`gym:<id>` workspace); null = solo.
  /// Not part of the workout's identity (the session id is a hash of the day,
  /// time and sets), only of where it is uploaded.
  final String? membershipId;

  /// When the workout started (from the workout in progress); null for
  /// workouts saved before this was kept. Only used for the gym dashboard's
  /// duration; not part of the workout's identity.
  final DateTime? startedAt;

  /// A workout has no id of its own: this is `sha256(day_id|finished_at|sets)`
  /// (hex, 64 characters; `finished_at` UTC ISO-8601, `sets` the JSON of the
  /// list with only `exercise`, `weight` and `reps`: an old app drops the
  /// cardio keys, `rir` and `warmup`, and must compute the same id), so the
  /// same workout always has the same id. It is the server's
  /// `client_id` and the key of the phone's database: saving, uploading or
  /// restoring a workout twice is a no-op (decision doc §17).
  String get clientId {
    final finished = finishedAt.toUtc().toIso8601String();
    final json = jsonEncode([
      for (final s in sets)
        {'exercise': s.exerciseId, 'weight': s.weight, 'reps': s.reps},
    ]);
    return sha256.convert(utf8.encode('$dayId|$finished|$json')).toString();
  }

  List<LoggedSet> setsFor(String exerciseId) => [
    for (final s in sets)
      if (s.exerciseId == exerciseId) s,
  ];

  Map<String, Object?> toJson() => {
    'day_id': dayId,
    'finished_at': finishedAt.toUtc().toIso8601String(),
    'sets': [for (final s in sets) s.toJson()],
    'membership_id': ?membershipId,
    'started_at': ?startedAt?.toUtc().toIso8601String(),
  };
}

/// The day id stored in a session or draft: `day_id`, or for data saved
/// before days had ids, the old 0-based position `day` mapped to
/// [legacyDayId].
String readDayId(Map<String, Object?> json) =>
    json['day_id'] as String? ?? legacyDayId(json['day']! as int);
