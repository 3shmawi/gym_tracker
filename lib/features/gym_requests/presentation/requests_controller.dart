import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/domain/usecases/gym_requests_usecases.dart';
import 'package:gym_tracker/features/gym_requests/presentation/gym_requests_providers.dart';

/// What My requests shows: the list, whether it is the one kept in memory
/// because the server could not be reached, and the request being cancelled.
@immutable
class RequestsLoad {
  const new({required this.items, this.fromMemory = false, this.cancellingId});

  final List<MemberRequest> items;
  final bool fromMemory;
  final String? cancellingId;

  RequestsLoad copyWith({String? cancellingId, bool clearCancelling = false}) =>
      RequestsLoad(
        items: items,
        fromMemory: fromMemory,
        cancellingId: clearCancelling
            ? null
            : cancellingId ?? this.cancellingId,
      );
}

/// The member's requests at their gym. Not kept: opening the screen asks
/// again.
final AsyncNotifierProvider<MyRequestsController, RequestsLoad>
myRequestsControllerProvider =
    AsyncNotifierProvider.autoDispose<MyRequestsController, RequestsLoad>(
      MyRequestsController.new,
      retry: (_, _) => null,
    );

class MyRequestsController extends AsyncNotifier<RequestsLoad> {
  @override
  Future<RequestsLoad> build() async {
    final gym = ref.watch(cardGymProvider);
    if (gym == null) throw const NotFoundFailure();
    final result = await LoadMyRequests(
      ref.read(gymRequestsRepositoryProvider),
      ref.read(gymRequestsMemoryProvider),
    )(gym.id);
    switch (result) {
      case Success(:final value):
        unawaited(Analytics.capture('member_requests_viewed'));
        return RequestsLoad(items: value.items, fromMemory: value.fromMemory);
      case Failed(:final failure):
        throw failure;
    }
  }

  Future<void>? _reloading;

  /// Asks again. With a list on screen it stays and swaps when the answer
  /// arrives (no spinner; the copy kept in memory or a failure keeps what is
  /// shown); without one (first load, an error) it loads like opening the
  /// screen. A call while one runs gets that one.
  Future<void> refresh() {
    if (!state.hasValue) {
      ref.invalidateSelf();
      return future.then<void>((_) {}, onError: (_) {});
    }
    return _reloading ??= _reload().whenComplete(() => _reloading = null);
  }

  Future<void> _reload() async {
    final gym = ref.read(cardGymProvider);
    if (gym == null) return;
    final result = await LoadMyRequests(
      ref.read(gymRequestsRepositoryProvider),
      ref.read(gymRequestsMemoryProvider),
    )(gym.id);
    if (!ref.mounted || ref.read(cardGymProvider)?.id != gym.id) return;
    if (result case Success(:final value) when !value.fromMemory) {
      // A cancel in progress stays marked.
      state = AsyncData(
        RequestsLoad(
          items: value.items,
          cancellingId: state.value?.cancellingId,
        ),
      );
    }
  }

  /// Withdraws [request]. The failure when it could not be (the list is
  /// reloaded either way: the gym may have answered in the meantime).
  Future<Result<void>> cancel(MemberRequest request) async {
    final current = state.value;
    if (current == null || current.cancellingId != null) {
      return const Failed(UnknownFailure());
    }
    state = AsyncData(current.copyWith(cancellingId: request.id));
    final result = await CancelRequest(ref.read(gymRequestsRepositoryProvider))(
      request.id,
    );
    if (!ref.mounted) return result;
    if (result is Success<void>) {
      unawaited(
        Analytics.capture('member_request_cancelled', {
          'kind': request.kind.name,
        }),
      );
    }
    final failure = result is Failed<void> ? result.failure : null;
    // A request the gym already answered: show the new state.
    final stale =
        failure is MemberRequestFailure &&
        (failure.problem == MemberRequestProblem.notOpen ||
            failure.problem == MemberRequestProblem.notFound);
    if (result is Success<void> || stale) {
      state = AsyncData(current.copyWith(clearCancelling: true));
      await refresh();
    } else {
      state = AsyncData(current.copyWith(clearCancelling: true));
    }
    return result;
  }
}
