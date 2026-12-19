import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';

/// Why typed body data can't be saved. Never carries the data.
enum BodyEntryProblem {
  empty,
  notANumber,
  tooLong,
  notWhole,
  outOfRange,
  noMetric,
  noteTooLong,
  noteInvalid,
  dateTooEarly,
  dateInFuture,
}

/// The outcome of reading one typed number.
typedef BodyNumber = ({double? value, BodyEntryProblem? problem});

/// What a body entry may hold (the server's rules, migration 0055). Nothing
/// here throws.
abstract final class BodyEntryRules {
  static const maxDigits = 7;
  static const maxNoteLength = 200;
  static final earliest = DateTime.utc(2015);
  static const maxLiveEntries = 5000;

  static final _plain = RegExp(r'^[0-9]+(\.[0-9]+)?$');
  static final _control = RegExp(r'[\x00-\x1F\x7F-\x9F]');

  /// Typed text as a number: Western, Arabic-Indic and Eastern Arabic-Indic
  /// digits; `.`, `,` or `٫` as the decimal mark. No sign, exponent, NaN or
  /// Infinity, at most [maxDigits] digits.
  static BodyNumber parse(String raw) {
    final text = _latin(raw.trim());
    if (text.isEmpty) return (value: null, problem: BodyEntryProblem.empty);
    if (!_plain.hasMatch(text)) {
      return (value: null, problem: BodyEntryProblem.notANumber);
    }
    if (text.replaceAll('.', '').length > maxDigits) {
      return (value: null, problem: BodyEntryProblem.tooLong);
    }
    final value = double.tryParse(text);
    if (value == null || !value.isFinite) {
      return (value: null, problem: BodyEntryProblem.notANumber);
    }
    return (value: value, problem: null);
  }

  /// Typed text for [metric] in [units] as a stored metric value, checked
  /// against the metric's range after conversion.
  static BodyNumber parseMetric(
    BodyMetric metric,
    String raw, [
    BodyUnits units = BodyUnits.metric,
  ]) {
    final typed = parse(raw);
    final number = typed.value;
    if (number == null) return typed;
    if (metric.integer && number != number.truncateToDouble()) {
      return (value: null, problem: BodyEntryProblem.notWhole);
    }
    final stored = units.fromInput(metric, number);
    if (!metric.accepts(stored)) {
      return (value: null, problem: BodyEntryProblem.outOfRange);
    }
    return (value: stored, problem: null);
  }

  /// [raw] note cleaned: trimmed, null when empty.
  static String? cleanNote(String? raw) {
    final text = raw?.trim();
    return text == null || text.isEmpty ? null : text;
  }

  /// The problem with a note (already cleaned), or null.
  static BodyEntryProblem? checkNote(String? note) {
    if (note == null) return null;
    if (note.isEmpty || _control.hasMatch(note)) {
      return BodyEntryProblem.noteInvalid;
    }
    if (note.runes.length > maxNoteLength) return BodyEntryProblem.noteTooLong;
    return null;
  }

  /// The first problem with an entry about to be saved, or null.
  static BodyEntryProblem? check({
    required Map<BodyMetric, double> values,
    required DateTime measuredAt,
    required DateTime now,
    String? note,
  }) {
    if (values.isEmpty) return BodyEntryProblem.noMetric;
    for (final e in values.entries) {
      if (!e.key.accepts(e.value)) return BodyEntryProblem.outOfRange;
    }
    final at = measuredAt.toUtc();
    if (at.isBefore(earliest)) return BodyEntryProblem.dateTooEarly;
    if (at.isAfter(now.toUtc().add(const Duration(days: 1)))) {
      return BodyEntryProblem.dateInFuture;
    }
    return checkNote(note);
  }

  static String _latin(String text) {
    final out = StringBuffer();
    for (final c in text.runes) {
      if (c >= 0x0660 && c <= 0x0669) {
        out.writeCharCode(0x30 + c - 0x0660);
      } else if (c >= 0x06F0 && c <= 0x06F9) {
        out.writeCharCode(0x30 + c - 0x06F0);
      } else if (c == 0x2C || c == 0x066B) {
        out.write('.');
      } else {
        out.writeCharCode(c);
      }
    }
    return out.toString();
  }
}
