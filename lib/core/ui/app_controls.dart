import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_colors.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';

/// Logging controls from the Design System (docs/design.md → Components).
/// Exported by `app_ui.dart`; screens never style these themselves.

/// The big primary action: log a set, start the workout. Full width,
/// [AppDimens.ctaHeight] high, brand fill, light haptic on press.
class AppPrimaryButton extends StatelessWidget {
  const new({
    required this.label,
    required this.onPressed,
    this.icon,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => _PillButton(
    label: label,
    icon: icon,
    onPressed: onPressed,
    fill: context.palette.brand,
    foreground: context.palette.onBrand,
    haptic: HapticFeedback.lightImpact,
  );
}

/// The quieter action next to [AppPrimaryButton] (skip, cancel, +15 s).
class AppSecondaryButton extends StatelessWidget {
  const new({
    required this.label,
    required this.onPressed,
    this.icon,
    this.compact = false,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  /// 48 high with label-size text: two side by side in a card ("How to do
  /// it", "Notes") keep their labels on one line.
  final bool compact;

  @override
  Widget build(BuildContext context) => _PillButton(
    label: label,
    icon: icon,
    onPressed: onPressed,
    fill: context.palette.fillSubtle,
    foreground: context.palette.textPrimary,
    haptic: HapticFeedback.selectionClick,
    compact: compact,
  );
}

class _PillButton extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    required this.onPressed,
    required this.fill,
    required this.foreground,
    required this.haptic,
    this.outline,
    this.compact = false,
  });

  final bool compact;

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final Color fill;
  final Color foreground;
  final Future<void> Function() haptic;

  /// A border instead of a fill (design `.cta.sec` with an error border).
  final Color? outline;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: compact ? AppDimens.minTouchTarget : AppDimens.ctaHeight,
          minWidth: double.infinity,
        ),
        child: Material(
          // Off (design `.cta.off`): a quiet chip with tertiary text, not a
          // faded brand button.
          color: enabled ? fill : context.palette.fillSubtle,
          shape: StadiumBorder(
            side: outline != null && enabled
                ? BorderSide(color: outline!)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled
                ? () {
                    unawaited(haptic());
                    onPressed!();
                  }
                : null,
            child: Padding(
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: compact ? AppDimens.sm2 : AppDimens.lg,
                vertical: compact ? AppDimens.xs : AppDimens.sm,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(
                      icon,
                      color: foreground,
                      size: compact ? AppDimens.scaled(20) : AppDimens.iconMd,
                    ),
                    SizedBox(width: compact ? AppDimens.xs + 2 : AppDimens.sm),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style:
                          (compact ? AppTextStyles.body : AppTextStyles.title)
                              .copyWith(
                                color: enabled
                                    ? foreground
                                    : context.palette.textTertiary,
                                fontWeight: FontWeight.w700,
                              ),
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

/// ± stepper for weight or reps: − key, big tabular value, + key.
///
/// Keys are [AppDimens.targetLog] (56) for a sweaty thumb, repeat every
/// 120 ms while held, and click on each step. In RTL the order mirrors
/// with the reading direction (− first). The value never grows past 1.15×
/// with large system text, and shrinks to fit instead of overflowing.
class AppStepper extends StatelessWidget {
  const new({
    required this.value,
    required this.unit,
    required this.onDecrement,
    required this.onIncrement,
    required this.decrementLabel,
    required this.incrementLabel,
    super.key,
  });

  /// Already formatted, e.g. "52.5".
  final String value;

  /// e.g. "kg", "reps" (localized).
  final String unit;
  final VoidCallback? onDecrement;
  final VoidCallback? onIncrement;

  /// Screen-reader labels, e.g. "Remove 2.5 kg" / "Add 2.5 kg".
  final String decrementLabel;
  final String incrementLabel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.fillSubtle,
        borderRadius: BorderRadius.circular(AppDimens.radiusLg),
      ),
      child: Padding(
        padding: EdgeInsets.all(AppDimens.xs + 2),
        child: Row(
          children: [
            _StepKey(
              icon: Icons.remove,
              label: decrementLabel,
              onStep: onDecrement,
            ),
            Expanded(
              child: Semantics(
                liveRegion: true,
                label: '$value $unit',
                child: ExcludeSemantics(
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.15,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              value,
                              style: AppTextStyles.numXL.copyWith(
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                          SizedBox(width: AppDimens.xs + 2),
                          Text(
                            unit,
                            style: AppTextStyles.body.copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _StepKey(
              icon: Icons.add,
              label: incrementLabel,
              onStep: onIncrement,
            ),
          ],
        ),
      ),
    );
  }
}

class _StepKey extends StatefulWidget {
  const new({required this.icon, required this.label, required this.onStep});

  final IconData icon;
  final String label;
  final VoidCallback? onStep;

  @override
  State<_StepKey> createState() => _StepKeyState();
}

class _StepKeyState extends State<_StepKey> {
  static const repeatEvery = Duration(milliseconds: 120);
  Timer? _repeat;

  void _step() {
    unawaited(HapticFeedback.selectionClick());
    widget.onStep?.call();
  }

  void _startRepeat() {
    _repeat?.cancel();
    _repeat = Timer.periodic(repeatEvery, (_) => _step());
  }

  void _stopRepeat() {
    _repeat?.cancel();
    _repeat = null;
  }

  @override
  void dispose() {
    _stopRepeat();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enabled = widget.onStep != null;
    final size = AppDimens.targetLog;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      onTap: enabled ? _step : null,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: enabled ? _step : null,
          onLongPressStart: enabled ? (_) => _startRepeat() : null,
          onLongPressEnd: enabled ? (_) => _stopRepeat() : null,
          onLongPressCancel: _stopRepeat,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: palette.keyFill,
              borderRadius: BorderRadius.circular(AppDimens.radiusMd + 4),
            ),
            child: Icon(
              widget.icon,
              size: AppDimens.iconMd + 4,
              color: enabled ? palette.textPrimary : palette.textTertiary,
            ),
          ),
        ),
      ),
    );
  }
}

/// A typed number with ± keys beside it (a daily target): [label] and
/// [detail] at the start, or above the keys when the row is too narrow. The
/// keys are those of [AppStepper]; [error] shows under the field in the error
/// colour. The number is always left to right.
class AppNumberStepper extends StatelessWidget {
  const new({
    required this.label,
    required this.controller,
    required this.unit,
    required this.onDecrement,
    required this.onIncrement,
    required this.decrementLabel,
    required this.incrementLabel,
    this.detail,
    this.error,
    this.decimal = false,
    this.onChanged,
    this.fieldKey,
    super.key,
  });

