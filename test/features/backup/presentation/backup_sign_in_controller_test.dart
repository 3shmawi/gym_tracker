// Long fixtures and test names read better on one line here.
// ignore_for_file: lines_longer_than_80_chars

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/backup/data/in_memory_backup.dart';
import 'package:gym_tracker/features/backup/domain/entities/restore.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sign_in_controller.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../helpers/gym_fakes.dart';
import '../fakes.dart';

class _Anonymous extends AccountSessionNotifier {
  @override
  AccountSession build() => anonymousSession;
}

class _Signed extends AccountSessionNotifier {
  @override
  AccountSession build() =>
      const AccountSession(isSignedIn: true, email: 'me@example.com');
}

void main() {
  late FakeAccountRepository account;
  late FakeServer server;
  late InMemoryBackupSettings settings;
  late DateTime now;
  late FakeQueue queue;
  late FakeSink sink;
  late LocalWorkoutRepository local;
  late int gymsOpened;

  Future<ProviderContainer> app({bool anonymous = false}) async {
    SharedPreferences.setMockInitialValues({});
    local = LocalWorkoutRepository(await SharedPreferences.getInstance());
    final c = ProviderContainer(
      overrides: [
        accountRepositoryProvider.overrideWithValue(account),
        accountSessionProvider.overrideWith(
          anonymous ? _Anonymous.new : _Signed.new,
        ),
        backupRemoteProvider.overrideWithValue(server.phone()),
        backupQueueProvider.overrideWithValue(queue),
        restoreSinkProvider.overrideWithValue(sink),
        backupSettingsProvider.overrideWithValue(settings),
        localWorkoutRepositoryProvider.overrideWithValue(local),
        clockProvider.overrideWithValue(() => now),
        openGymAfterSignInProvider.overrideWithValue(() async => gymsOpened++),
      ],
    );
    addTearDown(c.dispose);
    c.listen(backupSignInProvider, (_, _) {});
    return c;
  }

  setUp(() {
    account = FakeAccountRepository();
    server = FakeServer();
    settings = InMemoryBackupSettings();
    queue = FakeQueue();
    sink = FakeSink(queue);
    now = DateTime.utc(2026, 11, 12, 10);
    gymsOpened = 0;
  });

  test('a good email asks for a code and moves to the code step', () async {
    final c = await app();
    final controller = c.read(backupSignInProvider.notifier);
    await controller.submitEmail('  me@example.com ');
    final state = c.read(backupSignInProvider);
    expect(account.codesSentTo, ['me@example.com']);
    expect(state.step, BackupStep.code);
    expect(state.email, 'me@example.com');
    expect(state.problem, isNull);
  });

  test('something that is not an email never leaves the phone', () async {
    final c = await app();
    for (final bad in [
      '',
      'nope',
      'a@b',
      '<x>@y.com',
      'me@example.com\nBcc: a@b.c',
    ]) {
      await c.read(backupSignInProvider.notifier).submitEmail(bad);
      expect(
        c.read(backupSignInProvider).problem,
        BackupProblem.invalidEmail,
        reason: bad,
      );
    }
    expect(account.codesSentTo, isEmpty);
    expect(c.read(backupSignInProvider).step, BackupStep.email);
  });

  test('too many tries says so and stays on the email step', () async {
    final c = await app();
    account.sendCodeResult = Failed(
      AuthCodeFailure.of(
        const AuthApiException(
          'slow down',
          statusCode: '429',
          code: 'over_email_send_rate_limit',
        ),
      )!,
    );
    await c.read(backupSignInProvider.notifier).submitEmail('me@example.com');
    expect(c.read(backupSignInProvider).problem, BackupProblem.tooMany);
    expect(c.read(backupSignInProvider).step, BackupStep.email);
  });

  test('a network error on the email step may have sent the code: go to '
      'the code step, a new one allowed at once', () async {
    final c = await app();
    final controller = c.read(backupSignInProvider.notifier);
    account.sendCodeResult = const Failed(NetworkFailure());
    await controller.submitEmail('me@example.com');
    final state = c.read(backupSignInProvider);
    expect(state.step, BackupStep.code);
    expect(state.problem, BackupProblem.maybeSent);
    expect(state.email, 'me@example.com');
    expect(controller.resendIn(), 0);
  });

  test('a network error on a resend says offline and stays on the code '
      'step', () async {
    final c = await app();
    final controller = c.read(backupSignInProvider.notifier);
    await controller.submitEmail('me@example.com');
    now = now.add(const Duration(seconds: 61));
    account.sendCodeResult = const Failed(NetworkFailure());
    await controller.resend();
    final state = c.read(backupSignInProvider);
    expect(state.problem, BackupProblem.offline);
    expect(state.step, BackupStep.code);
  });

  test('the right code turns backup on and backs up what is waiting', () async {
    final c = await app();
    final controller = c.read(backupSignInProvider.notifier);
    await controller.submitEmail('me@example.com');
    await controller.submitCode('123 456');
    expect(account.codesTried, [('me@example.com', '123456')]);
    expect(settings.enabled, isTrue);
    expect(c.read(backupSignInProvider).step, BackupStep.done);
  });

  test('a wrong or expired code stays on the code step and does not turn backup on', () async {
    final c = await app();
    final controller = c.read(backupSignInProvider.notifier);
    await controller.submitEmail('me@example.com');
    account.verifyCodeResult = Failed(
      AuthCodeFailure.of(
        const AuthApiException(
          'expired',
          statusCode: '403',
          code: 'otp_expired',
        ),
      )!,
    );
    await controller.submitCode('000000');
    final state = c.read(backupSignInProvider);
    expect(state.step, BackupStep.code);
    expect(state.problem, BackupProblem.wrongOrExpired);
    expect(settings.enabled, isFalse);
  });

  test('a code that is not six digits is refused before it is sent', () async {
    final c = await app();
    final controller = c.read(backupSignInProvider.notifier);
    await controller.submitEmail('me@example.com');
    for (final bad in ['', '12345', 'abcdef', "'; drop"]) {
      await controller.submitCode(bad);
      expect(
        c.read(backupSignInProvider).problem,
        BackupProblem.invalidCode,
        reason: bad,
      );
    }
    expect(account.codesTried, isEmpty);
  });

  test(
    'the App Review email takes its 12-character code, not six digits',
    () async {
      account.reviewEmails.add('review@example.com');
      final c = await app();
      final controller = c.read(backupSignInProvider.notifier);
      await controller.submitEmail('review@example.com');
      await controller.submitCode('abcd-efgh-2345');
      expect(account.codesTried, [('review@example.com', 'ABCDEFGH2345')]);
      expect(c.read(backupSignInProvider).step, BackupStep.done);
    },
  );

  test(
    'the App Review email refuses a six-digit code before sending it',
    () async {
      account.reviewEmails.add('review@example.com');
      final c = await app();
      final controller = c.read(backupSignInProvider.notifier);
      await controller.submitEmail('review@example.com');
      await controller.submitCode('123456');
      expect(c.read(backupSignInProvider).problem, BackupProblem.invalidCode);
      expect(account.codesTried, isEmpty);
    },
  );

  test('a new code can be asked for only after 60 seconds', () async {
    final c = await app();
    final controller = c.read(backupSignInProvider.notifier);
    await controller.submitEmail('me@example.com');
    expect(controller.resendIn(), 60);
    await controller.resend();
    expect(account.codesSentTo, hasLength(1), reason: 'too early');
    now = now.add(const Duration(seconds: 30));
    expect(controller.resendIn(), 30);
    now = now.add(const Duration(seconds: 31));
    expect(controller.resendIn(), 0);
    await controller.resend();
    expect(account.codesSentTo, hasLength(2));
    expect(controller.resendIn(), 60, reason: 'the clock starts again');
  });

  test('another email goes back to the first step', () async {
    final c = await app();
    final controller = c.read(backupSignInProvider.notifier);
    await controller.submitEmail('me@example.com');
    controller.changeEmail();
    expect(c.read(backupSignInProvider).step, BackupStep.email);
    expect(controller.resendIn(), 0);
  });

  test('an email that belongs to another account offers to sign in to it', () async {
    final c = await app();
    final controller = c.read(backupSignInProvider.notifier);
    account.sendCodeResult = Failed(
      AuthCodeFailure.of(
        const AuthApiException(
          'exists',
          statusCode: '422',
          code: 'email_exists',
        ),
      )!,
    );
    await controller.submitEmail('me@example.com');
    expect(c.read(backupSignInProvider).problem, BackupProblem.emailTaken);
    // Using it: this phone leaves the gym trainee account, then a code is sent.
    account.sendCodeResult = const Success(null);
    await controller.useExistingAccount();
    expect(account.signOuts, 1);
    expect(account.codesSentTo, hasLength(2));
    expect(c.read(backupSignInProvider).step, BackupStep.code);
  });

  test(
    '"use the existing account" does nothing unless that was the problem',
    () async {
      final c = await app();
      await c.read(backupSignInProvider.notifier).useExistingAccount();
      expect(account.signOuts, 0);
    },
  );

  test('two taps at once send one request', () async {
    final c = await app();
    final controller = c.read(backupSignInProvider.notifier);
    await Future.wait([
      controller.submitEmail('me@example.com'),
      controller.submitEmail('me@example.com'),
    ]);
    expect(account.codesSentTo, hasLength(1));
  });

  WorkoutSession workout(int i) => WorkoutSession(
    dayId: legacyDayId(i % 5),
    finishedAt: DateTime.utc(2026).add(Duration(hours: i)),
    sets: const [],
  );

  Future<void> signIn(ProviderContainer c) async {
    final controller = c.read(backupSignInProvider.notifier);
    await controller.submitEmail('me@example.com');
    await controller.submitCode('123456');
  }

  group('after the code: bringing the training back', () {
    test(
      "a new phone: the account's workouts come back, then backup is on",
      () async {
        for (var i = 1; i <= 5; i++) {
          server.sessions[workout(i).clientId] = workout(i);
        }
        final c = await app();
        await signIn(c);
        final state = c.read(backupSignInProvider);
        expect(state.step, BackupStep.done);
        expect(state.restored, 5);
        expect(sink.local, hasLength(5));
        expect(settings.enabled, isTrue);
        expect(settings.restoreCursor, RestoreCursor.done);
      },
    );

    test(
      'a phone with training and an account with training: it asks first',
      () async {
        server.sessions[workout(1).clientId] = workout(1);
        final c = await app();
        sink.local.add(workout(2));
        queue.all.add(workout(2));
        await signIn(c);
        expect(c.read(backupSignInProvider).step, BackupStep.askMerge);
        expect(settings.enabled, isFalse, reason: 'nothing happens before yes');
        expect(sink.local, hasLength(1));
        await c.read(backupSignInProvider.notifier).mergeYes();
        expect(c.read(backupSignInProvider).step, BackupStep.done);
        expect(sink.local, hasLength(2), reason: 'both are there now');
        expect(settings.enabled, isTrue);
        // This phone's own workout goes up on the first backup.
        expect(
          server.sessions.keys,
          containsAll([workout(1).clientId, workout(2).clientId]),
        );
      },
    );

    test('"No" cancels the sign-in and the phone stays as it was', () async {
      server.sessions[workout(1).clientId] = workout(1);
      final c = await app();
      sink.local.add(workout(2));
      queue.all.add(workout(2));
      await signIn(c);
      await c.read(backupSignInProvider.notifier).mergeNo();
      expect(account.signOuts, 1);
      expect(c.read(backupSignInProvider).step, BackupStep.email);
      expect(settings.enabled, isFalse);
      expect([for (final s in sink.local) s.clientId], [workout(2).clientId]);
      expect(queue.synced, isEmpty);
    });

    test('a phone with training and a new, empty account: no question, it just backs up', () async {
      final c = await app();
      sink.local.add(workout(2));
      queue.all.add(workout(2));
      await signIn(c);
      expect(c.read(backupSignInProvider).step, BackupStep.done);
      expect(server.sessions.keys, [workout(2).clientId]);
      expect(gymsOpened, 1, reason: 'another account: open its gym');
    });

    test('a gym trainee keeps the same account: nothing to put together, no question', () async {
      server.sessions[workout(1).clientId] = workout(1);
      final c = await app(anonymous: true);
      sink.local.add(workout(2));
      queue.all.add(workout(2));
      await signIn(c);
      expect(c.read(backupSignInProvider).step, BackupStep.done);
      expect(gymsOpened, 0, reason: 'the phone stays where it trains');
    });

    test(
      'the connection drops: it says so, and "try again" carries on',
      () async {
        for (var i = 1; i <= 4; i++) {
          server.sessions[workout(i).clientId] = workout(i);
        }
        final c = await app();
        server.failWith = const NetworkFailure();
        await signIn(c);
        var state = c.read(backupSignInProvider);
        expect(state.step, BackupStep.restoring);
        expect(state.problem, BackupProblem.offline);
        expect(settings.enabled, isFalse);
        server.failWith = null;
        await c.read(backupSignInProvider.notifier).retryRestore();
        state = c.read(backupSignInProvider);
        expect(state.step, BackupStep.done);
        expect(sink.local, hasLength(4));
      },
    );

    test(
      'two different plans: the person chooses, the other is kept 30 days',
      () async {
        server
          ..plan = PlanTemplates.fiveDaySplit
          ..planVersion = 2;
        final c = await app();
        final mine = PlanTemplates.fiveDaySplit.toJson();
        ((mine['days']! as List<Object?>).first!
            as Map<String, Object?>)['name'] = {
          'ar': 'س',
          'en': 'Mine',
        };
        await local.savePlan(WorkoutPlan.fromJson(mine));
        await signIn(c);
        // Both hold training: asked first, then the two plans.
        expect(c.read(backupSignInProvider).step, BackupStep.askMerge);
        await c.read(backupSignInProvider.notifier).mergeYes();
        expect(c.read(backupSignInProvider).step, BackupStep.planChoice);
        await c
            .read(backupSignInProvider.notifier)
            .choosePlan(PlanChoice.account);
        expect(c.read(backupSignInProvider).step, BackupStep.done);
        final now = (await local.loadPlan() as Success<WorkoutPlan?>).value!;
        expect(now.days.first.name.en, isNot('Mine'));
        expect(settings.keptPlan, contains('Mine'));
        expect(settings.enabled, isTrue);
      },
    );
  });
}
