import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_controller.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// `/profile/news`: what the member's gym sent.
class AnnouncementsPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AnnouncementsView(
    state: ref.watch(announcementsControllerProvider),
    now: ref.read(clockProvider)(),
    onRetry: () =>
        unawaited(ref.read(announcementsControllerProvider.notifier).refresh()),
  );
}
