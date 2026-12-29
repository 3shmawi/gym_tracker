import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

/// What the account says about consent; null while signed out (nothing
/// uploads, nothing is asked). Errors carry an `AppFailure` for `ErrorView`.
final AsyncNotifierProvider<BodyConsentController, BodyConsent?>
bodyConsentProvider =
    AsyncNotifierProvider.autoDispose<BodyConsentController, BodyConsent?>(
      BodyConsentController.new,
      retry: (_, _) => null,
    );

class BodyConsentController extends AsyncNotifier<BodyConsent?> {
  @override
  Future<BodyConsent?> build() async {
    if (!ref.watch(accountSessionProvider).isSignedIn) return null;
    return switch (await ref.watch(bodyConsentRemoteProvider).load()) {
      Success(:final value) => value,
      Failed(:final failure) => throw failure,
    };
  }
}
