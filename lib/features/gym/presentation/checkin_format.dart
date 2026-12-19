import 'dart:ui' show TextDirection;

import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show DateFormat;

/// Words and dates of the check-in screens.
abstract final class CheckinFormat {
  /// The word of a mood (1 very bad … 5 great).
  static String mood(AppLocalizations l10n, int value) => switch (value) {
    1 => l10n.checkinMood1,
    2 => l10n.checkinMood2,
    3 => l10n.checkinMood3,
    4 => l10n.checkinMood4,
    _ => l10n.checkinMood5,
  };

  /// "Friday": the weekday of a calendar date.
  static String weekday(AppLocalizations l10n, DateTime date) =>
      DateFormat.EEEE(l10n.localeName).format(date);

  /// "Dec 12", with Western digits like every number in the app.
  static String day(AppLocalizations l10n, DateTime date) =>
      (DateFormat.MMMd(l10n.localeName)..useNativeDigits = false).format(date);

  /// The direction of a text a coach wrote: right to left when its first
  /// letter is Arabic or Hebrew, else left to right.
  static TextDirection directionOf(String text) {
    for (final c in text.runes) {
      if ((c >= 0x0590 && c <= 0x08ff) ||
          (c >= 0xfb1d && c <= 0xfdff) ||
          (c >= 0xfe70 && c <= 0xfeff)) {
        return TextDirection.rtl;
      }
      final isLatin =
          (c >= 0x41 && c <= 0x5a) ||
          (c >= 0x61 && c <= 0x7a) ||
          (c >= 0xc0 && c <= 0x24f) ||
          (c >= 0x370 && c <= 0x58f);
      if (isLatin) return TextDirection.ltr;
    }
    return TextDirection.ltr;
  }

  /// The line of the coach card row for [state] at [now].
  static String cardLine(
    AppLocalizations l10n,
    CheckinState state,
    DateTime now,
  ) {
    final due = weekday(l10n, state.due);
    final until = weekday(l10n, state.closesOn);
    return switch (state.phaseAt(now)) {
      _ when state.submitted => l10n.checkinRowSent,
      CheckinPhase.open => l10n.checkinRowOpenNow(until),
      CheckinPhase.notYet => l10n.checkinRowDue(due),
      // Missed or past: the next one opens on the same weekday.
      CheckinPhase.closed => l10n.checkinRowOpens(due),
    };
  }
}
