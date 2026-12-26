import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_media.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/library/presentation/library_providers.dart';
import 'package:gym_tracker/features/notes/presentation/exercise_notes_sheet.dart';
import 'package:gym_tracker/features/notes/presentation/notes_controller.dart';
import 'package:gym_tracker/features/notes/presentation/notes_providers.dart';
import 'package:gym_tracker/features/workout/presentation/exercise_history_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/progress_controller.dart';
import 'package:gym_tracker/features/workout/presentation/set_effort_flag.dart';
import 'package:gym_tracker/l10n/l10n.dart';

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
    final notesOn = ref.watch(notesEnabledProvider);
    final notes = notesOn ? ref.watch(notesControllerProvider(id)).value : null;
    final state = ref.watch(provider);
    final lang = Localizations.localeOf(context).languageCode;
    void seeAll() => unawaited(context.push<void>(AppRoutes.notesFor(id)));
    return ExerciseHistoryView(
      state: state,
      showEstimate: ref.watch(setEffortEnabledProvider),
      onRetry: () => ref.invalidate(provider),
      now: ref.read(clockProvider),
      cover: ref.watch(exerciseCoversProvider)[id],
      // The library's exercise screen: pictures, steps and the video.
      onHowTo:
          ref.read(exerciseLibraryProvider).byId(id) == null &&
              !(GymMedia.isCustomId(id) &&
                  (ref.watch(activeGymMediaProvider).value ?? GymMedia.empty)
                      .hasGuideContent(id))
          ? null
          : () => unawaited(context.push<void>(AppRoutes.libraryExercise(id))),
      // Newest first, the last three; the thread has the rest.
      notes: notes?.reversed.take(3).toList(),
      onSeeAllNotes: notesOn ? seeAll : null,
      onAddNote: !notesOn
          ? null
          : () => unawaited(
              showExerciseNotesSheet(
                context,
                exerciseId: id,
                title: context.l10n.notesForExercise(
                  state.value?.exercise.name.of(lang) ?? '',
                ),
                source: NoteSource.exercise,
                onSeeAll: seeAll,
              ),
            ),
    );
  }
}
