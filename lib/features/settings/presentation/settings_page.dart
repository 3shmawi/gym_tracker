import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/legal/consent_gate.dart';
import 'package:gym_tracker/core/legal/legal.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/backup/presentation/backup_card.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/guide/presentation/guide_consent.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/guide/presentation/guide_sheet.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/move/presentation/move_check_controller.dart';
import 'package:gym_tracker/features/settings/presentation/settings_controller.dart';
import 'package:gym_tracker/features/settings/presentation/settings_view.dart';
import 'package:gym_tracker/features/workout/presentation/set_effort_flag.dart';

/// Whether gym accounts are on (the `gym_join` flag). Override in tests.
final gymJoinEnabledProvider = FutureProvider<bool>(
  (ref) => FeatureFlags.isEnabled(Flags.gymJoin),
);

class SettingsPage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(settingsControllerProvider.notifier);
    final gymsOn = ref.watch(gymJoinEnabledProvider).value ?? false;
    final signedIn = ref.watch(accountSessionProvider).isSignedIn;
    final moveCheck = ref.watch(moveCheckAllowedProvider).value ?? false;
    final bodyOn = ref.watch(bodyEnabledProvider);
    final effortOn = ref.watch(setEffortEnabledProvider);
    return GuideSpotlightScope(
      extra: guideExtraOf(context),
      child: SettingsView(
        onOpenHelp: ref.watch(inAppGuideEnabledProvider)
            ? () => unawaited(showGuideSheet(context, source: 'settings'))
            : null,
        guideAi:
            ref.watch(inAppGuideEnabledProvider) &&
                ref.watch(inAppGuideAiEnabledProvider)
            ? ref.watch(guideConsentProvider) ?? false
            : null,
        onGuideAiChanged: (allowed) {
          unawaited(
            ref.read(guideConsentProvider.notifier).set(allowed: allowed),
          );
          unawaited(
            Analytics.capture('guide_consent', {
              'value': allowed ? 'allow' : 'off',
            }),
          );
        },
        askEffort: effortOn ? ref.watch(askEffortProvider) : null,
        onAskEffortChanged: (on) =>
            unawaited(ref.read(askEffortProvider.notifier).set(on: on)),
        bodyUnits: bodyOn ? ref.watch(bodyUnitsProvider) : null,
        onBodyUnitsChanged: (system) =>
            unawaited(ref.read(bodyUnitsProvider.notifier).set(system)),
        onOpenBodyPrivacy: bodyOn && signedIn
            ? () => unawaited(context.push<void>(AppRoutes.settingsPrivacy))
            : null,
        onOpenLicenses: () => showLicensePage(context: context),
        onOpenPrivacy: () => unawaited(openLegalPage(LegalLinks.privacy)),
        onOpenTerms: () => unawaited(openLegalPage(LegalLinks.terms)),
        settings: ref.watch(settingsControllerProvider),
        onLocaleChanged: controller.setLocale,
        onThemeModeChanged: controller.setThemeMode,
        onOpenPlan: () => unawaited(context.push<void>(AppRoutes.plan)),
        backup: BackupCard(
          onOpen: () => unawaited(context.push<void>(AppRoutes.backup)),
        ),
        onOpenAccount: gymsOn && signedIn
            ? () => unawaited(context.push<void>(AppRoutes.profile))
            : null,
        onJoinGym: gymsOn && !signedIn
            ? () => unawaited(context.push<void>(AppRoutes.joinScan))
            : null,
        onOpenMoveCheck: moveCheck
            ? () => unawaited(context.push<void>(AppRoutes.moveCheck))
            : null,
      ),
    );
  }
}
