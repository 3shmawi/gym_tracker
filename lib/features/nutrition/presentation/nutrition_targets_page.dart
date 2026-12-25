import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/router/route_up.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_targets_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_targets_view.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/nutrition/targets`: the person sets their own targets.
class NutritionTargetsPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(nutritionTargetsControllerProvider.notifier);
    return NutritionTargetsView(
      state: ref.watch(nutritionTargetsControllerProvider),
      onRetry: () => unawaited(controller.retry()),
      onSave: (targets) async {
        final failure = await controller.save(targets);
        if (failure == null && context.mounted) {
          AppToast.show(
            context.l10n.nutritionSaved,
            direction: Directionality.of(context),
          );
          context.backTo(AppRoutes.nutrition);
        }
        return failure;
      },
    );
  }
}
