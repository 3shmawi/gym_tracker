import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/domain/usecases/gym_requests_usecases.dart';
import 'package:gym_tracker/features/gym_requests/presentation/gym_requests_providers.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_controller.dart';

enum RenewStep { package, pay, done }

/// Where the renewal flow is. Holds ids and choices only: the payer and the
/// reference are typed in the view and go straight to [RenewController.submit].
@immutable
class RenewState {
  const new({
    this.step = RenewStep.package,
    this.package,
    this.method,
    this.paid = false,
    this.busy = false,
    this.failure,
  });

  final RenewStep step;
  final PayPackage? package;
  final PayMethod? method;

  /// "I paid" is ticked.
  final bool paid;
  final bool busy;

  /// Why the last send was refused, shown above the button.
  final AppFailure? failure;

  RenewState copyWith({
    RenewStep? step,
    PayPackage? package,
    PayMethod? method,
    bool? paid,
    bool? busy,
    AppFailure? failure,
    bool clearFailure = false,
  }) => RenewState(
    step: step ?? this.step,
    package: package ?? this.package,
    method: method ?? this.method,
    paid: paid ?? this.paid,
    busy: busy ?? this.busy,
    failure: clearFailure ? null : failure ?? this.failure,
  );
}

final NotifierProvider<RenewController, RenewState> renewControllerProvider =
    NotifierProvider.autoDispose<RenewController, RenewState>(
      RenewController.new,
    );

/// The renewal by transfer: pick a package, see how to pay, tick "I paid",
/// send. One send at a time.
class RenewController extends Notifier<RenewState> {
  @override
  RenewState build() {
    final options = ref.read(payOptionsProvider).value;
    // One way to pay: nothing to choose.
    final only = options != null && options.methods.length == 1
        ? options.methods.first
        : null;
    return RenewState(method: only);
  }

  void pick(PayPackage package) {
    if (state.busy) return;
    state = state.copyWith(package: package, clearFailure: true);
  }

  void next() {
    if (state.step != RenewStep.package || state.package == null) return;
    state = state.copyWith(step: RenewStep.pay, clearFailure: true);
  }

  /// Back to the packages (from the pay step); false when already there.
  bool back() {
    if (state.busy || state.step != RenewStep.pay) return false;
    state = state.copyWith(
      step: RenewStep.package,
      paid: false,
      clearFailure: true,
    );
    return true;
  }

  void chooseMethod(PayMethod method) {
    if (state.busy) return;
    state = state.copyWith(method: method, clearFailure: true);
  }

  void setPaid({required bool paid}) {
    if (state.busy) return;
    state = state.copyWith(paid: paid, clearFailure: true);
  }

  /// Sends the request. [payer] and [reference] are what the member typed;
  /// they are checked again, sent, and never kept, logged or counted.
  Future<void> submit({
    required String payer,
    required String reference,
  }) async {
    final package = state.package;
    final method = state.method;
    final gym = ref.read(cardGymProvider);
    if (state.busy ||
        !state.paid ||
        package == null ||
        method == null ||
        gym == null) {
      return;
    }
    state = state.copyWith(busy: true, clearFailure: true);
    final result =
        await CreateRenewRequest(ref.read(gymRequestsRepositoryProvider))(
          gym.id,
          package: package,
          method: method,
          payer: payer,
          reference: reference,
        );
    if (!ref.mounted) return;
    switch (result) {
      case Success():
        unawaited(
          Analytics.capture('member_request_created', {'kind': 'renew'}),
        );
        ref.invalidate(myRequestsControllerProvider);
        state = state.copyWith(step: RenewStep.done, busy: false);
      case Failed(:final failure):
        state = state.copyWith(busy: false, failure: failure);
    }
  }
}
