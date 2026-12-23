import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/domain/usecases/cardio_entry.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Types a time: hours, minutes, seconds. Null when closed without saving.
Future<int?> showCardioTimeSheet(BuildContext context, {int? secs}) =>
    showAppSheet<int>(
      context: context,
      builder: (_) => _TimeSheet(initial: secs),
    );

/// Types a distance in the exercise's unit; returns metres, or null when
/// closed without saving.
Future<int?> showCardioDistanceSheet(
  BuildContext context, {
  required bool inMeters,
  int? meters,
}) => showAppSheet<int>(
  context: context,
  builder: (_) => _DistanceSheet(initial: meters, inMeters: inMeters),
);

String? _message(AppLocalizations l10n, CardioEntryProblem? problem) =>
    switch (problem) {
      null => null,
      CardioEntryProblem.empty ||
      CardioEntryProblem.notANumber => l10n.cardioErrorNumber,
      CardioEntryProblem.tooPrecise => l10n.cardioErrorDecimals,
      CardioEntryProblem.outOfRange => l10n.cardioErrorRange,
    };

/// The sheet around one form: title, the fields, Save.
class _Sheet extends StatelessWidget {
  const new({required this.title, required this.fields, required this.onSave});

  final String title;
  final List<Widget> fields;

  /// Null: Save is off.
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.fromSTEB(
      AppDimens.md,
      0,
      AppDimens.md,
      AppDimens.md + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: AppTextStyles.title.copyWith(
                color: context.palette.textPrimary,
              ),
            ),
          ),
          ...fields,
          AppPrimaryButton(
            key: const Key('cardio_value_save'),
            label: context.l10n.workoutSave,
            onPressed: onSave,
          ),
        ],
      ),
    ),
  );
}

class _TimeSheet extends StatefulWidget {
  const new({this.initial});

  final int? initial;

  @override
  State<_TimeSheet> createState() => _TimeSheetState();
}

class _TimeSheetState extends State<_TimeSheet> {
  late final _h = TextEditingController(
    text: _part(widget.initial, (s) => s ~/ 3600, hideZero: true),
  );
  late final _m = TextEditingController(
    text: _part(widget.initial, (s) => s % 3600 ~/ 60),
  );
  late final _s = TextEditingController(
    text: _part(widget.initial, (s) => s % 60),
  );
  bool _typed = false;

  static String _part(
    int? secs,
    int Function(int) of, {
    bool hideZero = false,
  }) {
    if (secs == null) return '';
    final v = of(secs);
    return hideZero && v == 0 ? '' : '$v';
  }

  @override
  void dispose() {
    _h.dispose();
    _m.dispose();
    _s.dispose();
    super.dispose();
  }

  CardioNumber get _value =>
      CardioEntry.time(hours: _h.text, minutes: _m.text, seconds: _s.text);

  void _save() {
    final value = _value.value;
    if (value != null) Navigator.of(context).pop(value);
  }

  Widget _field(Key key, String label, TextEditingController controller) =>
      AppTextField(
        key: key,
        label: label,
        controller: controller,
        textDirection: TextDirection.ltr,
        keyboardType: TextInputType.number,
        onChanged: (_) => setState(() => _typed = true),
        onSubmitted: (_) => _save(),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final value = _value;
    final error = _typed ? _message(l10n, value.problem) : null;
    final fields = [
      _field(const Key('cardio_h'), l10n.cardioHours, _h),
      _field(const Key('cardio_m'), l10n.cardioMinutesField, _m),
      _field(const Key('cardio_s'), l10n.cardioSecondsField, _s),
    ];
    return _Sheet(
      title: l10n.cardioTime,
      onSave: value.value == null ? null : _save,
      fields: [
        LayoutBuilder(
          builder: (context, constraints) {
            final stack =
                constraints.maxWidth < AppDimens.scaled(300) ||
                MediaQuery.textScalerOf(context).scale(1) > 1.2;
            return stack
                ? Column(spacing: AppDimens.sm, children: fields)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: AppDimens.sm,
                    children: [for (final f in fields) Expanded(child: f)],
                  );
          },
        ),
        if (error != null)
          Text(
            error,
            key: const Key('cardio_value_error'),
            style: AppTextStyles.caption.copyWith(color: context.palette.error),
          ),
      ],
    );
  }
}

class _DistanceSheet extends StatefulWidget {
  const new({required this.inMeters, this.initial});

  final int? initial;
  final bool inMeters;

  @override
  State<_DistanceSheet> createState() => _DistanceSheetState();
}

class _DistanceSheetState extends State<_DistanceSheet> {
  late final String _prefill = widget.initial == null
      ? ''
      : CardioFormat.number(widget.initial!, inMeters: widget.inMeters);
  late final _text = TextEditingController(text: _prefill);
  bool _typed = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// An untouched value is kept as it was, never rounded.
  CardioNumber get _value {
    if (widget.initial != null && _text.text == _prefill) {
      return (value: widget.initial, problem: null);
    }
    return widget.inMeters
        ? CardioEntry.meters(_text.text)
        : CardioEntry.km(_text.text);
  }

  void _save() {
    final value = _value.value;
    if (value != null) Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final value = _value;
    return _Sheet(
      title: l10n.cardioDistance,
      onSave: value.value == null ? null : _save,
      fields: [
        AppTextField(
          key: const Key('cardio_distance'),
          label: l10n.cardioDistance,
          controller: _text,
          autofocus: true,
          textDirection: TextDirection.ltr,
          keyboardType: TextInputType.numberWithOptions(
            decimal: !widget.inMeters,
          ),
          textInputAction: TextInputAction.done,
          suffix: widget.inMeters ? l10n.cardioUnitM : l10n.cardioUnitKm,
          error: _typed ? _message(l10n, value.problem) : null,
          onChanged: (_) => setState(() => _typed = true),
          onSubmitted: (_) => _save(),
        ),
      ],
    );
  }
}
