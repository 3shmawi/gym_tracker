import 'dart:async';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/request_input.dart';
import 'package:gym_tracker/features/gym_requests/domain/repositories/gym_requests_repository.dart';

/// The "now" of the screenshots.
final DateTime sampleNow = DateTime(2026, 12, 14, 18);

const PayPackage monthly = PayPackage(
  id: 'p-month',
  name: '1 month',
  priceEgp: 350,
  days: 30,
);
const PayPackage quarter = PayPackage(
  id: 'p-quarter',
  name: '3 months',
  priceEgp: 900.5,
  days: 90,
  sessions: 36,
);
const PayPackage arabicPackage = PayPackage(
  id: 'p-ar',
  name: 'اشتراك سنوي',
  priceEgp: 2800,
  days: 365,
);

/// A gym that takes both requests and both ways of paying.
PayOptions sampleOptions({
  bool renew = true,
  bool freeze = true,
  String? instapay = 'iron.house@instapay',
  String? wallet = '01012345678',
  String? note = 'Write your name in the transfer note.',
  List<PayPackage> packages = const [monthly, quarter, arabicPackage],
}) => PayOptions(
  renewEnabled: renew,
  freezeEnabled: freeze,
  instapay: instapay,
  wallet: wallet,
  note: note,
  packages: packages,
);

MemberRequest sampleRequest(
  String id, {
  RequestKind kind = RequestKind.renew,
  RequestStatus status = RequestStatus.pending,
  String? packageName = '3 months',
  String? declineReason,
  String? checkingNote,
  RequestFail? fail,
  DateTime? at,
}) => MemberRequest(
  id: id,
  kind: kind,
  status: status,
  createdAt: at ?? DateTime.utc(2026, 12, 14, 9),
  packageName: kind == RequestKind.renew ? packageName : null,
  declineReason: declineReason,
  checkingNote: checkingNote,
  fail: fail,
);

/// A server that answers from a script and remembers what it was asked. The
/// payer and the reference are kept so tests can check what was sent.
class FakeGymRequestsRepository implements GymRequestsRepository {
  new({
    Result<PayOptions>? options,
    this.createResult = const Success('r-new'),
    this.cancelResult = const Success(null),
    this.listResult = const Success(<MemberRequest>[]),
  }) : optionsResult = options ?? Success(sampleOptions());

  Result<PayOptions> optionsResult;
  Result<String> createResult;
  Result<void> cancelResult;
  Result<List<MemberRequest>> listResult;

  final List<String> optionsAsked = [];
  final List<({String gymId, RenewInput input})> renewals = [];
  final List<({String gymId, String reason})> freezes = [];
  final List<String> cancelled = [];
  final List<String> listed = [];
  Completer<void>? hold;

  @override
  Future<Result<PayOptions>> payOptions(String gymId) async {
    optionsAsked.add(gymId);
    return optionsResult;
  }

  @override
  Future<Result<String>> createRenew(String gymId, RenewInput input) async {
    renewals.add((gymId: gymId, input: input));
    await hold?.future;
    return createResult;
  }

  @override
  Future<Result<String>> createFreeze(
    String gymId, {
    required String reason,
  }) async {
    freezes.add((gymId: gymId, reason: reason));
    await hold?.future;
    return createResult;
  }

  @override
  Future<Result<void>> cancel(String requestId) async {
    cancelled.add(requestId);
    await hold?.future;
    return cancelResult;
  }

  @override
  Future<Result<List<MemberRequest>>> list(String gymId) async {
    listed.add(gymId);
    await hold?.future;
    return listResult;
  }
}

const requestsOffline = Failed<List<MemberRequest>>(NetworkFailure());

Failed<T> refused<T>(MemberRequestProblem problem) =>
    Failed<T>(MemberRequestFailure(problem));
