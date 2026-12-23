import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:meta/meta.dart';

/// What a cardio target or round may hold (docs/designs/cardio_logging.md);
/// the server's rules (migration 0067) use the same.
abstract final class CardioLimits {
  /// 10 hours.
  static const maxSecs = 36000;

  /// 300 km.
  static const maxMeters = 300000;
}

/// What the plan asks of a cardio exercise: a time, a distance, or both
/// (then the time is the limit).
@immutable
class CardioTarget {
  const new({this.secs, this.meters, this.inMeters = false});

  final int? secs;
  final int? meters;
  final bool inMeters;

  /// At least one value, each within [CardioLimits].
  bool get isValid =>
      (secs != null || meters != null) &&
      (secs == null || (secs! >= 1 && secs! <= CardioLimits.maxSecs)) &&
      (meters == null || (meters! >= 1 && meters! <= CardioLimits.maxMeters));

  @override
  bool operator ==(Object other) =>
      other is CardioTarget &&
      other.secs == secs &&
      other.meters == meters &&
      other.inMeters == inMeters;

  @override
  int get hashCode => Object.hash(secs, meters, inMeters);

  @override
  String toString() => 'CardioTarget($secs, $meters, $inMeters)';
}

/// The rules of cardio results (pure).
abstract final class Cardio {
  /// Distances are the same when equal to the nearest 100 m; below 100 m,
  /// equal exactly.
  static int distanceKey(int meters) =>
      meters < 100 ? meters : ((meters + 50) ~/ 100) * 100;

  static bool sameDistance(int a, int b) => distanceKey(a) == distanceKey(b);

  /// Seconds per km, rounded; null under 100 m or when a value is missing.
  static int? paceSecs(int? secs, int? meters) {
    if (secs == null || meters == null || meters < 100) return null;
    return (secs * 1000 / meters).round();
  }

  /// Faster than 60 km/h: probably a typing mistake.
  static bool tooFast(int? secs, int? meters) =>
      secs != null && meters != null && meters * 3 > secs * 50;

  /// The longest distance; equal distances, the shorter time (a round with a
  /// time before one without); with no distance at all, the longest time.
  /// Null when no set is cardio.
  static LoggedSet? bestRound(List<LoggedSet> sets) {
    LoggedSet? best;
    for (final s in sets) {
      if (!s.isCardio) continue;
      if (best == null || _better(s, best)) best = s;
    }
    return best;
  }

  static bool _better(LoggedSet a, LoggedSet b) {
    final am = a.meters;
    final bm = b.meters;
    if (am != bm) return am != null && (bm == null || am > bm);
    final as = a.secs;
    final bs = b.secs;
    if (as == null) return false;
    if (bs == null) return true;
    return am == null ? as > bs : as < bs;
  }

  /// What the log panel starts with (the design's table "What is filled
  /// in"). [today] are this workout's sets of [e], [last] the sets of last
  /// time; [setNumber] is 1-based. The time limit of a distance is never
  /// filled in.
  static ({int? secs, int? meters}) filledIn(
    Exercise e, {
    required List<LoggedSet> today,
    required List<LoggedSet> last,
    required int setNumber,
  }) {
    final earlier = today.where((s) => s.isCardio).lastOrNull;
    if (earlier != null) return (secs: earlier.secs, meters: earlier.meters);
    final rounds = [
      for (final s in last)
        if (s.isCardio) s,
    ];
    final source = setNumber >= 1 && setNumber <= rounds.length
        ? rounds[setNumber - 1]
        : rounds.lastOrNull;
    final targetSecs = e.targetSecs;
    final targetMeters = e.targetMeters;
    if (targetMeters != null) {
      final sm = source?.meters;
      return (
        secs: sm != null && sameDistance(sm, targetMeters)
            ? source?.secs
            : null,
        meters: targetMeters,
      );
    }
    return (
      secs: targetSecs,
      meters: source != null && source.secs == targetSecs
          ? source.meters
          : null,
    );
  }
}
