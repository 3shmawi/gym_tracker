import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/features/body/data/body_share_asked_store.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_consent_repositories.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/presentation/body_analytics.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';

/// The measurements on this phone; unavailable (every call fails with
/// `BodyUnavailableFailure`) when the database didn't open. Override in tests
/// with an in-memory database.
final bodyRepositoryProvider = Provider<BodyRepository>(
  (ref) => Dependencies.bodyRepository,
);

/// What waits to be sent, the pull cursor and the cached shares.
final bodyQueueProvider = Provider<BodyQueue>((ref) => Dependencies.bodyQueue);

final bodyRemoteProvider = Provider<BodyRemote>(
  (ref) => Dependencies.bodyRemote,
);

/// The progress photos' files (private storage on the phone).
final bodyPhotoFilesProvider = Provider<BodyPhotoFiles>(
  (ref) => Dependencies.bodyPhotoFiles,
);

/// The member's recorded answers, and what the phone remembers about them.
final bodyConsentRemoteProvider = Provider<BodyConsentRemote>(
  (ref) => Dependencies.bodyConsentRemote,
);

final bodyConsentStoreProvider = Provider<BodyConsentStore>(
  (ref) => Dependencies.bodyConsentStore,
);

final bodyPhotoPrefsProvider = Provider<BodyPhotoPrefs>(
  (ref) => Dependencies.bodyPhotoPrefs,
);

/// "Back up progress photos": off by default. Photos leave the phone only
/// when this is on while backup is on, or when a gym is shared with photos.
final bodyPhotosBackupProvider = NotifierProvider<BodyPhotosBackup, bool>(
  BodyPhotosBackup.new,
);

class BodyPhotosBackup extends Notifier<bool> {
  @override
  bool build() => ref.read(bodyPhotoPrefsProvider).backupOn;

  Future<void> set({required bool value}) async {
    if (value == state) return;
    await ref.read(bodyPhotoPrefsProvider).setBackupOn(value: value);
    if (!ref.mounted) return;
    state = value;
    unawaited(
      Analytics.capture(
        'body_photos_backup_changed',
        BodyAnalytics.photosBackupChanged(on: value),
      ),
    );
    // Turned on: what waited on the phone can go now.
    if (value) ref.read(bodySyncProvider).nudge();
  }
}

final bodyUnitsStoreProvider = Provider<BodyUnitsStore>(
  (ref) => Dependencies.bodyUnitsStore,
);

/// Which memberships were asked about sharing (once each).
final bodyShareAskedStoreProvider = Provider<BodyShareAskedStore>(
  (ref) => Dependencies.bodyShareAskedStore,
);

/// Whether body progress shows at all (`Flags.bodyProgress`): the Body card,
/// the Body screen, the units row, the share card and the question after
/// joining. Starts from the answer kept on the phone (no flicker), then asks
/// PostHog once and remembers what it said. Sync never depends on it.
final bodyEnabledProvider = NotifierProvider<BodyFlag, bool>(BodyFlag.new);

class BodyFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.bodyProgress) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.bodyProgress);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(Flags.bodyProgress, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}

/// The units the member sees body numbers in (kept on the phone).
final bodyUnitsProvider = NotifierProvider<BodyUnitsNotifier, BodyUnitSystem>(
  BodyUnitsNotifier.new,
);

class BodyUnitsNotifier extends Notifier<BodyUnitSystem> {
  @override
  BodyUnitSystem build() => ref.read(bodyUnitsStoreProvider).system;

  Future<void> set(BodyUnitSystem system) async {
    if (system == state) return;
    await ref.read(bodyUnitsStoreProvider).setSystem(system);
    if (!ref.mounted) return;
    state = system;
    unawaited(
      Analytics.capture(
        'body_units_changed',
        BodyAnalytics.unitsChanged(system),
      ),
    );
  }
}
