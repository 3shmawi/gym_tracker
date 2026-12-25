import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/backup/domain/entities/restore.dart';
import 'package:gym_tracker/features/backup/domain/usecases/email_rules.dart';
import 'package:gym_tracker/features/backup/domain/usecases/run_restore.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/gym/domain/repositories/account_repository.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/notes/presentation/notes_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:meta/meta.dart';

enum BackupStep { email, code, askMerge, restoring, planChoice, done }

/// What the person can act on; shown as a line under the field.
enum BackupProblem {
  invalidEmail,
  invalidCode,
  wrongOrExpired,
  tooMany,
  emailTaken,
  offline,

  /// The request failed on the network, but the code may have been sent.
  maybeSent,
  server,
}

@immutable
class BackupSignInState {
  const new({
    this.step = BackupStep.email,
    this.email = '',
    this.busy = false,
    this.problem,
    this.resendAt,
    this.restored = 0,
    this.planChoice,
  });

  final BackupStep step;
  final String email;
  final bool busy;
  final BackupProblem? problem;

  /// A new code may be asked for from this time (Supabase allows one email
  /// per 60 seconds).
  final DateTime? resendAt;

  /// Workouts that came back to this phone so far.
  final int restored;

  /// The two plans, while the person chooses.
  final PlanNeedsChoice? planChoice;

  BackupSignInState copyWith({
    BackupStep? step,
    String? email,
    bool? busy,
    BackupProblem? Function()? problem,
    DateTime? Function()? resendAt,
    int? restored,
    PlanNeedsChoice? Function()? planChoice,
  }) => BackupSignInState(
    step: step ?? this.step,
    email: email ?? this.email,
    busy: busy ?? this.busy,
    problem: problem == null ? this.problem : problem(),
    resendAt: resendAt == null ? this.resendAt : resendAt(),
    restored: restored ?? this.restored,
    planChoice: planChoice == null ? this.planChoice : planChoice(),
  );
}

/// The sign-in by email code that turns backup on (docs/designs/
/// never_lose_history.md §2). One screen serves new and returning people: a
/// known email signs in, a new one makes an account, and the app never says
/// which. A gym trainee (anonymous) keeps the same account: the code
/// confirms their email.
final NotifierProvider<BackupSignInController, BackupSignInState>
backupSignInProvider =
    NotifierProvider.autoDispose<BackupSignInController, BackupSignInState>(
      BackupSignInController.new,
    );

class BackupSignInController extends Notifier<BackupSignInState> {
  static const resendAfter = Duration(seconds: 60);

  @override
  BackupSignInState build() => const BackupSignInState();

  DateTime _now() => ref.read(clockProvider)();

  /// Seconds until a new code may be asked for (0 = now).
  int resendIn() {
    final at = state.resendAt;
    if (at == null) return 0;
    final left = (at.difference(_now()).inMilliseconds / 1000).ceil();
    return left.clamp(0, resendAfter.inSeconds);
  }

  Future<void> submitEmail(String raw) async {
    if (state.busy) return;
    final email = EmailRules.clean(raw);
    if (email == null) {
      state = state.copyWith(problem: () => BackupProblem.invalidEmail);
      return;
    }
    await _send(email, first: true);
  }

  Future<void> resend() async {
    if (state.busy || resendIn() > 0) return;
    await _send(state.email, first: false);
  }

  Future<void> _send(String email, {required bool first}) async {
    state = state.copyWith(busy: true, email: email, problem: () => null);
    if (first) unawaited(Analytics.capture('backup_sign_in_started'));
    final result = await ref.read(accountRepositoryProvider).sendCode(email);
    if (!ref.mounted) return;
    switch (result) {
      case Success():
        state = state.copyWith(
          busy: false,
          step: BackupStep.code,
          resendAt: () => _now().add(resendAfter),
        );
      case Failed(:final failure):
        final problem = _problemOf(failure);
        if (problem == BackupProblem.offline &&
            state.step == BackupStep.email) {
          // The code may have reached the inbox although the answer did not
          // reach the phone: go to the code step, a new code allowed at once.
          state = state.copyWith(
            busy: false,
            step: BackupStep.code,
            resendAt: () => null,
            problem: () => BackupProblem.maybeSent,
          );
        } else {
          state = state.copyWith(busy: false, problem: () => problem);
        }
    }
  }

