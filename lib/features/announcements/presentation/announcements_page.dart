import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_controller.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_view.dart';
import 'package:gym_tracker/features/announcements/presentation/news_push_controller.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/profile/news`: what the member's gym sent.
class AnnouncementsPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final push = ref.watch(newsPushControllerProvider);
    final controller = ref.read(newsPushControllerProvider.notifier);
    return AnnouncementsView(
      state: ref.watch(announcementsControllerProvider),
      now: ref.read(clockProvider)(),
      onRetry: () => unawaited(
        ref.read(announcementsControllerProvider.notifier).refresh(),
      ),
      onRefresh: ref.read(announcementsControllerProvider.notifier).refresh,
      pushPanel: newsPushPanel(
        flagOn: ref.watch(gymPushEnabledProvider),
        available: ref.watch(pushServiceProvider).isAvailable,
        state: push,
      ),
      pushBusy: push.busy,
      pushNotice: push.notice,
      onEnablePush: () =>
          unawaited(controller.enable(lang: context.l10n.localeName)),
      onDisablePush: () => unawaited(controller.disable()),
    );
  }
}
