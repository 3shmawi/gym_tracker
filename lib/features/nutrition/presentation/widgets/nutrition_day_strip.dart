import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The last 7 days, oldest first, each with a mark for its answer. On a
/// narrow phone it scrolls, starting at today.
class NutritionDayStrip extends StatelessWidget {
  const new({
    required this.days,
    required this.byDay,
    required this.selected,
    required this.onSelect,
    super.key,
  });

  final List<String> days;
  final Map<String, NutritionDay> byDay;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = math.max<double>(
        AppDimens.minTouchTarget,
        box.maxWidth / days.length,
      );
      return SingleChildScrollView(
        key: const Key('nutrition_days'),
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: Row(
          children: [
            for (final day in days)
              SizedBox(
                width: width,
                child: _Day(
                  key: Key('nutrition_day_$day'),
                  day: day,
                  answer: byDay[day]?.answer,
                  selected: day == selected,
                  today: day == days.last,
                  onTap: () => onSelect(day),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _Day extends StatelessWidget {
  const new({
    required this.day,
    required this.answer,
    required this.selected,
    required this.today,
    required this.onTap,
    super.key,
  });

  final String day;
  final NutritionAnswer? answer;
  final bool selected;
  final bool today;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final answer = this.answer;
    final radius = BorderRadius.circular(AppDimens.radiusMd + 4);
    return Semantics(
      button: true,
      selected: selected,
      label: l10n.nutritionDayState(
        NutritionFormat.fullDate(l10n, day),
        answer == null
            ? l10n.nutritionNotLogged
            : NutritionFormat.answer(l10n, answer, today: today),
      ),
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: selected ? palette.surfaceSolid : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: AppDimens.xs / 2,
              vertical: AppDimens.sm,
            ),
            child: Column(
              spacing: AppDimens.xs + 2,
              children: [
                SizedBox(
                  height: MediaQuery.textScalerOf(context).scale(18),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      NutritionFormat.shortWeekday(l10n, day),
                      style: AppTextStyles.caption.copyWith(
                        color: selected
                            ? palette.textPrimary
                            : palette.textSecondary,
                        fontWeight: selected
                            ? FontWeight.w800
                            : FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                _Mark(answer: answer),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Followed: a filled check. Partly: half full. Not followed: a grey minus
/// ring (never red). Not logged: a dashed ring.
class _Mark extends StatelessWidget {
  const new({required this.answer});

  final NutritionAnswer? answer;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final size = AppDimens.scaled(32);
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: NutritionMarkPainter(
          answer: answer,
          fill: palette.brand,
          ring: palette.textTertiary,
        ),
        child: switch (answer) {
          NutritionAnswer.followed => Icon(
            AdaptiveIcons.check(context),
            size: size * 0.6,
            color: palette.onBrand,
          ),
          NutritionAnswer.notFollowed => Icon(
            AdaptiveIcons.minus(context),
            size: size * 0.5,
            color: palette.textSecondary,
          ),
          _ => null,
        },
      ),
    );
  }
}

/// The circle of a day's mark.
class NutritionMarkPainter extends CustomPainter {
  const new({required this.answer, required this.fill, required this.ring});

  final NutritionAnswer? answer;
  final Color fill;
  final Color ring;

  static const _dashes = 12;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(1);
    final paint = Paint()..strokeWidth = 2;
    switch (answer) {
      case NutritionAnswer.followed:
        canvas.drawOval(Offset.zero & size, paint..color = fill);
      case NutritionAnswer.partly:
        canvas
          ..drawArc(rect, 0, math.pi, false, paint..color = fill)
          ..drawOval(rect, paint..style = PaintingStyle.stroke);
      case NutritionAnswer.notFollowed:
        canvas.drawOval(
          rect,
          paint
            ..style = PaintingStyle.stroke
            ..color = ring,
        );
      case null:
        paint
          ..style = PaintingStyle.stroke
          ..color = ring;
        const sweep = 2 * math.pi / _dashes;
        for (var i = 0; i < _dashes; i++) {
          canvas.drawArc(rect, i * sweep, sweep * 0.6, false, paint);
        }
    }
  }

  @override
  bool shouldRepaint(NutritionMarkPainter old) =>
      old.answer != answer || old.fill != fill || old.ring != ring;
}
