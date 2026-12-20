import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/push/push_service.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_analytics.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/gym/presentation/live_updates.dart';
import 'package:gym_tracker/features/gym/presentation/message_analytics.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Where a tap on a gym news notification goes.
enum NewsOpen {
  /// The news list of the gym the member is in now.
  news,

  /// Another gym where the member is an active trainee: switch to it, then
  /// the news list.
  switchThenNews,

  /// The gym is not one of the member's: Profile.
  profile,
}

class NewsTarget {
  const new(this.open, {this.membershipId});

  final NewsOpen open;

  /// The membership to switch to, for [NewsOpen.switchThenNews].
  final String? membershipId;
}

/// Decides where [gymId] (already checked to be a UUID by `PushNewsTap`) goes:
/// the news list when it is the gym the news screen shows now, a switch when
/// the member is an active trainee of that gym, else Profile.
NewsTarget newsTargetFor(
  String gymId, {
  required String? currentGymId,
  required List<Membership> memberships,
}) {
  if (currentGymId != null && currentGymId == gymId) {
    return const NewsTarget(NewsOpen.news);
  }
  final other = memberships
      .where(
        (m) => m.isActive && m.role == GymRole.trainee && m.gym.id == gymId,
      )
      .firstOrNull;
  if (other == null) return const NewsTarget(NewsOpen.profile);
  return NewsTarget(NewsOpen.switchThenNews, membershipId: other.id);
}

/// The membership a `coach_joined` tap switches to: the active trainee
/// membership of the coaching space [gymId], or null (left, ended, not there)
/// when the tap goes to Profile.
String? coachJoinedMembershipFor(String gymId, List<Membership> memberships) =>
    memberships
        .where(
          (m) => m.isActive && m.role == GymRole.trainee && m.gym.id == gymId,
        )
        .firstOrNull
        ?.id;

/// The membership a `checkin_due` tap opens: the active trainee membership
/// of the coaching space [gymId] whose id is [membershipId], or null (left,
/// ended, another space, not there) when the tap goes to Profile.
Membership? checkinDueMembershipFor(
  String gymId,
  String membershipId,
  List<Membership> memberships,
) => memberships
    .where(
      (m) =>
          m.id == membershipId &&
          m.isActive &&
          m.role == GymRole.trainee &&
          m.gym.isCoach &&
          m.gym.id == gymId,
    )
    .firstOrNull;

/// The membership a `coach_message` tap opens: the active trainee membership
/// of the coaching space [gymId], or null (left, ended, another space, not
/// there) when the tap goes to Profile. The push carries no membership id.
Membership? coachMessageMembershipFor(
  String gymId,
  List<Membership> memberships,
) => memberships
    .where(
      (m) =>
          m.isActive &&
          m.role == GymRole.trainee &&
          m.gym.isCoach &&
          m.gym.id == gymId,
    )
    .firstOrNull;

/// Starts the gym news push when the app starts (registers again when it was
/// on; listens for taps) and opens the right screen on a tap. Nothing happens
/// on a phone without push.
class NewsPushHost extends ConsumerStatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<NewsPushHost> createState() => _NewsPushHostState();
}

