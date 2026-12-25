import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:meta/meta.dart';

/// A coach's plan as the account holds it. [body] is kept as received, with
/// keys this app doesn't know.
@immutable
class RemoteCoachPlan {
  const new({
    required this.membershipId,
    required this.version,
    required this.body,
  });

  final String membershipId;
  final int version;
  final Map<String, Object?> body;

  @override
  String toString() => 'RemoteCoachPlan(version: $version)';
}

/// A day of the account with its `server_seq`.
@immutable
class RemoteNutritionDay {
  const new({required this.day, required this.seq});

  final NutritionDay day;
  final int seq;
}

/// A page of the account's days after a cursor. [received] counts every row
/// (also those the app could not read); [lastSeq] is the position after it.
@immutable
class NutritionDayPage {
  const new({
    required this.rows,
    required this.lastSeq,
    required this.received,
  });

  final List<RemoteNutritionDay> rows;
  final int lastSeq;
  final int received;
}

/// What the account did with one day.
enum NutritionDayResult { stored, newer, refused }

/// One answer of `save_nutrition_days`, in the order the days were sent.
/// [result] is null for an answer this app doesn't know.
@immutable
class NutritionDaySaved {
  const new(this.result, {this.reason});

  final NutritionDayResult? result;

  /// Why it was refused (`invalid_day`, `day_out_of_range`,
  /// `not_your_coach`).
  final String? reason;
}

/// The account's own targets.
@immutable
class RemoteOwnTargets {
  const new({
    required this.targets,
    required this.version,
    required this.updatedAt,
  });

  final NutritionTargets targets;
  final int version;
  final DateTime updatedAt;
}

/// The answer to saving own targets.
@immutable
sealed class OwnTargetsSaved {
  const new();
}

final class OwnTargetsStored extends OwnTargetsSaved {
  const new(this.version);

  final int version;
}

/// `plan_changed`: the account's version is not the one the save was based on.
final class OwnTargetsChanged extends OwnTargetsSaved {
  const new();
}

/// The own targets on this phone and whether they wait to be sent.
@immutable
class LocalOwnTargets {
  const new({
    required this.targets,
    required this.version,
    required this.editedAt,
    required this.pending,
  });

  final NutritionTargets targets;
  final int version;
  final DateTime editedAt;
  final bool pending;
}

/// Nutrition on this phone. Never waits for the network. Errors never carry a
/// value.
abstract interface class NutritionRepository {
  /// Fires after every write, the sync's included (screens read again).
  Stream<void> get changes;

  /// Fires after the person saves a day or own targets (the sync sends it).
  Stream<void> get saves;

  /// Own targets ([membershipId] null) or the coach's plan; null when none.
  Future<Result<NutritionPlan?>> plan(String? membershipId);

  /// `ValidationFailure` when the targets have a problem.
  Future<Result<void>> saveOwnTargets(NutritionTargets targets);

  Future<Result<NutritionDay?>> day(String? membershipId, String day);

  /// The stored days from [fromDay] to [toDay] (both included), oldest first.
  Future<Result<List<NutritionDay>>> days(
    String? membershipId,
    String fromDay,
    String toDay,
  );

  /// Stores a day; it waits to be sent. `ValidationFailure` for a bad date,
  /// water or plan version.
  Future<Result<void>> saveDay(NutritionDay day);

  Future<Result<NutritionShare?>> share(String membershipId);

  /// The coach's plan as it is now counts as seen.
  Future<Result<void>> markPlanSeen(String membershipId);

  /// "Hide calories" (this phone only, off at first).
  Future<Result<bool>> hideCalories();
  Future<Result<void>> setHideCalories({required bool value});

  /// Whether the person was asked about sharing with this coach.
  Future<Result<bool>> shareAsked(String membershipId);
  Future<Result<void>> setShareAsked(String membershipId);

  /// "I'm 18 or older" (asked before own targets).
  Future<Result<bool>> adultConfirmed();
  Future<Result<void>> setAdultConfirmed();

  /// Erases everything about nutrition from the phone, settings included.
  Future<Result<void>> clear();

  /// Erases what belongs to the account that left: coach plans, shares, the
  /// pull cursor and the asked marks. Days and own targets stay.
  Future<Result<void>> clearAccountData();
}

/// What waits to be sent, where the pull stopped, and what the account says.
abstract interface class NutritionQueue {
  /// Days not on the account yet and not refused, oldest change first.
  Future<List<NutritionDay>> pending();

  /// The sync runs for [person] now. When another one's data is stored, what
  /// belongs to that account leaves the phone (as `clearAccountData`).
  Future<void> startFor(String person);

  /// Days or own targets that are not on the account (refused days too).
  Future<bool> hasUnsent();

