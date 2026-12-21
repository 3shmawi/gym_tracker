import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/features/guide/data/guide_discovery_store.dart';

/// Whether the help buttons show the "new" dot: the first
/// [GuideDiscoveryStore.dotLaunches] app starts, until the sheet is opened.
final NotifierProvider<GuideDiscoveryDot, bool> guideDiscoveryDotProvider =
    NotifierProvider<GuideDiscoveryDot, bool>(GuideDiscoveryDot.new);

class GuideDiscoveryDot extends Notifier<bool> {
  @override
  bool build() {
    final store = Dependencies.guideDiscoveryStore;
    return !store.seen && store.launches <= GuideDiscoveryStore.dotLaunches;
  }

  /// The sheet was opened: the dot goes away for good.
  Future<void> markSeen() async {
    if (!ref.mounted) return;
    state = false;
    await Dependencies.guideDiscoveryStore.markSeen();
  }
}
