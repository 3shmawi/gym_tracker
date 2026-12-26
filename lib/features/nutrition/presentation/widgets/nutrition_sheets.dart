import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/l10n/l10n.dart';

Widget _sheetBody(BuildContext context, List<Widget> children) =>
    SingleChildScrollView(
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
        children: children,
      ),
    );

Widget _title(BuildContext context, String text) => Semantics(
  header: true,
  child: Text(
    text,
    style: AppTextStyles.headline.copyWith(color: context.palette.textPrimary),
  ),
);

/// "Show {coach} how it's going?". Swiping it away answers nothing.
class NutritionShareSheet extends StatefulWidget {
  const new({
    required this.coach,
    required this.onYes,
    required this.onKeep,
    super.key,
  });

  /// The coach's name as shown.
  final String coach;

  /// Turns sharing on; the failure when it couldn't (the sheet stays).
  final Future<AppFailure?> Function() onYes;
  final VoidCallback onKeep;

  @override
  State<NutritionShareSheet> createState() => _NutritionShareSheetState();
}

class _NutritionShareSheetState extends State<NutritionShareSheet> {
  var _busy = false;
  AppFailure? _failure;

  Future<void> _yes() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final failure = await widget.onYes();
    if (!mounted) return;
    if (failure == null) return Navigator.of(context).pop();
    setState(() {
      _busy = false;
      _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final body = AppTextStyles.body.copyWith(color: palette.textSecondary);
    return _sheetBody(context, [
      _title(context, l10n.nutritionAskTitle(widget.coach)),
      Text(l10n.nutritionAskIntro, style: body),
      for (final what in [l10n.nutritionAskWhat, l10n.nutritionAskWeek])
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppDimens.sm2,
          children: [
            ExcludeSemantics(
              child: Icon(
                AdaptiveIcons.check(context),
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            Expanded(
              child: Text(
                what,
                style: AppTextStyles.body.copyWith(color: palette.textPrimary),
              ),
            ),
          ],
        ),
      Text(l10n.nutritionAskFooter, style: body),
      if (_failure != null)
        Semantics(
          liveRegion: true,
          child: Text(
            _failure!.message(l10n),
            key: const Key('nutrition_share_error'),
            style: AppTextStyles.caption.copyWith(
              color: palette.error,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      AppPrimaryButton(
        key: const Key('nutrition_share_yes'),
        label: l10n.nutritionAskYes,
        onPressed: _busy ? null : _yes,
      ),
      AppSecondaryButton(
        key: const Key('nutrition_share_keep'),
        label: l10n.nutritionAskKeep,
        onPressed: _busy
            ? null
            : () {
                widget.onKeep();
                Navigator.of(context).pop();
              },
      ),
    ]);
  }
}

/// "Hide calories" and, for own targets, "Change my targets" (pops true).
class NutritionOptionsSheet extends StatefulWidget {
  const new({
    required this.hideCalories,
    required this.onHideCalories,
    required this.canChangeTargets,
    super.key,
  });

  final bool hideCalories;

  /// False when it couldn't be saved: the switch goes back.
  final Future<bool> Function({required bool value}) onHideCalories;
  final bool canChangeTargets;

  @override
  State<NutritionOptionsSheet> createState() => _NutritionOptionsSheetState();
}

class _NutritionOptionsSheetState extends State<NutritionOptionsSheet> {
  late bool _hide = widget.hideCalories;

  Future<void> _set({required bool value}) async {
    setState(() => _hide = value);
    if (!await widget.onHideCalories(value: value) && mounted) {
      setState(() => _hide = !value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _sheetBody(context, [
      _title(context, l10n.nutritionOptions),
      AppSwitchRow(
        key: const Key('nutrition_hide_calories'),
        label: l10n.nutritionHideCalories,
        detail: l10n.nutritionHideCaloriesHint,
        value: _hide,
        onChanged: (value) => _set(value: value),
      ),
      if (widget.canChangeTargets)
        AppMenuCard(
          rows: [
            AppMenuRow(
              key: const Key('nutrition_change_targets'),
              icon: AdaptiveIcons.edit(context),
              label: l10n.nutritionChangeTargets,
              onTap: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      AppSecondaryButton(
        key: const Key('nutrition_options_done'),
        label: l10n.nutritionDone,
        onPressed: () => Navigator.of(context).pop(),
      ),
    ]);
  }
}
