/// Calendar dates of nutrition days ('YYYY-MM-DD', the phone's own date).
library;

/// How many days can be edited: today and the 6 before.
const nutritionEditableDays = 7;

/// The calendar date [time] shows (give a local time for the phone's date).
String nutritionDayOf(DateTime time) =>
    '${'${time.year}'.padLeft(4, '0')}-'
    '${'${time.month}'.padLeft(2, '0')}-'
    '${'${time.day}'.padLeft(2, '0')}';

/// Today first, then the 6 days before. Counted on the calendar (in UTC,
/// where every day has 24 hours), so a clock change can't skip or repeat one.
List<String> editableNutritionDays(DateTime now) => [
  for (var back = 0; back < nutritionEditableDays; back++)
    nutritionDayOf(DateTime.utc(now.year, now.month, now.day - back)),
];

final _day = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');

/// Whether [day] is a real calendar date written 'YYYY-MM-DD'.
bool isNutritionDay(String day) {
  if (!_day.hasMatch(day)) return false;
  final date = DateTime.utc(
    int.parse(day.substring(0, 4)),
    int.parse(day.substring(5, 7)),
    int.parse(day.substring(8, 10)),
  );
  return nutritionDayOf(date) == day;
}
