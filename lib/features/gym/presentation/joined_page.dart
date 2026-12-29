import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_flow.dart';
import 'package:gym_tracker/features/body/presentation/body_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_sheets.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/presentation/gym_brand.dart';
import 'package:gym_tracker/features/gym/presentation/gym_logos.dart';
import 'package:gym_tracker/features/gym/presentation/join_controller.dart';
import 'package:gym_tracker/features/gym/presentation/joined_view.dart';
import 'package:gym_tracker/features/gym/presentation/solo_import_controller.dart';
import 'package:gym_tracker/features/gym/presentation/solo_import_sheet.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/join/joined`: shown right after a code was accepted. Opened any other
/// way (a link, a restored screen) there is nothing to show and it goes home.
///
/// If the phone has solo workouts or a plan and the person has not answered
/// yet, the "what about my solo data?" sheet opens over it, once.
class JoinedPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<JoinedPage> createState() => _JoinedPageState();
}

class _JoinedPageState extends ConsumerState<JoinedPage> {
  var _asked = false;

  Future<void> _offer() async {
    if (_asked) return;
    _asked = true;
    final data = await ref.read(soloOfferProvider.future);
    if (data != null && mounted) await showSoloImportSheet(context, data);
    if (mounted) await _askToShare();
  }

  /// "Share your body measurements with your coach?": once per membership,
  /// for a trainee, only with the `body_progress` flag on.
  Future<void> _askToShare() async {
    final state = ref.read(joinControllerProvider);
    if (state is! JoinDone) return;
    final joined = state.joined;
    final store = ref.read(bodyShareAskedStoreProvider);
    if (!ref.read(bodyEnabledProvider) ||
        joined.role != GymRole.trainee ||
        store.wasAsked(joined.membershipId)) {
      return;
    }
    // Asked, whatever the answer: the question never comes back.
    await store.markAsked(joined.membershipId);
    if (!mounted) return;
    final answer = await showBodyShareQuestion(
      context,
      gymName: joined.gym.name,
    );
    if (answer != true || !mounted) return;
    final agreed = await ensureBodyConsent(
      context,
      ref,
      photos: false,
      via: 'share',
    );
    if (!agreed || !mounted) return;
    final hold = ref.listenManual(bodyControllerProvider, (_, _) {});
    try {
      final result = await ref
          .read(bodyControllerProvider.notifier)
          .setShare(joined.membershipId, on: true);
      if (result case Failed(:final failure) when mounted) {
        AppToast.show(
          failure.message(context.l10n),
          direction: Directionality.of(context),
        );
      }
    } finally {
      hold.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(joinControllerProvider);
    if (state is! JoinDone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.go(AppRoutes.home);
      });
      return const SizedBox.shrink();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_offer());
    });
    return JoinedView(
      joined: state.joined,
      logo: ref.watch(gymLogoImagesProvider)[state.joined.gym.id],
      color: ref.watch(gymBrandColoursEnabledProvider)
          ? gymTileColor(state.joined.gym.brandColor)
          : null,
      onStart: () {
        ref.read(joinControllerProvider.notifier).reset();
        context.go(AppRoutes.home);
      },
    );
  }
}
