import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_format.dart';
import 'package:gym_tracker/features/nutrition/presentation/widgets/nutrition_day_strip.dart';
import 'package:gym_tracker/features/nutrition/presentation/widgets/nutrition_meals.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The nutrition screen. Data and callbacks only.
class NutritionView extends StatelessWidget {
  const new({
    required this.state,
    required this.onRetry,
    required this.onSelectDay,
    required this.onAnswer,
    required this.onWater,
    required this.onGotIt,
    required this.onSetTargets,
    this.onOptions,
    this.onMessageCoach,
    this.onTickMeal,
    this.onMealOptions,
    this.onNotFollowed,
    super.key,
  });

  final AsyncValue<NutritionData> state;
  final VoidCallback onRetry;
  final ValueChanged<String> onSelectDay;
  final ValueChanged<NutritionAnswer> onAnswer;

  /// Millilitres to add (negative takes away).
  final ValueChanged<int> onWater;
  final VoidCallback onGotIt;
  final VoidCallback onSetTargets;

  /// The options button; null hides it.
  final VoidCallback? onOptions;

  /// "Message {coach}" (null: messages are not available).
  final VoidCallback? onMessageCoach;

  /// A plan with meals: tick one, open its options, "I didn't follow it".
  final ValueChanged<String>? onTickMeal;
  final ValueChanged<String>? onMealOptions;
  final VoidCallback? onNotFollowed;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppScaffold(
      title: l10n.nutritionTitle,
      actions: [
        if (onOptions != null)
          AppIconButton(
            key: const Key('nutrition_options'),
            tooltip: l10n.nutritionOptions,
            icon: AdaptiveIcons.more(context),
            onPressed: onOptions!,
          ),
      ],
      padBottom: false,
      body: switch (state) {
        AsyncData(:final value) => _body(context, value),
        AsyncError(:final error) => ErrorView(
          failure: error is AppFailure ? error : UnknownFailure(error),
          onRetry: onRetry,
        ),
        _ => const LoadingView(),
      },
    );
  }

  static String _footer(
    AppLocalizations l10n,
    NutritionData data,
    String? coach,
  ) {
    final share = data.share;
    final seen = share != null && coach != null
        ? l10n.nutritionShareSeen(
            coach,
            NutritionFormat.shortDate(l10n, share.since),
          )
        : l10n.nutritionOnlyYou;
    return '$seen ${l10n.nutritionNotAdvice}';
  }

  Widget _body(BuildContext context, NutritionData data) {
    final l10n = context.l10n;
    final coach = data.coachGym == null
        ? null
        : NutritionFormat.coach(l10n, data.coachGym!);
    final plan = data.plan;
    final padding = EdgeInsetsDirectional.fromSTEB(
      AppDimens.md,
      AppDimens.sm,
      AppDimens.md,
      AppDimens.xl + context.bottomInset,
    );
    if (plan == null) {
      return ListView(
        padding: padding,
        children: [
          if (coach != null)
            _Notice(
              key: const Key('nutrition_no_plan'),
              icon: AdaptiveIcons.nutrition(context),
              title: l10n.nutritionNoPlanTitle,
              body: l10n.nutritionNoPlanBody(coach),
              button: onMessageCoach == null
                  ? null
                  : l10n.nutritionMessageCoach(coach),
              buttonKey: const Key('nutrition_message_coach'),
              onButton: onMessageCoach,
            )
          else
            _Notice(
              key: const Key('nutrition_no_targets'),
              icon: AdaptiveIcons.nutrition(context),
              title: l10n.nutritionSetTitle,
              body: l10n.nutritionSetBody,
              button: l10n.nutritionSetButton,
              buttonKey: const Key('nutrition_set_targets'),
              onButton: onSetTargets,
            ),
        ],
      );
    }
    return ListView(
      padding: padding,
      children: [
        NutritionDayStrip(
          days: data.days,
          byDay: data.byDay,
          selected: data.selected,
          onSelect: onSelectDay,
        ),
        SizedBox(height: AppDimens.sm2),
        if (data.planUpdated && coach != null) ...[
          _Notice(
            key: const Key('nutrition_updated'),
            icon: AdaptiveIcons.edit(context),
            title: l10n.nutritionPlanUpdated(coach),
            body: l10n.nutritionPlanUpdatedBody,
            button: l10n.nutritionGotIt,
            buttonKey: const Key('nutrition_got_it'),
            onButton: onGotIt,
          ),
          SizedBox(height: AppDimens.sm2),
        ],
        if (!data.hideCalories || plan.note != null) ...[
          _TargetsCard(plan: plan, coach: coach, hide: data.hideCalories),
          SizedBox(height: AppDimens.sm2),
        ],
        if (data.meals.isEmpty)
          _AnswerCard(data: data, onAnswer: onAnswer)
        else
          NutritionMealsCard(
            data: data,
            onTick: (id) => onTickMeal?.call(id),
            onOptions: (id) => onMealOptions?.call(id),
            onNotFollowed: () => onNotFollowed?.call(),
          ),
        SizedBox(height: AppDimens.sm2),
        _WaterCard(data: data, onWater: onWater),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            AppDimens.xs,
            AppDimens.md,
            AppDimens.xs,
            0,
          ),
          child: Text(
            _footer(l10n, data, coach),
            key: const Key('nutrition_footer'),
            style: AppTextStyles.caption.copyWith(
              color: context.palette.textSecondary,
              height: 1.6,
            ),
          ),
        ),
      ],
    );
  }
}