  Future<void> submitCode(String raw) async {
    if (state.busy) return;
    final review = ref
        .read(accountRepositoryProvider)
        .isReviewEmail(state.email);
    final code = review ? EmailRules.reviewCode(raw) : EmailRules.code(raw);
    if (!(review ? EmailRules.isReviewCode(code) : EmailRules.isCode(code))) {
      state = state.copyWith(problem: () => BackupProblem.invalidCode);
      return;
    }
    state = state.copyWith(busy: true, problem: () => null);
    // A gym trainee keeps the same account: there is nothing to put together.
    final sameAccount = ref.read(accountSessionProvider).isAnonymous;
    final accounts = ref.read(accountRepositoryProvider);
    final isReview = accounts.isReviewEmail(state.email);
    final result = await accounts.verifyCode(state.email, code);
    if (!ref.mounted) return;
    if (isReview) {
      // One word (ok, wrong, throttled, off, error), never the email or code.
      final word = switch (result) {
        Success() => 'ok',
        Failed(:final failure) =>
          failure.cause is ReviewSignInCause
              ? (failure.cause! as ReviewSignInCause).result
              : 'error',
      };
      unawaited(
        Analytics.capture('review_sign_in_attempted', {'result': word}),
      );
    }
    switch (result) {
      case Success():
        await _afterSignIn(sameAccount: sameAccount);
      case Failed(:final failure):
        final problem = _problemOf(failure);
        unawaited(
          Analytics.capture('backup_code_failed', {'reason': problem.name}),
        );
        state = state.copyWith(busy: false, problem: () => problem);
    }
  }

  RunRestore _restore() => RunRestore(
    remote: ref.read(backupRemoteProvider),
    notes: ref.read(notesQueueProvider),
    sink: ref.read(restoreSinkProvider),
    settings: ref.read(backupSettingsProvider),
    workouts: ref.read(localWorkoutRepositoryProvider),
    now: ref.read(clockProvider),
  );

  /// Signed in. If both the phone and the account hold training, ask first;
  /// otherwise bring the account's training back (or, when the account is
  /// new, just start backing up).
  Future<void> _afterSignIn({required bool sameAccount}) async {
    _openGymWhenDone = !sameAccount;
    state = state.copyWith(busy: true, step: BackupStep.restoring, restored: 0);
    final workouts = ref.read(localWorkoutRepositoryProvider);
    final phoneHas =
        await ref.read(restoreSinkProvider).count() > 0 ||
        await _hasPlan(workouts);
    if (!ref.mounted) return;
    if (!sameAccount && phoneHas) {
      final remote = ref.read(backupRemoteProvider);
      final first = await remote.fetchSessions(limit: 1);
      final plan = await remote.fetchPlan();
      if (!ref.mounted) return;
      final accountHas = switch ((first, plan)) {
        (Success(value: final f), _)
            when f.sessions.isNotEmpty || f.skipped > 0 =>
          true,
        (_, Success(value: final p)) when p != null => true,
        // Could not look: ask, the safe side (nothing changes until yes).
        (Failed(), _) || (_, Failed()) => true,
        _ => false,
      };
      if (accountHas) {
        state = state.copyWith(busy: false, step: BackupStep.askMerge);
        return;
      }
    }
    await _bringBack();
  }

  static Future<bool> _hasPlan(WorkoutRepository workouts) async =>
      switch (await workouts.loadPlan()) {
        Success(:final value) => value != null,
        Failed() => false,
      };

