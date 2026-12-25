import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_format.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_share_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "Share nutrition with my coach" on the coach's card in Profile.
class NutritionShareRow extends ConsumerWidget {
  const new({required this.membershipId, super.key});

  final String membershipId;

  Future<void> _set(BuildContext context, WidgetRef ref, bool on) async {
    final failure = await ref
        .read(nutritionShareControllerProvider(membershipId).notifier)
        .set(on: on);
    if (failure != null && context.mounted) {
      AppToast.show(
        failure.message(context.l10n),
        direction: Directionality.of(context),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final state = ref.watch(nutritionShareControllerProvider(membershipId));
    final since = state.share?.since;
    return AppSwitchRow(
      key: const Key('coach_nutrition_share_switch'),
      icon: AdaptiveIcons.nutrition(context),
      label: l10n.nutritionShareRow,
      detail: since == null
          ? l10n.nutritionShareOff
          : l10n.nutritionShareOn(NutritionFormat.shortDate(l10n, since)),
      value: since != null,
      onChanged: state.busy ? null : (on) => unawaited(_set(context, ref, on)),
    );
  }
}
