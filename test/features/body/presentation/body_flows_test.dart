import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/features/backup/data/in_memory_backup.dart';
import 'package:gym_tracker/features/backup/domain/entities/backup_status.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/body/data/body_share_asked_store.dart';
import 'package:gym_tracker/features/body/data/prefs_body_consent_store.dart';
import 'package:gym_tracker/features/body/data/prefs_body_photo_prefs.dart';
import 'package:gym_tracker/features/body/data/prefs_body_units_store.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_page.dart';
import 'package:gym_tracker/features/body/presentation/body_privacy_page.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/body/presentation/body_view.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/presentation/joined_view.dart';
import 'package:gym_tracker/features/gym/presentation/profile_view.dart';
import 'package:gym_tracker/features/settings/presentation/settings_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_page.dart';
import 'package:gym_tracker/features/workout/presentation/progress_view.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../helpers/gym_app.dart';
import '../../../helpers/gym_fakes.dart';
import '../../../helpers/memory_body.dart';
import '../../../helpers/pump_app.dart';

class _On extends BodyFlag {
  @override
  bool build() => true;
}

class _Off extends BodyFlag {
  @override
  bool build() => false;
}

class _BackupFlag extends TrainingBackupFlag {
  new({required this.on});

  final bool on;

  @override
  bool build() => on;
}

class _BackupOff extends BackupStatusController {
  @override
  BackupStatus build() => BackupStatus.off;
}

