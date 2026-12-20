import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/coach_messages_view.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/message_analytics.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// After a person leaves a coach they can still read the thread this long.
const messagesReadOnlyWindow = Duration(days: 30);

/// `/coach/messages/:membershipId` (behind the `online_coaching` flag, signed
/// in): the messages with a coach. The id is only a name for one of the
/// person's own trainee memberships of a coach space, active or ended less
/// than 30 days ago (then read-only): anything else goes to Profile and
/// nothing is asked of the server.
class CoachMessagesPage extends ConsumerStatefulWidget {
  const new({
    required this.membershipId,
    this.source = MessagesSource.card,
    super.key,
  });

  final String membershipId;

  /// Where the person came from, for analytics only.
  final MessagesSource source;

  @override
  ConsumerState<CoachMessagesPage> createState() => _CoachMessagesPageState();
}

class _CoachMessagesPageState extends ConsumerState<CoachMessagesPage> {
  var _counted = false;

  /// The person's own trainee membership of a coach with this id: active, or
  /// ended less than 30 days ago.
  Membership? _membership(List<Membership> all, DateTime now) {
    for (final m in all) {
      if (m.id != widget.membershipId ||
          !m.gym.isCoach ||
          m.role != GymRole.trainee) {
        continue;
      }
      if (m.isActive) return m;
      final ended = m.endedAt;
      if (m.status == MembershipStatus.ended &&
          ended != null &&
          now.toUtc().difference(ended.toUtc()) < messagesReadOnlyWindow) {
        return m;
      }
    }
    return null;
  }

  void _toast(AppFailure failure) {
    if (!mounted) return;
    AppToast.show(
      failure.message(context.l10n),
      direction: Directionality.of(context),
    );
  }

  void _thanks() {
    if (!mounted) return;
    AppToast.show(
      context.l10n.messagesReportThanks,
      direction: Directionality.of(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(gymControllerProvider);
    final memberships = snapshot.value?.memberships;
    if (memberships == null && !snapshot.hasError) return const _Loading();
    final now = ref.watch(clockProvider)();
    final membership = memberships == null
        ? null
        : _membership(memberships, now);
    if (membership == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.go(AppRoutes.profile);
      });
      return const SizedBox.shrink();
    }
    if (!_counted) {
      _counted = true;
      unawaited(
        Analytics.capture(
          'messages_opened',
          MessageAnalytics.opened(widget.source),
        ),
      );
    }
    // Kept alive while the screen is open: a send reads it for analytics.
    ref.watch(checkinOnlineProvider);
    final id = widget.membershipId;
    final provider = threadControllerProvider(id);
    final controller = ref.read(provider.notifier);
    final ended = !membership.isActive;
    final until = membership.endedAt?.add(messagesReadOnlyWindow);
    return CoachMessagesView(
      coachName: membership.gym.name,
      data: ref.watch(provider),
      now: now,
      ended: ended,
      readOnlyUntil: ended ? until : null,
      onSend: (text) async {
        final failure = await controller.send(text);
        if (failure != null) _toast(failure);
        return failure == null;
      },
      onRetry: () => ref.invalidate(provider),
      onRefresh: controller.refresh,
      onLoadOlder: () async {
        final failure = await controller.loadOlder();
        if (failure != null) _toast(failure);
      },
      onRetryMessage: (m) => unawaited(controller.retry(m.clientId)),
      onDiscardMessage: (m) => unawaited(controller.discard(m.clientId)),
      onDelete: (m) async {
        final failure = await controller.delete(m);
        if (failure != null) _toast(failure);
      },
      onReport: (m, reason, note) async {
        final failure = await controller.report(m, reason, note);
        if (failure != null) {
          _toast(failure);
        } else {
          _thanks();
        }
      },
    );
  }
}

class _Loading extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => AppScaffold(
    title: context.l10n.messagesCardTitle,
    body: const LoadingView(),
  );
}
