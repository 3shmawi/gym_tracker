import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';

/// The account's record of the member's answers (migration 0080).
abstract interface class BodyConsentRemote {
  Future<Result<BodyConsent>> load();

  /// A yes to the text [version] shown in [locale]. The server looks up the
  /// fingerprint itself.
  Future<Result<BodyConsent>> give(
    Set<BodyConsentKind> kinds, {
    required String version,
    required String locale,
    required bool adultOrGuardian,
  });

  /// A no: the server deletes the data in the same step.
  Future<Result<BodyConsent>> withdraw(Set<BodyConsentKind> kinds);
}

/// What this phone remembers about consent (preferences). Nothing here is
/// the answer itself: only the server's is used to send anything.
abstract interface class BodyConsentStore {
  /// The withdrawals (by their time) already taken care of on this phone.
  DateTime? get handledBodyWithdrawal;
  DateTime? get handledPhotosWithdrawal;
  Future<void> setHandledWithdrawals({DateTime? body, DateTime? photos});

  /// The photo files are still to be removed from the account.
  bool get filesToRemove;
  Future<void> setFilesToRemove({required bool value});

  /// Asked once after saving a measurement with backup on.
  bool get askedAfterSave;
  Future<void> setAskedAfterSave();

  /// When a member whose data is already on the account was last asked.
  DateTime? get askedExistingAt;
  Future<void> setAskedExistingAt(DateTime at);

  /// Sign-out and account delete.
  Future<void> clear();
}
