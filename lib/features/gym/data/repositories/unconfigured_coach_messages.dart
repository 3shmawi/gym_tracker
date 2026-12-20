import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/domain/repositories/coach_messages_repository.dart';

/// Used until `Dependencies.init` runs, in widget tests and when the env file
/// has no Supabase values: nothing can be sent, nothing crashes.
class UnconfiguredCoachMessagesRepository implements CoachMessagesRepository {
  const new();

  @override
  Future<Result<ThreadPage>> page(
    String membershipId, {
    MessageCursor? before,
  }) async => const Failed(NetworkFailure());

  @override
  Future<Result<MessageReceipt>> send(
    String membershipId,
    String clientId,
    String body,
  ) async => const Failed(NetworkFailure());

  @override
  Future<Result<void>> markRead(String membershipId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<void>> deleteMine(String messageId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<void>> report(
    String messageId,
    ReportReason reason,
    String? note,
  ) async => const Failed(NetworkFailure());

  @override
  Future<Result<int>> unread(String membershipId) async =>
      const Failed(NetworkFailure());
}
