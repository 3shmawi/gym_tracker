import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_sync.dart';

@immutable
class NutritionShareState {
  const new({this.share, this.busy = true});

  final NutritionShare? share;

  /// Being read or saved: the switch waits.
  final bool busy;
}

/// The "Share nutrition with my coach" switch of one membership.
final NotifierProviderFamily<
  NutritionShareController,
  NutritionShareState,
  String
>
nutritionShareControllerProvider = NotifierProvider.autoDispose
    .family<NutritionShareController, NutritionShareState, String>(
      NutritionShareController.new,
    );

class NutritionShareController extends Notifier<NutritionShareState> {
  new(this.membershipId);

  final String membershipId;
  bool _saving = false;

  @override
  NutritionShareState build() {
    final sub = ref
        .read(nutritionRepositoryProvider)
        .changes
        .listen((_) => unawaited(_read()));
    ref.onDispose(() => unawaited(sub.cancel()));
    unawaited(_read());
    return const NutritionShareState();
  }

  Future<void> _read() async {
    final result = await ref
        .read(nutritionRepositoryProvider)
        .share(membershipId);
    if (!ref.mounted || _saving) return;
    state = NutritionShareState(
      share: result is Success<NutritionShare?> ? result.value : null,
      busy: false,
    );
  }

  /// The failure when the account said no or there is no network (the switch
  /// stays where it was).
  Future<AppFailure?> set({required bool on}) async {
    if (_saving) return null;
    _saving = true;
    final before = state.share;
    state = NutritionShareState(share: before);
    final repo = ref.read(nutritionRepositoryProvider);
    final sync = ref.read(nutritionSyncProvider);
    final result = await ref.read(setNutritionShareProvider)(
      membershipId,
      on: on,
    );
    _saving = false;
    switch (result) {
      case Success(:final value):
        sync.nudge();
        // Decided here: the question has nothing left to ask.
        await repo.setShareAsked(membershipId);
        unawaited(Analytics.capture('nutrition_share_changed', {'on': on}));
        if (ref.mounted) {
          state = NutritionShareState(share: value, busy: false);
        }
        return null;
      case Failed(:final failure):
        if (ref.mounted) {
          state = NutritionShareState(share: before, busy: false);
        }
        return failure;
    }
  }
}