  /// Brings the account's training onto the phone (resumes after a drop),
  /// then turns backup on.
  Future<void> _bringBack() async {
    state = state.copyWith(
      busy: true,
      step: BackupStep.restoring,
      problem: () => null,
    );
    final result = await _restore()(
      onProgress: (added) {
        if (ref.mounted) state = state.copyWith(restored: added);
      },
    );
    if (!ref.mounted) return;
    switch (result) {
      case Failed(:final failure):
        state = state.copyWith(busy: false, problem: () => _problemOf(failure));
      case Success(:final value):
        // Notes that came back show on home and in the workout.
        if (value.notesAdded > 0) ref.invalidate(latestNotesProvider);
        final plan = value.plan;
        if (plan is PlanNeedsChoice) {
          state = state.copyWith(
            busy: false,
            step: BackupStep.planChoice,
            planChoice: () => plan,
            restored: value.sessionsAdded,
          );
          return;
        }
        await _finish(value.sessionsAdded);
    }
  }

  /// The sign-in brought another account onto this phone (not a gym trainee
  /// adding an email to the account they already use here).
  bool _openGymWhenDone = false;

  Future<void> _finish(int restored) async {
    // Backup starts, and its first run sends what only this phone has.
    await ref.read(backupSyncProvider).enable();
    if (!ref.mounted) return;
    // A trainee on a new phone lands in their gym, not on their own.
    if (_openGymWhenDone) {
      await ref.read(openGymAfterSignInProvider)();
      if (!ref.mounted) return;
    }
    unawaited(Analytics.capture('restore_done'));
    state = state.copyWith(
      busy: false,
      step: BackupStep.done,
      restored: restored,
    );
  }

  /// "Yes, put them together".
  Future<void> mergeYes() async {
    if (state.busy || state.step != BackupStep.askMerge) return;
    await _bringBack();
  }

  /// "No": the sign-in is cancelled and the phone stays as it was.
  Future<void> mergeNo() async {
    if (state.busy || state.step != BackupStep.askMerge) return;
    state = state.copyWith(busy: true);
    await ref.read(accountRepositoryProvider).signOut();
    if (!ref.mounted) return;
    await ref.read(nutritionRepositoryProvider).clearAccountData();
    if (!ref.mounted) return;
    state = const BackupSignInState();
  }

  /// "Try again" after a restore that stopped (it resumes where it was).
  Future<void> retryRestore() async {
    if (state.busy || state.step != BackupStep.restoring) return;
    await _bringBack();
  }

  /// Which plan stays; the other is kept on the phone for 30 days.
  Future<void> choosePlan(PlanChoice choice) async {
    final need = state.planChoice;
    if (state.busy || state.step != BackupStep.planChoice || need == null) {
      return;
    }
    state = state.copyWith(busy: true);
    await _restore().resolvePlan(need, choice);
    if (!ref.mounted) return;
    await _finish(state.restored);
  }

  /// The email belongs to another account: sign in to that one. A gym trainee
  /// account cannot be merged, so this phone leaves it (the gym needs a new
  /// code from the captain); nothing on the phone is deleted.
  Future<void> useExistingAccount() async {
    if (state.busy || state.problem != BackupProblem.emailTaken) return;
    state = state.copyWith(busy: true, problem: () => null);
    final signedOut = await ref.read(accountRepositoryProvider).signOut();
    if (!ref.mounted) return;
    if (signedOut is Failed<void>) {
      state = state.copyWith(
        busy: false,
        problem: () => _problemOf(signedOut.failure),
      );
      return;
    }
    // The other account starts its own pull.
    await ref.read(nutritionRepositoryProvider).clearAccountData();
    if (!ref.mounted) return;
    await _send(state.email, first: false);
  }

  void changeEmail() => state = state.copyWith(
    step: BackupStep.email,
    problem: () => null,
    resendAt: () => null,
  );

  static BackupProblem _problemOf(AppFailure failure) => switch (failure) {
    NetworkFailure() || TimeoutFailure() => BackupProblem.offline,
    AuthCodeFailure(:final problem) => switch (problem) {
      AuthCodeProblem.wrongOrExpired => BackupProblem.wrongOrExpired,
      AuthCodeProblem.tooMany => BackupProblem.tooMany,
      AuthCodeProblem.emailTaken => BackupProblem.emailTaken,
    },
    ValidationFailure() => BackupProblem.invalidEmail,
    _ => BackupProblem.server,
  };
}