  final String label;
  final String? detail;
  final TextEditingController controller;
  final String unit;
  final String? error;
  final bool decimal;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;
  final String decrementLabel;
  final String incrementLabel;
  final ValueChanged<String>? onChanged;
  final Key? fieldKey;

  static const _maxLength = 6;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final hasError = error != null;
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppDimens.radiusMd + 4),
      borderSide: BorderSide(color: color, width: width),
    );
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Text(
            label,
            style: AppTextStyles.body.copyWith(
              fontWeight: FontWeight.w700,
              color: palette.textPrimary,
            ),
          ),
        ),
        if (detail != null)
          Text(
            detail!,
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
      ],
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: AppDimens.xs,
      textDirection: Directionality.of(context),
      children: [
        _StepKey(
          icon: AdaptiveIcons.minus(context),
          label: decrementLabel,
          onStep: onDecrement,
        ),
        SizedBox(
          width: AppDimens.scaled(80),
          child: Semantics(
            label: '$label, $unit',
            child: TextField(
              key: fieldKey,
              controller: controller,
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.numberWithOptions(decimal: decimal),
              inputFormatters: [LengthLimitingTextInputFormatter(_maxLength)],
              onChanged: onChanged,
              style: AppTextStyles.title.copyWith(color: palette.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: palette.fillSubtle,
                constraints: BoxConstraints(minHeight: AppDimens.targetLog),
                contentPadding: EdgeInsetsDirectional.symmetric(
                  horizontal: AppDimens.xs,
                  vertical: AppDimens.md,
                ),
                enabledBorder: border(
                  hasError ? palette.error : palette.fillSubtle,
                  hasError ? 2 : 1,
                ),
                focusedBorder: border(
                  hasError ? palette.error : scheme.primary,
                  2,
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          width: AppDimens.scaled(24),
          child: ExcludeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                unit,
                style: AppTextStyles.body.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ),
          ),
        ),
        _StepKey(
          icon: AdaptiveIcons.add(context),
          label: incrementLabel,
          onStep: onIncrement,
        ),
      ],
    );
    return Padding(
      padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final room =
                  AppDimens.scaled(232) +
                  AppDimens.scaled(96) *
                      MediaQuery.textScalerOf(context).scale(1);
              return box.maxWidth >= room
                  ? Row(
                      spacing: AppDimens.sm,
                      children: [
                        Expanded(child: name),
                        controls,
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppDimens.xs,
                      children: [
                        name,
                        Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: controls,
                          ),
                        ),
                      ],
                    );
            },
          ),
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                error!,
                textAlign: TextAlign.end,
                style: AppTextStyles.caption.copyWith(
                  color: palette.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Meaning carried by a badge. Never color alone: callers pass a word and
/// usually an arrow too ("↑ Increase").
enum AppTone { up, keep, down, fresh, neutral }

/// Small label for a trend or status: "↑ Increase", "First time".
class AppBadge extends StatelessWidget {
  const new({required this.label, required this.tone, this.icon, super.key});

  final String label;
  final AppTone tone;

  /// Shown before the label (e.g. an up arrow).
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = switch (tone) {
      AppTone.up => palette.trendUp,
      AppTone.keep => palette.trendKeep,
      AppTone.down => palette.trendDown,
      AppTone.fresh => palette.trendNew,
      AppTone.neutral => palette.textSecondary,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(
          horizontal: AppDimens.sm + 1,
          vertical: AppDimens.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: AppDimens.xs,
          children: [
            if (icon != null)
              Icon(icon, size: AppDimens.scaled(14), color: color),
            Flexible(
              child: Text(
                label,
                style: AppTextStyles.caption.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A set in the current exercise: logged, the one being done now, or still
/// to come.
enum AppSetState { done, current, pending }

/// One set: "✓ 52.5×12" (done), "Set 2" (current), "3" (pending).
/// Tappable sets get a 48 px hit area around the smaller chip.
class AppSetChip extends StatelessWidget {
  const new({
    required this.label,
    required this.state,
    required this.semanticLabel,
    this.onTap,
    this.hasWords = false,
    super.key,
  });

  final String label;
  final AppSetState state;

  /// The label has words ("Warm-up 60×5"): it follows the screen's direction
  /// instead of left to right; the caller isolates its numbers.
  final bool hasWords;

  /// Full sentence for screen readers, e.g. "Set 1, 52.5 kg, 12 reps,
  /// logged".
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (fill, border, text) = switch (state) {
      AppSetState.done => (
        palette.brandTint,
        Colors.transparent,
        palette.textPrimary,
      ),
      AppSetState.current => (
        Colors.transparent,
        palette.brand,
        palette.textPrimary,
      ),
      AppSetState.pending => (
        palette.fillSubtle,
        Colors.transparent,
        palette.textSecondary,
      ),
    };
    final chip = Container(
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: AppDimens.sm2,
        vertical: AppDimens.xs + 2,
      ),
      decoration: BoxDecoration(
        color: fill,
        border: Border.all(color: border, width: 2),
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state == AppSetState.done) ...[
            Icon(Icons.check, size: 16, color: text),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Directionality(
              textDirection: hasWords
                  ? Directionality.of(context)
                  : TextDirection.ltr,
              child: Text(
                label,
                style: AppTextStyles.label.copyWith(
                  color: text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: onTap != null,
      label: semanticLabel,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppDimens.minTouchTarget,
              minWidth: AppDimens.minTouchTarget,
            ),
            child: Center(widthFactor: 1, child: chip),
          ),
        ),
      ),
    );
  }
}

/// One choice in a row of equal cells (reps left: 0 to 5+): a 52-high button
/// with a bold number. The cell is the tap target and touches its neighbours;
/// the gap between buttons is padding inside it. Selected: brand outline and
/// tint.
class AppChoiceTile extends StatelessWidget {
  const new({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.semanticLabel,
    super.key,
  });

  /// A number ("3", "5+"), left to right in both languages.
  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// The full sentence a screen reader says.
  final String semanticLabel;

  /// The button's height; also at least [AppDimens.minTouchTarget].
  static double get height => math.max(52, AppDimens.scaled(52));

  /// The empty space on each side of the button, inside its cell.
  static double get gap => AppDimens.xs / 2;

  static TextStyle get textStyle =>
      AppTextStyles.title.copyWith(fontWeight: FontWeight.w800);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    void pick() {
      unawaited(HapticFeedback.selectionClick());
      onTap();
    }

    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      label: semanticLabel,
      onTap: pick,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: pick,
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: gap,
              vertical: gap,
            ),
            child: Container(
              height: height,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? palette.brandTint : palette.keyFill,
                border: Border.all(
                  color: selected ? palette.brand : palette.fillSubtle,
                  width: 2,
                ),
                borderRadius: BorderRadius.circular(AppDimens.scaled(16)),
              ),
              child: Text(
                label,
                textDirection: TextDirection.ltr,
                style: textStyle.copyWith(color: palette.textPrimary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Progress through steps as segments (plan days, exercises). Fills from
/// the start edge, so it mirrors in RTL. [current] may be fractional: 1.5
/// fills one segment and half the next.
class AppSegmentedProgress extends StatelessWidget {
  const new({
    required this.total,
    required this.current,
    required this.semanticLabel,
    super.key,
  });

  final int total;
  final double current;

  /// e.g. "Day 1 of 5".
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      label: semanticLabel,
      child: ExcludeSemantics(
        child: Row(
          spacing: AppDimens.xs,
          children: [
            for (var i = 0; i < total; i++)
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: SizedBox(
                    height: 6,
                    child: LinearProgressIndicator(
                      value: (current - i).clamp(0, 1).toDouble(),
                      backgroundColor: palette.fillSubtle,
                      color: palette.brand,
                      minHeight: 6,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Opens a bottom sheet in the app style: solid surface, top radius 32,
/// drag handle, safe area. Returns what the sheet pops.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool dismissible = true,
}) {
  final palette = context.palette;
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    // Not dismissible: no handle, no swipe, no tap outside (only its own
    // button closes it).
    showDragHandle: dismissible,
    isDismissible: dismissible,
    enableDrag: dismissible,
    backgroundColor: palette.surfaceSolid,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppDimens.radiusSheet),
      ),
    ),
    builder: builder,
  );
}

/// A choice in a list (sheet or card): label, optional detail, check mark
/// when selected. At least 56 high.
class AppChoiceRow extends StatelessWidget {
  const new({
    required this.label,
    required this.selected,
    required this.onTap,
    this.detail,
    super.key,
  });

  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: AppDimens.targetLog),
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: AppDimens.md,
              vertical: AppDimens.sm,
            ),
            child: Row(
              spacing: AppDimens.sm2,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: AppTextStyles.body.copyWith(
                          fontWeight: FontWeight.w700,
                          color: palette.textPrimary,
                        ),
                      ),
                      if (detail != null)
                        Text(
                          detail!,
                          style: AppTextStyles.caption.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                if (selected)
                  Icon(
                    Icons.check,
                    color: Theme.of(context).colorScheme.primary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How loud an [AppDangerButton] is.
enum AppDangerStyle {
  /// Error-tinted pill: delete a day, an exercise.
  tinted,

  /// Transparent with an error border: a way out that must not be hit by
  /// habit (profile → Delete account).
  outlined,

  /// Solid error fill, white text: the final confirm of an irreversible act.
  solid,
}

/// A destructive action: warning haptic. Pair it with [AppSecondaryButton]
/// to cancel.
class AppDangerButton extends StatelessWidget {
  const new({
    required this.label,
    required this.onPressed,
    this.icon,
    this.style = AppDangerStyle.tinted,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final AppDangerStyle style;

  @override
  Widget build(BuildContext context) {
    final error = context.palette.error;
    return _PillButton(
      label: label,
      icon: icon,
      onPressed: onPressed,
      fill: switch (style) {
        AppDangerStyle.tinted => error.withValues(alpha: 0.16),
        AppDangerStyle.outlined => Colors.transparent,
        AppDangerStyle.solid => error,
      },
      // The design's white text on the dark theme's #F87171 is 2.8:1, under
      // the 3:1 large-text minimum: dark mode uses the dark brand ink.
      foreground: style == AppDangerStyle.solid
          ? (Theme.of(context).brightness == Brightness.dark
                ? AppColors.darkBg
                : Colors.white)
          : error,
      outline: style == AppDangerStyle.outlined
          ? error.withValues(alpha: 0.6)
          : null,
      haptic: HapticFeedback.mediumImpact,
    );
  }
}

/// A labelled one-line text field: label above, helper or error and a
/// character counter below. [textDirection] pins the field's direction
/// (an English name in an Arabic screen stays LTR).
class AppTextField extends StatelessWidget {
  const new({
    required this.label,
    required this.controller,
    this.helper,
    this.error,
    this.maxLength,
    this.counterFrom,
    this.textDirection,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction = TextInputAction.next,
    this.keyboardType,
    this.autofillHints,
    this.suffix,
    this.minLines,
    this.maxLines = 1,
    this.scrollPadding = const EdgeInsets.all(20),
    super.key,
  });

  final String label;
  final TextEditingController controller;
  final String? helper;

  /// Room kept around the field when it scrolls into view above the
  /// keyboard (more at the bottom keeps its error line visible).
  final EdgeInsets scrollPadding;

  /// A several-line field (notes): it starts [minLines] high and grows to
  /// [maxLines]; the keyboard's action becomes a new line.
  final int? minLines;
  final int? maxLines;

  /// A unit shown at the end inside the field ("kg"); read with the label.
  final String? suffix;

  /// Shown instead of [helper], in the error color, with a red outline.
  final String? error;

  /// Shown as "n/max"; typing past it is allowed so the error can explain.
  final int? maxLength;

  /// Shows the "n/max" counter only once the text has this many characters
  /// (a search field whose limit is rarely near). With it set and no helper
  /// or error, the line under the field takes no room until the counter
  /// shows. Null keeps the counter (and the line) always.
  final int? counterFrom;
  final TextDirection? textDirection;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction textInputAction;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final hasError = error != null;
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppDimens.radiusMd + 4),
      borderSide: BorderSide(color: color, width: width),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Read once, as the field's name.
        ExcludeSemantics(
          child: Text(
            label,
            style: AppTextStyles.caption.copyWith(
              color: palette.textSecondary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        SizedBox(height: AppDimens.xs + 2),
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            autofocus: autofocus,
            scrollPadding: scrollPadding,
            textDirection: textDirection,
            textInputAction: maxLines == 1
                ? textInputAction
                : TextInputAction.newline,
            keyboardType:
                keyboardType ??
                (maxLines == 1 ? null : TextInputType.multiline),
            minLines: minLines,
            maxLines: maxLines,
            autofillHints: autofillHints,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            style: AppTextStyles.body.copyWith(color: palette.textPrimary),
            decoration: InputDecoration(
              semanticCounterText: '',
              // Always shown (suffixText only shows once the field has
              // focus or text, and the unit matters before typing).
              suffixIcon: suffix == null
                  ? null
                  : Padding(
                      padding: EdgeInsetsDirectional.only(end: AppDimens.md),
                      child: Text(
                        suffix!,
                        style: AppTextStyles.body.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
              suffixIconConstraints: const BoxConstraints(),
              filled: true,
              fillColor: palette.fillSubtle,
              constraints: BoxConstraints(minHeight: AppDimens.targetLog),
              contentPadding: EdgeInsetsDirectional.symmetric(
                horizontal: AppDimens.md,
                vertical: AppDimens.md,
              ),
              enabledBorder: border(
                hasError ? palette.error : palette.fillSubtle,
                hasError ? 2 : 1,
              ),
              focusedBorder: border(
                hasError ? palette.error : scheme.primary,
                2,
              ),
            ),
          ),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) {
            final length = value.text.runes.length;
            final from = counterFrom;
            final counter =
                maxLength != null && (from == null || length >= from);
            final line = error ?? helper;
            if (from != null && line == null && !counter) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: EdgeInsetsDirectional.only(top: AppDimens.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      line ?? '',
                      style: AppTextStyles.caption.copyWith(
                        color: hasError ? palette.error : palette.textSecondary,
                        fontWeight: hasError ? FontWeight.w700 : null,
                      ),
                    ),
                  ),
                  if (counter)
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        '$length/$maxLength',
                        style: AppTextStyles.caption.copyWith(
                          color: hasError
                              ? palette.error
                              : palette.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// A row with a label, optional detail and an adaptive switch; the whole
/// row toggles. At least [AppDimens.targetLog] high.
class AppSwitchRow extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    required this.onChanged,
    this.detail,
    this.icon,
    super.key,
  });

  final String label;
  final String? detail;
  final bool value;

  /// A 40-px tile at the start, like [AppMenuRow], when the row sits in an
  /// [AppMenuCard].
  final IconData? icon;

  /// null disables the row.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enabled = onChanged != null;
    final icon = this.icon;
    return MergeSemantics(
      child: InkWell(
        onTap: enabled ? () => onChanged!(!value) : null,
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: AppDimens.targetLog),
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.sm),
            child: Row(
              spacing: AppDimens.sm2,
              children: [
                if (icon != null)
                  _MenuTile(
                    icon: icon,
                    color: Theme.of(context).colorScheme.primary,
                    enabled: enabled,
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: AppTextStyles.body.copyWith(
                          fontWeight: FontWeight.w700,
                          color: enabled
                              ? palette.textPrimary
                              : palette.textSecondary,
                        ),
                      ),
                      if (detail != null)
                        Text(
                          detail!,
                          style: AppTextStyles.caption.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                Switch.adaptive(value: value, onChanged: onChanged),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A row with a label, optional detail and an adaptive checkbox; the whole
/// row toggles. For an agreement or a statement ("I paid"), where a switch
/// would suggest a setting. At least [AppDimens.targetLog] high.
class AppCheckRow extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    required this.onChanged,
    this.detail,
    super.key,
  });

  final String label;
  final String? detail;
  final bool value;

  /// null disables the row.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enabled = onChanged != null;
    return MergeSemantics(
      child: InkWell(
        onTap: enabled ? () => onChanged!(!value) : null,
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: AppDimens.targetLog),
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.sm),
            child: Row(
              spacing: AppDimens.sm2,
              children: [
                Checkbox.adaptive(
                  value: value,
                  onChanged: enabled ? (v) => onChanged!(v ?? false) : null,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: AppTextStyles.body.copyWith(
                          fontWeight: FontWeight.w700,
                          color: enabled
                              ? palette.textPrimary
                              : palette.textSecondary,
                        ),
                      ),
                      if (detail != null)
                        Text(
                          detail!,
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
    );
  }
}

/// One choice in a wrapping row of choices (e.g. weight step 2.5 kg): at
/// least 48×48, primary outline and tint when selected.
class AppChoiceChip extends StatelessWidget {
  const new({
    required this.label,
    required this.selected,
    required this.onTap,
    this.semanticLabel,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Read instead of [label] (e.g. "2.5 kg" for "2.5").
  final String? semanticLabel;

  static final RegExp _arabic = RegExp(
    '[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]',
  );

  /// The direction a chip's label is laid out in. Numbers and Latin units
  /// ("2.5 kg", "lb · in", "1M") stay left to right in both languages; a
  /// label with Arabic letters ("20 سبتمبر 2026", "اليوم 3") follows the
  /// screen, or its words and numbers come out in the wrong order.
  @visibleForTesting
  static TextDirection labelDirection(String label, TextDirection ambient) =>
      _arabic.hasMatch(label) ? ambient : TextDirection.ltr;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final primary = Theme.of(context).colorScheme.primary;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      child: Material(
        color: selected ? palette.brandTint : palette.fillSubtle,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppDimens.radiusMd + 2),
          side: BorderSide(
            color: selected ? primary : Colors.transparent,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            onTap();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: AppDimens.minTouchTarget,
              minHeight: AppDimens.minTouchTarget,
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: AppDimens.sm2,
              ),
              child: Center(
                widthFactor: 1,
                child: Directionality(
                  textDirection: labelDirection(
                    label,
                    Directionality.of(context),
                  ),
                  child: Text(
                    label,
                    style: AppTextStyles.body.copyWith(
                      color: palette.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A short fixed-length code (the gym invite code) drawn as separate boxes.
/// One invisible [TextField] takes the typing, so paste, autofill and every
/// keyboard behave normally; the boxes are only the picture. Boxes run
/// left-to-right in every language (a code is Latin text), they never move
/// between states, and an error only recolors them.
///
/// [clean] decides what may be typed (it is applied to every edit and paste).
class AppCodeField extends StatefulWidget {
  const new({
    required this.label,
    required this.controller,
    required this.length,
    required this.clean,
    this.maxLength,
    this.hasError = false,
    this.autofocus = false,
    this.keyboardType,
    this.autofillHints,
    this.onChanged,
    this.onSubmitted,
    super.key,
  });

  /// The field's name for screen readers.
  final String label;
  final TextEditingController controller;

  /// How many boxes are drawn.
  final int length;

  /// How many characters the field takes (default: [length]); more than
  /// [length] when the boxes grow as the person types.
  final int? maxLength;
  final String Function(String input) clean;
  final bool hasError;
  final bool autofocus;

  /// The keyboard (a numeric one for a code of digits) and what autofill may
  /// offer (`AutofillHints.oneTimeCode` brings the code from an SMS or mail).
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<AppCodeField> createState() => _AppCodeFieldState();
}

class _AppCodeFieldState extends State<AppCodeField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_rebuild);
    _focus.addListener(_rebuild);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_rebuild);
    _focus.dispose();
    super.dispose();
  }

  void _rebuild() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final text = widget.controller.text;
    final cursor = _focus.hasFocus
        ? text.length.clamp(0, widget.length - 1)
        : -1;
    // Design (.codes b): 62 high, 16 radius, 28 px / 800 digits, 8 gap.
    final boxHeight = AppDimens.scaled(62);
    return SizedBox(
      height: boxHeight,
      child: Stack(
        children: [
          Positioned.fill(
            child: ExcludeSemantics(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Row(
                  spacing: AppDimens.sm,
                  children: [
                    for (var i = 0; i < widget.length; i++)
                      Expanded(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: palette.fillSubtle,
                            borderRadius: BorderRadius.circular(
                              AppDimens.radiusMd + 4,
                            ),
                            border: Border.all(
                              width: 2,
                              color: widget.hasError
                                  ? palette.error
                                  : i == cursor
                                  ? scheme.primary
                                  : palette.fillSubtle,
                            ),
                          ),
                          child: Center(
                            child: Text(
                              i < text.length ? text[i] : '',
                              style: AppTextStyles.numL.copyWith(
                                fontSize: AppDimens.scaled(28),
                                fontWeight: FontWeight.w800,
                                color: widget.hasError
                                    ? palette.error
                                    : palette.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: Semantics(
              label: widget.label,
              textField: true,
              child: Opacity(
                opacity: 0,
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  autofocus: widget.autofocus,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableInteractiveSelection: false,
                  textCapitalization: TextCapitalization.characters,
                  textDirection: TextDirection.ltr,
                  textInputAction: TextInputAction.done,
                  keyboardType: widget.keyboardType,
                  autofillHints: widget.autofillHints,
                  maxLength: widget.maxLength ?? widget.length,
                  inputFormatters: [_CleanFormatter(widget.clean)],
                  onChanged: widget.onChanged,
                  onSubmitted: widget.onSubmitted,
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    counterText: '',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Replaces every edit by its cleaned form, cursor at the end (a code is
/// short, and pasting "k7m-2qx " must give `K7M2QX`).
class _CleanFormatter extends TextInputFormatter {
  const new(this.clean);

  final String Function(String input) clean;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = clean(newValue.text);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// A card of [AppMenuRow]s, like Settings and the home menu: rows split by
/// a hairline. Used by every sheet that lists options (home menu, the plan's
/// ⋯ sheet), so they look the same.
class AppMenuCard extends StatelessWidget {
  const new({required this.rows, super.key});

  final List<Widget> rows;

  /// The card's inner padding; other cards on the same screens use it too,
  /// so every tile starts at the same x.
  static EdgeInsetsDirectional get padding => EdgeInsetsDirectional.symmetric(
    horizontal: AppDimens.sm2,
    vertical: AppDimens.xs,
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppCard(
      padding: padding,
      child: Column(
        children: [
          for (final (i, row) in rows.indexed)
            DecoratedBox(
              decoration: BoxDecoration(
                border: i < rows.length - 1
                    ? Border(bottom: BorderSide(color: palette.fillSubtle))
                    : null,
              ),
              child: row,
            ),
        ],
      ),
    );
  }
}

/// The 40-px tinted icon tile at the start of a menu row.
class _MenuTile extends StatelessWidget {
  const new({required this.icon, required this.color, this.enabled = true});

  final IconData icon;
  final Color color;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final side = AppDimens.scaled(40);
    return Container(
      width: side,
      height: side,
      decoration: BoxDecoration(
        color: enabled
            ? color.withValues(alpha: 0.16)
            : context.palette.fillSubtle,
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
      ),
      child: Icon(icon, size: AppDimens.iconMd, color: color),
    );
  }
}

/// A group's name above its [AppMenuCard] (Settings, My account): one top
/// and bottom spacing everywhere, so the groups line up.
class AppGroupHeader extends StatelessWidget {
  const new(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(
      top: AppDimens.md,
      bottom: AppDimens.xs + 2,
    ),
    child: AppSectionLabel(title),
  );
}

/// One option in an [AppMenuCard]. The start is a 40-px tile (an [icon], or
/// a [leading] widget such as a gym logo), the middle is the label plus at
/// most one [detail] line (long text wraps there and moves nothing), the end
/// is fixed: a chevron, a [trailing] switch, or nothing. A [badge] sits just
/// before the chevron. [danger] tints it in the error colour (delete); a
/// null [onTap] greys it out unless it is an [info] row. At least 56 high.
class AppMenuRow extends StatelessWidget {
  const new({
    required this.label,
    required this.onTap,
    this.icon,
    this.leading,
    this.detail,
    this.detailDirection,
    this.detailKey,
    this.badge,
    this.danger = false,
    this.chevron = true,
    this.info = false,
    this.trailing,
    super.key,
  }) : assert(icon != null || leading != null, 'Give an icon or a leading');

  final IconData? icon;

  /// Replaces the icon tile (a gym logo); it must be 40 design pixels.
  final Widget? leading;
  final String label;
  final String? detail;

  /// LTR for values like `1.2.3 (45)` in Arabic.
  final TextDirection? detailDirection;

  /// For tests that read the detail.
  final Key? detailKey;

  /// Shown just before the chevron (a news dot, an unread count).
  final Widget? badge;
  final VoidCallback? onTap;
  final bool danger;

  /// The end chevron, for rows that open a screen or a sheet.
  final bool chevron;

  /// A row with no tap that is not greyed out (the version).
  final bool info;

  /// Shown at the end instead of the chevron (e.g. a switch).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null || info;
    final accent = !enabled
        ? palette.textTertiary
        : danger
        ? palette.error
        : scheme.primary;
    final detail = this.detail;
    final trailing = this.trailing;
    final badge = this.badge;
    return MergeSemantics(
      child: Semantics(
        button: trailing == null && onTap != null,
        enabled: enabled,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: AppDimens.targetLog),
            child: Padding(
              padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.sm),
              child: Row(
                spacing: AppDimens.sm2,
                children: [
                  leading ??
                      _MenuTile(icon: icon!, color: accent, enabled: enabled),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          label,
                          style: AppTextStyles.body.copyWith(
                            color: !enabled
                                ? palette.textTertiary
                                : danger
                                ? palette.error
                                : palette.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (detail != null)
                          Text(
                            detail,
                            key: detailKey,
                            textDirection: detailDirection,
                            style: AppTextStyles.caption.copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  ?badge,
                  if (trailing != null)
                    trailing
                  else if (chevron)
                    // Mirrors itself in RTL: points to the end edge in both
                    // languages, with the iOS look on iOS.
                    Icon(
                      AdaptiveIcons.forward(context),
                      size: AppDimens.iconMd,
                      color: palette.textTertiary,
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

/// Page dots for a short pager (the intro): the page you are on is a longer
/// brand pill, the others small dots. Mirrors in RTL; the width animates
/// unless Reduce Motion is on.
class AppPageDots extends StatelessWidget {
  const new({
    required this.count,
    required this.index,
    required this.semanticLabel,
    super.key,
  });

  final int count;
  final int index;

  /// e.g. "Step 2 of 5".
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return Semantics(
      label: semanticLabel,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            for (var i = 0; i < count; i++)
              AnimatedContainer(
                duration: duration,
                width: i == index ? 22 : 6,
                height: 6,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  color: i == index
                      ? palette.brand
                      : palette.textTertiary.withValues(alpha: 0.45),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
