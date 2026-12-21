import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/network/device_online.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/guide/presentation/guide_region.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

/// Whether the person allowed questions to go to the AI guide: `null` =
/// never asked. One value for the consent sheet and Settings.
final NotifierProvider<GuideConsent, bool?> guideConsentProvider =
    NotifierProvider<GuideConsent, bool?>(GuideConsent.new);

class GuideConsent extends Notifier<bool?> {
  @override
  bool? build() => Dependencies.guideConsentStore.read();

  Future<void> set({required bool allowed}) async {
    state = allowed;
    await Dependencies.guideConsentStore.write(allowed: allowed);
  }
}

/// Why the AI part of the sheet shows what it shows.
enum GuideAiStatus { hidden, signedOut, region, offline, declined, ready }

/// First match wins: flag off, region, signed out, offline, declined. A
/// person who was never asked is [GuideAiStatus.ready]: the consent sheet
/// comes with the first question.
final Provider<GuideAiStatus> guideAiStatusProvider = Provider.autoDispose((
  ref,
) {
  if (!ref.watch(inAppGuideAiEnabledProvider)) return GuideAiStatus.hidden;
  if (guideRegionBlocked(ref.watch(deviceCountryProvider))) {
    return GuideAiStatus.region;
  }
  if (!ref.watch(accountSessionProvider).isSignedIn) {
    return GuideAiStatus.signedOut;
  }
  if (!(ref.watch(deviceOnlineProvider).value ?? true)) {
    return GuideAiStatus.offline;
  }
  if (ref.watch(guideConsentProvider) == false) return GuideAiStatus.declined;
  return GuideAiStatus.ready;
});
