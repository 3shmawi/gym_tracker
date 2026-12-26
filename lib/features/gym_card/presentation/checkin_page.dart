import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_scanner.dart';
import 'package:gym_tracker/features/gym_card/presentation/checkin_controller.dart';
import 'package:gym_tracker/features/gym_card/presentation/checkin_view.dart';
import 'package:gym_tracker/features/gym_card/presentation/link_page.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/profile/card/checkin`: scan the QR next to the gym's door. Only
/// `azm-checkin:<code>` is sent; anything else is "not the gym's check-in
/// code". The QR is not a link: nothing outside this scanner reads it.
class GymCheckinPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final state = ref.watch(checkinControllerProvider);
    final controller = ref.read(checkinControllerProvider.notifier);
    void leave() {
      if (context.canPop()) {
        context.pop();
      } else {
        context.go(AppRoutes.gymCard);
      }
    }

    return switch (state) {
      CheckinFinished(:final outcome) => CheckinResultView(
        outcome: outcome,
        onDone: leave,
        onScanAgain: controller.again,
        onShowCard: leave,
        // In place of this page, so back still leads where it did.
        onLink: () {
          if (context.canPop()) {
            context.pushReplacement(
              AppRoutes.gymCardLink,
              extra: GymCardLinkPage.fromCard,
            );
          } else {
            context.go(AppRoutes.gymCardLink);
          }
        },
      ),
      CheckinScanning() || CheckinSending() => CardScanner(
        title: l10n.checkinScanTitle,
        hint: l10n.checkinScanHint,
        busyLabel: l10n.checkinScanSending,
        busy: state is CheckinSending,
        typeLabel: l10n.checkinShowCard,
        onType: leave,
        onClose: leave,
        onScanned: (raw) => unawaited(controller.scanned(raw)),
      ),
    };
  }
}
