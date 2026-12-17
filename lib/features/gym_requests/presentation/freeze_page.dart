import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/gym_requests/presentation/freeze_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/freeze_view.dart';

/// "Ask to freeze", opened from the gym card. Not a route of its own.
class FreezePage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(freezeControllerProvider.notifier);
    return FreezeView(
      state: ref.watch(freezeControllerProvider),
      onSubmit: (reason) => unawaited(controller.submit(reason: reason)),
      onEdited: controller.clearFailure,
      onDone: () => Navigator.of(context).pop(),
      onSeeRequests: () {
        Navigator.of(context).pop();
        unawaited(context.push<void>(AppRoutes.gymCardRequests));
      },
    );
  }
}
