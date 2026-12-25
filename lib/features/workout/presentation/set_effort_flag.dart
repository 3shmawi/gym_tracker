import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/features/workout/domain/repositories/effort_question_store.dart';

/// Whether effort and warm-ups can be **entered** (`Flags.setEffort`). Starts
/// from the answer kept on the phone (no flicker), then asks PostHog once and
/// remembers it.
final setEffortEnabledProvider = NotifierProvider<SetEffortFlag, bool>(
  SetEffortFlag.new,
);

class SetEffortFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.setEffort) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.setEffort);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(Flags.setEffort, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}

final effortQuestionStoreProvider = Provider<EffortQuestionStore>(
  (ref) => Dependencies.effortQuestionStore,
);

/// "Ask for reps left" (Settings, kept on the phone, on by default).
final askEffortProvider = NotifierProvider<AskEffortNotifier, bool>(
  AskEffortNotifier.new,
);

class AskEffortNotifier extends Notifier<bool> {
  @override
  bool build() => ref.read(effortQuestionStoreProvider).ask;

  Future<void> set({required bool on}) async {
    if (on == state) return;
    await ref.read(effortQuestionStoreProvider).setAsk(value: on);
    if (!ref.mounted) return;
    state = on;
    unawaited(Analytics.capture('effort_question_changed', {'on': on}));
  }
}
