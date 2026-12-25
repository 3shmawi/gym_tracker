import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/backup/domain/entities/backup_status.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/presentation/body_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_photo_picker.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_share_gyms.dart';
import 'package:gym_tracker/features/body/presentation/body_view.dart';
import 'package:gym_tracker/features/body/presentation/widgets/add_body_entry_sheet.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_sheets.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// `/body` (behind the `body_progress` flag): the member's measurements.
class BodyPage extends ConsumerWidget {
  const new({super.key});

  static AppFailure? _failure<T>(Result<T> result) => switch (result) {
    Success() => null,
    Failed(:final failure) => failure,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(bodyControllerProvider.notifier);
    final gyms = ref.watch(bodyShareGymsProvider);
    // Waiting entries are only news when they will be sent: someone signed
    // in who backs up or shares with a gym.
    final syncing =
        ref.watch(accountSessionProvider).isSignedIn &&
        (ref.watch(backupSettingsProvider).enabled ||
            ref.watch(bodyControllerProvider).value?.shares.isNotEmpty == true);
    final state = ref
        .watch(bodyControllerProvider)
        .whenData((d) => syncing ? d : d.copyWith(pendingCount: 0));
    // Nothing else holds these numbers: backup is offered but off, and no
    // gym is shared with (a shared body is on the account already).
    final onlyOnPhone =
        ref.watch(trainingBackupEnabledProvider) &&
        ref.watch(backupStatusProvider).state == BackupState.off &&
        (state.value?.shares.isEmpty ?? false);

    Future<void> add(BodyData data) => showAppSheet<void>(
      context: context,
      builder: (_) => AddBodyEntrySheet(
        units: data.units,
        now: ref.read(clockProvider)(),
        photoPicker: ref.read(bodyPhotoPickerProvider),
        onSave: (values, at, note, photos) async => _failure(
          await controller.add(
            values: values,
            measuredAt: at,
            note: note,
            photos: photos,
          ),
        ),
      ),
    );

    Future<void> open(BodyData data, BodyEntry entry) async {
      if (entry.source == BodySource.gym) {
        return await showAppSheet<void>(
          context: context,
          builder: (_) => BodyGymEntrySheet(
            onDelete: () async => _failure(await controller.delete(entry.id)),
          ),
        );
      }
      final photos = await controller.photosOf(entry.id);
      if (!context.mounted) return;
      final files = ref.read(bodyPhotoFilesProvider);
      return await showAppSheet<void>(
        context: context,
        builder: (_) => AddBodyEntrySheet(
          units: data.units,
          now: ref.read(clockProvider)(),
          initial: entry,
          photoPicker: ref.read(bodyPhotoPickerProvider),
          existingPhotos: photos,
          loadPhoto: files.read,
          onSave: (values, at, note, changes) async => _failure(
            await controller.edit(
              entry.id,
              values: values,
              measuredAt: at,
              note: note,
              photos: changes,
            ),
          ),
          onDelete: () async => _failure(await controller.delete(entry.id)),
        ),
      );
    }

    return BodyView(
      state: state,
      gyms: gyms,
      onRetry: () => unawaited(controller.retry()),
      onAdd: () {
        final data = state.value;
        if (data != null) unawaited(add(data));
      },
      onOpenEntry: (entry) {
        final data = state.value;
        if (data != null) unawaited(open(data, entry));
      },
      onPickMetric: controller.pickMetric,
      onPickRange: controller.pickRange,
      onShare: (id, {required on, photos = false}) =>
          changeBodyShare(context, ref, id, on: on, photos: photos),
      onOpenPhotos: () => unawaited(context.push<void>(AppRoutes.bodyPhotos)),
      onBackUp: onlyOnPhone
          ? () {
              unawaited(Analytics.capture('body_backup_tapped'));
              unawaited(context.push<void>(AppRoutes.backup));
            }
          : null,
    );
  }
}
