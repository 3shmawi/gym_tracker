import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/presentation/coaching_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_format.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_view.dart';
import 'package:gym_tracker/features/nutrition/presentation/widgets/nutrition_meals.dart';
import 'package:gym_tracker/features/nutrition/presentation/widgets/nutrition_sheets.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/nutrition` (behind the `nutrition` flag): the targets, how the day went
/// and the water.
class NutritionPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<NutritionPage> createState() => _NutritionPageState();
}

class _NutritionPageState extends ConsumerState<NutritionPage> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () =>
          unawaited(ref.read(nutritionControllerProvider.notifier).onResume()),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _say(AppFailure failure) => AppToast.show(
    failure.message(context.l10n),
    direction: Directionality.of(context),
  );

  Future<void> _wrote(Future<NutritionWrite> write) async {
    final result = await write;
    if (!mounted) return;
    if (result.failure case final failure?) return _say(failure);
    if (result.askShare) await _ask();
  }

  Future<void> _ask() async {
    final gym = ref.read(nutritionControllerProvider).value?.coachGym;
    if (gym == null) return;
    // Keeps the screen's state while the sheet is up.
    final controller = ref.read(nutritionControllerProvider.notifier);
    await showAppSheet<void>(
      context: context,
      builder: (_) => NutritionShareSheet(
        coach: NutritionFormat.coach(context.l10n, gym),
        onYes: controller.shareYes,
        onKeep: () => unawaited(controller.keepOnPhone()),
      ),
    );
  }

  Future<void> _options(NutritionData data) async {
    final controller = ref.read(nutritionControllerProvider.notifier);
    final change = await showAppSheet<bool>(
      context: context,
      builder: (_) => NutritionOptionsSheet(
        hideCalories: data.hideCalories,
        onHideCalories: ({required value}) async {
          final failure = await controller.setHideCalories(value: value);
          if (failure != null && mounted) _say(failure);
          return failure == null;
        },
        canChangeTargets: !data.fromCoach,
      ),
    );
    if ((change ?? false) && mounted) {
      await context.push<void>(AppRoutes.nutritionTargets);
    }
  }

  Future<void> _mealOptions(String mealId) async {
    final data = ref.read(nutritionControllerProvider).value;
    final meal = data?.meals.where((m) => m.id == mealId).firstOrNull;
    final gym = data?.coachGym;
    if (data == null || meal == null || gym == null) return;
    final controller = ref.read(nutritionControllerProvider.notifier);
    final picked = await showAppSheet<String>(
      context: context,
      builder: (_) => NutritionOptionSheet(
        meal: meal,
        selected: data.optionOf(meal).id,
        coach: NutritionFormat.coach(context.l10n, gym),
        hideCalories: data.hideCalories,
      ),
    );
    if (picked != null && mounted) {
      await _wrote(controller.pickOption(mealId, picked));
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(nutritionControllerProvider.notifier);
    final state = ref.watch(nutritionControllerProvider);
    final messages = ref.watch(onlineCoachingEnabledProvider);
    final data = state.value;
    final membership = data?.membershipId;
    return NutritionView(
      state: state,
      onRetry: () => unawaited(controller.retry()),
      onSelectDay: controller.selectDay,
      onAnswer: (answer) => unawaited(_wrote(controller.answer(answer))),
      onWater: (delta) => unawaited(_wrote(controller.addWater(delta))),
      onTickMeal: (id) => unawaited(_wrote(controller.toggleMeal(id))),
      onMealOptions: (id) => unawaited(_mealOptions(id)),
      onNotFollowed: () => unawaited(_wrote(controller.toggleNotFollowed())),
      onGotIt: () => unawaited(controller.gotIt()),
      onOptions: data == null ? null : () => unawaited(_options(data)),
      onSetTargets: () =>
          unawaited(context.push<void>(AppRoutes.nutritionTargets)),
      onMessageCoach: messages && membership != null
          ? () => unawaited(
              context.push<void>(AppRoutes.coachMessages(membership)),
            )
          : null,
    );
  }
}
