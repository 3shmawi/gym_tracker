import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/l10n/l10n.dart';

enum BodyWithdrawChoice { savePhotos, withdraw }

/// What goes and what stays, before a withdrawal. With photos only the
/// account has, it offers to keep them on this phone first.
class BodyWithdrawSheet extends StatelessWidget {
  const new({
    required this.photosOnly,
    required this.accountOnly,
    required this.onChoose,
    super.key,
  });

  final bool photosOnly;

  /// Photos with no file on this phone.
  final int accountOnly;

  /// null: cancelled.
  final ValueChanged<BodyWithdrawChoice?> onChoose;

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
          AppDimens.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.sm,
          children: [
            Semantics(
              header: true,
              child: Text(
                photosOnly
                    ? l10n.bodyWithdrawPhotosTitle
                    : l10n.bodyWithdrawBodyTitle,
                style: AppTextStyles.title.copyWith(color: palette.textPrimary),
              ),
            ),
            Text(
              photosOnly
                  ? l10n.bodyWithdrawPhotosText
                  : l10n.bodyWithdrawBodyText,
              style: AppTextStyles.body.copyWith(color: palette.textSecondary),
            ),
            if (accountOnly > 0) ...[
              Text(
                l10n.bodyWithdrawAccountOnly(accountOnly),
                style: AppTextStyles.body.copyWith(
                  color: palette.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              AppPrimaryButton(
                key: const Key('body_withdraw_save'),
                label: l10n.bodyWithdrawSave,
                onPressed: () => onChoose(BodyWithdrawChoice.savePhotos),
              ),
            ],
            AppDangerButton(
              key: const Key('body_withdraw_confirm'),
              label: l10n.bodyWithdrawConfirm,
              onPressed: () => onChoose(BodyWithdrawChoice.withdraw),
            ),
            AppSecondaryButton(
              key: const Key('body_withdraw_cancel'),
              label: l10n.bodyWithdrawCancel,
              onPressed: () => onChoose(null),
            ),
          ],
        ),
      ),
    );
  }
}
