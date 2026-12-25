import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_controller.dart';

const sampleTargets = NutritionTargets(
  protein: 160,
  carbs: 220,
  fat: 65,
  waterMl: 3000,
);

const coachPlanSample = NutritionPlan(
  membershipId: 'cm1',
  targets: sampleTargets,
  version: 2,
  seenVersion: 2,
  note: 'Protein at every meal. Drink before you feel thirsty.',
);

final List<String> sampleDays = [for (var i = 14; i <= 20; i++) '2026-12-$i'];

NutritionDay sampleDay(String day, {NutritionAnswer? answer, int? waterMl}) =>
    NutritionDay(
      membershipId: 'cm1',
      day: day,
      answer: answer,
      waterMl: waterMl,
      updatedAt: DateTime.utc(2026, 12, 20),
    );

/// A week with every mark on the strip.
final Map<String, NutritionDay> sampleWeek = {
  for (final d in [
    sampleDay('2026-12-14', answer: NutritionAnswer.followed),
    sampleDay('2026-12-15', answer: NutritionAnswer.followed),
    sampleDay('2026-12-16', answer: NutritionAnswer.partly),
    sampleDay('2026-12-17', answer: NutritionAnswer.notFollowed),
    sampleDay('2026-12-19', answer: NutritionAnswer.followed),
    sampleDay('2026-12-20', answer: NutritionAnswer.followed, waterMl: 1500),
  ])
    d.day: d,
};

NutritionData nutritionData({
  bool coach = true,
  NutritionPlan? plan = coachPlanSample,
  bool noPlan = false,
  Map<String, NutritionDay>? byDay,
  String selected = '2026-12-20',
  bool shared = true,
  bool hide = false,
  String coachGym = 'Omar',
}) => NutritionData(
  membershipId: coach ? 'cm1' : null,
  coachGym: coach ? coachGym : null,
  plan: noPlan ? null : plan,
  days: sampleDays,
  byDay: byDay ?? sampleWeek,
  selected: selected,
  share: coach && shared
      ? const NutritionShare(membershipId: 'cm1', since: '2026-12-15')
      : null,
  hideCalories: hide,
);

AsyncValue<NutritionData> loaded(NutritionData data) => AsyncData(data);
