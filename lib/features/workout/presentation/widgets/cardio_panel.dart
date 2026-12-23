import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_format.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/cardio_tiles.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/cardio_value_sheet.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The dock for a cardio round, in the frame of `LogPanel`: the round and its
/// target, the time (typed, or from the stopwatch) and the distance, and one
/// Log button that says what it will save.
class CardioPanel extends StatefulWidget {
  const new({
    required this.exercise,
    required this.round,
    required this.now,
    required this.onLog,
    required this.onTimerStart,
    required this.onTimerStop,
    required this.onTimerReset,
    this.secs,
    this.meters,
    this.timer,
    this.timerOwner,
    this.partnerName,
    super.key,
  });

  final Exercise exercise;

  /// 1-based.
  final int round;

  /// What is filled in; null = empty.
  final int? secs;
  final int? meters;

  /// The workout's stopwatch, whichever exercise holds it.
  final CardioTimer? timer;

  /// The name of the exercise holding [timer] when it isn't this one.
  final String? timerOwner;
  final String? partnerName;
  final DateTime Function() now;
  final void Function(int? secs, int? meters) onLog;
  final VoidCallback onTimerStart;
  final VoidCallback onTimerStop;
  final VoidCallback onTimerReset;

  @override
  State<CardioPanel> createState() => _CardioPanelState();
}

class _CardioPanelState extends State<CardioPanel> {
  /// Typed values replace the filled-in ones.
  int? _typedSecs;
  int? _typedMeters;
  Timer? _tick;
  int _shown = 0;

  /// This exercise's stopwatch.
  CardioTimer? get _own =>
      widget.timer?.exerciseId == widget.exercise.id ? widget.timer : null;

  /// The stopwatch's time wins over the typed or filled-in one; under one
  /// second it is no time.
  int? get _secs {
    final own = _own;
    if (own == null) return _typedSecs ?? widget.secs;
    final s = own.seconds(widget.now());
    return s < 1 ? null : s;
  }

  int? get _meters => _typedMeters ?? widget.meters;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(CardioPanel old) {
    super.didUpdateWidget(old);
    _sync();
  }

  /// Ticks only while this exercise's stopwatch runs.
  void _sync() {
    if (!(_own?.running ?? false)) {
      _tick?.cancel();
      _tick = null;
      return;
    }
    _shown = _own!.seconds(widget.now());
    _tick ??= Timer.periodic(const Duration(milliseconds: 250), (_) {
      final own = _own;
      if (!mounted || own == null) return;
      final s = own.seconds(widget.now());
      if (s != _shown) setState(() => _shown = s);
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _typeTime() async {
    final secs = await showCardioTimeSheet(context, secs: _secs);
    if (secs == null || !mounted) return;
    if (_own != null) widget.onTimerReset();
    setState(() => _typedSecs = secs);
  }

  Future<void> _typeDistance() async {
    final meters = await showCardioDistanceSheet(
      context,
      meters: _meters,
      inMeters: widget.exercise.inMeters,
    );
    if (meters == null || !mounted) return;
    setState(() => _typedMeters = meters);
  }

  void _log() {
    final secs = _secs;
    final meters = _meters;
    if (secs == null && meters == null) return;
    widget.onLog(secs, meters);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final e = widget.exercise;
    final own = _own;
    final secs = _secs;
    final meters = _meters;
    final inUse = widget.timer != null && own == null;
    // Time first in the button, as the eye reads the tiles.
    final value = [
      if (secs != null) WorkoutFormat.ltr(CardioFormat.clock(secs)),
      if (meters != null)
        CardioFormat.distance(l10n, meters, inMeters: e.inMeters),
    ].join(' · ');
    final logLabel = value.isEmpty
        ? l10n.cardioLogEmpty
        : l10n.cardioLog(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.sm2,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppDimens.sm,
          children: [
            Text(
              l10n.cardioRoundOf(widget.round, e.targetSets),
              style: AppTextStyles.title.copyWith(color: palette.textPrimary),
            ),
            Text(
              CardioFormat.target(l10n, e.copyWith(targetSets: 1)),
              style: AppTextStyles.caption.copyWith(
                color: palette.textSecondary,
              ),
            ),
          ],
        ),
        CardioTiles(
          secs: secs,
          meters: meters,
          inMeters: e.inMeters,
          onTime: () => unawaited(_typeTime()),
          onDistance: () => unawaited(_typeDistance()),
        ),
        Row(
          spacing: AppDimens.sm,
          children: [
            Expanded(
              child: AppSecondaryButton(
                key: const Key('cardio_timer_button'),
                icon: own?.running ?? false ? Icons.stop : Icons.play_arrow,
                label: own == null
                    ? l10n.cardioStart
                    : own.running
                    ? l10n.cardioStop
                    : l10n.cardioContinue,
                onPressed: inUse
                    ? null
                    : own?.running ?? false
                    ? widget.onTimerStop
                    : widget.onTimerStart,
              ),
            ),
            if (own != null && !own.running)
              Expanded(
                child: AppSecondaryButton(
                  key: const Key('cardio_timer_reset'),
                  label: l10n.cardioReset,
                  onPressed: widget.onTimerReset,
                ),
              ),
          ],
        ),
        if (inUse && widget.timerOwner != null)
          Text(
            l10n.cardioTimerInUse(widget.timerOwner!),
            textAlign: TextAlign.center,
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
        if (Cardio.tooFast(secs, meters))
          Text(
            l10n.cardioTooFast,
            key: const Key('cardio_too_fast'),
            textAlign: TextAlign.center,
            style: AppTextStyles.caption.copyWith(color: palette.error),
          ),
        AppPrimaryButton(
          key: const Key('log_set_button'),
          icon: Icons.check,
          label: logLabel,
          onPressed: value.isEmpty ? null : _log,
        ),
        if (widget.partnerName != null)
          Text(
            l10n.workoutThenPartner(widget.partnerName!),
            textAlign: TextAlign.center,
            style: AppTextStyles.caption.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
      ],
    );
  }
}
