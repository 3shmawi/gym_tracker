import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_catalog.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_catalog_repository.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';

/// Override in tests.
final gymCatalogRepositoryProvider = Provider<GymCatalogRepository>(
  (ref) => Dependencies.gymCatalogRepository,
);

/// Whether the picker shows the gym's sections (`Flags.gymExerciseSections`).
/// Starts from the answer kept on the phone, then asks PostHog once.
final gymExerciseSectionsEnabledProvider =
    NotifierProvider<GymExerciseSectionsFlag, bool>(
      GymExerciseSectionsFlag.new,
    );

class GymExerciseSectionsFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.gymExerciseSections) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.gymExerciseSections);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(
      Flags.gymExerciseSections,
      value: enabled,
    );
    if (ref.mounted && state != enabled) state = enabled;
  }
}

/// The active gym's sections, exercises and placements for the exercise
/// picker; loads again when the active gym changes. Solo, the flag off, or
/// any failure (already reported by the repository): [GymCatalog.empty], so
/// the picker is the library alone. Never an error.
final activeGymCatalogProvider = FutureProvider<GymCatalog>((ref) async {
  final membership = ref.watch(activeMembershipProvider);
  if (membership == null || !ref.watch(gymExerciseSectionsEnabledProvider)) {
    return GymCatalog.empty;
  }
  final result = await ref
      .watch(gymCatalogRepositoryProvider)
      .load(membership.gym.id);
  return switch (result) {
    Success<GymCatalog>(:final value) => value,
    Failed<GymCatalog>() => GymCatalog.empty,
  };
});
