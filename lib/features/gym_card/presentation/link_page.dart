import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/link_code.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_scanner.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_card/presentation/link_controller.dart';
import 'package:gym_tracker/features/gym_card/presentation/link_view.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/profile/card/link`: type or scan the desk's code. A code is only sent
/// after the member's tap, or at once for a scanned QR (the person
/// deliberately scanned). Success opens the card.
class GymCardLinkPage extends ConsumerStatefulWidget {
  const new({super.key});

  /// The `extra` the card screen opens this page with, so a successful link
  /// goes back to it instead of opening a second card screen.
  static const fromCard = 'from_card';

  @override
  ConsumerState<GymCardLinkPage> createState() => _GymCardLinkPageState();
}

class _GymCardLinkPageState extends ConsumerState<GymCardLinkPage> {
  var _scanning = false;

  /// A scan that is not a code: shown like a wrong code, never sent.
  AppFailure? _scanFailure;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(linkControllerProvider);
    final session = ref.watch(accountSessionProvider);
    ref.listen(linkControllerProvider, (_, next) {
      switch (next) {
        case LinkDone():
          // Never replace the whole stack: the pages under this one keep
          // their back buttons. Opened from the card screen: back to it.
          // From the profile: the card takes this page's place.
          if (GoRouterState.of(context).extra == GymCardLinkPage.fromCard &&
              context.canPop()) {
            context.pop();
          } else if (context.canPop()) {
            context.pushReplacement(AppRoutes.gymCard);
          } else {
            context.go(AppRoutes.gymCard);
          }
        case LinkRefused():
          // A scan that was refused goes back to the boxes with the reason.
          if (_scanning) setState(() => _scanning = false);
        case LinkIdle() || LinkSending():
      }
    });
    final controller = ref.read(linkControllerProvider.notifier);
    if (_scanning) {
      return CardScanner(
        title: l10n.cardLinkScanTitle,
        hint: l10n.cardLinkScanHint,
        busyLabel: l10n.cardLinkScanning,
        busy: state is LinkSending,
        typeLabel: l10n.scanTypeInstead,
        onType: () => setState(() => _scanning = false),
        onClose: () => setState(() => _scanning = false),
        onScanned: (raw) {
          final code = LinkCode.fromScan(raw);
          if (code == null) {
            setState(() {
              _scanning = false;
              _scanFailure = const GymCardFailure(GymCardProblem.invalidCode);
            });
            return;
          }
          unawaited(controller.submit(code, via: LinkVia.scan));
        },
      );
    }
    return LinkView(
      gymName: ref.watch(cardGymProvider)?.name ?? '',
      needsEmail: session.isAnonymous,
      onOpenAccount: () => context.go(AppRoutes.profile),
      busy: state is LinkSending,
      failure: _scanFailure ?? (state is LinkRefused ? state.failure : null),
      onEdited: () {
        controller.reset();
        if (_scanFailure != null) setState(() => _scanFailure = null);
      },
      onScan: () => setState(() {
        _scanFailure = null;
        _scanning = true;
      }),
      onSubmit: (code) =>
          unawaited(controller.submit(code, via: LinkVia.typed)),
    );
  }
}
