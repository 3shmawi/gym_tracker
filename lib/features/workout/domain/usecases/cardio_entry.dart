import 'package:gym_tracker/core/text/latin_digits.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';

/// Why a typed cardio value can't be saved. Never carries the text.
enum CardioEntryProblem { empty, notANumber, tooPrecise, outOfRange }

/// The outcome of reading typed text: a value or a problem.
typedef CardioNumber = ({int? value, CardioEntryProblem? problem});

/// Reads a typed time or distance (docs/designs/cardio_logging.md, "Typing").
/// Western and Arabic digits; nothing here throws.
abstract final class CardioEntry {
  /// Longer text than any real value is refused unread.
  static const _maxLength = 12;

  static final _whole = RegExp(r'^[0-9]+$');
  static final _decimal = RegExp(r'^[0-9]+(\.[0-9]*)?$');

  static CardioNumber _fail(CardioEntryProblem problem) =>
      (value: null, problem: problem);

  /// Kilometres with at most 2 decimals, as metres.
  static CardioNumber km(String raw) {
    final text = latinNumber(raw.trim());
    if (text.isEmpty) return _fail(CardioEntryProblem.empty);
    if (text.length > _maxLength) return _fail(CardioEntryProblem.outOfRange);
    if (!_decimal.hasMatch(text)) return _fail(CardioEntryProblem.notANumber);
    final dot = text.indexOf('.');
    if (dot >= 0 && text.length - dot - 1 > 2) {
      return _fail(CardioEntryProblem.tooPrecise);
    }
    return _meters((double.parse(text) * 100).round() * 10);
  }

  /// Whole metres. No decimal mark, so "1,000" is refused and never read as 1.
  static CardioNumber meters(String raw) {
    final text = latinNumber(raw.trim());
    if (text.isEmpty) return _fail(CardioEntryProblem.empty);
    if (text.length > _maxLength) return _fail(CardioEntryProblem.outOfRange);
    if (!_whole.hasMatch(text)) return _fail(CardioEntryProblem.notANumber);
    return _meters(int.parse(text));
  }

  static CardioNumber _meters(int m) => m < 1 || m > CardioLimits.maxMeters
      ? _fail(CardioEntryProblem.outOfRange)
      : (value: m, problem: null);

  /// Seconds from the three fields; an empty one counts as 0. Seconds up to
  /// 59; minutes up to 59 with hours, else up to 600.
  static CardioNumber time({
    String hours = '',
    String minutes = '',
    String seconds = '',
  }) {
    final texts = [
      for (final raw in [hours, minutes, seconds]) latinNumber(raw.trim()),
    ];
    if (texts.every((t) => t.isEmpty)) return _fail(CardioEntryProblem.empty);
    final values = <int>[];
    for (final t in texts) {
      if (t.isEmpty) {
        values.add(0);
        continue;
      }
      if (t.length > _maxLength) return _fail(CardioEntryProblem.outOfRange);
      if (!_whole.hasMatch(t)) return _fail(CardioEntryProblem.notANumber);
      values.add(int.parse(t));
    }
    final [h, m, s] = values;
    if (s > 59 || m > (h > 0 ? 59 : 600) || h > 10) {
      return _fail(CardioEntryProblem.outOfRange);
    }
    final total = h * 3600 + m * 60 + s;
    return total < 1 || total > CardioLimits.maxSecs
        ? _fail(CardioEntryProblem.outOfRange)
        : (value: total, problem: null);
  }
}