/// An icon, a title, a line and an optional button.
class _Notice extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.body,
    this.button,
    this.buttonKey,
    this.onButton,
    super.key,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? button;
  final Key? buttonKey;
  final VoidCallback? onButton;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppDimens.sm2,
            children: [
              ExcludeSemantics(
                child: Icon(icon, color: Theme.of(context).colorScheme.primary),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AppDimens.xs,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: AppTextStyles.title.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      body,
                      style: AppTextStyles.body.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (button != null)
            AppSecondaryButton(
              key: buttonKey,
              label: button!,
              onPressed: onButton,
            ),
        ],
      ),
    );
  }
}

/// The calories, the macros and the coach's note. With [hide] only the note.
class _TargetsCard extends StatelessWidget {
  const new({required this.plan, required this.coach, required this.hide});

  final NutritionPlan plan;
  final String? coach;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final targets = plan.targets;
    final note = plan.note;
    final macros = [
      (l10n.nutritionProtein, targets.protein, 4, palette.brand),
      (l10n.nutritionCarbs, targets.carbs, 4, palette.trendKeep),
      (l10n.nutritionFat, targets.fat, 9, palette.trendDown),
    ];
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          if (!hide) ...[
            MergeSemantics(
              key: const Key('nutrition_calories'),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: AppDimens.sm,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: NutritionFormat.number(targets.shownKcal),
                          style: AppTextStyles.display,
                        ),
                        TextSpan(
                          text: ' ${l10n.nutritionKcal}',
                          style: AppTextStyles.title.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    style: TextStyle(color: palette.textPrimary),
                  ),
                  Text(
                    l10n.nutritionDailyTarget,
                    style: AppTextStyles.label.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppDimens.radiusFull),
                child: SizedBox(
                  height: AppDimens.sm,
                  child: Row(
                    spacing: 3,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (_, grams, kcal, color) in macros)
                        if (grams > 0)
                          Expanded(
                            flex: grams * kcal,
                            child: ColoredBox(color: color),
                          ),
                    ],
                  ),
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppDimens.sm,
              children: [
                for (final (name, grams, _, color) in macros)
                  Expanded(
                    child: MergeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            spacing: AppDimens.xs + 2,
                            children: [
                              ExcludeSemantics(
                                child: CircleAvatar(
                                  radius: AppDimens.xs,
                                  backgroundColor: color,
                                ),
                              ),
                              Flexible(
                                child: Text(
                                  name,
                                  style: AppTextStyles.caption.copyWith(
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '${NutritionFormat.number(grams)} '
                            '${l10n.nutritionGram}',
                            style: AppTextStyles.title.copyWith(
                              color: palette.textPrimary,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (note != null) _CoachNote(coach: coach ?? '', note: note),
        ],
      ),
    );
  }
}

/// The coach's words: plain text in its own direction, no links.
class _CoachNote extends StatelessWidget {
  const new({required this.coach, required this.note});

  final String coach;
  final String note;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DecoratedBox(
      key: const Key('nutrition_note'),
      decoration: BoxDecoration(
        color: palette.fillSubtle,
        borderRadius: BorderRadius.circular(AppDimens.radiusMd + 4),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.all(AppDimens.sm2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.xs,
          children: [
            Text(
              context.l10n.nutritionFromCoach(coach),
              style: AppTextStyles.label.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            Text(
              note,
              textDirection: NutritionFormat.directionOf(note),
              style: AppTextStyles.body.copyWith(color: palette.textPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnswerCard extends StatelessWidget {
  const new({required this.data, required this.onAnswer});

  final NutritionData data;
  final ValueChanged<NutritionAnswer> onAnswer;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final picked = data.day?.answer;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Semantics(
            header: true,
            child: Text(
              data.isToday
                  ? l10n.nutritionHowToday
                  : l10n.nutritionHowDay(
                      NutritionFormat.weekday(l10n, data.selected),
                    ),
              style: AppTextStyles.title.copyWith(color: palette.textPrimary),
            ),
          ),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppDimens.sm,
              children: [
                for (final answer in NutritionAnswer.values)
                  Expanded(
                    child: _Choice(
                      key: Key('nutrition_answer_${answer.wire}'),
                      icon: switch (answer) {
                        NutritionAnswer.followed => AdaptiveIcons.check(
                          context,
                        ),
                        NutritionAnswer.partly => AdaptiveIcons.minus(context),
                        NutritionAnswer.notFollowed => AdaptiveIcons.close(
                          context,
                        ),
                      },
                      label: NutritionFormat.answer(
                        l10n,
                        answer,
                        today: data.isToday,
                      ),
                      selected: picked == answer,
                      onTap: () => onAnswer(answer),
                    ),
                  ),
              ],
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

class _Choice extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final radius = BorderRadius.circular(AppDimens.radiusLg);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? palette.brandTint : palette.surfaceSolid,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Container(
            constraints: BoxConstraints(minHeight: AppDimens.scaled(84)),
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: AppDimens.xs,
              vertical: AppDimens.sm,
            ),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: selected ? palette.brand : palette.fillSubtle,
                width: 2,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: AppDimens.sm,
              children: [
                Icon(
                  icon,
                  color: selected
                      ? Theme.of(context).colorScheme.primary
                      : palette.textSecondary,
                ),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.label.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WaterCard extends StatelessWidget {
  const new({required this.data, required this.onWater});

  final NutritionData data;
  final ValueChanged<int> onWater;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final water = data.day?.waterMl ?? 0;
    final target = data.plan?.targets.waterMl;
    final amount = NutritionFormat.litres(water);
    final hasTarget = target != null && target > 0;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          MergeSemantics(
            child: Row(
              spacing: AppDimens.sm,
              children: [
                ExcludeSemantics(
                  child: Icon(
                    AdaptiveIcons.water(context),
                    color: palette.trendKeep,
                  ),
                ),
                Expanded(
                  child: Text(
                    l10n.nutritionWater,
                    style: AppTextStyles.title.copyWith(
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                Text(
                  hasTarget
                      ? l10n.nutritionWaterOf(
                          amount,
                          NutritionFormat.litres(target),
                        )
                      : l10n.nutritionWaterAmount(amount),
                  key: const Key('nutrition_water_amount'),
                  style: AppTextStyles.body.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (hasTarget)
            ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppDimens.radiusFull),
                child: ColoredBox(
                  color: palette.fillSubtle,
                  child: SizedBox(
                    height: AppDimens.sm,
                    child: FractionallySizedBox(
                      key: const Key('nutrition_water_bar'),
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: (water / target).clamp(0, 1).toDouble(),
                      heightFactor: 1,
                      child: ColoredBox(color: palette.trendKeep),
                    ),
                  ),
                ),
              ),
            ),
          Row(
            spacing: AppDimens.sm,
            children: [
              if (water > 0)
                AppIconButton(
                  key: const Key('nutrition_water_remove'),
                  tooltip: l10n.nutritionRemoveWater,
                  icon: AdaptiveIcons.minus(context),
                  onPressed: () => onWater(-nutritionWaterStep),
                ),
              Expanded(
                child: AppSecondaryButton(
                  key: const Key('nutrition_water_add'),
                  label: l10n.nutritionAddWater,
                  onPressed: () => onWater(nutritionWaterStep),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
