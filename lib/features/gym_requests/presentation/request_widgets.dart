import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show Bidi;

/// The result of a sent request: what happens next, "My requests" and Done.
class RequestDone extends StatelessWidget {
  const new({
    required this.body,
    required this.onDone,
    required this.onSeeRequests,
    super.key,
  });

  final String body;
  final VoidCallback onDone;
  final VoidCallback onSeeRequests;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: EmptyView(
            key: const Key('request_done'),
            icon: AdaptiveIcons.sent(context),
            message: l10n.reqDoneTitle,
            detail: body,
          ),
        ),
        RequestDock(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppDimens.sm,
            children: [
              AppPrimaryButton(
                key: const Key('request_see'),
                label: l10n.reqMyRequests,
                onPressed: onSeeRequests,
              ),
              AppSecondaryButton(
                key: const Key('request_done_button'),
                label: l10n.reqDone,
                onPressed: onDone,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A refusal in words, above the button.
class RequestFailureBanner extends StatelessWidget {
  const new({required this.failure, super.key});

  final AppFailure failure;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: AppBanner(
      key: const Key('request_failure'),
      icon: AdaptiveIcons.needsDesk(context),
      tone: AppBannerTone.error,
      text: failure.message(context.l10n),
    ),
  );
}

/// The bottom bar of a step: the buttons, above the home indicator.
class RequestDock extends StatelessWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        AppDimens.sm,
        AppDimens.md,
        AppDimens.md,
      ),
      child: child,
    ),
  );
}

/// The direction of [text]'s own letters, not the app's.
TextDirection ownDirection(String text) =>
    Bidi.detectRtlDirectionality(text) ? TextDirection.rtl : TextDirection.ltr;
