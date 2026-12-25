import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/text/latin_digits.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_format.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_targets_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The own-targets editor. The numbers show here even with "Hide calories"
/// on.
class NutritionTargetsView extends StatelessWidget {
  const new({
    required this.state,
    required this.onRetry,
    required this.onSave,
    super.key,
  });

  final AsyncValue<NutritionTargetsData> state;
  final VoidCallback onRetry;

  /// The failure when the targets couldn't be saved.
  final Future<AppFailure?> Function(NutritionTargets targets) onSave;

  @override
  Widget build(BuildContext context) => AppScaffold(
    title: context.l10n.nutritionMyTargets,
    padBottom: false,
    body: switch (state) {
      AsyncData(:final value) => _Form(initial: value, onSave: onSave),
      AsyncError(:final error) => ErrorView(
        failure: error is AppFailure ? error : UnknownFailure(error),
        onRetry: onRetry,
      ),
      _ => const LoadingView(),
    },
  );
}

class _Form extends StatefulWidget {
  const new({required this.initial, required this.onSave});

  final NutritionTargetsData initial;
  final Future<AppFailure?> Function(NutritionTargets targets) onSave;

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  late final TextEditingController _protein = _text(
    widget.initial.targets?.protein,
  );
  late final TextEditingController _carbs = _text(
    widget.initial.targets?.carbs,
  );
  late final TextEditingController _fat = _text(widget.initial.targets?.fat);
  late final TextEditingController _water = TextEditingController(
    text: switch (widget.initial.targets?.waterMl) {
      final ml? => NutritionFormat.litresText(ml),
      null => '',
    },
  );
  late bool _adult = widget.initial.adult;
  var _tried = false;
  var _busy = false;
  AppFailure? _failure;

  static TextEditingController _text(int? value) =>
      TextEditingController(text: value == null ? '' : '$value');

  @override
  void dispose() {
    _protein.dispose();
    _carbs.dispose();
    _fat.dispose();
    _water.dispose();
    super.dispose();
  }

  /// Grams typed (empty is 0); null when it isn't a whole number.
  static int? _grams(TextEditingController field) {
    final text = latinNumber(field.text.trim());
    return text.isEmpty ? 0 : int.tryParse(text);
  }

  /// Litres typed as millilitres: (true, null) when empty.
  (bool, int?) get _waterMl {
    final text = latinNumber(_water.text.trim());
    if (text.isEmpty) return (true, null);
    final litres = double.tryParse(text);
    if (litres == null || !litres.isFinite || litres.abs() > 1000) {
      return (false, null);
    }
    return (true, (litres * 1000).round());
  }

  NutritionTargets get _targets => NutritionTargets(
    protein: _grams(_protein) ?? 0,
    carbs: _grams(_carbs) ?? 0,
    fat: _grams(_fat) ?? 0,
    waterMl: _waterMl.$2,
  );

  /// The first thing wrong with what is typed.
  NutritionTargetsProblem? get _problem {
    if (_grams(_protein) == null) return NutritionTargetsProblem.protein;
    if (_grams(_carbs) == null) return NutritionTargetsProblem.carbs;
    if (_grams(_fat) == null) return NutritionTargetsProblem.fat;
    if (!_waterMl.$1) return NutritionTargetsProblem.water;
    return _targets.problem;
  }

  void _changed([String? _]) => setState(() => _failure = null);

  void _step(TextEditingController field, int delta, int max) {
    final next = ((_grams(field) ?? 0) + delta).clamp(0, max);
    field.text = '$next';
    _changed();
  }

  void _stepWater(int delta) {
    final next = ((_waterMl.$2 ?? 0) + delta).clamp(
      0,
      NutritionTargets.maxWaterMl,
    );
    _water.text = next == 0 ? '' : NutritionFormat.litresText(next);
    _changed();
  }

