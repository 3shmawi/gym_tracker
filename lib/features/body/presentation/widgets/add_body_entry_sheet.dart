import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_entry_rules.dart';
import 'package:gym_tracker/features/body/presentation/body_format.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/plan_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show DateFormat;

/// Saves what was typed; null when saved, else why not (the sheet stays
/// open with the numbers in place).
typedef BodyEntrySave = Future<AppFailure?> Function(
  Map<BodyMetric, double> values,
  DateTime measuredAt,
  String? note,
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

  /// The text each field started with when editing, so a field left alone
  /// keeps its exact stored value (shown numbers are rounded).
  final _startText = <BodyMetric, String>{};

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
    String bound(num v) =>
        BodyFormat.number(widget.units, metric, v.toDouble());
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

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final failure = await widget.onSave(
      _values,
      _at,
      BodyEntryRules.cleanNote(_note.text),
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
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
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
                  _editing ? l10n.bodyEditMeasurement : l10n.bodyAddMeasurement,
                  style: AppTextStyles.title.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ),
              _field(l10n, BodyMetricGroups.primary, first: true),
              _Expander(
                key: const Key('body_more_toggle'),
                label: l10n.bodyMoreMeasurements,
                open: _moreOpen,
                onTap: () => setState(() => _moreOpen = !_moreOpen),
              ),
              if (_moreOpen) _grid(l10n, BodyMetricGroups.more),
              _Expander(
                key: const Key('body_inbody_toggle'),
                label: l10n.bodyInbodyNumbers,
                open: _inbodyOpen,
                onTap: () => setState(() => _inbodyOpen = !_inbodyOpen),
              ),
              if (_inbodyOpen) _grid(l10n, BodyMetricGroups.inbody),
              Semantics(
                button: true,
                label: '${l10n.bodyDate}: $date',
                excludeSemantics: true,
                child: InkWell(
                  key: const Key('body_date_row'),
                  onTap: () => unawaited(_pickDate()),
                  borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: AppDimens.targetLog),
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
                        Flexible(
                          child: Text(
                            date,
                            key: const Key('body_date_value'),
                            textAlign: TextAlign.end,
                            style: AppTextStyles.body.copyWith(
                              color: palette.textSecondary,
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
                onChanged: (_) => setState(() {}),
              ),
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
