import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/router/route_return.dart';
import 'package:gym_tracker/features/guide/presentation/guide_ask_link.dart';
import 'package:gym_tracker/features/guide/presentation/guide_discovery.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/guide/presentation/guide_sheet.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/workout/presentation/plan_editor_controller.dart';
import 'package:gym_tracker/features/workout/presentation/plan_view.dart';

/// `/plan`: the days of the plan. A new day opens right away, so its
/// exercises can be added.
class PlanPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<PlanPage> createState() => _PlanPageState();
}

class _PlanPageState extends ConsumerState<PlanPage> with RefreshOnReturn {
  @override
  void initState() {
    super.initState();
    unawaited(Analytics.capture('plan_opened'));
  }

  /// Back from a day's screen: a member of a gym asks for the plan again
  /// (queued behind the edits being saved).
  @override
  void onReturned() {
    if (_inGym) unawaited(ref.read(gymSyncProvider).syncPlan());
  }

  bool get _inGym => ref.read(activeMembershipProvider) != null;

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(planEditorControllerProvider.notifier);
    final inGym = ref.watch(activeMembershipProvider) != null;
    final guideOn = ref.watch(inAppGuideEnabledProvider);
    return GuideSpotlightScope(
      extra: guideExtraOf(context),
      child: PlanView(
        onRefresh: inGym ? ref.read(gymSyncProvider).syncPlan : null,
        state: ref.watch(planEditorControllerProvider),
        onOpenHelp: guideOn ? () => unawaited(showGuideSheet(context)) : null,
        helpDot: ref.watch(guideDiscoveryDotProvider),
        askLink: guideOn
            ? (query, {required error}) =>
                  GuideAskLink(query: query, error: error)
            : null,
        onRetry: () => unawaited(controller.retry()),
        onRetrySave: () => unawaited(controller.retrySave()),
        onOpenDay: (id) => unawaited(context.push<void>(AppRoutes.planDay(id))),
        onAddDay: (name) async {
          final id = await controller.addDay(name);
          if (id != null && context.mounted) {
            await context.push<void>(AppRoutes.planDay(id));
          }
        },
        onRenameDay: (id, name) => unawaited(controller.renameDay(id, name)),
        onDeleteDay: (id) => unawaited(controller.deleteDay(id)),
        onMoveDay: (from, to) => unawaited(controller.moveDay(from, to)),
      ),
    );
  }
}
