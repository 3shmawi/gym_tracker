import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:meta/meta.dart';

/// The one-time code the front desk makes to link a gym card to an Azm
/// account (docs/designs/gym_desk.md §6.14): 6 characters of the invite
/// alphabet, valid 24 hours, used once.
///
/// Typed or scanned text is untrusted: it is only sent after [tryParse]
/// accepted it. A scanned QR may hold the bare code and nothing else (no
/// link, no join URL), so a poster cannot steer the app.
@immutable
class LinkCode {
  const new _(this.value);

  static const length = 6;
  static const _maxScanLength = 32;

  static final _valid = RegExp('^[${InviteCode.alphabet}]{$length}\$');
  static final _ascii = RegExp(r'^[A-Za-z0-9]+$');

  /// Always 6 characters of the alphabet, upper case.
  final String value;

  /// [raw] cleaned and checked, or null. Spaces around it are ignored and
  /// case does not matter. Non-ASCII text is refused before upper-casing, so
  /// "ß" or "ſ" can never fold into a letter.
  static LinkCode? tryParse(String? raw) {
    if (raw == null) return null;
    final text = raw.trim();
    if (text.length != length || !_ascii.hasMatch(text)) return null;
    final code = text.toUpperCase();
    return _valid.hasMatch(code) ? LinkCode._(code) : null;
  }

  /// The code in a scanned QR: the bare code only.
  static LinkCode? fromScan(String? raw) {
    if (raw == null || raw.length > _maxScanLength) return null;
    return tryParse(raw);
  }

  /// What a person may type: letters and digits of the alphabet, upper-cased,
  /// at most [length] characters.
  static String clean(String input) =>
      InviteCode.clean(input, maxLength: length);

  @override
  bool operator ==(Object other) => other is LinkCode && other.value == value;

  @override
  int get hashCode => value.hashCode;

  /// Never print a code in a log: this is deliberately not the value.
  @override
  String toString() => 'LinkCode(***)';
}
