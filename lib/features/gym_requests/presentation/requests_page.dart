import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/profile/card/requests`: the member's requests to their gym.
class RequestsPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RequestsView(
      state: ref.watch(myRequestsControllerProvider),
      now: ref.read(clockProvider)(),
      onRetry: () =>
          unawaited(ref.read(myRequestsControllerProvider.notifier).refresh()),
      onRefresh: ref.read(myRequestsControllerProvider.notifier).refresh,
      onCancel: (request) => unawaited(_cancel(context, ref, request)),
    );
  }

  Future<void> _cancel(
    BuildContext context,
    WidgetRef ref,
    MemberRequest request,
  ) async {
    final confirmed = await showCancelRequestSheet(context);
    if (!confirmed || !context.mounted) return;
    final result = await ref
        .read(myRequestsControllerProvider.notifier)
        .cancel(request);
    if (!context.mounted) return;
    if (result case Failed(:final failure)) {
      AppToast.show(
        failure.message(context.l10n),
        direction: Directionality.of(context),
      );
    }
  }
}

/// "Cancel this request?" Returns true to cancel. The safe answer (keep it)
/// is the first button.
Future<bool> showCancelRequestSheet(BuildContext context) async {
  final answer = await showAppSheet<bool>(
    context: context,
    builder: (sheet) {
      final l10n = sheet.l10n;
      final palette = sheet.palette;
      return Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppDimens.md,
          0,
          AppDimens.md,
          AppDimens.md,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppDimens.sm2,
            children: [
              Semantics(
                header: true,
                child: Text(
                  l10n.reqCancelTitle,
                  style: AppTextStyles.title.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                l10n.reqCancelBody,
                style: AppTextStyles.body.copyWith(
                  color: palette.textSecondary,
                  height: 1.6,
                ),
              ),
              AppPrimaryButton(
                key: const Key('request_cancel_keep'),
                label: l10n.reqCancelKeep,
                onPressed: () => Navigator.of(sheet).pop(false),
              ),
              AppDangerButton(
                key: const Key('request_cancel_confirm'),
                label: l10n.reqCancelConfirm,
                onPressed: () => Navigator.of(sheet).pop(true),
              ),
            ],
          ),
        ),
      );
    },
  );
  return answer ?? false;
}
