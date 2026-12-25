// The coach's "reps left" target (docs/designs/set_effort.md), shown with or
// without the set_effort flag.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/plan_day_view.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/coach_card.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../../helpers/pump_app.dart';

const _squat = Exercise(
  id: 'squat',
  name: LocalizedName(ar: 'سكوات', en: 'Squat'),
  targetReps: 5,
);

Exercise _with(Map<String, Object?> coach) =>
    Exercise.fromJson({..._squat.toJson(), ...coach});

void main() {
  test('the plan line reads "3×5 · 2 left", before the weight', () {
    final ar = lookupAppLocalizations(const Locale('ar'));
    expect(
      planExerciseDetail(l10nEn, _with({'target_rir': 2})),
      contains('2 left'),
    );
    expect(planExerciseDetail(l10nEn, _squat), isNot(contains('left')));
    final both = planExerciseDetail(
      l10nEn,
      _with({'target_rir': 5, 'target_weight': 100}),
    );
    expect(both.indexOf('5+ left'), lessThan(both.indexOf('100 kg')));
    expect(
      planExerciseDetail(ar, _with({'target_rir': 2})),
      contains('فاضل 2'),
    );
  });

  for (final (weight, rir, text) in [
    (60.0, 2, 'Target: 60 kg, 2 left'),
    (null, 2, 'Target: 2 left'),
    (null, 0, 'Target: 0 left'),
    (60.0, null, 'Target: 60 kg'),
  ]) {
    testWidgets('the coach card: $text', (tester) async {
      await tester.pumpApp(
        CoachCard(
          note: null,
          targetWeight: weight,
          targetRir: rir,
          unit: ExerciseUnit.kg,
          isCoachSpace: true,
        ),
      );
      expect(find.text(text), findsOneWidget);
    });
  }
}