class _NewsPushHostState extends ConsumerState<NewsPushHost> {
  StreamSubscription<PushNewsTap>? _taps;
  var _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The words of what the app shows itself, in the app's language.
    ref
        .read(pushServiceProvider)
        .useTexts(PushTexts(channelName: context.l10n.newsPushChannel));
  }

  Future<void> _start() async {
    if (!mounted || _started) return;
    _started = true;
    final service = ref.read(pushServiceProvider);
    if (!service.isAvailable) return;
    _taps = service.taps.listen((tap) => unawaited(_open(tap)));
    await service.refreshIfEnabled(lang: context.l10n.localeName);
    final tap = await service.launchTap();
    if (tap != null) await _open(tap);
  }

  Future<void> _open(PushNewsTap tap) async {
    if (!mounted) return;
    final gyms = ref.read(gymControllerProvider.notifier);
    if (tap.kind == PushTapKind.coachJoined) {
      await _openCoachJoined(tap, gyms);
      return;
    }
    if (tap.kind == PushTapKind.checkinDue) {
      await _openCheckinDue(tap, gyms);
      return;
    }
    if (tap.kind == PushTapKind.coachMessage) {
      await _openCoachMessage(tap, gyms);
      return;
    }
    final snapshot = await ref.read(gymControllerProvider.future);
    if (!mounted) return;
    final target = newsTargetFor(
      tap.gymId,
      currentGymId: ref.read(cardGymProvider)?.id,
      memberships: snapshot.memberships,
    );
    // A news push opens the news; the gym's answer to a request opens My
    // requests (the same gym switch for both).
    final destination = tap.kind == PushTapKind.memberRequest
        ? AppRoutes.gymCardRequests
        : AppRoutes.gymNews;
    switch (target.open) {
      case NewsOpen.news:
        appRouter.go(destination);
      case NewsOpen.switchThenNews:
        final switched = await gyms.switchTo(
          GymWorkspace(target.membershipId!),
        );
        if (!mounted) return;
        appRouter.go(switched ? destination : AppRoutes.profile);
      case NewsOpen.profile:
        appRouter.go(AppRoutes.profile);
    }
    // The screen it opened may already have been open: read it again (a
    // screen that opens now loads by itself).
    ref.read(liveRefreshProvider).refreshScreens();
  }

  /// "Coach X accepted you": the acceptance is newer than the memberships this
  /// phone has, so read them again, switch to the coach's space and open its
  /// home. (The `coach_joined` analytics event is sent by the join request
  /// list when it sees the acceptance, not from here.)
  Future<void> _openCoachJoined(PushNewsTap tap, GymController gyms) async {
    await gyms.refresh();
    if (!mounted) return;
    final snapshot = await ref.read(gymControllerProvider.future);
    if (!mounted) return;
    final membershipId = coachJoinedMembershipFor(
      tap.gymId,
      snapshot.memberships,
    );
    if (membershipId == null) {
      appRouter.go(AppRoutes.profile);
      return;
    }
    final switched = await gyms.switchTo(GymWorkspace(membershipId));
    if (!mounted) return;
    appRouter.go(switched ? AppRoutes.home : AppRoutes.profile);
    ref.read(liveRefreshProvider).refreshScreens();
  }

  /// "Time for your weekly check-in": switch to that coach's space and open
  /// the check-in (back goes home). A coach the person left, or that is not
  /// theirs, opens Profile.
  Future<void> _openCheckinDue(PushNewsTap tap, GymController gyms) async {
    final snapshot = await ref.read(gymControllerProvider.future);
    if (!mounted) return;
    final membership = checkinDueMembershipFor(
      tap.gymId,
      tap.announcementId,
      snapshot.memberships,
    );
    if (membership == null) {
      appRouter.go(AppRoutes.profile);
      return;
    }
    if (ref.read(activeMembershipProvider)?.id != membership.id) {
      final switched = await gyms.switchTo(GymWorkspace(membership.id));
      if (!mounted) return;
      if (!switched) {
        appRouter.go(AppRoutes.profile);
        return;
      }
    }
    appRouter.go(AppRoutes.home);
    unawaited(
      appRouter.push<void>(
        AppRoutes.coachCheckin(membership.id),
        extra: CheckinSource.push,
      ),
    );
  }

  /// "New message from your coach": switch to that coach's space and open
  /// the messages (back goes home). A coach the person left opens Profile.
  Future<void> _openCoachMessage(PushNewsTap tap, GymController gyms) async {
    final snapshot = await ref.read(gymControllerProvider.future);
    if (!mounted) return;
    final membership = coachMessageMembershipFor(
      tap.gymId,
      snapshot.memberships,
    );
    if (membership == null) {
      appRouter.go(AppRoutes.profile);
      return;
    }
    if (ref.read(activeMembershipProvider)?.id != membership.id) {
      final switched = await gyms.switchTo(GymWorkspace(membership.id));
      if (!mounted) return;
      if (!switched) {
        appRouter.go(AppRoutes.profile);
        return;
      }
    }
    appRouter.go(AppRoutes.home);
    unawaited(
      appRouter.push<void>(
        AppRoutes.coachMessages(membership.id),
        extra: MessagesSource.push,
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_taps?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
