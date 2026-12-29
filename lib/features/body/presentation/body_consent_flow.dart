import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_consent_usecases.dart';
import 'package:gym_tracker/features/body/domain/usecases/sync_body.dart';
import 'package:gym_tracker/features/body/presentation/body_analytics.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_page.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_withdraw_sheet.dart';
import 'package:gym_tracker/l10n/l10n.dart';

void _say(BuildContext context, String message) {
  if (context.mounted) {
    AppToast.show(message, direction: Directionality.of(context));
  }
}

/// Opens the consent screen over everything; the account's answer when the
/// member said something there, null when they didn't.
Future<BodyConsent?> openBodyConsent(
  BuildContext context, {
  required String via,
}) => Navigator.of(context, rootNavigator: true).push<BodyConsent>(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => BodyConsentPage(via: via),
  ),
);

/// Whether measurements (and with [photos], photos) may be sent. When the
/// account has no yes, asks on the consent screen (which also shows offline)
/// and answers with how it ended. Signed out: false, and nothing is asked.
Future<bool> ensureBodyConsent(
  BuildContext context,
  WidgetRef ref, {
  required bool photos,
  required String via,
}) async {
  final loaded = await ref.read(bodyConsentRemoteProvider).load();
  switch (loaded) {
    case Success(:final value) when value.covers(photos: photos):
      return true;
    case Failed(:final failure) when failure is UnauthorizedFailure:
      if (context.mounted) _say(context, failure.message(context.l10n));
      return false;
    case _:
  }
  if (!context.mounted) return false;
  final answer = await openBodyConsent(context, via: via);
  return answer?.covers(photos: photos) ?? false;
}

/// "Withdraw": asks first (offering to keep the photos only the account
/// has), then deletes. The account's answer, or null when nothing was
/// withdrawn. [onBusy] covers the waits.
Future<BodyConsent?> confirmAndWithdraw(
  BuildContext context,
  WidgetRef ref,
  BodyConsentKind kind, {
  required ValueChanged<bool> onBusy,
}) async {
  final l10n = context.l10n;
  final sync = ref.read(bodySyncProvider);
  final repo = ref.read(bodyRepositoryProvider);
  final queue = ref.read(bodyQueueProvider);
  final store = ref.read(bodyConsentStoreProvider);
  final remote = ref.read(bodyRemoteProvider);
  final consent = ref.read(bodyConsentRemoteProvider);
  final files = ref.read(bodyPhotoFilesProvider);
  final photosBackup = ref.read(bodyPhotosBackupProvider.notifier);

  // What is only on the account comes to the phone first, so that nothing
  // is deleted that this phone never saw.
  onBusy(true);
  BodySyncOutcome pulled;
  try {
    pulled = await sync.hold(() => sync.usecase().pullOnly());
  } on Object {
    pulled = BodySyncOutcome.failed;
  }
  onBusy(false);
  if (!context.mounted) return null;
  if (pulled == BodySyncOutcome.retry) {
    _say(context, const NetworkFailure().message(l10n));
    return null;
  }

  final save = SaveAccountPhotos(repo, remote, files);
  while (true) {
    final pending = await save.pending();
    if (!context.mounted) return null;
    final choice = await showAppSheet<BodyWithdrawChoice>(
      context: context,
      builder: (sheet) => BodyWithdrawSheet(
        photosOnly: kind == BodyConsentKind.photos,
        accountOnly: switch (pending) {
          Success(:final value) => value.length,
          Failed() => 0,
        },
        onChoose: (choice) => Navigator.of(sheet).pop(choice),
      ),
    );
    if (choice == null || !context.mounted) return null;
    if (choice == BodyWithdrawChoice.withdraw) break;
    onBusy(true);
    final saved = await save();
    onBusy(false);
    if (!context.mounted) return null;
    if (saved is Failed<void>) {
      _say(context, l10n.bodyWithdrawSaveFailed);
      return null;
    }
  }

  onBusy(true);
  final result = await sync.hold(
    () => WithdrawBodyConsent(
      consent: consent,
      remote: remote,
      store: store,
      detach: DetachWithdrawnBody(
        repo: repo,
        queue: queue,
        store: store,
        onPhotosWithdrawn: () => photosBackup.set(value: false),
      ),
    )({kind}),
  );
  onBusy(false);
  switch (result) {
    case Failed(:final failure):
      if (context.mounted) _say(context, failure.message(l10n));
      return null;
    case Success(:final value):
      unawaited(
        Analytics.capture(
          'body_consent_withdrawn',
          BodyAnalytics.consentWithdrawn(kind),
        ),
      );
      sync.nudge();
      if (context.mounted) {
        ref.invalidate(bodyConsentProvider);
        _say(
          context,
          value.finished ? l10n.bodyPrivacyDone : l10n.bodyPrivacyUnfinished,
        );
      }
      return value.consent;
  }
}
