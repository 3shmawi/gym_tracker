import 'dart:ui' show TextDirection;

import 'package:gym_tracker/features/gym/presentation/checkin_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show DateFormat;

/// Words and times of the message screens.
abstract final class MessageFormat {
  /// The direction of one message: right to left when its first letter is
  /// Arabic or Hebrew, else left to right. A thread mixes both languages, so
  /// each text gets its own direction, whatever the app's language is.
  static TextDirection directionOf(String text) =>
      CheckinFormat.directionOf(text);

  /// "14:05" / "2:05 PM" for today, "Dec 12, 2:05 PM" for another day, with
  /// Western digits like every number in the app. [at] is any instant.
  static String time(AppLocalizations l10n, DateTime at, DateTime now) {
    final local = at.toLocal();
    final today = now.toLocal();
    final sameDay =
        local.year == today.year &&
        local.month == today.month &&
        local.day == today.day;
    final format = sameDay
        ? DateFormat.jm(l10n.localeName)
        : DateFormat.MMMd(l10n.localeName).add_jm();
    return (format..useNativeDigits = false).format(local);
  }

  /// "Dec 12, 2026": a calendar day, for the end of the read-only window.
  static String day(AppLocalizations l10n, DateTime at) => (DateFormat.yMMMd(
    l10n.localeName,
  )..useNativeDigits = false).format(at.toLocal());
}
