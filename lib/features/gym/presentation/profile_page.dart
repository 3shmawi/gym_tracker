import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_providers.dart';
import 'package:gym_tracker/features/backup/domain/entities/backup_status.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_share_gyms.dart';
import 'package:gym_tracker/features/gym/domain/entities/solo_import.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/coach_fee_providers.dart';
import 'package:gym_tracker/features/gym/presentation/coaching_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_brand.dart';
import 'package:gym_tracker/features/gym/presentation/gym_logos.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';
import 'package:gym_tracker/features/gym/presentation/profile_view.dart';
import 'package:gym_tracker/features/gym/presentation/solo_import_controller.dart';
import 'package:gym_tracker/features/gym/presentation/solo_import_sheet.dart';
import 'package:gym_tracker/features/gym/presentation/workspace_switcher.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/widgets/nutrition_share_row.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/profile`: my account. Only for signed-in people (the router sends
/// everyone else to `/welcome`).
class ProfilePage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = ref.read(accountActionsProvider);
    final offer = ref.watch(soloOfferProvider).value;
    final imported =
        ref.watch(soloImportStatusProvider).value?.choice ==
        SoloImportChoice.done;
    // The gym card row: the flag is on and the person trains as a trainee.
    final cardRow =
        ref.watch(gymCardEnabledProvider) && ref.watch(cardGymProvider) != null;
    final cardLinked = ref.watch(cachedGymCardProvider).value != null;
    // The gym news row: any active trainee, with or without a card.
    final newsRow = ref.watch(cardGymProvider) != null;
    final newsUnread =
        newsRow && (ref.watch(unreadAnnouncementsProvider).value ?? false);
    // Opened as the first page (a notification, the gym card's "account"):
    // nothing to go back to, so back goes home.
    // Online coaching: "My coaches" and, in a coach's space, the coach card.
    final coachingOn = ref.watch(onlineCoachingEnabledProvider);
    final coach = coachingOn ? ref.watch(activeCoachMembershipProvider) : null;
    final isRoot = !(ModalRoute.of(context)?.impliesAppBarDismissal ?? true);
    return ProfileView(
      onHome: isRoot ? () => context.go(AppRoutes.home) : null,
      bodyShare: ref.watch(bodyEnabledProvider)
          ? const BodyShareSection()
          : null,
      session: ref.watch(accountSessionProvider),
      state: ref.watch(gymControllerProvider),
      logos: ref.watch(gymLogoImagesProvider),
      colors: ref.watch(gymTileColorsProvider),
      onRetry: () => ref.invalidate(gymControllerProvider),
      onRefresh: () async {
        await ref.read(gymControllerProvider.notifier).refresh();
        if (!coachingOn) return;
        await ref.read(coachRequestsControllerProvider.notifier).refresh();
        if (coach != null) {
          ref.invalidate(coachCardControllerProvider);
          await ref
              .read(checkinStateControllerProvider(coach.id).notifier)
              .refresh();
          ref
            ..invalidate(coachUnreadProvider(coach.id))
            ..invalidate(coachFeeProvider(coach.id));
        }
      },
      coachRequests: coachingOn
          ? ref.watch(coachRequestsControllerProvider)
          : null,
      onRetryCoachRequests: () =>
          ref.invalidate(coachRequestsControllerProvider),
      onCancelCoachRequest: (request) =>
          unawaited(_cancelRequest(context, ref, request.id)),
      coach: coach,
      nutritionShare: coach != null && ref.watch(nutritionEnabledProvider)
          ? NutritionShareRow(membershipId: coach.id)
          : null,
      coaching: coach == null
          ? const AsyncLoading()
          : ref.watch(coachCardControllerProvider),
      onCoachSharing: (on) => unawaited(_setSharing(context, ref, on: on)),
      onRetryCoaching: () => ref.invalidate(coachCardControllerProvider),
      checkin: coach == null
          ? null
          : ref.watch(checkinStateControllerProvider(coach.id)),
      onCheckin: coach == null
          ? null
          : () =>
                unawaited(context.push<void>(AppRoutes.coachCheckin(coach.id))),
      messagesUnread: coach == null
          ? null
          : ref.watch(coachUnreadProvider(coach.id)),
      onMessages: coach == null
          ? null
          : () => unawaited(
              context.push<void>(AppRoutes.coachMessages(coach.id)),
            ),
      coachFee: coach == null ? null : ref.watch(coachFeeProvider(coach.id)),
      now: ref.watch(clockProvider)(),
      onLeaveCoach: () => unawaited(_leaveCoach(context, ref)),
      onSwitch: () => unawaited(openWorkspaceSwitcher(context, ref)),
      onDelete: () => unawaited(context.push<void>(AppRoutes.deleteAccount)),
      onSoloImport: offer == null
          ? null
          : () => unawaited(showSoloImportSheet(context, offer)),
      soloImported: imported,
      gymCardLinked: cardLinked,
      onGymCard: !cardRow
          ? null
          : () => unawaited(
              context.push<void>(
                cardLinked ? AppRoutes.gymCard : AppRoutes.gymCardLink,
              ),
            ),
      onGymNews: !newsRow
          ? null
          : () => unawaited(context.push<void>(AppRoutes.gymNews)),
      gymNewsUnread: newsUnread,
      onAddEmail: (email) async => switch (await actions.addEmail(email)) {
        Success() => null,
        Failed(:final failure) => failure,
      },
      onSignOut: () async {
        final backup = ref.read(backupStatusProvider);
        final backupOn = backup.state != BackupState.off;
        // Nutrition days and own targets go out in their own sync.
        final unsent = await guard(
          () => ref.read(nutritionQueueProvider).hasUnsent(),
          retries: 0,
        );
        if (!context.mounted) return;
        final answer = await askSignOut(
          context,
          backupOn: backupOn,
          // Only when everything (workouts, notes and nutrition) is on the
          // account: nothing is lost.
          canRemove:
              backup.state == BackupState.upToDate &&
              unsent is Success<bool> &&
              !unsent.value,
        );
        if (answer == SignOutAnswer.stay) return;
        final result = await actions.signOut();
        if (!context.mounted) return;
        switch (result) {
          case Success():
            if (answer == SignOutAnswer.signOutAndRemove) {
              await ref.read(backupSyncProvider).removeTrainingFromPhone();
            }
            if (!context.mounted) return;
            context.go(AppRoutes.home);
          case Failed(:final failure):
            _say(context, failure);
        }
      },
    );
  }

  Future<void> _cancelRequest(
    BuildContext context,
    WidgetRef ref,
    String requestId,
  ) async {
    final failure = await ref
        .read(coachRequestsControllerProvider.notifier)
        .cancel(requestId);
    if (failure != null && context.mounted) _say(context, failure);
  }

  Future<void> _setSharing(
    BuildContext context,
    WidgetRef ref, {
    required bool on,
  }) async {
    final failure = await ref
        .read(coachCardControllerProvider.notifier)
        .setSharing(on: on);
    if (failure != null && context.mounted) _say(context, failure);
  }

  Future<void> _leaveCoach(BuildContext context, WidgetRef ref) async {
    final failure = await ref
        .read(coachCardControllerProvider.notifier)
        .leave();
    if (failure != null && context.mounted) _say(context, failure);
  }

  void _say(BuildContext context, AppFailure failure) {
    AppToast.show(
      failure.message(context.l10n),
      direction: Directionality.of(context),
    );
  }
}
