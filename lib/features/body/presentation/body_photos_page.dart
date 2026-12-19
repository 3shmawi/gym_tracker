import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/presentation/body_photos_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_photos_view.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/body/photos` (behind the `body_progress` flag): the progress photos.
class BodyPhotosPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(bodyPhotosControllerProvider.notifier);
    final state = ref.watch(bodyPhotosControllerProvider);
    return BodyPhotosView(
      state: state,
      onRetry: () => unawaited(controller.retry()),
      loadBytes: controller.bytes,
      onDownload: (id) async {
        final result = await controller.download(id);
        if (result case Failed(:final failure)) {
          if (context.mounted) _say(context, failure);
          return false;
        }
        return true;
      },
      onDelete: (id) async {
        final result = await controller.delete(id);
        if (result case Failed(:final failure)) {
          if (context.mounted) _say(context, failure);
          return false;
        }
        return true;
      },
      onCompared: controller.compared,
    );
  }

  static void _say(BuildContext context, AppFailure failure) {
    final l10n = context.l10n;
    AppToast.show(switch (failure) {
      NotFoundFailure() => l10n.bodyPhotoNotOnBackup,
      NetworkFailure() || TimeoutFailure() => l10n.bodyPhotoLoadFailed,
      _ => failure.message(l10n),
    }, direction: Directionality.of(context));
  }
}
