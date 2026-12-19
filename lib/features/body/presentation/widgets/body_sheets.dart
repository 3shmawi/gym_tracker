import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/plan_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// What the gym wrote can be deleted by the member but not edited: this
/// sheet says so and offers Delete only. Pops itself when deleted.
class BodyGymEntrySheet extends StatefulWidget {
  const new({required this.onDelete, super.key});

  /// null when deleted, else why not.
  final Future<AppFailure?> Function() onDelete;

  @override
  State<BodyGymEntrySheet> createState() => _BodyGymEntrySheetState();
}

class _BodyGymEntrySheetState extends State<BodyGymEntrySheet> {
  bool _busy = false;
  AppFailure? _failure;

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
    final failure = await widget.onDelete();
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

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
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
                l10n.bodyGymEntryTitle,
                style: AppTextStyles.title.copyWith(color: palette.textPrimary),
              ),
            ),
            Text(
              l10n.bodyGymEntryBody,
              style: AppTextStyles.body.copyWith(color: palette.textSecondary),
            ),
            if (_failure != null)
              Text(
                _failure!.message(l10n),
                style: AppTextStyles.body.copyWith(
                  color: palette.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            AppDangerButton(
              key: const Key('body_gym_delete'),
              label: l10n.bodyDelete,
              onPressed: _busy ? null : () => unawaited(_delete()),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Share your body measurements with your coach?", asked once after
/// joining a gym. [onShare] and [onNotNow] close it (the caller saves the
/// answer).
class BodyShareQuestionSheet extends StatelessWidget {
  const new({
    required this.gymName,
    required this.onShare,
    required this.onNotNow,
    super.key,
  });

  final String gymName;
  final VoidCallback onShare;
  final VoidCallback onNotNow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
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
            ExcludeSemantics(
              child: Center(
                child: Container(
                  width: AppDimens.scaled(64),
                  height: AppDimens.scaled(64),
                  decoration: BoxDecoration(
                    color: palette.brandTint,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    AdaptiveIcons.body(context),
                    size: AppDimens.iconMd,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
            Semantics(
              header: true,
              child: Text(
                l10n.bodyShareQuestionTitle,
                textAlign: TextAlign.center,
                style: AppTextStyles.title.copyWith(color: palette.textPrimary),
              ),
            ),
            Text(
              l10n.bodyShareQuestionBody(gymName),
              textAlign: TextAlign.center,
              style: AppTextStyles.body.copyWith(color: palette.textSecondary),
            ),
            AppPrimaryButton(
              key: const Key('body_share_yes'),
              label: l10n.bodyShareYes,
              onPressed: onShare,
            ),
            AppSecondaryButton(
              key: const Key('body_share_not_now'),
              label: l10n.bodyShareNotNow,
              onPressed: onNotNow,
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens [BodyShareQuestionSheet]; true for "Share", false for "Not now",
/// null when dismissed.
Future<bool?> showBodyShareQuestion(
  BuildContext context, {
  required String gymName,
}) => showAppSheet<bool>(
  context: context,
  builder: (sheet) => BodyShareQuestionSheet(
    gymName: gymName,
    onShare: () => Navigator.of(sheet).pop(true),
    onNotNow: () => Navigator.of(sheet).pop(false),
  ),
);
