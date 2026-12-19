import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/screen_brightness/screen_brightness_control.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_reminders.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_repository.dart';
import 'package:gym_tracker/features/gym_card/domain/usecases/gym_card_usecases.dart';
import 'package:meta/meta.dart';

/// Override in tests: `gymCardRepositoryProvider.overrideWithValue(fake)`.
final gymCardRepositoryProvider = Provider<GymCardRepository>(
  (ref) => Dependencies.gymCardRepository,
);
final gymCardCacheProvider = Provider<GymCardCache>(
  (ref) => Dependencies.gymCardCache,
);
final gymCardRemindersProvider = Provider<GymCardReminders>(
  (ref) => Dependencies.gymCardReminders,
);
final screenBrightnessProvider = Provider<ScreenBrightnessControl>(
  (ref) => Dependencies.screenBrightness,
);

/// Whether the gym card shows at all (`Flags.gymCard`): the Profile row.
/// Starts from the answer kept on the phone (no flicker), then asks PostHog
/// once and remembers what it said. Off when the flag service has no value.
final gymCardEnabledProvider = NotifierProvider<GymCardFlag, bool>(
  GymCardFlag.new,
);

class GymCardFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.gymCard) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.gymCard);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(Flags.gymCard, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}

/// The gym a card belongs to: where the member trains as a trainee.
@immutable
class CardGym {
  const new({required this.id, required this.name, required this.membershipId});

  final String id;
  final String name;
  final String membershipId;

  @override
  bool operator ==(Object other) =>
      other is CardGym &&
      other.id == id &&
      other.name == name &&
      other.membershipId == membershipId;

  @override
  int get hashCode => Object.hash(id, name, membershipId);
}

/// A coach's space has no gym card (nor news, requests or check-in).
bool _canHaveCard(Membership m) =>
    m.isActive && m.role == GymRole.trainee && !m.gym.isCoach;

/// The gym whose card the screens show: the active workspace's gym when the
/// person is a trainee there, else the first gym where they are. Null when
/// they are in none (a captain has no card; the server says so too).
final Provider<CardGym?> cardGymProvider = Provider<CardGym?>((ref) {
  final snapshot = ref.watch(gymControllerProvider).value;
  if (snapshot == null) return null;
  final active = snapshot.activeMembership;
  final pick = active != null && _canHaveCard(active)
      ? active
      : snapshot.memberships.where(_canHaveCard).firstOrNull;
  if (pick == null) return null;
  return CardGym(id: pick.gym.id, name: pick.gym.name, membershipId: pick.id);
});

/// Whether this gym's card is linked, for the Profile row ("My gym card" or
/// "Link my gym card"). The phone's copy first (no network); a phone with no
/// copy (a new phone on the same account, a fresh install) asks the server
/// once, which also saves the copy.
final FutureProvider<GymCard?> cachedGymCardProvider =
    FutureProvider.autoDispose<GymCard?>((ref) async {
      final gym = ref.watch(cardGymProvider);
      if (gym == null) return null;
      final cache = ref.read(gymCardCacheProvider);
      try {
        final saved = (await cache.read(gym.id))?.card;
        if (saved != null) return saved;
      } on Object {
        // No copy to read: ask the server below.
      }
      if (ref.read(accountSessionProvider).isAnonymous) return null;
      final result = await LoadGymCard(
        ref.read(gymCardRepositoryProvider),
        cache,
      )(gym.id);
      return switch (result) {
        Success(:final value) => value.card,
        Failed() => null,
      };
    });
