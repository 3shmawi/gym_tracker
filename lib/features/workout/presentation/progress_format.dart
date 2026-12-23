import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_format.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart';

/// Shared formats for the progress screens.
abstract final class ProgressFormat {
  /// "Mon, Oct 20" / "الاثنين، 20 أكتوبر", with Western digits like every
  /// number in the app; "Today" for today.
  static String date(AppLocalizations l10n, DateTime date, DateTime now) {
    final d = date.toLocal();
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      return l10n.progressToday;
    }
    final format = d.year == now.year
        ? DateFormat.MMMEd(l10n.localeName)
        : DateFormat.yMMMEd(l10n.localeName);
    return (format..useNativeDigits = false).format(d);
  }

  /// A weight change as a badge: "↑ +2.5", "↓ −2.5" or "Same".
  static (String, AppTone) change(AppLocalizations l10n, double kg) {
    if (kg > 0) {
      return (WorkoutFormat.ltr('↑ +${WorkoutFormat.weight(kg)}'), AppTone.up);
    }
    if (kg < 0) {
      return (
        WorkoutFormat.ltr('↓ −${WorkoutFormat.weight(-kg)}'),
        AppTone.down,
      );
    }
    return (l10n.progressSame, AppTone.keep);
  }

  /// A cardio change as a badge: "0:30 faster", "↑ +1 km", "↓ −5:00" or
  /// "Same", with what a screen reader says instead. [inMeters] is the
  /// exercise's distance unit.
  static ({String label, String spoken, AppTone tone}) cardioChange(
    AppLocalizations l10n,
    CardioChange change, {
    required bool inMeters,
  }) {
    if (change.delta == 0) {
      return (
        label: l10n.progressSame,
        spoken: l10n.progressSame,
        tone: AppTone.keep,
      );
    }
    final up = change.isUp;
    final tone = up ? AppTone.up : AppTone.down;
    final amount = change.delta.abs();
    final distance = change.kind == CardioChangeKind.distance;
    final said = CardioFormat.spoken(
      l10n,
      secs: distance ? null : amount,
      meters: distance ? amount : null,
      inMeters: inMeters,
    );
    if (change.kind == CardioChangeKind.time) {
      final time = WorkoutFormat.ltr(CardioFormat.clock(amount));
      return (
        label: up ? l10n.cardioFaster(time) : l10n.cardioSlower(time),
        spoken: up ? l10n.cardioFaster(said) : l10n.cardioSlower(said),
        tone: tone,
      );
    }
    final sign = up ? '+' : '−';
    final arrow = up ? '↑' : '↓';
    // The sign stays with the number, also in "+5 كم".
    final plain = distance
        ? CardioFormat.number(amount, inMeters: inMeters)
        : CardioFormat.clock(amount);
    final number = WorkoutFormat.ltr('$sign$plain');
    final value = !distance
        ? number
        : inMeters
        ? l10n.cardioMeters(number)
        : l10n.cardioKm(number);
    return (
      label: CardioFormat.isolate('$arrow $value'),
      spoken: up ? l10n.cardioSpokenMore(said) : l10n.cardioSpokenLess(said),
      tone: tone,
    );
  }

  /// "52.5 kg", "plate 7", or "Reps only" / "Hold" (no weight to show).
  static String kg(
    AppLocalizations l10n,
    double weight, [
    ExerciseUnit unit = ExerciseUnit.kg,
  ]) => switch (unit) {
    ExerciseUnit.kg => l10n.weightKg(WorkoutFormat.weight(weight)),
    ExerciseUnit.plate => l10n.weightPlate(WorkoutFormat.weight(weight)),
    ExerciseUnit.reps => l10n.planUnitReps,
    ExerciseUnit.seconds => l10n.planUnitSeconds,
    // Cardio rows show results, never a weight.
    ExerciseUnit.cardio => l10n.kindCardio,
  };
}