void main() {
  late MemoryBodyRepository repo;
  late MemoryBodyQueue queue;
  late MemoryBodyRemote remote;
  late InMemoryBodyUnitsStore units;
  late InMemoryBodyShareAskedStore asked;
  late MemoryBodyConsentRemote consent;
  late InMemoryBodyConsentStore consentStore;

  setUp(() {
    consent = MemoryBodyConsentRemote();
    consentStore = InMemoryBodyConsentStore();
    repo = MemoryBodyRepository();
    queue = MemoryBodyQueue();
    remote = MemoryBodyRemote();
    units = InMemoryBodyUnitsStore();
    asked = InMemoryBodyShareAskedStore();
    PackageInfo.setMockInitialValues(
      appName: 'app',
      packageName: 'com.example.app',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  tearDown(FeatureFlags.overrides.clear);

  List<Override> overrides({bool on = true}) => [
    bodyEnabledProvider.overrideWith(() => on ? _On() : _Off()),
    bodyRepositoryProvider.overrideWithValue(repo),
    bodyQueueProvider.overrideWithValue(queue),
    bodyRemoteProvider.overrideWithValue(remote),
    bodyConsentRemoteProvider.overrideWithValue(consent),
    bodyConsentStoreProvider.overrideWithValue(consentStore),
    bodyUnitsStoreProvider.overrideWithValue(units),
    bodyShareAskedStoreProvider.overrideWithValue(asked),
    bodySyncProvider.overrideWith(FakeBodySync.new),
  ];

  BodyEntry weigh(int daysAgo, double kg) {
    final t = DateTime.now().toUtc().subtract(Duration(days: daysAgo));
    final e = BodyEntry(
      id: 'w$daysAgo',
      measuredAt: t,
      values: {BodyMetric.weight: kg},
      createdAt: t,
      updatedAt: t,
    );
    repo.entries[e.id] = e;
    return e;
  }

  group('the /body route', () {
    testWidgets('flag off: the link opens the home screen', (tester) async {
      FeatureFlags.overrides[Flags.bodyProgress] = false;
      final app = GymApp();
      await app.pump(tester, overrides: overrides(on: false), at: '/body');
      expect(find.byType(BodyView), findsNothing);
      expect(find.byType(NextWorkoutPage), findsOneWidget);
    });

    testWidgets('flag on: the Body screen opens, empty at first', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      final app = GymApp();
      await app.pump(tester, overrides: overrides(), at: '/body');
      expect(find.byType(BodyView), findsOneWidget);
      expect(find.text(l10nEn.bodyEmptyTitle), findsOneWidget);
    });
  });

  group('only on this phone', () {
    const banner = Key('body_only_phone_banner');

    Future<void> openBody(WidgetTester tester, {bool flag = true}) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      weigh(1, 81);
      final app = GymApp();
      await app.pump(
        tester,
        overrides: [
          ...overrides(),
          trainingBackupEnabledProvider.overrideWith(
            () => _BackupFlag(on: flag),
          ),
          backupStatusProvider.overrideWith(_BackupOff.new),
        ],
        at: '/body',
      );
    }

    testWidgets('backup off: offered, and gone once it is on', (tester) async {
      await openBody(tester);
      expect(find.byKey(banner), findsOneWidget);
      ProviderScope.containerOf(tester.element(find.byType(BodyView)))
          .read(backupStatusProvider.notifier)
          .update(const BackupStatus(state: BackupState.upToDate));
      await tester.pumpAndSettle();
      expect(find.byKey(banner), findsNothing);
    });

    testWidgets('no backup to offer: nothing', (tester) async {
      await openBody(tester, flag: false);
      expect(find.byKey(banner), findsNothing);
    });

    testWidgets('shared with a gym: the account has them', (tester) async {
      const share = BodyShare(membershipId: 'm1', photos: false);
      queue.shares = [share];
      remote.shares.add(share);
      await openBody(tester);
      expect(find.byType(BodyView), findsOneWidget);
      expect(find.byKey(banner), findsNothing);
    });
  });

  group('Progress → Body card', () {
    testWidgets('flag off: no card', (tester) async {
      final app = GymApp();
      await app.pump(tester, overrides: overrides(on: false), at: '/progress');
      expect(find.byType(ProgressView), findsOneWidget);
      expect(find.byKey(const Key('body_card')), findsNothing);
    });

    testWidgets('flag on, no weight yet: an invitation that opens Body', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      final app = GymApp();
      await app.pump(tester, overrides: overrides(), at: '/progress');
      expect(find.text(l10nEn.bodyCardEmpty), findsOneWidget);
      await tester.tap(find.byKey(const Key('body_card')));
      await tester.pumpAndSettle();
      expect(find.byType(BodyView), findsOneWidget);
    });

    testWidgets('flag on with weights: the latest and the change', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      weigh(20, 83);
      weigh(1, 81.6);
      final app = GymApp();
      await app.pump(tester, overrides: overrides(), at: '/progress');
      expect(find.textContaining('81.6'), findsOneWidget);
      expect(find.textContaining('1.4'), findsOneWidget);
      expect(find.textContaining('in 30 days'), findsOneWidget);
    });
  });

  group('settings: body units', () {
    testWidgets('flag on: switching to lb · in is kept', (tester) async {
      final app = GymApp();
      await app.pump(tester, overrides: overrides(), at: '/settings');
      expect(find.byType(SettingsView), findsOneWidget);
      final row = find.byKey(const Key('settings_body_units'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_body_units_imperial')));
      await tester.pumpAndSettle();
      expect(units.system, BodyUnitSystem.imperial);
    });

    testWidgets('flag off: no units row', (tester) async {
      final app = GymApp();
      await app.pump(tester, overrides: overrides(on: false), at: '/settings');
      expect(find.byKey(const Key('settings_body_units')), findsNothing);
    });
  });

  group('the gym profile share card', () {
    GymApp signedIn({GymRole role = GymRole.trainee}) {
      final app = GymApp(session: anonymousSession);
      app.local.memberships = [member(role: role)];
      app.gyms.membershipsResult = Success([member(role: role)]);
      return app;
    }

    testWidgets('flag off: no share card', (tester) async {
      final app = signedIn();
      await app.pump(tester, overrides: overrides(on: false), at: '/profile');
      expect(find.byType(ProfileView), findsOneWidget);
      expect(find.byKey(const Key('profile_body_share_m1')), findsNothing);
    });

    testWidgets('flag on: the switch shares with the gym, and back', (
      tester,
    ) async {
      final app = signedIn();
      await app.pump(tester, overrides: overrides(), at: '/profile');
      expect(find.byKey(const Key('profile_body_share_m1')), findsOneWidget);
      expect(
        find.text('Let Iron House see and add your measurements'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('body_share_switch')));
      await tester.pumpAndSettle();
      expect(remote.calls.single, (id: 'm1', on: true, photos: false));
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
      await tester.tap(find.byKey(const Key('body_share_switch')));
      await tester.pumpAndSettle();
      expect(remote.calls.last.on, isFalse);
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
    });

    testWidgets('offline: the switch goes back and says why', (tester) async {
      final app = signedIn();
      remote.failWith = const NetworkFailure();
      await app.pump(tester, overrides: overrides(), at: '/profile');
      await tester.tap(find.byKey(const Key('body_share_switch')));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
      AppToast.dismiss();
    });

    testWidgets('a captain has nobody to share with', (tester) async {
      final app = signedIn(role: GymRole.captain);
      await app.pump(tester, overrides: overrides(), at: '/profile');
      expect(find.byKey(const Key('profile_body_share_m1')), findsNothing);
    });
  });

  group('the question after joining', () {
    Future<void> join(WidgetTester tester, GymApp app) async {
      await app.pump(tester, overrides: overrides(), at: '/join');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('join_code')),
          matching: find.byType(TextField),
        ),
        'k7m2qx',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('join_submit')));
      await tester.pumpAndSettle();
    }

    testWidgets('Share turns sharing on and is never asked again', (
      tester,
    ) async {
      final app = GymApp(withPlan: false);
      app.gyms.redeemResult = Success(joinedGym());
      await join(tester, app);
      expect(find.byType(JoinedView), findsOneWidget);
      expect(find.text(l10nEn.bodyShareQuestionTitle), findsOneWidget);
      expect(
        find.text(
          'Iron House can see your weight, body fat and tape measurements, '
          'and add your InBody results for you. Photos are not shared.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('body_share_yes')));
      await tester.pumpAndSettle();
      expect(remote.calls.single, (id: 'm1', on: true, photos: false));
      expect(asked.wasAsked('m1'), isTrue);
    });

    testWidgets('Not now shares nothing', (tester) async {
      final app = GymApp(withPlan: false);
      app.gyms.redeemResult = Success(joinedGym());
      await join(tester, app);
      await tester.tap(find.byKey(const Key('body_share_not_now')));
      await tester.pumpAndSettle();
      expect(remote.calls, isEmpty);
      expect(asked.wasAsked('m1'), isTrue);
    });

    testWidgets('already asked for this membership: no question', (
      tester,
    ) async {
      asked.asked.add('m1');
      final app = GymApp(withPlan: false);
      app.gyms.redeemResult = Success(joinedGym());
      await join(tester, app);
      expect(find.byType(JoinedView), findsOneWidget);
      expect(find.text(l10nEn.bodyShareQuestionTitle), findsNothing);
    });

    testWidgets('a captain is not asked', (tester) async {
      final app = GymApp(withPlan: false);
      app.gyms.redeemResult = Success(joinedGym(role: GymRole.captain));
      await join(tester, app);
      expect(find.byType(JoinedView), findsOneWidget);
      expect(find.text(l10nEn.bodyShareQuestionTitle), findsNothing);
      expect(asked.wasAsked('m1'), isFalse);
    });

    testWidgets('flag off: no question', (tester) async {
      final app = GymApp(withPlan: false);
      app.gyms.redeemResult = Success(joinedGym());
      await app.pump(tester, overrides: overrides(on: false), at: '/join');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('join_code')),
          matching: find.byType(TextField),
        ),
        'k7m2qx',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('join_submit')));
      await tester.pumpAndSettle();
      expect(find.byType(JoinedView), findsOneWidget);
      expect(find.text(l10nEn.bodyShareQuestionTitle), findsNothing);
    });
  });

  group('consent', () {
    const line = Key('body_consent_line');

    GymApp trainee() {
      final app = GymApp(session: anonymousSession);
      app.local.memberships = [member()];
      app.gyms.membershipsResult = Success([member()]);
      return app;
    }

    List<Override> backup({required bool on}) => [
      ...overrides(),
      backupSettingsProvider.overrideWithValue(
        InMemoryBackupSettings(enabled: on),
      ),
      trainingBackupEnabledProvider.overrideWith(() => _BackupFlag(on: true)),
    ];

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> notNow(WidgetTester tester) =>
        tap(tester, find.byKey(const Key('body_consent_not_now')));

    Future<void> agree(WidgetTester tester, {bool photos = false}) async {
      await tap(tester, find.byKey(const Key('body_consent_body')));
      if (photos) {
        await tap(tester, find.byKey(const Key('body_consent_photos')));
      }
      await tap(tester, find.byKey(const Key('body_consent_age')));
      await tap(tester, find.byKey(const Key('body_consent_agree')));
    }

    testWidgets('a share asks first; Not now leaves it off', (tester) async {
      consent = MemoryBodyConsentRemote.unanswered();
      await trainee().pump(tester, overrides: overrides(), at: '/profile');
      await tap(tester, find.byKey(const Key('body_share_switch')));
      expect(find.byType(BodyConsentPage), findsOneWidget);
      await notNow(tester);
      expect(remote.calls, isEmpty);
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
      await tap(tester, find.byKey(const Key('body_share_switch')));
      await agree(tester);
      expect(remote.calls.single, (id: 'm1', on: true, photos: false));
    });

    testWidgets('the question after joining asks for consent too', (
      tester,
    ) async {
      consent = MemoryBodyConsentRemote.unanswered();
      final app = GymApp(withPlan: false, session: anonymousSession);
      app.gyms.redeemResult = Success(joinedGym());
      await app.pump(tester, overrides: overrides(), at: '/join');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('join_code')),
          matching: find.byType(TextField),
        ),
        'k7m2qx',
      );
      await tester.pump();
      await tap(tester, find.byKey(const Key('join_submit')));
      await tap(tester, find.byKey(const Key('body_share_yes')));
      expect(find.byType(BodyConsentPage), findsOneWidget);
      await notNow(tester);
      expect(remote.calls, isEmpty);
    });

    testWidgets('photo backup asks for photos', (tester) async {
      consent = MemoryBodyConsentRemote.unanswered();
      final prefs = InMemoryBodyPhotoPrefs();
      await trainee().pump(
        tester,
        overrides: [
          ...backup(on: true),
          bodyPhotoPrefsProvider.overrideWithValue(prefs),
        ],
        at: '/settings',
      );
      final toggle = find.byKey(const Key('backup_photos_switch'));
      await tap(tester, toggle);
      await notNow(tester);
      expect(prefs.backupOn, isFalse);
      await tap(tester, toggle);
      await agree(tester, photos: true);
      expect(prefs.backupOn, isTrue);
    });

    testWidgets('saving with backup on asks once, then shows the line', (
      tester,
    ) async {
      consent = MemoryBodyConsentRemote.unanswered();
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      await trainee().pump(tester, overrides: backup(on: true), at: '/body');
      expect(find.byType(BodyConsentPage), findsNothing);

      Future<void> save(String kg) async {
        await tap(tester, find.byKey(const Key('body_add_button')));
        await tester.enterText(find.byKey(const Key('body_field_weight')), kg);
        await tester.pump();
        await tap(tester, find.byKey(const Key('body_save')));
      }

      await save('81.5');
      expect(find.byType(BodyConsentPage), findsOneWidget);
      await notNow(tester);
      expect(find.byKey(line), findsOneWidget);
      await save('81');
      expect(find.byType(BodyConsentPage), findsNothing);
      await tap(tester, find.byKey(const Key('body_consent_review')));
      await agree(tester);
      expect(find.byKey(line), findsNothing);
    });

    testWidgets('data on the account: asked at most once a day', (
      tester,
    ) async {
      consent = MemoryBodyConsentRemote.unanswered(entries: 2);
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      await trainee().pump(tester, overrides: overrides(), at: '/body');
      expect(find.byType(BodyConsentPage), findsOneWidget);
      expect(find.byKey(const Key('body_consent_delete')), findsOneWidget);
      await notNow(tester);
      await trainee().pump(tester, overrides: overrides(), at: '/body');
      expect(find.byType(BodyConsentPage), findsNothing);
      consentStore.askedExistingAt = DateTime.now().subtract(
        const Duration(days: 2),
      );
      await trainee().pump(tester, overrides: overrides(), at: '/body');
      expect(find.byType(BodyConsentPage), findsOneWidget);
    });

    testWidgets('Settings has the row only when signed in', (tester) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      await trainee().pump(tester, overrides: overrides(), at: '/settings');
      await tap(tester, find.byKey(const Key('settings_body_privacy')));
      expect(find.byType(BodyPrivacyPage), findsOneWidget);
      await GymApp().pump(tester, overrides: overrides(), at: '/settings');
      expect(find.byKey(const Key('settings_body_privacy')), findsNothing);
    });
  });
}
