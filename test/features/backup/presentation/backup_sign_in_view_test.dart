import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/backup/domain/entities/restore.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sign_in_controller.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sign_in_view.dart';
import 'package:gym_tracker/l10n/gen/app_localizations.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

BackupSignInView view({
  BackupStep step = BackupStep.email,
  String email = '',
  bool busy = false,
  BackupProblem? problem,
  int resendIn = 0,
  ValueChanged<String>? onSubmitEmail,
  ValueChanged<String>? onSubmitCode,
  VoidCallback? onResend,
  VoidCallback? onChangeEmail,
  VoidCallback? onUseExisting,
  VoidCallback? onDone,
  int restored = 0,
  VoidCallback? onMergeYes,
  VoidCallback? onMergeNo,
  VoidCallback? onRetryRestore,
  ValueChanged<PlanChoice>? onChoosePlan,
  bool reviewCode = false,
}) => BackupSignInView(
  reviewCode: reviewCode,
  step: step,
  email: email,
  busy: busy,
  problem: problem,
  resendIn: resendIn,
  onSubmitEmail: onSubmitEmail ?? (_) {},
  onSubmitCode: onSubmitCode ?? (_) {},
  onResend: onResend ?? () {},
  onChangeEmail: onChangeEmail ?? () {},
  onUseExisting: onUseExisting ?? () {},
  onDone: onDone ?? () {},
  restored: restored,
  onMergeYes: onMergeYes ?? () {},
  onMergeNo: onMergeNo ?? () {},
  onRetryRestore: onRetryRestore ?? () {},
  onChoosePlan: onChoosePlan ?? (_) {},
);