  Future<void> _save() async {
    setState(() {
      _tried = true;
      _failure = null;
    });
    if (_problem != null || !_adult) return;
    setState(() => _busy = true);
    final failure = await widget.onSave(_targets);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final problem = _tried ? _problem : null;
    final targets = _targets;
    final formError = switch (problem) {
      NutritionTargetsProblem.low => l10n.nutritionErrLow,
      NutritionTargetsProblem.high => l10n.nutritionErrHigh,
      _ when _tried && !_adult => l10n.nutritionErrAdult,
      _ => _failure?.message(l10n),
    };
    Widget macro(
      String key,
      String name,
      TextEditingController field,
      int step,
      int max,
      int kcalPerGram,
      NutritionTargetsProblem own,
      String error,
    ) => AppNumberStepper(
      key: Key('nutrition_stepper_$key'),
      fieldKey: Key('nutrition_field_$key'),
      label: name,
      detail: l10n.nutritionKcalValue(
        NutritionFormat.number(
          (_grams(field) ?? 0).clamp(0, max) * kcalPerGram,
        ),
      ),
      controller: field,
      unit: l10n.nutritionGram,
      error: problem == own ? error : null,
      decrementLabel: l10n.nutritionLess(name),
      incrementLabel: l10n.nutritionMore(name),
      onDecrement: () => _step(field, -step, max),
      onIncrement: () => _step(field, step, max),
      onChanged: _changed,
    );
    return AppPinnedActionBody(
      action: AppPrimaryButton(
        key: const Key('nutrition_save'),
        label: l10n.nutritionSave,
        onPressed: _busy ? null : _save,
      ),
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppDimens.xs,
            children: [
              MergeSemantics(
                key: const Key('nutrition_total'),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: AppDimens.sm,
                  children: [
                    Text(
                      NutritionFormat.number(targets.shownKcal.clamp(0, 99990)),
                      style: AppTextStyles.display.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                    Text(
                      l10n.nutritionKcalADay,
                      style: AppTextStyles.title.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                l10n.nutritionKcalSum,
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: AppDimens.sm2),
        AppCard(
          child: Column(
            children: [
              macro(
                'protein',
                l10n.nutritionProtein,
                _protein,
                5,
                NutritionTargets.maxProtein,
                4,
                NutritionTargetsProblem.protein,
                l10n.nutritionErrProtein,
              ),
              macro(
                'carbs',
                l10n.nutritionCarbs,
                _carbs,
                5,
                NutritionTargets.maxCarbs,
                4,
                NutritionTargetsProblem.carbs,
                l10n.nutritionErrCarbs,
              ),
              macro(
                'fat',
                l10n.nutritionFat,
                _fat,
                1,
                NutritionTargets.maxFat,
                9,
                NutritionTargetsProblem.fat,
                l10n.nutritionErrFat,
              ),
              AppNumberStepper(
                key: const Key('nutrition_stepper_water'),
                fieldKey: const Key('nutrition_field_water'),
                label: l10n.nutritionWater,
                detail: l10n.nutritionOptional,
                controller: _water,
                unit: l10n.nutritionLitre,
                decimal: true,
                error: problem == NutritionTargetsProblem.water
                    ? l10n.nutritionErrWater
                    : null,
                decrementLabel: l10n.nutritionLess(l10n.nutritionWater),
                incrementLabel: l10n.nutritionMore(l10n.nutritionWater),
                onDecrement: () => _stepWater(-250),
                onIncrement: () => _stepWater(250),
                onChanged: _changed,
              ),
            ],
          ),
        ),
        SizedBox(height: AppDimens.sm2),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppDimens.xs,
            children: [
              AppCheckRow(
                key: const Key('nutrition_adult'),
                label: l10n.nutritionAdult,
                value: _adult,
                onChanged: (value) => setState(() => _adult = value),
              ),
              Text(
                l10n.nutritionNoCalculation,
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                  height: 1.6,
                ),
              ),
            ],
          ),
        ),
        if (formError != null) ...[
          SizedBox(height: AppDimens.sm2),
          Semantics(
            liveRegion: true,
            child: Text(
              formError,
              key: const Key('nutrition_form_error'),
              textAlign: TextAlign.center,
              style: AppTextStyles.body.copyWith(
                color: palette.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
