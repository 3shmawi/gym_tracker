import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/presentation/body_format.dart';
import 'package:gym_tracker/features/body/presentation/body_photos_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show DateFormat;

/// One photo of a pose on one day.
class _Candidate {
  const new(this.day, this.photo);

  final BodyPhotoDay day;
  final BodyPhoto photo;
}

/// "Compare photos": two days of the same pose side by side, each with its
/// date and the weight of that day's measurement. Starts with the oldest and
/// the newest day of the pose (the pose with at least two days first).
class BodyCompareSheet extends StatefulWidget {
  const new({
    required this.days,
    required this.units,
    required this.loadBytes,
    this.onCompared,
    super.key,
  });

  /// Newest day first.
  final List<BodyPhotoDay> days;
  final BodyUnits units;
  final Future<Uint8List?> Function(String id) loadBytes;

  /// A comparison is on screen (analytics: the pose only).
  final ValueChanged<BodyPose>? onCompared;

  @override
  State<BodyCompareSheet> createState() => _BodyCompareSheetState();
}

class _BodyCompareSheetState extends State<BodyCompareSheet> {
  late BodyPose _pose;
  int _before = 0;
  int _after = 0;

  /// The poses that have a photo, the one with the most days first.
  late final List<BodyPose> _poses = _posesWithPhotos();

  List<BodyPose> _posesWithPhotos() {
    final poses = [
      for (final p in BodyPose.values)
        if (_candidates(p).isNotEmpty) p,
    ];
    return poses;
  }

  /// One photo per day of [pose], oldest day first.
  List<_Candidate> _candidates(BodyPose pose) =>
      [
        for (final day in widget.days.reversed)
          for (final p in day.photos)
            if (p.pose == pose) ...[_Candidate(day, p)],
      ].fold<List<_Candidate>>([], (list, c) {
        // The first photo of the pose on each day.
        if (list.isEmpty || list.last.day.day != c.day.day) list.add(c);
        return list;
      });

  @override
  void initState() {
    super.initState();
    _pose = _poses.firstWhere(
      (p) => _candidates(p).length >= 2,
      orElse: () => _poses.isEmpty ? BodyPose.front : _poses.first,
    );
    _reset();
    _announce();
  }

  void _reset() {
    final list = _candidates(_pose);
    _before = 0;
    _after = list.isEmpty ? 0 : list.length - 1;
  }

  void _announce() {
    if (_candidates(_pose).length >= 2) widget.onCompared?.call(_pose);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final list = _candidates(_pose);
    final locale = Localizations.localeOf(context).toString();
    String date(_Candidate c) =>
        (DateFormat.yMMMd(locale)..useNativeDigits = false).format(c.day.day);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppDimens.md,
          0,
          AppDimens.md,
          AppDimens.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.sm2,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.bodyCompareTitle,
                style: AppTextStyles.title.copyWith(color: palette.textPrimary),
              ),
            ),
            AppSectionLabel(l10n.bodyComparePose),
            Wrap(
              spacing: AppDimens.sm,
              runSpacing: AppDimens.sm,
              children: [
                for (final p in _poses)
                  AppChoiceChip(
                    key: Key('body_compare_pose_${p.name}'),
                    label: BodyFormat.poseName(l10n, p),
                    selected: p == _pose,
                    onTap: () => setState(() {
                      _pose = p;
                      _reset();
                      _announce();
                    }),
                  ),
              ],
            ),
            if (list.length < 2)
              Padding(
                padding: EdgeInsetsDirectional.symmetric(
                  vertical: AppDimens.md,
                ),
                child: Text(
                  l10n.bodyCompareNeedTwo,
                  key: const Key('body_compare_need_two'),
                  textAlign: TextAlign.center,
                  style: AppTextStyles.body.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              )
            else ...[
              _DatePicker(
                label: l10n.bodyCompareBefore,
                keyPrefix: 'body_compare_before',
                dates: [for (final c in list) date(c)],
                selected: _before,
                onPick: (i) => setState(() => _before = i),
              ),
              _DatePicker(
                label: l10n.bodyCompareAfter,
                keyPrefix: 'body_compare_after',
                dates: [for (final c in list) date(c)],
                selected: _after,
                onPick: (i) => setState(() => _after = i),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppDimens.sm2,
                children: [
                  Expanded(
                    child: _Side(
                      key: const Key('body_compare_left'),
                      title: l10n.bodyCompareBefore,
                      candidate: list[_before],
                      date: date(list[_before]),
                      units: widget.units,
                      loadBytes: widget.loadBytes,
                    ),
                  ),
                  Expanded(
                    child: _Side(
                      key: const Key('body_compare_right'),
                      title: l10n.bodyCompareAfter,
                      candidate: list[_after],
                      date: date(list[_after]),
                      units: widget.units,
                      loadBytes: widget.loadBytes,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A row of dates that scrolls sideways; the picked date is always scrolled
/// into view (the newest date starts picked in "After" and can sit past the
/// edge on a small phone).
class _DatePicker extends StatefulWidget {
  const new({
    required this.label,
    required this.keyPrefix,
    required this.dates,
    required this.selected,
    required this.onPick,
  });

  final String label;
  final String keyPrefix;
  final List<String> dates;
  final int selected;
  final ValueChanged<int> onPick;

  @override
  State<_DatePicker> createState() => _DatePickerState();
}

class _DatePickerState extends State<_DatePicker> {
  final GlobalKey _picked = GlobalKey();

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(_DatePicker old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected || old.dates != widget.dates) {
      _reveal();
    }
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _picked.currentContext;
      if (!mounted || chip == null) return;
      // Only the row moves: the sheet's own scroll stays where it is.
      final row = Scrollable.maybeOf(chip);
      if (row == null) return;
      row.position.ensureVisible(chip.findRenderObject()!, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppDimens.xs,
      children: [
        AppSectionLabel(widget.label),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: AppDimens.sm,
            children: [
              for (var i = 0; i < widget.dates.length; i++)
                KeyedSubtree(
                  key: i == widget.selected ? _picked : null,
                  child: AppChoiceChip(
                    key: Key('${widget.keyPrefix}_$i'),
                    label: widget.dates[i],
                    selected: i == widget.selected,
                    onTap: () => widget.onPick(i),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Side extends StatelessWidget {
  const new({
    required this.title,
    required this.candidate,
    required this.date,
    required this.units,
    required this.loadBytes,
    super.key,
  });

  final String title;
  final _Candidate candidate;
  final String date;
  final BodyUnits units;
  final Future<Uint8List?> Function(String id) loadBytes;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final weight = candidate.day.entry?.values[BodyMetric.weight];
    final caption = weight == null
        ? date
        : '$date · ${BodyFormat.value(l10n, units, BodyMetric.weight, weight)}';
    return Semantics(
      container: true,
      label: '$title, $caption',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.xs,
        children: [
          AspectRatio(
            aspectRatio: 3 / 4,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppDimens.radiusSm),
              child: FutureBuilder<Uint8List?>(
                future: loadBytes(candidate.photo.id),
                builder: (context, snapshot) {
                  final bytes = snapshot.data;
                  if (bytes == null) {
                    return ColoredBox(
                      color: palette.fillSubtle,
                      child: Icon(
                        AdaptiveIcons.photo(context),
                        color: palette.textSecondary,
                      ),
                    );
                  }
                  return Image.memory(
                    bytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: 480,
                    excludeFromSemantics: true,
                  );
                },
              ),
            ),
          ),
          Text(
            caption,
            textAlign: TextAlign.center,
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
        ],
      ),
    );
  }
}
