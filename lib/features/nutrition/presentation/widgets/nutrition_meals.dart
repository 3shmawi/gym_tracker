import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_meal.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The coach's words: plain text in its own direction (no links), lined up
/// with the screen's start.
class _Plain extends StatelessWidget {
  const new(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textDirection: NutritionFormat.directionOf(text),
    textAlign: Directionality.of(context) == TextDirection.rtl
        ? TextAlign.right
        : TextAlign.left,
    style: style,
  );
}

/// A name and its calories on one line, the name taking what is left.
class _NameAndKcal extends StatelessWidget {
  const new({required this.name, required this.macros, required this.hide});

  final String name;
  final NutritionMacros? macros;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final macros = this.macros;
    final title = _Plain(
      name,
      style: AppTextStyles.title.copyWith(color: palette.textPrimary),
    );
    if (hide || macros == null) return title;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppDimens.sm,
      children: [
        title,
        Text(
          l10n.nutritionKcalValue(NutritionFormat.number(macros.shownKcal)),
          style: AppTextStyles.label.copyWith(color: palette.textSecondary),
        ),
      ],
    );
  }
}

/// "Today's meals, 2 of 4": one tick per meal, and "I didn't follow it".
class NutritionMealsCard extends StatelessWidget {
  const new({
    required this.data,
    required this.onTick,
    required this.onOptions,
    required this.onNotFollowed,
    super.key,
  });

  final NutritionData data;
  final ValueChanged<String> onTick;