  /// The cached shares.
  Future<List<NutritionShare>> shares();

  /// Counts the share changes made here ([putShare], [removeShare]).
  int get shareRevision;

  /// The account has the day as it was at [updatedAt]. A newer edit since
  /// then stays queued.
  Future<void> markSynced(String? membershipId, String day, DateTime updatedAt);

  /// The account refused it: kept on the phone, not sent again until edited.
  Future<void> markProblem(
    String? membershipId,
    String day,
    DateTime updatedAt,
    String reason,
  );

  /// Takes days from the account: an unsent local edit wins, otherwise the
  /// newest `updated_at`.
  Future<void> applyRemote(List<RemoteNutritionDay> rows);

  /// The last `server_seq` taken (0 = from the start).
  Future<int> pullCursor();
  Future<void> setPullCursor(int? value);

  /// The account's data was erased: every day waits again, shares go, own
  /// targets wait as a new save and the pull starts from 0.
  Future<void> resetAll();

  /// The coach plans are exactly [plans] now.
  Future<void> replaceCoachPlans(List<RemoteCoachPlan> plans);

  /// The shares are exactly [shares] now. With [revision], only when
  /// [shareRevision] is still that: a share changed here after the account
  /// was read is not undone.
  Future<void> replaceShares(List<NutritionShare> shares, {int? revision});
  Future<void> putShare(NutritionShare share);
  Future<void> removeShare(String membershipId);

  Future<LocalOwnTargets?> ownTargets();

  /// The account stored the edit of [editedAt] as [version]; a newer edit
  /// stays queued on top of that version.
  Future<void> markOwnSynced(DateTime editedAt, int version);

  /// The account's targets replace the phone's, unless there is an unsent
  /// edit other than [replacing].
  Future<void> takeOwnTargets(RemoteOwnTargets targets, {DateTime? replacing});

  /// The account has no own targets any more: keep the numbers, send them as
  /// new.
  Future<void> requeueOwnTargets();
}

/// The account's side (migration 0068).
abstract interface class NutritionRemote {
  /// The caller's own person id.
  Future<Result<String>> personId();

  /// The plans of the person's own active coaching memberships.
  Future<Result<List<RemoteCoachPlan>>> coachPlans();

  /// The person's own shares.
  Future<Result<List<NutritionShare>>> myShares();

  /// Up to 100 days; the answers come in the same order.
  Future<Result<List<NutritionDaySaved>>> saveDays(List<NutritionDay> days);

  /// The person's days with `server_seq` after [afterSeq], oldest first.
  Future<Result<NutritionDayPage>> pullDays(int afterSeq, {int limit = 200});

  /// Null when the account has none.
  Future<Result<RemoteOwnTargets?>> ownTargets();

  Future<Result<OwnTargetsSaved>> saveOwnTargets(
    int baseVersion,
    NutritionTargets targets,
  );

  /// Returns the first shared day when on, null when off. [today] is the
  /// phone's date.
  Future<Result<String?>> setShare(
    String membershipId, {
    required bool on,
    required String today,
  });
}

/// No phone database this start.
class EmptyNutritionQueue implements NutritionQueue {
  const new();

  @override
  Future<List<NutritionDay>> pending() async => const [];

  @override
  Future<void> startFor(String person) async {}

  @override
  Future<bool> hasUnsent() async => false;

  @override
  Future<List<NutritionShare>> shares() async => const [];

  @override
  int get shareRevision => 0;

  @override
  Future<void> markSynced(
    String? membershipId,
    String day,
    DateTime updatedAt,
  ) async {}

  @override
  Future<void> markProblem(
    String? membershipId,
    String day,
    DateTime updatedAt,
    String reason,
  ) async {}

  @override
  Future<void> applyRemote(List<RemoteNutritionDay> rows) async {}

  @override
  Future<int> pullCursor() async => 0;

  @override
  Future<void> setPullCursor(int? value) async {}

  @override
  Future<void> resetAll() async {}

  @override
  Future<void> replaceCoachPlans(List<RemoteCoachPlan> plans) async {}

  @override
  Future<void> replaceShares(
    List<NutritionShare> shares, {
    int? revision,
  }) async {}

  @override
  Future<void> putShare(NutritionShare share) async {}

  @override
  Future<void> removeShare(String membershipId) async {}

  @override
  Future<LocalOwnTargets?> ownTargets() async => null;

  @override
  Future<void> markOwnSynced(DateTime editedAt, int version) async {}

  @override
  Future<void> takeOwnTargets(
    RemoteOwnTargets targets, {
    DateTime? replacing,
  }) async {}

  @override
  Future<void> requeueOwnTargets() async {}
}
