import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_code.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_result.dart';
import 'package:gym_tracker/features/gym_card/domain/usecases/gym_card_usecases.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';

/// What the member is told after scanning (or failing to scan) the gym's QR.
enum CheckinOutcome {
  /// Sent, and the subscription looks valid.
  inside,

  /// Sent, but the desk's last word says the subscription is not running.
  ended,

  /// Already requested or recorded today.
  alreadyIn,

  /// The scan is not the gym's check-in code (never sent), or the server
  /// does not know it (a rotated QR).
  wrongCode,
  notMember,
  notLinked,
  tooMany,
  offline,
  error;

  static CheckinOutcome ofResult(CheckinResult result) {
    if (result.alreadyIn) return CheckinOutcome.alreadyIn;
    return result.hint == CheckinHint.active
        ? CheckinOutcome.inside
        : CheckinOutcome.ended;
  }

  static CheckinOutcome ofFailure(AppFailure failure) => switch (failure) {
    GymCardFailure(:final problem) => switch (problem) {
      GymCardProblem.notMember => CheckinOutcome.notMember,
      GymCardProblem.notLinked => CheckinOutcome.notLinked,
      GymCardProblem.tooManyAttempts => CheckinOutcome.tooMany,
      GymCardProblem.invalidCode ||
      GymCardProblem.expired ||
      GymCardProblem.used ||
      GymCardProblem.alreadyLinked => CheckinOutcome.wrongCode,
      GymCardProblem.cardTaken => CheckinOutcome.wrongCode,
    },
    NetworkFailure() || TimeoutFailure() => CheckinOutcome.offline,
    _ => CheckinOutcome.error,
  };

  /// A fixed word for analytics (`result`): never the failure's text.
  String get analyticsWord => switch (this) {
    CheckinOutcome.inside || CheckinOutcome.ended => 'pending',
    CheckinOutcome.alreadyIn => 'already_in',
    CheckinOutcome.wrongCode => 'invalid_code',
    CheckinOutcome.notMember => 'not_member',
    CheckinOutcome.notLinked => 'not_linked',
    CheckinOutcome.tooMany => 'too_many_attempts',
    CheckinOutcome.offline => 'offline',
    CheckinOutcome.error => 'error',
  };
}

sealed class CheckinState {
  const new();
}

final class CheckinScanning extends CheckinState {
  const new();
}

final class CheckinSending extends CheckinState {
  const new();
}

final class CheckinFinished extends CheckinState {
  const new(this.outcome);

  final CheckinOutcome outcome;
}

final NotifierProvider<CheckinController, CheckinState>
checkinControllerProvider =
    NotifierProvider.autoDispose<CheckinController, CheckinState>(
      CheckinController.new,
    );

/// Sends a check-in request for a scanned QR. The scanned text is parsed
/// first: anything that is not `azm-checkin:<code>` is never sent.
class CheckinController extends Notifier<CheckinState> {
  @override
  CheckinState build() => const CheckinScanning();

  Future<void> scanned(String? raw) async {
    if (state is! CheckinScanning) return;
    final code = CheckinCode.fromScan(raw);
    if (code == null) {
      state = const CheckinFinished(CheckinOutcome.wrongCode);
      return;
    }
    state = const CheckinSending();
    final result = await RequestCheckin(ref.read(gymCardRepositoryProvider))(
      code,
    );
    if (!ref.mounted) return;
    final outcome = switch (result) {
      Success(:final value) => CheckinOutcome.ofResult(value),
      Failed(:final failure) => CheckinOutcome.ofFailure(failure),
    };
    unawaited(
      Analytics.capture('gym_checkin_requested', {
        'result': outcome.analyticsWord,
      }),
    );
    state = CheckinFinished(outcome);
  }

  /// "Scan again".
  void again() {
    if (state is! CheckinSending) state = const CheckinScanning();
  }
}
