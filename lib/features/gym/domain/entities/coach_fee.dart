import 'package:meta/meta.dart';

/// Where the coach's recorded date stands: paid up to it, or past it.
enum CoachFeePhase { paid, due }

/// The one thing the app knows about what a client owes their coach: the
/// date the coach recorded as paid until (`my_coach_fee`, migration 0062).
/// Never an amount, a method or a note: the server does not send them (D10,
/// docs/designs/online_coaching.md §6.4, §11.1).
@immutable
class CoachFeeStatus {
  const new({required this.paidUntil});

  /// Reads `{ok: true, paid_until}`. No date recorded is `null` (nothing to
  /// show). Anything of the wrong shape is a `FormatException`.
  static CoachFeeStatus? fromJson(Map<String, Object?> json) {
    if (json['ok'] != true) {
      throw const FormatException('my_coach_fee answer is not ok');
    }
    final raw = json['paid_until'];
    if (raw == null) return null;
    final date = _date(raw);
    if (date == null) throw const FormatException('unexpected paid_until');
    return CoachFeeStatus(paidUntil: date);
  }

  /// A calendar date (no zone): the last day that is covered.
  final DateTime paidUntil;

  /// [CoachFeePhase.paid] until the end of [paidUntil], then
  /// [CoachFeePhase.due]. [today] is the phone's local date.
  CoachFeePhase phaseAt(DateTime today) =>
      daysDueAt(today) == 0 ? CoachFeePhase.paid : CoachFeePhase.due;

  /// Days since [paidUntil] ended: 0 while paid, 1 the day after it.
  int daysDueAt(DateTime today) {
    final days = DateTime.utc(today.year, today.month, today.day)
        .difference(
          DateTime.utc(paidUntil.year, paidUntil.month, paidUntil.day),
        )
        .inDays;
    return days < 0 ? 0 : days;
  }

  @override
  bool operator ==(Object other) =>
      other is CoachFeeStatus && other.paidUntil == paidUntil;

  @override
  int get hashCode => paidUntil.hashCode;

  @override
  String toString() => 'CoachFeeStatus()';
}

/// A strict `YYYY-MM-DD` that is a real day; null for anything else.
DateTime? _date(Object? raw) {
  if (raw is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
    return null;
  }
  final parsed = DateTime.tryParse(raw);
  if (parsed == null || parsed.toIso8601String().substring(0, 10) != raw) {
    return null;
  }
  return DateTime(parsed.year, parsed.month, parsed.day);
}
