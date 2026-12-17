import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/presentation/gym_requests_providers.dart';
import 'package:gym_tracker/features/gym_requests/presentation/renew_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/renew_view.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "Renew by transfer", opened from the gym card. Not a route of its own:
/// the card pushes it, so no link can open it.
class RenewPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = ref.watch(payOptionsProvider);
    final value = options.value;
    if (value == null || !value.canRenew) {
      return AppScaffold(
        title: context.l10n.reqRenewButton,
        body: options.isLoading
            ? const LoadingView()
            : EmptyView(message: context.l10n.reqErrNotEnabled),
      );
    }
    final controller = ref.read(renewControllerProvider.notifier);
    return RenewView(
      options: value,
      state: ref.watch(renewControllerProvider),
      onPick: controller.pick,
      onContinue: controller.next,
      onMethod: controller.chooseMethod,
      onPaid: (paid) => controller.setPaid(paid: paid),
      onCopy: (text) {
        unawaited(Clipboard.setData(ClipboardData(text: text)));
        AppToast.show(
          context.l10n.reqCopied,
          direction: Directionality.of(context),
        );
      },
      onOpenLink: (uri) {
        // Only a link that passed `ipnLink` gets here; checked again so no
        // other caller can open anything else.
        if (ipnLink(uri.toString()) == null) return;
        unawaited(ref.read(urlOpenerProvider)(uri));
      },
      onSubmit: (payer, reference) =>
          unawaited(controller.submit(payer: payer, reference: reference)),
      onDone: () => Navigator.of(context).pop(),
      onSeeRequests: () {
        Navigator.of(context).pop();
        unawaited(context.push<void>(AppRoutes.gymCardRequests));
      },
    );
  }
}
