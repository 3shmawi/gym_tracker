import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_week.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_dates.dart';

/// The first and last day a check-in due on [due] counts: the 7 days before
/// it, from the share's first day [since] on. Null when that is empty.
({String from, String to})? nutritionCheckinPeriod(DateTime due, String since) {
  String before(int days) =>
      nutritionDayOf(DateTime.utc(due.year, due.month, due.day - days));
  final week = before(7);
  final from = since.compareTo(week) > 0 ? since : week;
  final to = before(1);
  return from.compareTo(to) > 0 ? null : (from: from, to: to);
}

/// The counts the server will store (`private.checkin_nutrition`, migration
/// 0070), from the phone's [days] of that membership. Null for an empty
/// period, or with no plan and nothing answered. A day without an answer
/// (water only, or nothing) is not logged.
NutritionWeekCounts? nutritionCheckinWeek({
  required DateTime due,
  required String since,
  required List<NutritionDay> days,
  required bool hasPlan,
}) {
  final period = nutritionCheckinPeriod(due, since);
  if (period == null) return null;
  final answers = {
    for (final d in days)
      if (d.day.compareTo(period.from) >= 0 && d.day.compareTo(period.to) <= 0)
        d.day: d.answer,
  };
  int count(NutritionAnswer answer) =>
      answers.values.where((a) => a == answer).length;
  final followed = count(NutritionAnswer.followed);
  final partly = count(NutritionAnswer.partly);
  final notFollowed = count(NutritionAnswer.notFollowed);
  final answered = followed + partly + notFollowed;
  if (answered == 0 && !hasPlan) return null;
  final length =
      DateTime.parse('${period.to}T00:00:00Z')
          .difference(DateTime.parse('${period.from}T00:00:00Z'))
          .inDays +
      1;
  return NutritionWeekCounts(
    followed: followed,
    partly: partly,
    notFollowed: notFollowed,
    notLogged: length - answered,
  );
}
