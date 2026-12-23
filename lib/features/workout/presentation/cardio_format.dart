import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// How cardio times, distances and targets read (docs/designs/
/// cardio_logging.md, "Formats"): Western digits in both languages. Each
/// number with its unit is isolated, so it keeps its order inside an Arabic
/// line while the Arabic words around it still read right to left.
abstract final class CardioFormat {
  /// Isolates [text] with the direction of its first letter (FSI): "5 km"
  /// stays left to right, "5 كم" right to left.
  static String isolate(String text) => '\u2068$text\u2069';

  /// "29:40", "1:05:30" (hours only from one hour).
  static String clock(int secs) {
    final s = secs < 0 ? 0 : secs;
    final ss = (s % 60).toString().padLeft(2, '0');
    if (s < 3600) return '${s ~/ 60}:$ss';
    final mm = (s % 3600 ~/ 60).toString().padLeft(2, '0');
    return '${s ~/ 3600}:$mm:$ss';
  }

  /// The number of a distance: km with at most 2 decimals, no trailing zeros
  /// ("5", "7.25"), or whole metres. Never grouped.
  static String number(int meters, {required bool inMeters}) => inMeters
      ? '$meters'
      : (meters / 1000).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  /// "5 km" / "500 m".
  static String distance(
    AppLocalizations l10n,
    int meters, {
    required bool inMeters,
  }) {
    final n = number(meters, inMeters: inMeters);
    return isolate(inMeters ? l10n.cardioMeters(n) : l10n.cardioKm(n));
  }

  /// A time as a target: "20 min" for whole minutes, else the clock.
  static String targetTime(AppLocalizations l10n, int secs) => secs % 60 == 0
      ? isolate(l10n.cardioMinutes('${secs ~/ 60}'))
      : WorkoutFormat.ltr(clock(secs));

  /// "20 min", "5 km", "5 km in under 30 min", "3 × 500 m".
  static String target(AppLocalizations l10n, Exercise e) {
    final meters = e.targetMeters;
    final secs = e.targetSecs;
    final time = secs == null ? null : targetTime(l10n, secs);
    final dist = meters == null
        ? null
        : distance(l10n, meters, inMeters: e.inMeters);
    final one = dist == null
        ? time ?? ''
        : time == null
        ? dist
        : l10n.cardioWithin(dist, time);
    return e.targetSets > 1 ? '${e.targetSets} × $one' : one;
  }

  /// "5:56 /km", never broken over two lines.
  static String pace(AppLocalizations l10n, int paceSecs) => isolate(
    l10n.cardioPace(clock(paceSecs)).replaceFirst(' /', '\u00a0/\u2060'),
  );

  /// [result] with the pace when it has one: "5 km · 29:40 · 5:56 /km".
  static String resultWithPace(
    AppLocalizations l10n,
    LoggedSet set, {
    required bool inMeters,
  }) {
    final p = Cardio.paceSecs(set.secs, set.meters);
    final text = result(l10n, set, inMeters: inMeters);
    return p == null ? text : '$text · ${pace(l10n, p)}';
  }

  /// What a screen reader says for [resultWithPace].
  static String spokenResultWithPace(
    AppLocalizations l10n,
    LoggedSet set, {
    required bool inMeters,
  }) {
    if (!set.isCardio) return l10n.cardioDone;
    final said = spoken(
      l10n,
      secs: set.secs,
      meters: set.meters,
      inMeters: inMeters,
    );
    final p = Cardio.paceSecs(set.secs, set.meters);
    if (p == null) return said;
    final time = spoken(l10n, secs: p, meters: null, inMeters: inMeters);
    return '$said, ${l10n.cardioSpokenPace(time)}';
  }

  /// The parts of one round: "5 km · 29:40", one of them, or null for
  /// neither.
  static String? values(
    AppLocalizations l10n, {
    required int? secs,
    required int? meters,
    required bool inMeters,
  }) {
    final parts = [
      if (meters != null) distance(l10n, meters, inMeters: inMeters),
      if (secs != null) WorkoutFormat.ltr(clock(secs)),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// One logged set: "5 km · 29:40"; "Done" for a bare set of an old app.
  static String result(
    AppLocalizations l10n,
    LoggedSet set, {
    required bool inMeters,
  }) =>
      values(l10n, secs: set.secs, meters: set.meters, inMeters: inMeters) ??
      l10n.cardioDone;

  static String results(
    AppLocalizations l10n,
    List<LoggedSet> sets, {
    required bool inMeters,
  }) => sets.map((s) => result(l10n, s, inMeters: inMeters)).join(', ');

  /// What a screen reader says: "29 minutes 40 seconds, 5 kilometres".
  static String spoken(
    AppLocalizations l10n, {
    required int? secs,
    required int? meters,
    required bool inMeters,
  }) {
    final time = secs == null
        ? null
        : [
            if (secs >= 3600) l10n.cardioSpokenHours(secs ~/ 3600),
            if (secs % 3600 >= 60) l10n.cardioSpokenMinutes(secs % 3600 ~/ 60),
            if (secs % 60 > 0 || secs == 0) l10n.cardioSpokenSeconds(secs % 60),
          ].join(' ');
    final distance = meters == null
        ? null
        : inMeters
        ? l10n.cardioSpokenMeters(meters)
        : l10n.cardioSpokenKm(
            meters % 1000 == 0
                ? meters ~/ 1000
                : num.parse(number(meters, inMeters: false)),
          );
    return [?time, ?distance].join(', ');
  }
}

/// The logged [sets] of [exercise] on one line: cardio results, or weights and
/// reps. Never "0×1" for cardio.
String setsText(
  AppLocalizations l10n,
  Exercise exercise,
  List<LoggedSet> sets,
) => exercise.isCardio || sets.any((s) => s.isCardio)
    ? CardioFormat.results(l10n, sets, inMeters: exercise.inMeters)
    : WorkoutFormat.ltr(WorkoutFormat.sets(sets, exercise.unit));

/// The plan's target of [exercise]: "3×12", "2×6–10" or the cardio target.
String targetText(AppLocalizations l10n, Exercise exercise) => exercise.isCardio
    ? CardioFormat.target(l10n, exercise)
    : WorkoutFormat.ltr(
        WorkoutFormat.target(
          exercise.targetSets,
          exercise.targetReps,
          exercise.repsTop,
        ),
      );

/// [setsText] as a screen reader should say it (cardio in words); null for
/// strength, whose text reads as it is.
String? spokenSets(
  AppLocalizations l10n,
  Exercise exercise,
  List<LoggedSet> sets,
) => exercise.isCardio || sets.any((s) => s.isCardio)
    ? sets
          .map(
            (s) => s.isCardio
                ? CardioFormat.spoken(
                    l10n,
                    secs: s.secs,
                    meters: s.meters,
                    inMeters: exercise.inMeters,
                  )
                : l10n.cardioDone,
          )
          .join(', ')
    : null;

/// [targetText] as a screen reader should say it; null for strength.
String? spokenTarget(AppLocalizations l10n, Exercise exercise) {
  if (!exercise.isCardio) return null;
  String say({int? secs, int? meters}) => CardioFormat.spoken(
    l10n,
    secs: secs,
    meters: meters,
    inMeters: exercise.inMeters,
  );
  final secs = exercise.targetSecs;
  final meters = exercise.targetMeters;
  final one = secs != null && meters != null
      ? l10n.cardioWithin(say(meters: meters), say(secs: secs))
      : say(secs: secs, meters: meters);
  return exercise.targetSets > 1 ? '${exercise.targetSets} × $one' : one;
}
