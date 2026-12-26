import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_meal.dart';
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

const sampleMacros = NutritionMacros(protein: 55, carbs: 72, fat: 23);

const sampleMeals = [
  NutritionMeal(
    id: 'm1',
    name: 'Breakfast',
    options: [
      NutritionOption(
        id: 'o1',
        name: 'Eggs and foul',
        foods: '3 eggs, foul 150 g, 1 baladi bread',
        macros: NutritionMacros(protein: 30, carbs: 45, fat: 20),
      ),
    ],
  ),
  NutritionMeal(
    id: 'm2',
    name: 'Lunch',
    options: [
      NutritionOption(
        id: 'o1',
        name: 'Chicken and rice',
        foods: 'Grilled chicken 180 g, rice 200 g, salad',
        macros: sampleMacros,
      ),
      NutritionOption(
        id: 'o2',
        name: 'Koshary, small',
        foods: 'Koshary 350 g, 2 boiled eggs, salad',
        macros: NutritionMacros(protein: 32, carbs: 100, fat: 20),
      ),
      NutritionOption(id: 'o3', name: 'Kofta and bread'),
    ],
  ),
  NutritionMeal(
    id: 'm3',
    name: 'سناك',
    options: [NutritionOption(id: 'o1', name: 'زبادي يوناني وموزة')],
  ),
  NutritionMeal(
    id: 'm4',
    name: 'Dinner',
    options: [
      NutritionOption(
        id: 'o1',
        name: 'Tuna and potato',
        foods: 'Tuna 1 can, potato 250 g, vegetables',
      ),
      NutritionOption(id: 'o2', name: 'Cheese and bread'),
    ],
  ),
];

const mealPlanSample = NutritionPlan(
  membershipId: 'cm1',
  targets: sampleTargets,
  version: 2,
  seenVersion: 2,
  meals: sampleMeals,
);

/// Today with breakfast and lunch ticked.
NutritionDay mealDay({
  String day = '2026-12-20',
  Map<String, String> meals = const {'m1': 'o1', 'm2': 'o1'},
  NutritionAnswer? answer = NutritionAnswer.partly,
  int? waterMl = 1500,
}) => NutritionDay(
  membershipId: 'cm1',
  day: day,
  answer: answer,
  waterMl: waterMl,
  meals: meals,
  mealsTotal: 4,
  updatedAt: DateTime.utc(2026, 12, 20),
);

AsyncValue<NutritionData> loaded(NutritionData data) => AsyncData(data);
