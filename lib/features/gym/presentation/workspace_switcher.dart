import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_logo_repository.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';
import 'package:gym_tracker/features/gym/presentation/gym_brand.dart';
import 'package:gym_tracker/features/gym/presentation/gym_logos.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/workspace_sheet.dart';

/// Opens "Where are you training?" over the current screen and applies the
/// choice. From the home bar and from the profile.
Future<void> openWorkspaceSwitcher(BuildContext context, WidgetRef ref) async {
  final controller = ref.read(gymControllerProvider.notifier);
  // The phone's copy: quick, and works offline.
  final snapshot = await ref
      .read(gymControllerProvider.future)
      .catchError((Object _) => const GymSnapshot());
  // The logos on the phone too. After a cold start nothing has read them
  // yet, and the sheet only takes what is there when it opens: without this
  // wait it showed letters until a screen that watches them (Profile) had
  // been opened. A local read; a failure just leaves the letters.
  await ref
      .read(storedGymLogosProvider.future)
      .catchError((Object _) => const <String, StoredGymLogo>{});
  if (!context.mounted) return;
  await showWorkspaceSheet(
    context,
    snapshot: snapshot,
    logos: ref.read(gymLogoImagesProvider),
    colors: ref.read(gymTileColorsProvider),
    onPick: (workspace) => unawaited(controller.switchTo(workspace)),
    onJoinAnother: () => unawaited(context.push<void>(AppRoutes.joinScan)),
  );
}
