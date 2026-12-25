import 'dart:ui' show TextDirection;

import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' hide TextDirection;

/// Words and numbers of the nutrition screens. Numbers use Western digits,
/// like every number in the app, and stay left to right inside Arabic text.
abstract final class NutritionFormat {
  /// 2100 → "2,100".
  static String number(int value) =>
      WorkoutFormat.ltr(NumberFormat('#,##0', 'en').format(value));

  /// Millilitres as litres: 250 → "0.25", 1500 → "1.5", 3000 → "3".
  static String litresText(int ml) =>
      (ml / 1000).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  static String litres(int ml) => WorkoutFormat.ltr(litresText(ml));

  /// The direction of the coach's own words, whatever the screen's.
  static TextDirection? directionOf(String text) => Bidi.startsWithRtl(text)
      ? TextDirection.rtl
      : Bidi.startsWithLtr(text)
      ? TextDirection.ltr
      : null;

  /// The coach's name as the app shows it, kept in its own direction.
  static String coach(AppLocalizations l10n, String gymName) =>
      '\u2068${l10n.coachWorkspaceName(gymName)}\u2069';

  /// [today] picks "Not today"; an earlier day reads "Didn't follow".
  static String answer(
    AppLocalizations l10n,
    NutritionAnswer answer, {
    required bool today,
  }) => switch (answer) {
    NutritionAnswer.followed => l10n.nutritionFollowed,
    NutritionAnswer.partly => l10n.nutritionPartly,
    NutritionAnswer.notFollowed =>
      today ? l10n.nutritionNotToday : l10n.nutritionDidntFollow,
  };

  /// 'YYYY-MM-DD' as a date of the phone.
  static DateTime date(String day) => DateTime.parse(day);

  static String weekday(AppLocalizations l10n, String day) =>
      DateFormat.EEEE(l10n.localeName).format(date(day));

  static String shortWeekday(AppLocalizations l10n, String day) =>
      DateFormat.E(l10n.localeName).format(date(day));

  /// "Friday, December 25".
  static String fullDate(AppLocalizations l10n, String day) =>
      (DateFormat.MMMMEEEEd(
        l10n.localeName,
      )..useNativeDigits = false).format(date(day));

  /// "Dec 20".
  static String shortDate(AppLocalizations l10n, String day) =>
      (DateFormat.MMMd(
        l10n.localeName,
      )..useNativeDigits = false).format(date(day));
}
