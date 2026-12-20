import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/backup/domain/entities/backup_status.dart';
import 'package:gym_tracker/features/backup/presentation/backup_card.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

Widget card(
  BackupStatus status, {
  VoidCallback? onOpen,
  VoidCallback? onRetry,
  VoidCallback? onTurnOff,
  VoidCallback? onSwapPlan,
  bool? photosBackup,
  ValueChanged<bool>? onPhotosBackupChanged,
}) => Scaffold(
  body: ListView(
    padding: const EdgeInsets.all(16),
    children: [
      BackupCardView(
        status: status,
        onOpen: onOpen ?? () {},
        onRetry: onRetry ?? () {},
        onTurnOff: onTurnOff ?? () {},
        onSwapPlan: onSwapPlan,
        photosBackup: photosBackup,
        onPhotosBackupChanged: onPhotosBackupChanged,
      ),
    ],
  ),
);

final _when = DateTime.utc(2026, 11, 12, 10, 30);

void main() {
  group('progress photos switch', () {
    final on = BackupStatus(state: BackupState.upToDate, lastSyncedAt: _when);

    testWidgets('not there when the body feature is off', (tester) async {
      await tester.pumpApp(card(on));
      expect(find.byKey(const Key('backup_photos_switch')), findsNothing);
    });

    testWidgets('off by default and reports the change', (tester) async {
      final changes = <bool>[];
      await tester.pumpApp(
        card(on, photosBackup: false, onPhotosBackupChanged: changes.add),
      );
      expect(find.text(l10nEn.bodyPhotosBackupTitle), findsOneWidget);
      expect(find.text(l10nEn.bodyPhotosBackupHelper), findsOneWidget);
      await tester.tap(find.byKey(const Key('backup_photos_switch')));
      expect(changes, [true]);
    });

    testWidgets('shows on when it is on', (tester) async {
      await tester.pumpApp(
        card(on, photosBackup: true, onPhotosBackupChanged: (_) {}),
      );
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });
  });

  group('notes in the card', () {
    testWidgets('up to date: Back up now runs the backup', (tester) async {
      var runs = 0;
      await tester.pumpApp(
        card(
          BackupStatus(state: BackupState.upToDate, lastSyncedAt: _when),
          onRetry: () => runs++,
        ),
      );
      await tester.tap(find.byKey(const Key('backup_now')));
      expect(runs, 1);
      expect(find.byKey(const Key('backup_retry')), findsNothing);
    });

    testWidgets('only notes waiting: the headline says notes', (tester) async {
      await tester.pumpApp(
        card(const BackupStatus(state: BackupState.waiting, notesPending: 2)),
      );
      expect(find.text(l10nEn.backupNotesWaiting(2)), findsOneWidget);
      expect(find.text(l10nEn.backupStatusWaiting(0)), findsNothing);
      expect(find.byKey(const Key('backup_retry')), findsOneWidget);
      expect(find.byKey(const Key('backup_now')), findsNothing);
    });

    testWidgets('workouts and notes waiting: a line each', (tester) async {
      await tester.pumpApp(
        card(
          const BackupStatus(
            state: BackupState.waiting,
            pending: 3,
            notesPending: 2,
          ),
        ),
      );
      expect(find.text(l10nEn.backupStatusWaiting(3)), findsOneWidget);
      expect(find.text(l10nEn.backupNotesWaiting(2)), findsOneWidget);
    });

    testWidgets('a refused note is said once', (tester) async {
      await tester.pumpApp(
        card(const BackupStatus(state: BackupState.failed, notesProblems: 1)),
      );
      expect(find.text(l10nEn.backupNotesFailed(1)), findsOneWidget);
    });
  });

  group(BackupCardView, () {
    testWidgets(
      'off: one row opens the sign-in, and says where the training is',
      (tester) async {
        var opened = 0;
        await tester.pumpApp(card(BackupStatus.off, onOpen: () => opened++));
        expect(find.text(l10nEn.backupStatusOff), findsOneWidget);
        await tester.tap(find.byKey(const Key('settings_backup')));
        expect(opened, 1);
      },
    );

    testWidgets('up to date: when, and that the phone keeps it too', (
      tester,
    ) async {
      await tester.pumpApp(
        card(BackupStatus(state: BackupState.upToDate, lastSyncedAt: _when)),
      );
      expect(find.text(l10nEn.backupStatusUpToDate), findsOneWidget);
      expect(find.textContaining('Nov 12, 2026'), findsOneWidget);
      expect(find.text(l10nEn.backupSafe), findsOneWidget);
    });

    testWidgets('waiting: how many, and a retry', (tester) async {
      var retried = 0;
      await tester.pumpApp(
        card(
          const BackupStatus(state: BackupState.waiting, pending: 3),
          onRetry: () => retried++,
        ),
      );
      expect(find.text(l10nEn.backupStatusWaiting(3)), findsOneWidget);
      await tester.tap(find.byKey(const Key('backup_retry')));
      expect(retried, 1);
    });

    testWidgets('failed: how many could not be backed up, safe on the phone', (
      tester,
    ) async {
      await tester.pumpApp(
        card(const BackupStatus(state: BackupState.failed, problems: 2)),
      );
      expect(find.text(l10nEn.backupStatusFailed(2)), findsOneWidget);
      expect(find.text(l10nEn.backupSafe), findsOneWidget);
    });

    testWidgets('the session ended: sign in again', (tester) async {
      var opened = 0;
      await tester.pumpApp(
        card(
          const BackupStatus(state: BackupState.signInAgain, pending: 1),
          onOpen: () => opened++,
        ),
      );
      await tester.tap(find.byKey(const Key('backup_sign_in_again')));
      expect(opened, 1);
    });

    testWidgets('the plan was changed on another phone: it says so', (
      tester,
    ) async {
      await tester.pumpApp(
        card(
          const BackupStatus(state: BackupState.upToDate, planConflict: true),
        ),
      );
      expect(find.byKey(const Key('backup_plan_conflict')), findsOneWidget);
    });

    testWidgets('turn off is always there once it is on', (tester) async {
      var off = 0;
      await tester.pumpApp(
        card(
          const BackupStatus(state: BackupState.upToDate),
          onTurnOff: () => off++,
        ),
      );
      await tester.tap(find.byKey(const Key('backup_turn_off')));
      expect(off, 1);
    });
  });

  testWidgets('the other plan: a button only while one is kept', (
    tester,
  ) async {
    var swapped = 0;
    await tester.pumpApp(
      card(
        const BackupStatus(state: BackupState.upToDate),
        onSwapPlan: () => swapped++,
      ),
    );
    await tester.tap(find.byKey(const Key('backup_swap_plan')));
    expect(swapped, 1);
    await tester.pumpApp(card(const BackupStatus(state: BackupState.upToDate)));
    expect(find.byKey(const Key('backup_swap_plan')), findsNothing);
  });

  group(BackupTurnOffSheet, () {
    testWidgets('three ways out, each pops its own answer', (tester) async {
      BackupTurnOff? answer;
      await tester.pumpApp(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const Key('open'),
              onPressed: () async => answer = await showModalBottomSheet(
                context: context,
                builder: (_) => const BackupTurnOffSheet(),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      for (final (key, want) in [
        ('backup_turn_off_keep', BackupTurnOff.keep),
        ('backup_turn_off_erase', BackupTurnOff.erase),
        ('backup_turn_off_cancel', null),
      ]) {
        await tester.tap(find.byKey(const Key('open')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        expect(answer, want);
        answer = BackupTurnOff.keep;
      }
    });
  });

  screensUiTests({
    'backup_card_photos': () => card(
      BackupStatus(state: BackupState.upToDate, lastSyncedAt: _when),
      photosBackup: true,
      onPhotosBackupChanged: (_) {},
    ),
    'backup_card_notes_waiting': () => card(
      BackupStatus(
        state: BackupState.waiting,
        pending: 3,
        notesPending: 2,
        notesProblems: 1,
        lastSyncedAt: _when,
      ),
    ),
    'backup_card_swap_plan': () => card(
      BackupStatus(state: BackupState.upToDate, lastSyncedAt: _when),
      onSwapPlan: () {},
    ),
    'backup_turn_off_sheet': () => const Scaffold(body: BackupTurnOffSheet()),
    'backup_card_off': () => card(BackupStatus.off),
    'backup_card_up_to_date': () =>
        card(BackupStatus(state: BackupState.upToDate, lastSyncedAt: _when)),
    'backup_card_waiting': () => card(
      BackupStatus(state: BackupState.waiting, pending: 7, lastSyncedAt: _when),
    ),
    'backup_card_failed': () =>
        card(const BackupStatus(state: BackupState.failed, problems: 2)),
    'backup_card_sign_in': () =>
        card(const BackupStatus(state: BackupState.signInAgain, pending: 4)),
    'backup_card_plan_conflict': () => card(
      BackupStatus(
        state: BackupState.upToDate,
        lastSyncedAt: _when,
        planConflict: true,
      ),
    ),
  });
}
