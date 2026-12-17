import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_requests/domain/usecases/gym_requests_usecases.dart';
import 'package:gym_tracker/features/gym_requests/presentation/gym_requests_providers.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_controller.dart';

@immutable
class FreezeState {
  const new({this.busy = false, this.done = false, this.failure});

  final bool busy;
  final bool done;
  final AppFailure? failure;
}

final NotifierProvider<FreezeController, FreezeState> freezeControllerProvider =
    NotifierProvider.autoDispose<FreezeController, FreezeState>(
      FreezeController.new,
    );

/// Asks the gym to freeze the running subscription. One send at a time.
class FreezeController extends Notifier<FreezeState> {
  @override
  FreezeState build() => const FreezeState();

  /// Sends the request. [reason] is what the member typed (empty: none).
  Future<void> submit({required String reason}) async {
    final gym = ref.read(cardGymProvider);
    if (state.busy || state.done || gym == null) return;
    state = const FreezeState(busy: true);
    final result = await CreateFreezeRequest(
      ref.read(gymRequestsRepositoryProvider),
    )(gym.id, reason: reason);
    if (!ref.mounted) return;
    switch (result) {
      case Success():
        unawaited(
          Analytics.capture('member_request_created', {'kind': 'freeze'}),
        );
        ref.invalidate(myRequestsControllerProvider);
        state = const FreezeState(done: true);
      case Failed(:final failure):
        state = FreezeState(failure: failure);
    }
  }

  /// The member edited the reason: an old refusal no longer applies.
  void clearFailure() {
    if (state.failure != null && !state.busy) state = const FreezeState();
  }
}
