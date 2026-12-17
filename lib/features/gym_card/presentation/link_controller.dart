import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/link_code.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_repository.dart';
import 'package:gym_tracker/features/gym_card/domain/usecases/gym_card_usecases.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_controller.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';

/// How the code reached the app. Only the way is sent to analytics, never
/// the code.
enum LinkVia { typed, scan }

sealed class LinkState {
  const new();
}

final class LinkIdle extends LinkState {
  const new();
}

final class LinkSending extends LinkState {
  const new();
}

final class LinkRefused extends LinkState {
  const new(this.failure);

  final AppFailure failure;
}

final class LinkDone extends LinkState {
  const new(this.gym);

  final LinkedGym gym;
}

final NotifierProvider<LinkController, LinkState> linkControllerProvider =
    NotifierProvider.autoDispose<LinkController, LinkState>(LinkController.new);

/// Links the card with the desk's code. One try at a time: a second tap
/// while the first is on its way does nothing.
class LinkController extends Notifier<LinkState> {
  @override
  LinkState build() => const LinkIdle();

  Future<void> submit(LinkCode code, {required LinkVia via}) async {
    if (state is LinkSending) return;
    state = const LinkSending();
    final result = await LinkGymCard(
      ref.read(gymCardRepositoryProvider),
      ref.read(gymCardCacheProvider),
    )(code);
    if (!ref.mounted) return;
    switch (result) {
      case Success(:final value):
        unawaited(Analytics.capture('gym_card_linked', {'via': via.name}));
        await _showGym(value.gymId);
        // The card screen under this one still holds "not linked": ask
        // the server again so it shows the card when the member goes back.
        ref.invalidate(gymCardControllerProvider);
        if (ref.mounted) state = LinkDone(value);
      case Failed(:final failure):
        state = LinkRefused(failure);
    }
  }

  /// The card screens follow the active workspace: when the code was for
  /// another gym the person belongs to, that gym becomes the workspace.
  Future<void> _showGym(String gymId) async {
    final current = ref.read(cardGymProvider);
    if (current?.id == gymId) return;
    final snapshot = ref.read(gymControllerProvider).value;
    final target = snapshot?.memberships
        .where((m) => m.isActive && m.gym.id == gymId)
        .firstOrNull;
    if (target == null) return;
    await ref
        .read(gymControllerProvider.notifier)
        .switchTo(GymWorkspace(target.id));
  }

  /// Back to the start (the member edited the code or read an error).
  void reset() {
    if (state is! LinkSending) state = const LinkIdle();
  }
}
