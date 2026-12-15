import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/usecases/gym_card_usecases.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';

/// The member's card: the server's answer, or the phone's copy when the
/// server can't be reached. Errors carry an `AppFailure` for `ErrorView`.
/// Not kept: opening the screen asks again.
final AsyncNotifierProvider<GymCardController, CardLoad>
gymCardControllerProvider =
    AsyncNotifierProvider.autoDispose<GymCardController, CardLoad>(
      GymCardController.new,
      retry: (_, _) => null,
    );

class GymCardController extends AsyncNotifier<CardLoad> {
  @override
  Future<CardLoad> build() async {
    final gym = ref.watch(cardGymProvider);
    if (gym == null) throw const NotFoundFailure();
    // The server refuses cards for an account without an email, and such an
    // account can't have one: nothing to ask.
    if (ref.watch(accountSessionProvider).isAnonymous) {
      return const CardLoad.notLinked();
    }
    final result = await LoadGymCard(
      ref.read(gymCardRepositoryProvider),
      ref.read(gymCardCacheProvider),
    )(gym.id);
    switch (result) {
      case Success(:final value):
        if (!value.isLinked) {
          // Nothing to remind about any more.
          unawaited(ref.read(gymCardRemindersProvider).cancelAll());
        } else {
          unawaited(
            Analytics.capture('gym_card_viewed', {'offline': value.fromCache}),
          );
        }
        return value;
      case Failed(:final failure):
        throw failure;
    }
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future.then<void>((_) {}, onError: (_) {});
  }

  /// Unlinks the card. The failure when it could not be (the card stays).
  Future<Result<void>> unlink() async {
    final gym = ref.read(cardGymProvider);
    if (gym == null) return const Failed(NotFoundFailure());
    final result = await UnlinkGymCard(
      ref.read(gymCardRepositoryProvider),
      ref.read(gymCardCacheProvider),
      ref.read(gymCardRemindersProvider),
    )(gym.id);
    if (result is Success<void>) {
      unawaited(Analytics.capture('gym_card_unlinked'));
      if (ref.mounted) state = const AsyncData(CardLoad.notLinked());
    }
    return result;
  }
}
