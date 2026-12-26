import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_format.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_home.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "Nutrition" under the next workout, with today's state.
class NutritionHomeCard extends StatelessWidget {
  const new({required this.home, required this.onTap, super.key});

  final NutritionHome home;
  final VoidCallback onTap;

  static String status(AppLocalizations l10n, NutritionHome home) {
    if (!home.hasTargets) return l10n.nutritionSetTitle;
    final water = home.waterMl == null
        ? null
        : NutritionFormat.litres(home.waterMl!);
    final total = home.mealsTotal;
    if (total != null) {
      final meals = l10n.nutritionHomeMeals(home.mealsDone!, total);
      return water == null ? meals : l10n.nutritionHomeMealsWater(meals, water);
    }
    final answer = home.answer;
    if (answer == null) {
      return water == null
          ? l10n.nutritionHowToday
          : l10n.nutritionHomeWaterOnly(water);
    }
    final said = NutritionFormat.answer(l10n, answer, today: true);
    return water == null ? said : l10n.nutritionHomeWater(said, water);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final line = status(l10n, home);
    return Semantics(
      button: true,
      label: '${l10n.nutritionTitle}. $line',
      onTap: onTap,
      excludeSemantics: true,
      child: AppCard(
        child: InkWell(
          key: const Key('home_nutrition_card'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppDimens.radiusLg),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppDimens.minTouchTarget,
            ),
            child: Row(
              spacing: AppDimens.sm2,
              children: [
                Container(
                  width: AppDimens.scaled(52),
                  height: AppDimens.scaled(52),
                  decoration: BoxDecoration(
                    color: palette.brandTint,
                    borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                  ),
                  child: Icon(
                    AdaptiveIcons.nutrition(context),
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.nutritionTitle,
                        style: AppTextStyles.title.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                      Text(
                        line,
                        style: AppTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  AdaptiveIcons.forward(context),
                  color: palette.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
