import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/request_input.dart';
import 'package:gym_tracker/features/gym_requests/domain/repositories/gym_requests_repository.dart';

class LoadPayOptions {
  const new(this._repository);

  final GymRequestsRepository _repository;

  Future<Result<PayOptions>> call(String gymId) =>
      _repository.payOptions(gymId);
}

/// Sends a renewal. The typed values are checked again here, so nothing
/// that the server would refuse for its text leaves the phone; the failure
/// names the field (and never the value).
class CreateRenewRequest {
  const new(this._repository);

  final GymRequestsRepository _repository;

  Future<Result<String>> call(
    String gymId, {
    required PayPackage package,
    required PayMethod method,
    required String payer,
    required String reference,
  }) {
    if (RequestText.payer(payer).value == null) {
      return Future.value(
        const Failed(MemberRequestFailure(MemberRequestProblem.badPayer)),
      );
    }
    final input = RenewInput.tryBuild(
      packageId: package.id,
      method: method,
      payer: payer,
      reference: reference,
    );
    if (input == null) {
      return Future.value(
        const Failed(MemberRequestFailure(MemberRequestProblem.badReference)),
      );
    }
    return _repository.createRenew(gymId, input);
  }
}

class CreateFreezeRequest {
  const new(this._repository);

  final GymRequestsRepository _repository;

  Future<Result<String>> call(String gymId, {required String reason}) {
    final checked = RequestText.reason(reason);
    if (checked.value == null) {
      return Future.value(
        const Failed(MemberRequestFailure(MemberRequestProblem.badReason)),
      );
    }
    return _repository.createFreeze(gymId, reason: checked.value!);
  }
}

class CancelRequest {
  const new(this._repository);

  final GymRequestsRepository _repository;

  Future<Result<void>> call(String requestId) => _repository.cancel(requestId);
}

/// The last list per gym kept for this run of the app: shown when the server
/// can't be reached (nothing is written to disk: it holds a package name and
/// the gym's own notes).
typedef RequestsMemory = Map<String, List<MemberRequest>>;

/// Opens the list: asks the server, falls back to the list kept in memory
/// when it can't be reached.
class LoadMyRequests {
  const new(this._repository, this._memory);

  final GymRequestsRepository _repository;
  final RequestsMemory _memory;

  Future<Result<({List<MemberRequest> items, bool fromMemory})>> call(
    String gymId,
  ) async {
    final result = await _repository.list(gymId);
    switch (result) {
      case Success(:final value):
        _memory[gymId] = value;
        return Success((items: value, fromMemory: false));
      case Failed(:final failure):
        final kept = _memory[gymId];
        if (kept == null ||
            failure is! NetworkFailure &&
                failure is! TimeoutFailure &&
                failure is! ServerFailure) {
          return Failed(failure);
        }
        return Success((items: kept, fromMemory: true));
    }
  }
}