  /// Opens the options of one meal.
  final ValueChanged<String> onOptions;
  final VoidCallback onNotFollowed;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final meals = data.meals;
    final ticks = data.ticks;
    final done = ticks.length;
    final notFollowed = data.day?.answer == NutritionAnswer.notFollowed;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Semantics(
            header: true,
            child: Text(
              data.isToday
                  ? l10n.nutritionMealsToday(done, meals.length)
                  : l10n.nutritionMealsDay(
                      NutritionFormat.weekday(l10n, data.selected),
                      done,
                      meals.length,
                    ),
              key: const Key('nutrition_meals_title'),
              style: AppTextStyles.title.copyWith(color: palette.textPrimary),
            ),
          ),
          for (final meal in meals)
            _MealRow(
              meal: meal,
              option: data.optionOf(meal),
              ticked: ticks.containsKey(meal.id),
              hide: data.hideCalories,
              onTick: () => onTick(meal.id),
              onOptions: () => onOptions(meal.id),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppChoiceChip(
              key: const Key('nutrition_not_followed'),
              label: data.isToday
                  ? l10n.nutritionNotFollowedToday
                  : l10n.nutritionNotFollowedDay,
              selected: notFollowed,
              onTap: onNotFollowed,
            ),
          ),
          Text(
            l10n.nutritionEditHint,
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _MealRow extends StatelessWidget {
  const new({
    required this.meal,
    required this.option,
    required this.ticked,
    required this.hide,
    required this.onTick,
    required this.onOptions,
  });

  final NutritionMeal meal;

  /// The option the row shows.
  final NutritionOption option;
  final bool ticked;
  final bool hide;
  final VoidCallback onTick;
  final VoidCallback onOptions;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final primary = Theme.of(context).colorScheme.primary;
    final foods = option.foods;
    final several = meal.options.length > 1;
    final detail = AppTextStyles.body.copyWith(color: palette.textSecondary);
    final name = '\u2068${meal.name}\u2069';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppDimens.sm2,
      children: [
        Semantics(
          button: true,
          selected: ticked,
          label: ticked
              ? l10n.nutritionMealTicked(name)
              : l10n.nutritionMealNotTicked(name),
          onTap: onTick,
          excludeSemantics: true,
          child: InkResponse(
            key: Key('nutrition_meal_tick_${meal.id}'),
            onTap: onTick,
            radius: AppDimens.minTouchTarget / 2,
            child: Container(
              width: AppDimens.minTouchTarget,
              height: AppDimens.minTouchTarget,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ticked ? palette.brand : null,
                border: Border.all(
                  color: ticked ? palette.brand : palette.textSecondary,
                  width: 2,
                ),
              ),
              child: ticked
                  ? Icon(AdaptiveIcons.check(context), color: palette.onBrand)
                  : null,
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppDimens.xs,
            children: [
              SizedBox(
                width: double.infinity,
                child: _NameAndKcal(
                  name: meal.name,
                  macros: option.macros,
                  hide: hide,
                ),
              ),
              if (several || foods == null)
                _Plain(
                  option.name,
                  style: foods == null
                      ? detail
                      : detail.copyWith(color: palette.textPrimary),
                ),
              if (foods != null) _Plain(foods, style: detail),
              if (several)
                TextButton(
                  key: Key('nutrition_meal_options_${meal.id}'),
                  onPressed: onOptions,
                  style: TextButton.styleFrom(
                    foregroundColor: primary,
                    padding: EdgeInsets.zero,
                    alignment: AlignmentDirectional.centerStart,
                    minimumSize: const Size(
                      AppDimens.minTouchTarget,
                      AppDimens.minTouchTarget,
                    ),
                  ),
                  child: Text(
                    l10n.nutritionOtherOptions(meal.options.length - 1),
                    style: AppTextStyles.body.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The options of one meal. Pops the id of the option to tick.
class NutritionOptionSheet extends StatefulWidget {
  const new({
    required this.meal,
    required this.selected,
    required this.coach,
    required this.hideCalories,
    super.key,
  });

  final NutritionMeal meal;

  /// The id of the option picked when the sheet opens.
  final String selected;

  /// The coach's name as shown.
  final String coach;
  final bool hideCalories;

  @override
  State<NutritionOptionSheet> createState() => _NutritionOptionSheetState();
}

class _NutritionOptionSheetState extends State<NutritionOptionSheet> {
  late String _picked = widget.selected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final meal = widget.meal;
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        0,
        AppDimens.md,
        AppDimens.lg + context.bottomInset,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Semantics(
            header: true,
            child: _Plain(
              meal.name,
              style: AppTextStyles.headline.copyWith(
                color: palette.textPrimary,
              ),
            ),
          ),
          Text(
            l10n.nutritionOptionsIntro(widget.coach),
            style: AppTextStyles.body.copyWith(color: palette.textSecondary),
          ),
          for (final option in meal.options)
            _OptionRow(
              key: Key('nutrition_option_${option.id}'),
              option: option,
              selected: option.id == _picked,
              hide: widget.hideCalories,
              onTap: () => setState(() => _picked = option.id),
            ),
          AppPrimaryButton(
            key: const Key('nutrition_option_tick'),
            label: l10n.nutritionTickMeal('\u2068${meal.name}\u2069'),
            onPressed: () => Navigator.of(context).pop(_picked),
          ),
        ],
      ),
    );
  }
}

class _OptionRow extends StatelessWidget {
  const new({
    required this.option,
    required this.selected,
    required this.hide,
    required this.onTap,
    super.key,
  });

  final NutritionOption option;
  final bool selected;
  final bool hide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final radius = BorderRadius.circular(AppDimens.radiusLg);
    final macros = option.macros;
    final foods = option.foods;
    return MergeSemantics(
      child: Semantics(
        button: true,
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: Material(
          color: selected ? palette.brandTint : palette.surfaceSolid,
          borderRadius: radius,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Container(
              constraints: const BoxConstraints(
                minHeight: AppDimens.minTouchTarget,
              ),
              padding: EdgeInsetsDirectional.all(AppDimens.sm2),
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: selected ? palette.brand : palette.fillSubtle,
                  width: 2,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppDimens.sm2,
                children: [
                  AppRadioMark(selected: selected),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: AppDimens.xs,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: _NameAndKcal(
                            name: option.name,
                            macros: macros,
                            hide: hide,
                          ),
                        ),
                        if (foods != null)
                          _Plain(
                            foods,
                            style: AppTextStyles.body.copyWith(
                              color: palette.textPrimary,
                            ),
                          ),
                        if (macros != null && !hide)
                          Text(
                            l10n.nutritionOptionMacros(
                              NutritionFormat.number(macros.protein),
                              NutritionFormat.number(macros.carbs),
                              NutritionFormat.number(macros.fat),
                            ),
                            style: AppTextStyles.caption.copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
