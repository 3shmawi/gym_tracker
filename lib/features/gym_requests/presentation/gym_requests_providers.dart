import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/domain/repositories/gym_requests_repository.dart';
import 'package:gym_tracker/features/gym_requests/domain/usecases/gym_requests_usecases.dart';
import 'package:url_launcher/url_launcher.dart';

/// Override in tests: `gymRequestsRepositoryProvider.overrideWithValue(fake)`.
final gymRequestsRepositoryProvider = Provider<GymRequestsRepository>(
  (ref) => Dependencies.gymRequestsRepository,
);

/// The last list per gym, for this run of the app (shown when offline).
final gymRequestsMemoryProvider = Provider<RequestsMemory>(
  (ref) => <String, List<MemberRequest>>{},
);

/// Opens a link in the phone's browser, outside the app. Only ever called
/// with a link that passed `ipnLink`. Override in tests.
typedef UrlOpener = Future<bool> Function(Uri uri);

final urlOpenerProvider = Provider<UrlOpener>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// Whether the gym card offers the two requests (`Flags.gymRequests`).
/// Starts from the answer kept on the phone (no flicker), then asks PostHog
/// once and remembers what it said. Off when the flag service has no value.
final gymRequestsEnabledProvider = NotifierProvider<GymRequestsFlag, bool>(
  GymRequestsFlag.new,
);

class GymRequestsFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.gymRequests) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.gymRequests);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(Flags.gymRequests, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}

/// What the member's gym allows and how to pay it. Null while the flag is
/// off, without a card gym, or when the server can't say (the buttons then
/// stay away: nothing to explain on the card).
final FutureProvider<PayOptions?> payOptionsProvider =
    FutureProvider.autoDispose<PayOptions?>((ref) async {
      if (!ref.watch(gymRequestsEnabledProvider)) return null;
      final gym = ref.watch(cardGymProvider);
      if (gym == null) return null;
      final result = await LoadPayOptions(
        ref.read(gymRequestsRepositoryProvider),
      )(gym.id);
      return switch (result) {
        Success(:final value) => value,
        Failed() => null,
      };
    });
