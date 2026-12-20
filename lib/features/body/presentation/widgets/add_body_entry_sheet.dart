import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/data/body_photo_processor.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_entry_rules.dart';
import 'package:gym_tracker/features/body/presentation/body_format.dart';
import 'package:gym_tracker/features/body/presentation/body_photo_changes.dart';
import 'package:gym_tracker/features/body/presentation/body_photo_picker.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/plan_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show DateFormat;

/// Saves what was typed; null when saved, else why not (the sheet stays
/// open with the numbers in place).
typedef BodyEntrySave = Future<AppFailure?> Function(
  Map<BodyMetric, double> values,
  DateTime measuredAt,
  String? note,
  BodyPhotoChanges photos,
);

/// "Add measurement" / "Edit measurement": weight first, "More
/// measurements" and "InBody numbers" open the rest, a date (no future
/// days) and a note. Typed numbers are checked by [BodyEntryRules] as they
/// are typed; Save waits for at least one valid number and no error. Pops
/// itself when saved (or deleted).
class AddBodyEntrySheet extends StatefulWidget {
  const new({
    required this.units,
    required this.now,
    required this.onSave,
    this.initial,
    this.onDelete,
    this.autofocus = true,
    this.photoPicker,
    this.existingPhotos = const [],
    this.loadPhoto,
    this.processPhoto = processBodyPhotoOnIsolate,
    super.key,
  });

  final BodyUnits units;

  /// Puts the keyboard on the weight field when a new measurement opens.
  final bool autofocus;

  /// Today, local time (the newest day that can be picked).
  final DateTime now;
  final BodyEntrySave onSave;

  /// The entry being edited; null: a new one.
  final BodyEntry? initial;

  /// Edit only: deletes the entry (after the sheet's own confirmation).
  final Future<AppFailure?> Function()? onDelete;

  /// Where photos come from; null: no photo section (the photos are off).
  final BodyPhotoPicker? photoPicker;

  /// The photos the entry has already (edit), and how to show them.
  final List<BodyPhoto> existingPhotos;
  final Future<Uint8List?> Function(String id)? loadPhoto;

  /// Cleans a picked photo (`processBodyPhoto`, off the UI isolate).
  final Future<Result<Uint8List>> Function(Uint8List raw) processPhoto;

  @override
  State<AddBodyEntrySheet> createState() => _AddBodyEntrySheetState();
}

class _AddBodyEntrySheetState extends State<AddBodyEntrySheet> {
  final Map<BodyMetric, TextEditingController> _fields = {
    for (final m in BodyMetric.values) m: TextEditingController(),
  };
  final _note = TextEditingController();
  late DateTime _at;
  late bool _moreOpen;
  late bool _inbodyOpen;
  bool _busy = false;
  AppFailure? _failure;

  // Photos: what was added in this sheet, what was removed, the progress and
  // the last problem.
  final List<PendingBodyPhoto> _added = [];
  final Set<String> _removed = {};
  bool _preparing = false;
  String? _photoError;

  /// The text each field started with when editing, so a field left alone
  /// keeps its exact stored value (shown numbers are rounded).
  final _startText = <BodyMetric, String>{};

  /// Room kept under the field being edited, so its error line shows above
  /// the keyboard.
  EdgeInsets get _fieldScroll =>
      EdgeInsets.fromLTRB(20, 20, 20, AppDimens.xl * 2);

