import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_card.dart';
import 'package:gym_tracker/features/guide/presentation/guide_ask_link.dart';
import 'package:gym_tracker/features/guide/presentation/guide_discovery.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/guide/presentation/guide_sheet.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/workout/presentation/progress_controller.dart';
import 'package:gym_tracker/features/workout/presentation/progress_view.dart';

class ProgressPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ProgressPage> createState() => _ProgressPageState();
}

class _ProgressPageState extends ConsumerState<ProgressPage> {
  @override
  void initState() {
    super.initState();
    unawaited(Analytics.capture('progress_opened'));
  }

  @override
  Widget build(BuildContext context) {
    final guideOn = ref.watch(inAppGuideEnabledProvider);
    return GuideSpotlightScope(
      extra: guideExtraOf(context),
      child: ProgressView(
        onOpenHelp: guideOn ? () => unawaited(showGuideSheet(context)) : null,
        helpDot: ref.watch(guideDiscoveryDotProvider),
        askLink: guideOn
            ? (query, {required error}) =>
                  GuideAskLink(query: query, error: error)
            : null,

        state: ref.watch(progressOverviewProvider),
        covers: ref.watch(exerciseCoversProvider),
        bodyCard: ref.watch(bodyEnabledProvider)
            ? const BodyProgressCard()
            : null,
        onRetry: () => ref.invalidate(progressOverviewProvider),
        onOpen: (id) =>
            unawaited(context.push<void>(AppRoutes.exerciseHistory(id))),
      ),
    );
  }
}
