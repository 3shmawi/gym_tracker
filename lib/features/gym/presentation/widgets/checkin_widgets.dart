import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_format.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/coach_profile_cards.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_week.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// A round face for a mood from 1 (very bad) to 5 (great): two eyes and a
/// mouth that bends from a frown to a smile. Drawn, so it looks the same on
/// every phone and needs no emoji font.
class CheckinFace extends StatelessWidget {
  const new({
    required this.level,
    required this.color,
    this.size = 30,
    super.key,
  });

  final int level;
  final Color color;

  /// Design pixels.
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size.square(AppDimens.scaled(size)),
      painter: _FacePainter(level: level, color: color),
    ),
  );
}

class _FacePainter extends CustomPainter {
  const new({required this.level, required this.color});

  final int level;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.07
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(
      size.center(Offset.zero),
      w / 2 - stroke.strokeWidth,
      stroke,
    );
    final eye = Paint()..color = color;
    canvas
      ..drawCircle(Offset(w * 0.36, w * 0.4), w * 0.045, eye)
      ..drawCircle(Offset(w * 0.64, w * 0.4), w * 0.045, eye);
    // 1: deep frown … 3: flat … 5: wide smile.
    final bend = (level.clamp(1, 5) - 3) * w * 0.12;
    final mouth = Path()
      ..moveTo(w * 0.3, w * 0.66)
      ..quadraticBezierTo(w * 0.5, w * 0.66 + bend, w * 0.7, w * 0.66);
    canvas.drawPath(mouth, stroke);
  }

  @override
  bool shouldRepaint(_FacePainter old) =>
      old.level != level || old.color != color;
}

/// The five faces of "How was your week?": one choice, at least 48 × 48 each,
/// every one with a word for screen readers. Nothing is chosen at first.
class CheckinFaces extends StatelessWidget {
  const new({required this.value, required this.onChanged, super.key});

  final int? value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final primary = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.xs,
      children: [
        Row(
          spacing: AppDimens.xs,
          children: [
            for (var level = 1; level <= 5; level++)
              Expanded(
                child: _FaceChoice(
                  key: Key('checkin_mood_$level'),
                  level: level,
                  selected: value == level,
                  label: l10n.checkinMoodValue(
                    CheckinFormat.mood(l10n, level),
                    level,
                  ),
                  color: value == level ? primary : palette.textPrimary,
                  onTap: () => onChanged(level),
                ),
              ),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(child: _Caption(l10n.checkinMood1)),
            Flexible(child: _Caption(l10n.checkinMood5)),
          ],
        ),
      ],
    );
  }
}

class _Caption extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: AppTextStyles.caption.copyWith(color: context.palette.textSecondary),
  );
}

class _FaceChoice extends StatelessWidget {
  const new({
    required this.level,
    required this.selected,
    required this.label,
    required this.color,
    required this.onTap,
    super.key,
  });

