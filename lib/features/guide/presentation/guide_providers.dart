import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/router/route_access.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_entry.dart';
import 'package:gym_tracker/features/guide/domain/usecases/available_guide_actions.dart';
import 'package:gym_tracker/features/guide/presentation/guide_texts.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The actions the guide may offer now: their screen opens for this person
/// (flags, sign-in) and joining is hidden for people who have a gym.
final FutureProvider<Set<GuideAction>> availableGuideActionsProvider =
    FutureProvider.autoDispose<Set<GuideAction>>((ref) {
      final access = ref.watch(routeAccessProvider);
      final hasGym = ref.watch(activeMembershipProvider) != null;
      return availableGuideActions(access: access, hasGym: hasGym);
    });

/// Every action's texts in English **and** Arabic, so a question matches in
/// either language whatever the app language is.
final guideEntriesProvider = Provider<List<GuideEntry>>(
  (ref) => [
    ...lookupAppLocalizations(const Locale('en')).guideEntries(),
    ...lookupAppLocalizations(const Locale('ar')).guideEntries(),
  ],
);

/// Whether the help entry points show (`Flags.inAppGuide`): the home button
/// and the Settings row.
final NotifierProvider<InAppGuideFlag, bool> inAppGuideEnabledProvider =
    NotifierProvider<InAppGuideFlag, bool>(InAppGuideFlag.new);

/// Whether the AI guide may show in the help sheet (`Flags.inAppGuideAi`).
final NotifierProvider<InAppGuideAiFlag, bool> inAppGuideAiEnabledProvider =
    NotifierProvider<InAppGuideAiFlag, bool>(InAppGuideAiFlag.new);

/// A flag that starts from the answer kept on the phone (no flicker), then
/// asks PostHog once and remembers what it said.
abstract class _CachedFlag extends Notifier<bool> {
  String get flag;

  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(flag) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(flag);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(flag, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}

class InAppGuideFlag extends _CachedFlag {
  @override
  String get flag => Flags.inAppGuide;
}

class InAppGuideAiFlag extends _CachedFlag {
  @override
  String get flag => Flags.inAppGuideAi;
}
