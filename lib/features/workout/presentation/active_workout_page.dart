import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/router/link_guard.dart';
import 'package:gym_tracker/features/backup/presentation/backup_offer.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/notes/presentation/exercise_notes_sheet.dart';
import 'package:gym_tracker/features/notes/presentation/notes_controller.dart';
import 'package:gym_tracker/features/notes/presentation/notes_providers.dart';
import 'package:gym_tracker/features/video/presentation/mini_player.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/rest_alarm_sync.dart';
import 'package:gym_tracker/features/workout/presentation/set_effort_flag.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/rest_alerts_sheet.dart';
import 'package:gym_tracker/l10n/l10n.dart';

class ActiveWorkoutPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ActiveWorkoutPage> createState() => _ActiveWorkoutPageState();
}

/// The "Rest over" alarm itself is app-wide (`RestAlarmHost`): it keeps
/// ringing after this screen is closed mid-rest. This screen asks for the
/// permission at the very first rest, then at the first rest of every
/// workout tells the member if notifications or "Alarms & reminders" are
/// off (one sheet, `RestAlertsSheet`).
class _ActiveWorkoutPageState extends ConsumerState<ActiveWorkoutPage>
    with WidgetsBindingObserver, IgnoresLinks {
  late final MiniPlayerReserveController _reserve;

  @override
  void initState() {
    super.initState();
    // For IgnoresLinks (links don't open over a workout).
    WidgetsBinding.instance.addObserver(this);
    // Read now: ref can't be used in dispose.
    _reserve = ref.read(miniPlayerBottomReserveProvider.notifier);
  }

  @override
  void dispose() {
    // The dock is gone: the floating video may use the bottom again (after
    // this frame: providers can't change while the tree is being built).
    final reserve = _reserve;
    scheduleMicrotask(() => reserve.set(0));
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _firstRest() async {
    final startedAt = ref
        .read(activeWorkoutControllerProvider)
        .value
        ?.draft
        .startedAt;
    if (startedAt == null) return;
    final sync = ref.read(restAlarmSyncProvider);
    final prompt = await sync.firstRest(workoutStartedAt: startedAt);
    if (prompt == RestAlertPrompt.none || !mounted) return;
    if (!await showRestAlertsSheet(context, prompt)) return;
    if (prompt == RestAlertPrompt.late) {
      await sync.openOnTimeSettings();
    } else {
      await sync.turnOn();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(activeWorkoutControllerProvider, (previous, next) {
      final rest = next.value?.draft.restEndsAt;
      if (rest != null && previous?.value?.draft.restEndsAt == null) {
        unawaited(_firstRest());
      }
    });

    final controller = ref.read(activeWorkoutControllerProvider.notifier);
    final notesOn = ref.watch(notesEnabledProvider);
    final effortOn = ref.watch(setEffortEnabledProvider);
    final workout = ref.watch(activeWorkoutControllerProvider).value;
    void home() =>
        context.canPop() ? context.pop() : context.go(AppRoutes.home);
    final view = ActiveWorkoutView(
      state: ref.watch(activeWorkoutControllerProvider),
      isCoachSpace: ref.watch(activeMembershipProvider)?.gym.isCoach ?? true,
      covers: ref.watch(exerciseCoversProvider),
      latestNotes: {
        for (final MapEntry(:key, :value)
            in (ref.watch(latestNotesProvider).value ?? const {}).entries)
          key: value.body,
      },
      now: ref.watch(clockProvider),
      onDockHeight: ref.reserveBottom,
      canMarkWarmup: effortOn,
      asksEffort: effortOn && ref.watch(askEffortProvider),
      actions: ActiveWorkoutActions(
        onLog: (w, r, {warmup = false}) =>
            unawaited(controller.logSet(weight: w, reps: r, warmup: warmup)),
        onEffort: (rir) => unawaited(controller.setEffort(rir)),
        onPick: (i) => unawaited(controller.pick(i)),
        onLogCardio: (secs, meters) =>
            unawaited(controller.logCardio(secs: secs, meters: meters)),
        onEditCardio: (i, secs, meters) =>
            unawaited(controller.editCardio(i, secs: secs, meters: meters)),
        onTimerStart: () => unawaited(controller.startTimer()),
        onTimerStop: () => unawaited(controller.stopTimer()),
        onTimerReset: () => unawaited(controller.resetTimer()),
        onEditSet: (i, w, r) =>
            unawaited(controller.editSet(i, weight: w, reps: r)),
        onDeleteSet: (i) => unawaited(controller.deleteSet(i)),
        onAdd15: () =>
            unawaited(controller.addRest(const Duration(seconds: 15))),
        onEndRest: () => unawaited(controller.endRest()),
        onFinish: () async {
          if (await controller.finish() && context.mounted) {
            unawaited(ref.read(backupOfferProvider.notifier).afterWorkout());
            home();
          }
        },
        onClose: home,
        onRetry: () => unawaited(controller.retry()),
        // The library's exercise screen (pictures, steps, video); back
        // returns to the same set.
        onHowTo: (id) =>
            unawaited(context.push<void>(AppRoutes.libraryExercise(id))),
        // A note on this exercise, linked to it and today's day; the sheet
        // keeps the workout underneath.
        onNotes: !notesOn || workout == null
            ? null
            : (id) {
                final lang = Localizations.localeOf(context).languageCode;
                final exercise = workout.day.exercises
                    .where((e) => e.id == id)
                    .firstOrNull;
                unawaited(
                  showExerciseNotesSheet(
                    context,
                    exerciseId: id,
                    title: context.l10n.notesForExercise(
                      exercise?.name.of(lang) ?? '',
                    ),
                    dayId: workout.day.id,
                    source: NoteSource.workout,
                    onSeeAll: () =>
                        unawaited(context.push<void>(AppRoutes.notesFor(id))),
                  ),
                );
              },
      ),
    );
    if (context.canPop()) return view;
    // Opened with nothing behind it (a rest-alarm tap): Android back does
    // what the close button does instead of closing the app.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) home();
      },
      child: view,
    );
  }
}
