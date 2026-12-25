import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/presentation/coaching_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_dates.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_sync.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// The water a tap adds or takes.
const nutritionWaterStep = 250;

/// What the nutrition screen shows.
@immutable
class NutritionData {
  const new({
    required this.days,
    required this.selected,
    this.membershipId,
    this.coachGym,
    this.plan,
    this.byDay = const {},
    this.share,
    this.hideCalories = false,
  });

  /// The coach's client space; null: the person's own targets.
  final String? membershipId;

  /// The coach space's name.
  final String? coachGym;
  final NutritionPlan? plan;

  /// The 7 days that can be changed, oldest first; the last is today.
  final List<String> days;
  final Map<String, NutritionDay> byDay;
  final String selected;
  final NutritionShare? share;
  final bool hideCalories;

  bool get fromCoach => membershipId != null;
  String get today => days.last;
  bool get isToday => selected == today;
  NutritionDay? get day => byDay[selected];

  /// "{coach} updated your plan": the coach's version is newer than the one
  /// seen.
  bool get planUpdated => fromCoach && (plan?.changedSinceSeen ?? false);

  NutritionData copyWith({
    String? selected,
    Map<String, NutritionDay>? byDay,
  }) => NutritionData(
    membershipId: membershipId,
    coachGym: coachGym,
    plan: plan,
    days: days,
    byDay: byDay ?? this.byDay,
    selected: selected ?? this.selected,
    share: share,
    hideCalories: hideCalories,
  );
}

/// What a change did: `failure` when it couldn't be saved; `askShare` when
/// the share question is due.
typedef NutritionWrite = ({AppFailure? failure, bool askShare});

/// The nutrition screen. The source follows the active workspace; errors
/// carry an `AppFailure` for `ErrorView`.
final AsyncNotifierProvider<NutritionController, NutritionData>
nutritionControllerProvider =
    AsyncNotifierProvider.autoDispose<NutritionController, NutritionData>(
      NutritionController.new,
      retry: (_, _) => null,
    );

class NutritionController extends AsyncNotifier<NutritionData> {
  int _reads = 0;

  NutritionRepository get _repo => ref.read(nutritionRepositoryProvider);
  DateTime get _now => ref.read(clockProvider)();

  @override
  Future<NutritionData> build() async {
    final sub = _repo.changes.listen((_) => unawaited(_reload()));
    ref.onDispose(() => unawaited(sub.cancel()));
    try {
      await ref.read(gymControllerProvider.future);
    } on Object {
      // No gyms could be read: the person is on their own.
    }
    ref.listen(
      activeCoachMembershipProvider.select((m) => m?.id),
      (_, _) => ref.invalidateSelf(),
    );
    final coach = ref.read(activeCoachMembershipProvider);
    final data = await _read(coach?.id, coach?.gym.name);
    // A first plan is not news.
    final plan = data.plan;
    if (coach != null && plan != null && plan.seenVersion == null) {
      unawaited(_repo.markPlanSeen(coach.id));
    }
    return data;
  }

  Future<void> retry() async {
    ref.invalidateSelf();
    try {
      await future;
    } on Object {
      // The screen shows the error again.
    }
  }

  static T _value<T>(Result<T> result) => switch (result) {
    Success(:final value) => value,
    Failed(:final failure) => throw failure,
  };

  Future<NutritionData> _read(
    String? membershipId,
    String? coachGym, [
    String? selected,
  ]) async {
    final days = editableNutritionDays(_now.toLocal()).reversed
        .toList(growable: false);
    final repo = _repo;
    final plan = _value(await repo.plan(membershipId));
    final stored = _value(await repo.days(membershipId, days.first, days.last));
    final share = membershipId == null
        ? null
        : _value(await repo.share(membershipId));
    final hide = _value(await repo.hideCalories());
    return NutritionData(
      membershipId: membershipId,
      coachGym: coachGym,
      plan: plan,
      days: days,
      byDay: {for (final d in stored) d.day: d},
      selected: days.contains(selected) ? selected! : days.last,
      share: share,
      hideCalories: hide,
    );
  }

  /// Reads the phone again, keeping the picked day. A failure keeps what is
  /// on screen.
  Future<void> _reload({bool today = false}) async {
    final current = state.value;
    if (current == null) return;
    final read = ++_reads;
    try {
      var data = await _read(current.membershipId, current.coachGym);
      // The day picked while reading stays picked.
      final picked = state.value?.selected;
      if (!today && picked != null && data.days.contains(picked)) {
        data = data.copyWith(selected: picked);
      }
      if (ref.mounted && read == _reads) state = AsyncData(data);
    } on Object {
      // Keep the screen as it is.
    }
  }

