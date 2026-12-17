import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/request_input.dart';

/// The member's requests to their gym: renew by transfer, freeze, and the
/// list of what they asked (docs/designs/member_requests.md).
abstract interface class GymRequestsRepository {
  /// What the gym allows and how to pay it.
  Future<Result<PayOptions>> payOptions(String gymId);

  /// Sends a renewal; the id of the new request.
  Future<Result<String>> createRenew(String gymId, RenewInput input);

  /// Sends a freeze request; [reason] is already cleaned (empty: none).
  Future<Result<String>> createFreeze(String gymId, {required String reason});

  /// Withdraws a request that is still pending or being checked.
  Future<Result<void>> cancel(String requestId);

  /// The member's last 20 requests at the gym, newest first.
  Future<Result<List<MemberRequest>>> list(String gymId);
}
