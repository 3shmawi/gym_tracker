import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:meta/meta.dart';

/// The gym's check-in code, printed by the owner as a QR that holds
/// `azm-checkin:<code>` (docs/designs/gym_desk.md §6.14). It is not a URL:
/// no deep link opens it, only the in-app scanner reads it.
///
/// Only the exact prefix and 16 characters of the alphabet are accepted;
/// anything else is "not the gym's check-in code" and is never sent.
@immutable
class CheckinCode {
  const new _(this.value);

  static const prefix = 'azm-checkin:';
  static const length = 16;
  static const _maxScanLength = 64;

  static final _valid = RegExp('^[${InviteCode.alphabet}]{$length}\$');

  /// The 16 characters, as the server expects them.
  final String value;

  /// The code in a scanned QR text, or null for everything else.
  static CheckinCode? fromScan(String? raw) {
    if (raw == null || raw.length > _maxScanLength) return null;
    if (!raw.startsWith(prefix)) return null;
    final code = raw.substring(prefix.length);
    return _valid.hasMatch(code) ? CheckinCode._(code) : null;
  }

  @override
  bool operator ==(Object other) =>
      other is CheckinCode && other.value == value;

  @override
  int get hashCode => value.hashCode;

  /// Never print a code in a log: this is deliberately not the value.
  @override
  String toString() => 'CheckinCode(***)';
}