  /// Back to the front: on a new calendar day the strip moves on.
  Future<void> onResume() async {
    final current = state.value;
    if (current == null || current.today == nutritionDayOf(_now.toLocal())) {
      return;
    }
    await _reload(today: true);
  }

  void selectDay(String day) {
    final current = state.value;
    if (current == null || !current.days.contains(day)) return;
    state = AsyncData(current.copyWith(selected: day));
  }

  /// The answer of the shown day; the picked one again clears it.
  Future<NutritionWrite> answer(NutritionAnswer answer) => _write(
    (old) =>
        (answer: old?.answer == answer ? null : answer, water: old?.waterMl),
  );

  /// Adds [delta] millilitres to the shown day, never below 0.
  Future<NutritionWrite> addWater(int delta) => _write((old) {
    final next = math.min(
      math.max((old?.waterMl ?? 0) + delta, 0),
      NutritionDay.maxWaterMl,
    );
    return (answer: old?.answer, water: next == 0 ? null : next);
  });

  Future<NutritionWrite> _write(
    ({NutritionAnswer? answer, int? water}) Function(NutritionDay? old) change,
  ) async {
    const nothing = (failure: null, askShare: false);
    final current = state.value;
    if (current == null) return nothing;
    final old = current.day;
    final next = change(old);
    if (next.answer == old?.answer && next.water == old?.waterMl) {
      return nothing;
    }
    final version = current.plan?.version ?? 0;
    final day = NutritionDay(
      membershipId: current.membershipId,
      day: current.selected,
      answer: next.answer,
      waterMl: next.water,
      planVersion: version > 0 ? version : null,
      updatedAt: _now.toUtc(),
    );
    // On screen at once: a second quick tap counts from here.
    _reads++;
    state = AsyncData(
      current.copyWith(byDay: {...current.byDay, day.day: day}),
    );
    final saved = await _repo.saveDay(day);
    if (saved case Failed(:final failure)) {
      if (ref.mounted) await _reload();
      return (failure: failure, askShare: false);
    }
    if (next.answer != old?.answer) {
      unawaited(
        Analytics.capture('nutrition_day_logged', {
          'followed': next.answer?.wire ?? 'cleared',
          'has_meals': false,
        }),
      );
    }
    if (!ref.mounted) return nothing;
    ref.read(nutritionSyncProvider).nudge();
    return (failure: null, askShare: await _shareDue(current, day));
  }

  Future<bool> _shareDue(NutritionData data, NutritionDay day) async {
    final id = data.membershipId;
    if (id == null || data.share != null || day.isEmpty) return false;
    final repo = _repo;
    final asked = await repo.shareAsked(id);
    if (asked is! Success<bool> || asked.value) return false;
    // A share the sync brought meanwhile answers the question.
    final share = await repo.share(id);
    if (share is! Success<NutritionShare?> || share.value != null) return false;
    if (!ref.mounted) return false;
    return ref.read(nutritionAskedThisRunProvider).add(id);
  }

  /// "Yes, share with my coach"; the failure when it couldn't be turned on.
  Future<AppFailure?> shareYes() async {
    final id = state.value?.membershipId;
    if (id == null) return const NotFoundFailure();
    final repo = _repo;
    final sync = ref.read(nutritionSyncProvider);
    final result = await ref.read(setNutritionShareProvider)(id, on: true);
    if (result case Failed(:final failure)) return failure;
    sync.nudge();
    await repo.setShareAsked(id);
    unawaited(Analytics.capture('nutrition_share_changed', {'on': true}));
    if (ref.mounted) await _reload();
    return null;
  }

  /// "Keep it on my phone".
  Future<void> keepOnPhone() async {
    final id = state.value?.membershipId;
    if (id != null) await _repo.setShareAsked(id);
  }

  Future<void> gotIt() async {
    final id = state.value?.membershipId;
    if (id != null) await _repo.markPlanSeen(id);
  }

  Future<AppFailure?> setHideCalories({required bool value}) async {
    final result = await _repo.setHideCalories(value: value);
    return switch (result) {
      Success() => null,
      Failed(:final failure) => failure,
    };
  }
}
