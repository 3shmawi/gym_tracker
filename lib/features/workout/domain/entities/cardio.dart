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

/// What a personal record is for: weight (strength), or one of the three
/// cardio ones.
enum RecordKind { weight, longestDistance, fastestTime, longestTime }

/// What moved between two best rounds.
enum CardioChangeKind {
  /// Time at the same distance, seconds: below 0 is faster.
  time,

  /// Distance, metres: above 0 is longer.
  distance,

  /// Time with no distance, seconds: above 0 is longer.
  duration,
}

/// The change of the best round from an earlier workout to a later one.
@immutable
class CardioChange {
  const new(this.kind, this.delta);

  final CardioChangeKind kind;

  /// Later minus earlier, in the unit of [kind].
  final int delta;

  /// Faster or longer.
  bool get isUp => kind == CardioChangeKind.time ? delta < 0 : delta > 0;

  @override
  bool operator ==(Object other) =>
      other is CardioChange && other.kind == kind && other.delta == delta;

  @override
  int get hashCode => Object.hash(kind, delta);

  @override
  String toString() => 'CardioChange(${kind.name}, $delta)';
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

  /// The record the rounds of [today] set over every round of [earlier]
  /// workouts (both of one exercise), or null. The first that fits: the
  /// longest distance, the fastest time at a distance, the longest time
  /// (only when no round ever had a distance). The first time is never one,
  /// and a tie is not one. Bare sets never count.
  static ({LoggedSet round, RecordKind kind})? record(
    List<LoggedSet> today,
    List<LoggedSet> earlier,
  ) {
    final now = [
      for (final s in today)
        if (s.isCardio) s,
    ];
    final before = [
      for (final s in earlier)
        if (s.isCardio) s,
    ];
    if (now.isEmpty || before.isEmpty) return null;
    final longest = bestRound(now)!;
    final meters = longest.meters;
    final beforeMeters = [for (final s in before) ?s.meters];
    if (meters != null &&
        beforeMeters.isNotEmpty &&
        beforeMeters.every((m) => distanceKey(meters) > distanceKey(m))) {
      return (round: longest, kind: RecordKind.longestDistance);
    }
    LoggedSet? fastest;
    for (final s in now) {
      final m = s.meters;
      final secs = s.secs;
      if (m == null || secs == null) continue;
      final times = [
        for (final b in before)
          if (b.meters != null && sameDistance(b.meters!, m)) ?b.secs,
      ];
      if (times.isEmpty || times.any((t) => secs >= t)) continue;
      // Two distances: the longer one.
      final further = fastest == null
          ? 1
          : distanceKey(m).compareTo(distanceKey(fastest.meters!));
      if (further > 0 || (further == 0 && secs < fastest!.secs!)) fastest = s;
    }
    if (fastest != null) return (round: fastest, kind: RecordKind.fastestTime);
    final secs = longest.secs;
    if (meters == null &&
        beforeMeters.isEmpty &&
        secs != null &&
        before.every((b) => secs > (b.secs ?? 0))) {
      return (round: longest, kind: RecordKind.longestTime);
    }
    return null;
  }

  /// From one best round to a later one: the time when both have the same
  /// distance, else the distance when both have one that differs, else the
  /// time when neither has a distance; null otherwise (and for the same
  /// distance without both times).
  static CardioChange? change(LoggedSet from, LoggedSet to) {
    final fm = from.meters;
    final tm = to.meters;
    final fs = from.secs;
    final ts = to.secs;
    if (fm != null && tm != null) {
      if (!sameDistance(fm, tm)) {
        return CardioChange(CardioChangeKind.distance, tm - fm);
      }
      return fs == null || ts == null
          ? null
          : CardioChange(CardioChangeKind.time, ts - fs);
    }
    if (fm != null || tm != null || fs == null || ts == null) return null;
    return CardioChange(CardioChangeKind.duration, ts - fs);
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
