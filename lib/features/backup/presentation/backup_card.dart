import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/backup/domain/entities/backup_status.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_flow.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart';

/// The Backup card of Settings (design board "Backup and restore": status).
/// Off: one row that opens the sign-in. On: what is backed up, when, what is
/// waiting, and the way to go on. In every state it says the training is safe
/// on the phone. Pure UI: the status comes in, taps go out.
class BackupCardView extends StatelessWidget {
  const new({
    required this.status,
    required this.onOpen,
    required this.onRetry,
    required this.onTurnOff,
    this.onSwapPlan,
    this.photosBackup,
    this.onPhotosBackupChanged,
    super.key,
  });

  final BackupStatus status;

  /// Opens the sign-in (turn backup on, or sign in again).
  final VoidCallback onOpen;
  final VoidCallback onRetry;
  final VoidCallback onTurnOff;

  /// "Use the other plan": only while a plan that lost a conflict is kept.
  final VoidCallback? onSwapPlan;

  /// "Back up progress photos" (off by default); the switch is only there
  /// when [onPhotosBackupChanged] is given (body progress on).
  final bool? photosBackup;
  final ValueChanged<bool>? onPhotosBackupChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    if (status.state == BackupState.off) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppGroupHeader(l10n.backupCardTitle),
          AppMenuCard(
            rows: [
              AppMenuRow(
                key: const Key('settings_backup'),
                label: l10n.settingsBackup,
                icon: AdaptiveIcons.cloudUpload(context),
                onTap: onOpen,
              ),
            ],
          ),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              AppDimens.sm,
              AppDimens.xs,
              AppDimens.sm,
              0,
            ),
            child: Text(
              l10n.backupStatusOff,
              style: AppTextStyles.caption.copyWith(
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      );
    }
    // Workouts first; notes say so when only they are left (and in a line
    // of their own when both wait).
    final headline = switch (status.state) {
      BackupState.upToDate => l10n.backupStatusUpToDate,
      BackupState.waiting when status.pending == 0 => l10n.backupNotesWaiting(
        status.notesPending,
      ),
      BackupState.waiting => l10n.backupStatusWaiting(status.pending),
      BackupState.failed when status.problems == 0 => l10n.backupNotesFailed(
        status.notesProblems,
      ),
      BackupState.failed => l10n.backupStatusFailed(status.problems),
      BackupState.signInAgain => l10n.backupStatusSignIn,
      BackupState.off => '',
    };
    final notesLines = [
      if (status.pending > 0 && status.notesPending > 0)
        l10n.backupNotesWaiting(status.notesPending),
      if (status.notesProblems > 0 &&
          !(status.state == BackupState.failed && status.problems == 0))
        l10n.backupNotesFailed(status.notesProblems),
    ];
    final last = status.lastSyncedAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppGroupHeader(l10n.backupCardTitle),
        AppCard(
          key: const Key('backup_card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppDimens.xs,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  headline,
                  key: const Key('backup_status'),
                  style: AppTextStyles.body.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (last != null)
                Text(
                  l10n.backupStatusLast(
                    DateFormat.yMMMd(Localizations.localeOf(context).toString())
                        .add_jm()
                        .format(last.toLocal()),
                  ),
                  style: AppTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              for (final line in notesLines)
                Text(
                  line,
                  style: AppTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              if (status.planConflict)
                Text(
                  l10n.backupStatusPlanConflict,
                  key: const Key('backup_plan_conflict'),
                  style: AppTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              Text(
                l10n.backupSafe,
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              SizedBox(height: AppDimens.xs),
              if (status.state == BackupState.signInAgain)
                AppPrimaryButton(
                  key: const Key('backup_sign_in_again'),
                  label: l10n.backupSignIn,
                  onPressed: onOpen,
                )
              else if (status.state == BackupState.waiting ||
                  status.state == BackupState.failed)
                AppSecondaryButton(
                  key: const Key('backup_retry'),
                  label: l10n.backupRetry,
                  onPressed: onRetry,
                )
              else if (status.state == BackupState.upToDate)
                // Backup runs by itself; this is for "right now, before I
                // change phones".
                AppSecondaryButton(
                  key: const Key('backup_now'),
                  label: l10n.backupNow,
                  onPressed: onRetry,
                ),
              if (onPhotosBackupChanged != null)
                AppSwitchRow(
                  key: const Key('backup_photos_switch'),
                  label: l10n.bodyPhotosBackupTitle,
                  detail: l10n.bodyPhotosBackupHelper,
                  value: photosBackup ?? false,
                  onChanged: onPhotosBackupChanged,
                ),
              if (onSwapPlan != null)
                AppSecondaryButton(
                  key: const Key('backup_swap_plan'),
                  label: l10n.backupSwapPlan,
                  onPressed: onSwapPlan,
                ),
              AppSecondaryButton(
                key: const Key('backup_turn_off'),
                label: l10n.backupTurnOff,
                onPressed: onTurnOff,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Wires the card to the app. Shown when the flag is on, or when the member
/// already turned backup on (so they can always see it and turn it off).
class BackupCard extends ConsumerWidget {
  const new({required this.onOpen, super.key});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(backupStatusProvider);
    final show =
        ref.watch(trainingBackupEnabledProvider) ||
        status.state != BackupState.off;
    if (!show) return const SizedBox.shrink();
    final sync = ref.read(backupSyncProvider);
    final bodyOn = ref.watch(bodyEnabledProvider);
    return BackupCardView(
      photosBackup: bodyOn ? ref.watch(bodyPhotosBackupProvider) : null,
      onPhotosBackupChanged: bodyOn
          ? (value) => unawaited(_photosBackup(context, ref, on: value))
          : null,
      status: status,
      onOpen: onOpen,
      onRetry: sync.run,
      onTurnOff: () => unawaited(_turnOff(context, sync)),
      onSwapPlan: sync.keptPlan() == null
          ? null
          : () => unawaited(sync.useKeptPlan()),
    );
  }

  /// Turning photo backup on needs the member's consent; off never does.
  Future<void> _photosBackup(
    BuildContext context,
    WidgetRef ref, {
    required bool on,
  }) async {
    final backup = ref.read(bodyPhotosBackupProvider.notifier);
    if (on &&
        !await ensureBodyConsent(
          context,
          ref,
          photos: true,
          via: 'backup_photos',
        )) {
      return;
    }
    await backup.set(value: on);
  }

  Future<void> _turnOff(BuildContext context, BackupSync sync) async {
    final choice = await showAppSheet<BackupTurnOff>(
      context: context,
      builder: (sheet) => const BackupTurnOffSheet(),
    );
    switch (choice) {
      case BackupTurnOff.keep:
        await sync.disable();
      case BackupTurnOff.erase:
        final ok = await sync.disableAndErase();
        if (!ok && context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(context.l10n.backupEraseFailed)),
          );
        }
      case null:
        break;
    }
  }
}

enum BackupTurnOff { keep, erase }

/// "Turn off backup": stop and keep what is saved, or stop and erase it from
/// the account. The training on the phone is never touched.
class BackupTurnOffSheet extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return SingleChildScrollView(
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
              l10n.backupTurnOffTitle,
              style: AppTextStyles.title.copyWith(color: palette.textPrimary),
            ),
          ),
          Text(
            l10n.backupTurnOffBody,
            style: AppTextStyles.body.copyWith(color: palette.textSecondary),
          ),
          AppPrimaryButton(
            key: const Key('backup_turn_off_keep'),
            label: l10n.backupTurnOffKeep,
            onPressed: () => Navigator.of(context).pop(BackupTurnOff.keep),
          ),
          AppSecondaryButton(
            key: const Key('backup_turn_off_erase'),
            label: l10n.backupTurnOffErase,
            onPressed: () => Navigator.of(context).pop(BackupTurnOff.erase),
          ),
          AppSecondaryButton(
            key: const Key('backup_turn_off_cancel'),
            label: l10n.backupTurnOffCancel,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}
