import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/backup/presentation/backup_offer.dart';
import 'package:gym_tracker/features/guide/presentation/guide_ask_link.dart';
import 'package:gym_tracker/features/guide/presentation/guide_discovery.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/guide/presentation/guide_sheet.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';
import 'package:gym_tracker/features/gym/presentation/account_unread.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/gym/presentation/workspace_switcher.dart';
import 'package:gym_tracker/features/move/presentation/move_providers.dart';
import 'package:gym_tracker/features/notes/presentation/exercise_notes_sheet.dart';
import 'package:gym_tracker/features/notes/presentation/notes_controller.dart';
import 'package:gym_tracker/features/notes/presentation/notes_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_home.dart';
import 'package:gym_tracker/features/nutrition/presentation/widgets/nutrition_home_card.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_view.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/plan_template_sheet.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/train_again_sheet.dart';
import 'package:gym_tracker/l10n/l10n.dart';

class NextWorkoutPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(nextWorkoutControllerProvider.notifier);
    final signedIn = ref.watch(accountSessionProvider).isSignedIn;
    // Keeps the gyms fresh while signed in, so a revoked membership puts the
    // person back in solo as soon as the app opens.
    if (signedIn) ref.watch(gymControllerProvider);
    final next = ref.watch(nextWorkoutControllerProvider);
    final active = ref.watch(activeWorkoutControllerProvider).value;
    final moveOn = ref.watch(moveGamesEnabledProvider).value ?? false;
    final membership = ref.watch(activeMembershipProvider);
    final nutrition = ref.watch(nutritionHomeProvider).value;
    return BackupOfferHost(
      child: GuideSpotlightScope(
        extra: guideExtraOf(context),
        child: NextWorkoutView(
          state: next,
          isCoachSpace: membership?.gym.isCoach ?? true,
          covers: ref.watch(exerciseCoversProvider),
          latestNotes: {
            for (final MapEntry(:key, :value)
                in (ref.watch(latestNotesProvider).value ?? const {}).entries)
              key: value.body,
          },
          onRetry: () => unawaited(controller.retry()),
          // A member of a gym can pull down to ask for the plan again.
          onRefresh: ref.watch(activeMembershipProvider) != null
              ? ref.read(gymSyncProvider).syncPlan
              : null,
          // Three ready plans to choose from (full body, upper/lower, 5 days).
          onUseTemplate: () async {
            final picked = await showPlanTemplateSheet(context);
            if (picked != null) await controller.useTemplate(picked);
          },
          onOpenSettings: () =>
              unawaited(context.push<void>(AppRoutes.settings)),
          // My account (gym, coach, messages): one tap from the menu, with
          // a dot while something is unread.
          onOpenAccount: signedIn
              ? () => unawaited(context.push<void>(AppRoutes.profile))
              : null,
          accountUnread: signedIn && ref.watch(accountUnreadProvider),
          // Only people with a gym account choose where they train.
          onOpenWorkspace: signedIn
              ? () => unawaited(openWorkspaceSwitcher(context, ref))
              : null,
          // Training alone: the way into a gym is one tap from home.
          onJoinGym: signedIn
              ? null
              : () => unawaited(context.push<void>(AppRoutes.joinScan)),
          onOpenProgress: () =>
              unawaited(context.push<void>(AppRoutes.progress)),
          onOpenHelp: ref.watch(inAppGuideEnabledProvider)
              ? () => unawaited(showGuideSheet(context))
              : null,
          helpDot: ref.watch(guideDiscoveryDotProvider),
          askLink: ref.watch(inAppGuideEnabledProvider)
              ? (query, {required error}) =>
                    GuideAskLink(query: query, error: error)
              : null,
          onOpenNotes: ref.watch(notesEnabledProvider)
              ? () => unawaited(context.push<void>(AppRoutes.notesCompose))
              : null,
          // Move games (behind `move_games`): a card and a menu row.
          onOpenMove: moveOn
              ? ({required fromCard}) => unawaited(
                  context.push<void>(
                    '${AppRoutes.move}?from=${fromCard ? 'card' : 'menu'}',
                  ),
                )
              : null,
          // Nutrition (behind `nutrition`): today's state.
          nutritionCard: nutrition == null
              ? null
              : NutritionHomeCard(
                  home: nutrition,
                  onTap: () =>
                      unawaited(context.push<void>(AppRoutes.nutrition)),
                ),
          // Done today: each exercise opens the notes sheet the workout uses.
          onNoteExercise: ref.watch(notesEnabledProvider)
              ? ({required exerciseId, required dayId, required name}) {
                  final done = next.value?.doneToday
                      .where(
                        (s) =>
                            s.dayId == dayId &&
                            s.exercises.any((e) => e.exercise.id == exerciseId),
                      )
                      .firstOrNull;
                  unawaited(
                    Analytics.capture('today_note_opened', {
                      'exercises': done?.exercises.length ?? 0,
                    }),
                  );
                  unawaited(
                    showExerciseNotesSheet(
                      context,
                      exerciseId: exerciseId,
                      title: context.l10n.notesForExercise(name),
                      dayId: dayId,
                      source: NoteSource.workout,
                      onSeeAll: () => unawaited(
                        context.push<void>(AppRoutes.notesFor(exerciseId)),
                      ),
                    ),
                  );
                }
              : null,
          onOpenExercise: (id) =>
              unawaited(context.push<void>(AppRoutes.exerciseHistory(id))),
          onChooseDay: (day) async {
            var change = await controller.chooseDay(day);
            // A workout in progress on another day with sets logged: ask
            // before those sets go.
            if (change.setsToLose > 0) {
              if (!context.mounted) return;
              if (!await confirmLeaveWorkout(
                context,
                sets: change.setsToLose,
              )) {
                return;
              }
              change = await controller.chooseDay(day, leaveWorkout: true);
            }
            if (change.left) ref.invalidate(activeWorkoutControllerProvider);
          },
          onOpenPlan: () => unawaited(context.push<void>(AppRoutes.plan)),
          onBuildPlan: () => unawaited(context.push<void>(AppRoutes.plan)),
          onEditDay: (id) =>
              unawaited(context.push<void>(AppRoutes.planDay(id))),
          // The pill is not on this screen, so its button says what it does.
          inProgress: active != null,
          // Resting only while a set is still to do, as the workout screen
          // does.
          restEndsAt: active?.cursor == null ? null : active?.draft.restEndsAt,
          now: ref.watch(clockProvider),
          onStart: next.value == null
              ? null
              : () async {
                  if (await controller.startWorkout() && context.mounted) {
                    ref.invalidate(activeWorkoutControllerProvider);
                    await context.push<void>(AppRoutes.workout);
                  }
                },
        ),
      ),
    );
  }
}