void main() {
  group(BackupSignInView, () {
    testWidgets('the email step: type, send', (tester) async {
      String? sent;
      await tester.pumpApp(view(onSubmitEmail: (e) => sent = e));
      expect(find.text(l10nEn.backupHeadline), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('backup_email')),
        'me@example.com',
      );
      await tester.tap(find.byKey(const Key('backup_send_code')));
      expect(sent, 'me@example.com');
    });

    testWidgets('busy: the button waits', (tester) async {
      var taps = 0;
      await tester.pumpApp(view(busy: true, onSubmitEmail: (_) => taps++));
      await tester.tap(
        find.byKey(const Key('backup_send_code')),
        warnIfMissed: false,
      );
      expect(taps, 0);
    });

    testWidgets('an email the app refuses says so on the field', (
      tester,
    ) async {
      await tester.pumpApp(view(problem: BackupProblem.invalidEmail));
      expect(find.text(l10nEn.backupEmailInvalid), findsOneWidget);
    });

    testWidgets(
      'an email that has an account offers to sign in to it, with the warning',
      (tester) async {
        var used = 0;
        await tester.pumpApp(
          view(problem: BackupProblem.emailTaken, onUseExisting: () => used++),
        );
        expect(find.text(l10nEn.backupEmailTaken), findsOneWidget);
        expect(find.text(l10nEn.backupUseExistingWarning), findsOneWidget);
        await tester.tap(find.byKey(const Key('backup_use_existing')));
        expect(used, 1);
      },
    );

    testWidgets(
      'the code step: six digits enable the button, paste is cleaned',
      (tester) async {
        String? sent;
        await tester.pumpApp(
          view(
            step: BackupStep.code,
            email: 'me@example.com',
            onSubmitCode: (c) => sent = c,
          ),
        );
        expect(
          find.text(l10nEn.backupCodeSent('me@example.com')),
          findsOneWidget,
        );
        // Not enough digits: the button is off.
        await tester.enterText(find.byType(TextField), '12 34');
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('backup_verify')),
          warnIfMissed: false,
        );
        expect(sent, isNull);
        await tester.enterText(find.byType(TextField), '123 456');
        await tester.pump();
        await tester.tap(find.byKey(const Key('backup_verify')));
        expect(sent, '123456');
      },
    );

    testWidgets(
      'a new code: counts down, then works; another email goes back',
      (tester) async {
        var resent = 0;
        var changed = 0;
        await tester.pumpApp(
          view(
            step: BackupStep.code,
            email: 'me@example.com',
            resendIn: 42,
            onResend: () => resent++,
            onChangeEmail: () => changed++,
          ),
        );
        expect(find.text(l10nEn.backupResendIn(42)), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('backup_resend')),
          warnIfMissed: false,
        );
        expect(resent, 0);
        await tester.tap(find.byKey(const Key('backup_change_email')));
        expect(changed, 1);
        await tester.pumpApp(
          view(
            step: BackupStep.code,
            email: 'me@example.com',
            onResend: () => resent++,
          ),
        );
        await tester.tap(find.byKey(const Key('backup_resend')));
        expect(resent, 1);
      },
    );

    testWidgets('the App Review account types a 12-character code', (
      tester,
    ) async {
      final sent = <String>[];
      await tester.pumpApp(
        view(
          step: BackupStep.code,
          email: 'review@example.com',
          reviewCode: true,
          onSubmitCode: sent.add,
        ),
      );
      expect(find.byType(AppCodeField), findsNothing);
      await tester.enterText(find.byKey(const Key('backup_code')), 'abcd-efgh');
      await tester.pump();
      await tester.tap(find.byKey(const Key('backup_verify')));
      expect(sent, isEmpty, reason: 'too short: the button waits');
      await tester.enterText(
        find.byKey(const Key('backup_code')),
        'abcd-efgh-2345',
      );
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('backup_verify')));
      await tester.tap(find.byKey(const Key('backup_verify')));
      expect(sent, ['abcd-efgh-2345']);
      await tester.expectAccessible();
    });

    testWidgets('a wrong code says so under the boxes', (tester) async {
      await tester.pumpApp(
        view(
          step: BackupStep.code,
          email: 'me@example.com',
          problem: BackupProblem.wrongOrExpired,
        ),
      );
      expect(find.text(l10nEn.backupCodeWrong), findsOneWidget);
    });

    testWidgets('a weak connection says the code may have been sent', (
      tester,
    ) async {
      var resent = 0;
      await tester.pumpApp(
        view(
          step: BackupStep.code,
          email: 'me@example.com',
          problem: BackupProblem.maybeSent,
          onResend: () => resent++,
        ),
      );
      expect(find.text(l10nEn.backupCodeMaybeSent), findsOneWidget);
      await tester.tap(find.byKey(const Key('backup_resend')));
      expect(resent, 1);
    });

    testWidgets('done: says it is saved and closes', (tester) async {
      var closed = 0;
      await tester.pumpApp(view(step: BackupStep.done, onDone: () => closed++));
      expect(find.text(l10nEn.backupDoneTitle), findsOneWidget);
      await tester.tap(find.byKey(const Key('backup_done')));
      expect(closed, 1);
    });

    testWidgets('the question: put them together, or cancel', (tester) async {
      final calls = <String>[];
      await tester.pumpApp(
        view(
          step: BackupStep.askMerge,
          onMergeYes: () => calls.add('yes'),
          onMergeNo: () => calls.add('no'),
        ),
      );
      expect(find.text(l10nEn.backupMergeTitle), findsOneWidget);
      expect(find.text(l10nEn.backupMergeNoNote), findsOneWidget);
      await tester.tap(find.byKey(const Key('backup_merge_yes')));
      await tester.tap(find.byKey(const Key('backup_merge_no')));
      expect(calls, ['yes', 'no']);
    });

    testWidgets('restoring: the count of workouts that came back', (
      tester,
    ) async {
      await tester.pumpApp(
        view(step: BackupStep.restoring, busy: true, restored: 42),
      );
      expect(find.text(l10nEn.backupRestoringBody(42)), findsOneWidget);
      expect(find.byKey(const Key('backup_progress')), findsOneWidget);
    });

    testWidgets('a restore that stopped says so and offers to go on', (
      tester,
    ) async {
      var retried = 0;
      await tester.pumpApp(
        view(
          step: BackupStep.restoring,
          restored: 10,
          problem: BackupProblem.offline,
          onRetryRestore: () => retried++,
        ),
      );
      await tester.tap(find.byKey(const Key('backup_restore_retry')));
      expect(retried, 1);
    });

    testWidgets('two plans: one stays', (tester) async {
      final chosen = <PlanChoice>[];
      await tester.pumpApp(
        view(step: BackupStep.planChoice, onChoosePlan: chosen.add),
      );
      await tester.tap(find.byKey(const Key('backup_plan_this_phone')));
      await tester.tap(find.byKey(const Key('backup_plan_account')));
      expect(chosen, [PlanChoice.thisPhone, PlanChoice.account]);
    });

    testWidgets('done after a restore says how many came back', (tester) async {
      await tester.pumpApp(view(step: BackupStep.done, restored: 128));
      expect(
        find.textContaining(l10nEn.backupDoneRestored(128)),
        findsOneWidget,
      );
    });

    testWidgets('Arabic: the same screens read right to left', (tester) async {
      await tester.pumpApp(view(), locale: const Locale('ar'));
      expect(
        find.text(lookupAppLocalizations(const Locale('ar')).backupHeadline),
        findsOneWidget,
      );
    });
  });

  screensUiTests({
    'backup_email': view,
    'backup_email_invalid': () => view(problem: BackupProblem.invalidEmail),
    'backup_email_taken': () =>
        view(email: 'me@example.com', problem: BackupProblem.emailTaken),
    'backup_email_offline': () =>
        view(email: 'me@example.com', problem: BackupProblem.offline),
    'backup_code': () =>
        view(step: BackupStep.code, email: 'me@example.com', resendIn: 41),
    'backup_code_wrong': () => view(
      step: BackupStep.code,
      email: 'me@example.com',
      problem: BackupProblem.wrongOrExpired,
    ),
    'backup_code_maybe_sent': () => view(
      step: BackupStep.code,
      email: 'me@example.com',
      problem: BackupProblem.maybeSent,
    ),
    'backup_code_busy': () =>
        view(step: BackupStep.code, email: 'me@example.com', busy: true),
    'backup_done': () => view(step: BackupStep.done),
    'backup_done_restored': () => view(step: BackupStep.done, restored: 128),
    'backup_merge': () => view(step: BackupStep.askMerge),
    // (The working state loops an animation, so it has a widget test, not a
    // golden: see "restoring: the count of workouts that came back".)
    'backup_restoring_offline': () => view(
      step: BackupStep.restoring,
      restored: 42,
      problem: BackupProblem.offline,
    ),
    'backup_plan_choice': () => view(step: BackupStep.planChoice),
  });
}