  final int level;
  final bool selected;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final primary = Theme.of(context).colorScheme.primary;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      // The ink below is hidden from screen readers (the face has no text),
      // so the tap is declared here.
      onTap: onTap,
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
            constraints: BoxConstraints(
              minHeight: math.max(
                AppDimens.minTouchTarget,
                AppDimens.scaled(52),
              ),
            ),
            child: Center(
              child: CheckinFace(level: level, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

/// An optional score from 1 to 5 (energy, sleep, hunger) with a "Skip" choice
/// for "not set". Wraps on narrow screens.
class CheckinScale extends StatelessWidget {
  const new({
    required this.keyName,
    required this.label,
    required this.hint,
    required this.value,
    required this.onChanged,
    super.key,
  });

  /// `energy`, `sleep` or `hunger`: the keys of its choices.
  final String keyName;
  final String label;
  final String hint;
  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.xs,
      children: [
        Semantics(
          container: true,
          child: Text(
            label,
            style: AppTextStyles.body.copyWith(
              color: palette.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Wrap(
          spacing: AppDimens.sm,
          runSpacing: AppDimens.sm,
          children: [
            for (var n = 1; n <= 5; n++)
              AppChoiceChip(
                key: Key('checkin_${keyName}_$n'),
                label: '$n',
                semanticLabel: l10n.checkinScaleValue(label, n),
                selected: value == n,
                onTap: () => onChanged(n),
              ),
            AppChoiceChip(
              key: Key('checkin_${keyName}_skip'),
              label: l10n.checkinSkip,
              semanticLabel: '$label: ${l10n.checkinSkip}',
              selected: value == null,
              onTap: () => onChanged(null),
            ),
          ],
        ),
        _Caption(hint),
      ],
    );
  }
}

/// "Followed the plan": 0 to 100 in steps of 10, or "Not set". Moving the
/// slider sets it; the "Not set" choice clears it.
class CheckinPlanSlider extends StatelessWidget {
  const new({required this.value, required this.onChanged, super.key});

  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final set = value != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.xs,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                container: true,
                child: Text(
                  l10n.checkinPlanTitle,
                  style: AppTextStyles.body.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                set ? l10n.checkinPlanValue(value!) : l10n.checkinNotSet,
                key: const Key('checkin_plan_value'),
                style: AppTextStyles.body.copyWith(
                  color: set ? palette.textPrimary : palette.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        // Not set: the thumb rests in the middle, quiet; touching it sets it.
        SliderTheme(
          data: SliderTheme.of(context)
              .copyWith(showValueIndicator: ShowValueIndicator.never),
          child: Slider.adaptive(
            key: const Key('checkin_plan'),
            value: (value ?? 50).toDouble(),
            max: 100,
            divisions: 10,
            activeColor: set ? null : palette.fillSubtle,
            inactiveColor: palette.fillSubtle,
            thumbColor: set ? null : palette.textSecondary,
            semanticFormatterCallback: (v) => l10n.checkinPlanValue(v.round()),
            onChangeStart: (v) {
              if (!set) onChanged(v.round());
            },
            onChanged: (v) => onChanged(v.round()),
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppChoiceChip(
            key: const Key('checkin_plan_unset'),
            label: l10n.checkinNotSet,
            selected: !set,
            onTap: () => onChanged(null),
          ),
        ),
      ],
    );
  }
}

/// One of the person's earlier check-ins: the week, the mood, whether the
/// measurement was shared (with Stop sharing) and the coach's reply.
class PastCheckinTile extends StatelessWidget {
  const new({
    required this.checkin,
    required this.coachName,
    required this.onStopSharing,
    this.onRemoveNutrition,
    this.divider = true,
    super.key,
  });

  final Checkin checkin;
  final String coachName;

  /// Runs after the person confirmed.
  final ValueChanged<Checkin> onStopSharing;

  /// Shows the nutrition counts with "Remove"; null hides them. Runs after
  /// the person confirmed.
  final ValueChanged<Checkin>? onRemoveNutrition;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final reply = checkin.coachReply;
    final nutrition = checkin.nutrition;
    final removeNutrition = onRemoveNutrition;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: divider
            ? Border(bottom: BorderSide(color: palette.fillSubtle))
            : null,
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.xs,
          children: [
            Row(
              spacing: AppDimens.sm2,
              children: [
                CheckinFace(level: checkin.mood, color: palette.textPrimary),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.checkinPastWeek(
                          CheckinFormat.day(l10n, checkin.weekStart),
                        ),
                        style: AppTextStyles.body.copyWith(
                          color: palette.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        l10n.checkinPastMood(
                          CheckinFormat.mood(l10n, checkin.mood),
                        ),
                        style: AppTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (checkin.hasReply)
                  Flexible(
                    child: AppBadge(
                      label: l10n.checkinCoachReplied,
                      tone: AppTone.up,
                    ),
                  ),
              ],
            ),
            if (checkin.bodyShared || checkin.photoCount > 0)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      checkin.bodyShared
                          ? (checkin.photoCount > 0
                                ? l10n.checkinBodySharedPhotos(
                                    checkin.photoCount,
                                  )
                                : l10n.checkinBodyShared)
                          : l10n.checkinPhotosShared(checkin.photoCount),
                      style: AppTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                  TextButton(
                    key: Key('checkin_stop_${checkin.id}'),
                    onPressed: () async {
                      if (await askStopSharingCheckin(
                        context,
                        withPhotos: checkin.photoCount > 0,
                        withNutrition: checkin.nutrition != null,
                      )) {
                        onStopSharing(checkin);
                      }
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: palette.error,
                      minimumSize: const Size(
                        AppDimens.minTouchTarget,
                        AppDimens.minTouchTarget,
                      ),
                    ),
                    child: Text(l10n.checkinStopSharing),
                  ),
                ],
              ),
            if (nutrition != null && removeNutrition != null)
              CheckinNutritionWeek(
                key: Key('checkin_nutrition_${checkin.id}'),
                counts: nutrition,
                coachName: coachName,
                onRemove: () => removeNutrition(checkin),
              ),
            if (reply != null)
              DecoratedBox(
                key: Key('checkin_reply_${checkin.id}'),
                decoration: BoxDecoration(
                  color: palette.fillSubtle,
                  borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                ),
                child: Padding(
                  padding: EdgeInsetsDirectional.all(AppDimens.sm2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: AppDimens.xs,
                    children: [
                      Text(
                        l10n.coachWorkspaceName(coachName),
                        style: AppTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      // The coach's words: the direction follows them.
                      SizedBox(
                        width: double.infinity,
                        child: Text(
                          reply,
                          textDirection: CheckinFormat.directionOf(reply),
                          textAlign: TextAlign.start,
                          style: AppTextStyles.body.copyWith(
                            color: palette.textPrimary,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// "Stop sharing this measurement?" Returns true when the person confirms.
Future<bool> askStopSharingCheckin(
  BuildContext context, {
  bool withPhotos = false,
  bool withNutrition = false,
}) async {
  final l10n = context.l10n;
  final answer = await showAppSheet<bool>(
    context: context,
    builder: (sheet) => CoachConfirmSheet(
      title: l10n.checkinStopSharingTitle,
      // With photos everything goes, the nutrition counts too.
      body: withPhotos
          ? withNutrition
                ? l10n.checkinStopSharingBodyAll
                : l10n.checkinStopSharingBodyPhotos
          : l10n.checkinStopSharingBody,
      confirmKey: const Key('checkin_stop_confirm'),
      confirmLabel: l10n.checkinStopSharingConfirm,
      stayKey: const Key('checkin_stop_keep'),
      stayLabel: l10n.checkinStopSharingKeep,
    ),
  );
  return answer ?? false;
}

/// "Nutrition this week": four day counts, why they are there and, on a sent
/// check-in, "Remove from this check-in" (asks first).
class CheckinNutritionWeek extends StatelessWidget {
  const new({
    required this.counts,
    required this.coachName,
    this.onRemove,
    super.key,
  });

  final NutritionWeekCounts counts;
  final String coachName;

  /// Runs after the person confirmed; null hides the button.
  final VoidCallback? onRemove;

  Future<void> _remove(BuildContext context) async {
    final l10n = context.l10n;
    final yes = await showAppSheet<bool>(
      context: context,
      builder: (_) => CoachConfirmSheet(
        title: l10n.checkinNutritionRemoveTitle,
        body: l10n.checkinNutritionRemoveBody,
        confirmKey: const Key('checkin_nutrition_remove_confirm'),
        confirmLabel: l10n.checkinNutritionRemoveConfirm,
        stayKey: const Key('checkin_nutrition_remove_keep'),
        stayLabel: l10n.checkinNutritionRemoveKeep,
      ),
    );
    if (yes ?? false) onRemove!();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final cells = [
      (counts.followed, l10n.checkinNutritionFollowed),
      (counts.partly, l10n.checkinNutritionPartly),
      (counts.notFollowed, l10n.checkinNutritionNotFollowed),
      (counts.notLogged, l10n.checkinNutritionNotLogged),
    ];
    Widget cell((int, String) value) => MergeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.fillSubtle,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.symmetric(
            horizontal: AppDimens.xs,
            vertical: AppDimens.sm,
          ),
          child: Column(
            children: [
              Text(
                '${value.$1}',
                style: AppTextStyles.title.copyWith(
                  color: palette.textPrimary,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                value.$2,
                textAlign: TextAlign.center,
                style: AppTextStyles.caption.copyWith(
                  color: palette.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.sm,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.checkinNutritionTitle,
            style: AppTextStyles.title.copyWith(
              color: palette.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        // Four across, or two by two where the words would not fit.
        LayoutBuilder(
          builder: (context, box) {
            final perRow =
                box.maxWidth < MediaQuery.textScalerOf(context).scale(300)
                ? 2
                : 4;
            return Column(
              spacing: AppDimens.sm,
              children: [
                for (var i = 0; i < cells.length; i += perRow)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppDimens.sm,
                      children: [
                        for (final value in cells.skip(i).take(perRow))
                          Expanded(child: cell(value)),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        Text(
          l10n.checkinNutritionWhy(
            '\u2068${l10n.coachWorkspaceName(coachName)}\u2069',
          ),
          style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
        ),
        if (onRemove != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const Key('checkin_nutrition_remove'),
              onPressed: () => _remove(context),
              style: TextButton.styleFrom(
                foregroundColor: palette.error,
                minimumSize: const Size(
                  AppDimens.minTouchTarget,
                  AppDimens.minTouchTarget,
                ),
              ),
              child: Text(l10n.checkinNutritionRemove),
            ),
          ),
      ],
    );
  }
}
