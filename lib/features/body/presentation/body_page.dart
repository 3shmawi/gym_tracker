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
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_flow.dart';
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
class BodyPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<BodyPage> createState() => _BodyPageState();
}

class _BodyPageState extends ConsumerState<BodyPage> {
  static AppFailure? _failure<T>(Result<T> result) => switch (result) {
    Success() => null,
    Failed(:final failure) => failure,
  };

  /// The first-open question was looked at (once per visit).
  var _checked = false;

  /// A member whose data is already on the account and who never answered is
  /// asked when Body opens, at most once a day.
  Future<void> _askAboutAccountData(BodyConsent consent) async {
    if (_checked) return;
    _checked = true;
    if (consent.body.agreed || consent.body.answered) return;
    if (!consent.hasServerData) return;
    final store = ref.read(bodyConsentStoreProvider);
    final now = ref.read(clockProvider)().toLocal();
    final last = store.askedExistingAt?.toLocal();
    if (last != null && DateUtils.isSameDay(last, now)) return;
    await store.setAskedExistingAt(now);
    if (mounted) await openBodyConsent(context, via: 'body_open');
  }

  /// After a save with backup on and no consent: asks once, then the line on
  /// the screen says it.
  Future<void> _askAfterSave() async {
    if (!ref.read(accountSessionProvider).isSignedIn) return;
    if (!ref.read(backupSettingsProvider).enabled) return;
    final store = ref.read(bodyConsentStoreProvider);
    if (store.askedAfterSave) return;
    final loaded = await ref.read(bodyConsentRemoteProvider).load();
    if (loaded case Success(:final value) when !value.body.agreed) {
      if (!mounted) return;
      await store.setAskedAfterSave();
      if (mounted) await openBodyConsent(context, via: 'save');
    }
  }

  Future<void> _review() async {
    await openBodyConsent(context, via: 'body_line');
    if (mounted) ref.invalidate(bodyConsentProvider);
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(bodyControllerProvider.notifier);
    final gyms = ref.watch(bodyShareGymsProvider);
    // Waiting entries are only news when they will be sent: someone signed
    // in who backs up or shares with a gym.
    final syncing =
        ref.watch(accountSessionProvider).isSignedIn &&
        (ref.watch(backupSettingsProvider).enabled ||
            ref.watch(bodyControllerProvider).value?.shares.isNotEmpty == true);
    final consent = ref.watch(bodyConsentProvider).value;
    if (consent != null && !_checked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_askAboutAccountData(consent));
      });
    }
    final held = syncing && consent != null && !consent.body.agreed;
    final state = ref
        .watch(bodyControllerProvider)
        .whenData((d) => syncing && !held ? d : d.copyWith(pendingCount: 0));
    // Nothing else holds these numbers: backup is offered but off, and no
    // gym is shared with (a shared body is on the account already).
    final onlyOnPhone =
        ref.watch(trainingBackupEnabledProvider) &&
        ref.watch(backupStatusProvider).state == BackupState.off &&
        (state.value?.shares.isEmpty ?? false);

    Future<void> add(BodyData data) async {
      var saved = false;
      await showAppSheet<void>(
        context: context,
        builder: (_) => AddBodyEntrySheet(
          units: data.units,
          now: ref.read(clockProvider)(),
          photoPicker: ref.read(bodyPhotoPickerProvider),
          onSave: (values, at, note, photos) async {
            final failure = _failure(
              await controller.add(
                values: values,
                measuredAt: at,
                note: note,
                photos: photos,
              ),
            );
            saved = failure == null;
            return failure;
          },
        ),
      );
      if (saved && mounted) await _askAfterSave();
    }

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
      var saved = false;
      await showAppSheet<void>(
        context: context,
        builder: (_) => AddBodyEntrySheet(
          units: data.units,
          now: ref.read(clockProvider)(),
          initial: entry,
          photoPicker: ref.read(bodyPhotoPickerProvider),
          existingPhotos: photos,
          loadPhoto: files.read,
          onSave: (values, at, note, changes) async {
            final failure = _failure(
              await controller.edit(
                entry.id,
                values: values,
                measuredAt: at,
                note: note,
                photos: changes,
              ),
            );
            saved = failure == null;
            return failure;
          },
          onDelete: () async => _failure(await controller.delete(entry.id)),
        ),
      );
      if (saved && mounted) await _askAfterSave();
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
      onReviewConsent: held ? () => unawaited(_review()) : null,
      onBackUp: onlyOnPhone
          ? () {
              unawaited(Analytics.capture('body_backup_tapped'));
              unawaited(context.push<void>(AppRoutes.backup));
            }
          : null,
    );
  }
}
