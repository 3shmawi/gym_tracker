import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';

/// Whether cardio can be **added** (`Flags.cardio`). Starts from the answer
/// kept on the phone (no flicker), then asks PostHog once and remembers it.
final cardioEnabledProvider = NotifierProvider<CardioFlag, bool>(
  CardioFlag.new,
);

class CardioFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.cardio) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.cardio);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(Flags.cardio, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}
