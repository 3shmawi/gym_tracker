import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/library/presentation/library_providers.dart';
import 'package:gym_tracker/features/workout/presentation/exercise_history_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/progress_controller.dart';

class ExerciseHistoryPage extends ConsumerStatefulWidget {
  const new({required this.exerciseId, super.key});

  /// From the link: untrusted. Unknown ids show "not in your plan".
  final String exerciseId;

  @override
  ConsumerState<ExerciseHistoryPage> createState() =>
      _ExerciseHistoryPageState();
}

class _ExerciseHistoryPageState extends ConsumerState<ExerciseHistoryPage> {
  @override
  void initState() {
    super.initState();
    // No exercise id: it comes from a link, and the event needs no detail.
    unawaited(Analytics.capture('exercise_history_opened'));
  }

  @override
  Widget build(BuildContext context) {
    final provider = exerciseHistoryProvider(widget.exerciseId);
    final id = widget.exerciseId;
    return ExerciseHistoryView(
      state: ref.watch(provider),
      onRetry: () => ref.invalidate(provider),
      now: ref.read(clockProvider),
      cover: ref.watch(exerciseCoversProvider)[id],
      // The library's exercise screen: pictures, steps and the video.
      onHowTo: ref.read(exerciseLibraryProvider).byId(id) == null
          ? null
          : () => unawaited(context.push<void>(AppRoutes.libraryExercise(id))),
    );
  }
}