  bool get _editing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _at = initial?.measuredAt.toLocal() ?? widget.now;
    if (initial != null) {
      for (final MapEntry(:key, :value) in initial.values.entries) {
        final text = BodyFormat.number(widget.units, key, value);
        _fields[key]!.text = text;
        _startText[key] = text;
      }
      _note.text = initial.note ?? '';
    }
    bool has(List<BodyMetric> group) => group.any(_startText.containsKey);
    _moreOpen = has(BodyMetricGroups.more);
    _inbodyOpen = has(BodyMetricGroups.inbody);
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    _note.dispose();
    super.dispose();
  }

  /// The stored value of what is typed for [metric], or null.
  BodyNumber _read(BodyMetric metric) {
    final text = _fields[metric]!.text;
    if (text.trim().isEmpty) {
      return (value: null, problem: BodyEntryProblem.empty);
    }
    final start = _startText[metric];
    final original = widget.initial?.values[metric];
    if (start != null && start == text.trim() && original != null) {
      return (value: original, problem: null);
    }
    return BodyEntryRules.parseMetric(metric, text, widget.units);
  }

  Map<BodyMetric, double> get _values => {
    for (final m in BodyMetric.values) m: ?_read(m).value,
  };

  BodyEntryProblem? get _noteProblem =>
      BodyEntryRules.checkNote(BodyEntryRules.cleanNote(_note.text));

  bool get _canSave {
    if (_busy) return false;
    for (final m in BodyMetric.values) {
      final problem = _read(m).problem;
      if (problem != null && problem != BodyEntryProblem.empty) return false;
    }
    if (_noteProblem != null) return false;
    final values = _values;
    return BodyEntryRules.check(
          values: values,
          measuredAt: _at,
          now: widget.now,
          note: BodyEntryRules.cleanNote(_note.text),
        ) ==
        null;
  }

  String? _errorFor(AppLocalizations l10n, BodyMetric metric) {
    final problem = _read(metric).problem;
    String bound(num v) => BodyFormat.limit(l10n, widget.units, metric, v);
    return switch (problem) {
      null || BodyEntryProblem.empty => null,
      BodyEntryProblem.tooLong => l10n.bodyErrTooLong,
      BodyEntryProblem.notWhole => l10n.bodyErrWhole,
      BodyEntryProblem.outOfRange => l10n.bodyErrRange(
        bound(metric.min),
        bound(metric.max),
      ),
      _ => l10n.bodyErrNumber,
    };
  }

  Future<void> _pickDate() async {
    final l10n = context.l10n;
    final today = DateTime(widget.now.year, widget.now.month, widget.now.day);
    final picked = await showAdaptiveDatePicker(
      context: context,
      initial: DateTime(_at.year, _at.month, _at.day),
      first: BodyEntryRules.earliest.toLocal(),
      last: today,
      doneLabel: l10n.bodyPickerDone,
    );
    if (picked == null || !mounted) return;
    setState(() {
      final sameDay =
          picked.year == widget.now.year &&
          picked.month == widget.now.month &&
          picked.day == widget.now.day;
      // The time of day stays (now, for today).
      _at = sameDay
          ? widget.now
          : DateTime(
              picked.year,
              picked.month,
              picked.day,
              _at.hour,
              _at.minute,
            );
    });
  }

  List<BodyPhoto> get _keptPhotos => [
    for (final p in widget.existingPhotos)
      if (!_removed.contains(p.id)) p,
  ];

  int get _photoCount => _keptPhotos.length + _added.length;

  BodyPose _nextPose() {
    final used = {
      for (final p in _keptPhotos) p.pose,
      for (final p in _added) p.pose,
    };
    return [
      BodyPose.front,
      BodyPose.side,
      BodyPose.back,
    ].firstWhere((p) => !used.contains(p), orElse: () => BodyPose.other);
  }

  Future<void> _addPhoto() async {
    final picker = widget.photoPicker;
    if (picker == null ||
        _preparing ||
        _photoCount >= BodyPhotoRules.perEntry) {
      return;
    }
    final l10n = context.l10n;
    final source = await showAdaptiveActionSheet<BodyPhotoSource>(
      context: context,
      title: l10n.bodyPhotoSourceTitle,
      cancelLabel: l10n.commonCancel,
      actions: [
        AdaptiveAction(
          label: l10n.bodyPhotoTake,
          value: BodyPhotoSource.camera,
          icon: AdaptiveIcons.camera(context),
        ),
        AdaptiveAction(
          label: l10n.bodyPhotoChoose,
          value: BodyPhotoSource.library,
          icon: AdaptiveIcons.photo(context),
        ),
      ],
    );
    if (source == null || !mounted) return;
    setState(() {
      _preparing = true;
      _photoError = null;
    });
    String? error;
    PendingBodyPhoto? picked;
    try {
      final raw = await picker.pick(source);
      if (raw != null) {
        final cleaned = await widget.processPhoto(raw);
        switch (cleaned) {
          case Success(:final value):
            picked = PendingBodyPhoto(value, _nextPose());
          case Failed(:final failure):
            error = failure.message(l10n);
        }
      }
    } on BodyPhotoRejected {
      if (mounted) error = l10n.bodyPhotoInvalid;
    } on Object {
      // Permission denied, no camera: the plugin's message is not shown (it
      // can quote paths).
      if (mounted) error = l10n.bodyPhotoPickFailed;
    }
    if (!mounted) return;
    setState(() {
      _preparing = false;
      _photoError = error;
      if (picked != null && _photoCount < BodyPhotoRules.perEntry) {
        _added.add(picked);
      }
    });
  }

  Widget _photosSection(AppLocalizations l10n) {
    final palette = context.palette;
    final kept = _keptPhotos;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.sm,
      children: [
        for (final p in kept)
          _PhotoBlock(
            key: Key('body_photo_existing_${p.id}'),
            number: kept.indexOf(p) + 1,
            pose: p.pose,
            thumb: _Thumb(
              key: Key('body_photo_thumb_${p.id}'),
              load: widget.loadPhoto == null
                  ? null
                  : () => widget.loadPhoto!(p.id),
            ),
            onRemove: () => setState(() => _removed.add(p.id)),
          ),
        for (var i = 0; i < _added.length; i++)
          _PhotoBlock(
            key: Key('body_photo_new_$i'),
            number: kept.length + i + 1,
            pose: _added[i].pose,
            thumb: _Thumb(bytes: _added[i].bytes),
            onPose: (pose) =>
                setState(() => _added[i] = _added[i].withPose(pose)),
            onRemove: () => setState(() => _added.removeAt(i)),
          ),
        if (_preparing)
          Semantics(
            liveRegion: true,
            child: Row(
              key: const Key('body_photo_preparing'),
              spacing: AppDimens.sm2,
              children: [
                SizedBox(
                  width: AppDimens.iconMd,
                  height: AppDimens.iconMd,
                  child: const CircularProgressIndicator.adaptive(),
                ),
                Expanded(
                  child: Text(
                    l10n.bodyPhotoPreparing,
                    style: AppTextStyles.body.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (_photoCount < BodyPhotoRules.perEntry)
          AppDashedButton(
            key: const Key('body_add_photo'),
            label: l10n.bodyPhotosAddButton,
            icon: AdaptiveIcons.photo(context),
            onPressed: _preparing || _busy
                ? null
                : () => unawaited(_addPhoto()),
          )
        else
          Text(
            l10n.bodyPhotosMost,
            key: const Key('body_photos_most'),
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
        if (_photoError != null)
          Semantics(
            liveRegion: true,
            child: Text(
              _photoError!,
              key: const Key('body_photo_error'),
              style: AppTextStyles.body.copyWith(
                color: palette.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final failure = await widget.onSave(
      _values,
      _at,
      BodyEntryRules.cleanNote(_note.text),
      BodyPhotoChanges(add: List.of(_added), removeIds: Set.of(_removed)),
    );
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _failure = failure;
    });
  }

  Future<void> _delete() async {
    final l10n = context.l10n;
    final sure = await showPlanDeleteSheet(
      context,
      title: l10n.bodyDeleteTitle,
      body: l10n.bodyDeleteBody,
      confirmLabel: l10n.bodyDelete,
    );
    if (!sure || !mounted) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final failure = await widget.onDelete!();
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _failure = failure;
    });
  }

  Widget _field(
    AppLocalizations l10n,
    BodyMetric metric, {
    bool first = false,
  }) => AppTextField(
    key: Key('body_field_${metric.name}'),
    label: BodyFormat.metricName(l10n, metric),
    suffix: BodyFormat.unit(l10n, widget.units, metric),
    controller: _fields[metric]!,
    autofocus: first && !_editing && widget.autofocus,
    keyboardType: TextInputType.numberWithOptions(decimal: !metric.integer),
    textDirection: TextDirection.ltr,
    error: _errorFor(l10n, metric),
    scrollPadding: _fieldScroll,
    onChanged: (_) => setState(() {}),
  );

  Widget _grid(AppLocalizations l10n, List<BodyMetric> metrics) => Column(
    spacing: AppDimens.sm,
    children: [
      for (var i = 0; i < metrics.length; i += 2)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppDimens.sm2,
          children: [
            Expanded(child: _field(l10n, metrics[i])),
            Expanded(
              child: i + 1 < metrics.length
                  ? _field(l10n, metrics[i + 1])
                  : const SizedBox.shrink(),
            ),
          ],
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final locale = Localizations.localeOf(context).toString();
    final date = (DateFormat.yMMMd(
      locale,
    )..useNativeDigits = false).format(_at);
    final noteProblem = _noteProblem;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      // The keyboard already covers the home indicator's room.
      bottom: keyboard == 0,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsetsDirectional.fromSTEB(
                  AppDimens.md,
                  0,
                  AppDimens.md,
                  AppDimens.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppDimens.md,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        _editing
                            ? l10n.bodyEditMeasurement
                            : l10n.bodyAddMeasurement,
                        style: AppTextStyles.title.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    _field(l10n, BodyMetricGroups.primary, first: true),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppDimens.sm,
                      children: [
                        _Expander(
                          key: const Key('body_more_toggle'),
                          label: l10n.bodyMoreMeasurements,
                          open: _moreOpen,
                          onTap: () => setState(() => _moreOpen = !_moreOpen),
                        ),
                        if (_moreOpen) _grid(l10n, BodyMetricGroups.more),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppDimens.sm,
                      children: [
                        _Expander(
                          key: const Key('body_inbody_toggle'),
                          label: l10n.bodyInbodyNumbers,
                          open: _inbodyOpen,
                          onTap: () =>
                              setState(() => _inbodyOpen = !_inbodyOpen),
                        ),
                        if (_inbodyOpen) _grid(l10n, BodyMetricGroups.inbody),
                      ],
                    ),
                    Semantics(
                      button: true,
                      label: '${l10n.bodyDate}: $date',
                      excludeSemantics: true,
                      child: InkWell(
                        key: const Key('body_date_row'),
                        onTap: () => unawaited(_pickDate()),
                        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: AppDimens.targetLog,
                          ),
                          child: Row(
                            spacing: AppDimens.sm2,
                            children: [
                              Icon(
                                AdaptiveIcons.calendar(context),
                                color: palette.textSecondary,
                              ),
                              Expanded(
                                child: Text(
                                  l10n.bodyDate,
                                  style: AppTextStyles.body.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ),
                              // The value sits at the end of the row: the
                              // label and the value share the room, and the
                              // value's slot aligns it to its end edge.
                              Flexible(
                                flex: 2,
                                child: Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: Text(
                                    date,
                                    key: const Key('body_date_value'),
                                    textAlign: TextAlign.end,
                                    style: AppTextStyles.body.copyWith(
                                      color: palette.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    AppTextField(
                      key: const Key('body_note_field'),
                      label: l10n.bodyNote,
                      controller: _note,
                      maxLength: BodyEntryRules.maxNoteLength,
                      error: switch (noteProblem) {
                        null => null,
                        BodyEntryProblem.noteInvalid => l10n.bodyErrNoteInvalid,
                        _ => l10n.bodyErrNoteLong,
                      },
                      textInputAction: TextInputAction.done,
                      scrollPadding: _fieldScroll,
                      onChanged: (_) => setState(() {}),
                    ),
                    if (widget.photoPicker != null) _photosSection(l10n),
                    if (_editing && widget.onDelete != null)
                      AppDangerButton(
                        key: const Key('body_delete'),
                        label: l10n.bodyDelete,
                        onPressed: _busy ? null : () => unawaited(_delete()),
                      ),
                  ],
                ),
              ),
            ),
            // Pinned under the form, above the keyboard: always reachable.
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                AppDimens.sm,
                AppDimens.md,
                AppDimens.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppDimens.sm,
                children: [
                  if (_failure != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _failure!.message(l10n),
                        key: const Key('body_save_error'),
                        style: AppTextStyles.body.copyWith(
                          color: palette.error,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  AppPrimaryButton(
                    key: const Key('body_save'),
                    label: l10n.bodySave,
                    onPressed: _canSave ? () => unawaited(_save()) : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A row that opens or closes a block of fields.
class _Expander extends StatelessWidget {
  const new({
    required this.label,
    required this.open,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      expanded: open,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: AppDimens.minTouchTarget,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: AppTextStyles.body.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              Icon(
                open
                    ? AdaptiveIcons.collapse(context)
                    : AdaptiveIcons.expand(context),
                color: palette.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One photo of the entry as one block: the thumbnail with its remove button
/// (48 × 48) on its top-end corner, and under it the pose (chips for a new
/// photo, the name for a saved one).
class _PhotoBlock extends StatelessWidget {
  const new({
    required this.number,
    required this.pose,
    required this.thumb,
    required this.onRemove,
    this.onPose,
    super.key,
  });

  final int number;
  final BodyPose pose;
  final Widget thumb;
  final VoidCallback onRemove;

  /// Null: the pose can't be changed (a saved photo).
  final ValueChanged<BodyPose>? onPose;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    // The remove button's 48 × 48 target is centred on the thumbnail's
    // top-end corner; the thumbnail is inset so the target stays inside the
    // block.
    const reach = AppDimens.minTouchTarget / 2;
    return Semantics(
      container: true,
      label: l10n.bodyPhotoThumb(number, BodyFormat.poseName(l10n, pose)),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.fillSubtle,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.all(AppDimens.sm2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppDimens.sm,
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: reach / 2),
                      child: thumb,
                    ),
                    PositionedDirectional(
                      top: -reach / 2,
                      end: -reach / 2,
                      child: Tooltip(
                        message: l10n.bodyPhotoRemove,
                        child: Semantics(
                          button: true,
                          label: l10n.bodyPhotoRemove,
                          onTap: onRemove,
                          child: ExcludeSemantics(
                            child: InkResponse(
                              key: Key('body_photo_remove_$number'),
                              onTap: onRemove,
                              radius: reach,
                              child: SizedBox.square(
                                dimension: AppDimens.minTouchTarget,
                                child: Center(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: palette.surfaceSolid,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: palette.textSecondary,
                                      ),
                                    ),
                                    child: Padding(
                                      padding: EdgeInsets.all(AppDimens.xs),
                                      child: Icon(
                                        AdaptiveIcons.close(context),
                                        size: AppDimens.scaled(16),
                                        color: palette.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (onPose == null)
                Text(
                  BodyFormat.poseName(l10n, pose),
                  style: AppTextStyles.body.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                )
              else
                Wrap(
                  spacing: AppDimens.sm,
                  runSpacing: AppDimens.sm,
                  children: [
                    for (final p in BodyPose.values)
                      AppChoiceChip(
                        key: Key('body_photo_${number}_pose_${p.name}'),
                        label: BodyFormat.poseName(l10n, p),
                        selected: p == pose,
                        onTap: () => onPose!(p),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A square thumbnail from bytes, or loaded (a saved photo); a tile with an
/// icon when there is no picture.
class _Thumb extends StatelessWidget {
  const new({this.bytes, this.load, super.key});

  final Uint8List? bytes;
  final Future<Uint8List?> Function()? load;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final size = AppDimens.exerciseThumbLarge * 0.8;
    Widget tile(Uint8List? data) => ClipRRect(
      borderRadius: BorderRadius.circular(AppDimens.radiusSm),
      child: SizedBox(
        width: size,
        height: size,
        child: data == null
            ? ColoredBox(
                color: palette.fillSubtle,
                child: Icon(
                  AdaptiveIcons.photo(context),
                  color: palette.textSecondary,
                ),
              )
            : Image.memory(
                data,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                cacheWidth: 256,
                excludeFromSemantics: true,
              ),
      ),
    );
    if (bytes != null) return tile(bytes);
    if (load == null) return tile(null);
    return FutureBuilder<Uint8List?>(
      future: load!(),
      builder: (context, snapshot) => tile(snapshot.data),
    );
  }
}
