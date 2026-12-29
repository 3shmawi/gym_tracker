import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/bootstrap.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/notifications/rest_timer_channel.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/router/not_found_page.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/announcements/data/prefs_announcements_seen.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_providers.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_view.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sign_in_view.dart';
import 'package:gym_tracker/features/body/data/in_memory_body_photo_files.dart';
import 'package:gym_tracker/features/body/data/prefs_body_consent_store.dart';
import 'package:gym_tracker/features/body/presentation/body_page.dart';
import 'package:gym_tracker/features/body/presentation/body_photos_page.dart';
import 'package:gym_tracker/features/body/presentation/body_privacy_page.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/gym/data/in_memory_coach_message_store.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_view.dart'
    as coach;
import 'package:gym_tracker/features/gym/presentation/coach_messages_view.dart';
import 'package:gym_tracker/features/gym/presentation/delete_account_view.dart';
import 'package:gym_tracker/features/gym/presentation/join_page.dart';
import 'package:gym_tracker/features/gym/presentation/join_submit.dart';
import 'package:gym_tracker/features/gym/presentation/joined_view.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';
import 'package:gym_tracker/features/gym/presentation/profile_view.dart';
import 'package:gym_tracker/features/gym/presentation/scanner_view.dart';
import 'package:gym_tracker/features/gym/presentation/welcome_view.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_view.dart';
import 'package:gym_tracker/features/gym_card/presentation/checkin_view.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_card/presentation/link_view.dart';
import 'package:gym_tracker/features/gym_requests/presentation/gym_requests_providers.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_view.dart';
import 'package:gym_tracker/features/move/domain/entities/move_exercise.dart';
import 'package:gym_tracker/features/move/domain/entities/round.dart';
import 'package:gym_tracker/features/move/domain/repositories/pose_source.dart';
import 'package:gym_tracker/features/move/presentation/move_check_page.dart';
import 'package:gym_tracker/features/move/presentation/move_pages.dart';
import 'package:gym_tracker/features/notes/presentation/notes_page.dart';
import 'package:gym_tracker/features/notes/presentation/notes_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_page.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_targets_page.dart';
import 'package:gym_tracker/features/settings/data/repositories/shared_prefs_settings_repository.dart';
import 'package:gym_tracker/features/settings/presentation/settings_controller.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/services/rest_alarm.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_page.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_view.dart';
import 'package:gym_tracker/features/workout/presentation/exercise_history_page.dart';
import 'package:gym_tracker/features/workout/presentation/exercise_history_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_page.dart';
import 'package:gym_tracker/features/workout/presentation/plan_day_page.dart';
import 'package:gym_tracker/features/workout/presentation/plan_exercise_page.dart';
import 'package:gym_tracker/features/workout/presentation/plan_page.dart';
import 'package:gym_tracker/features/workout/presentation/progress_page.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/announcements/fakes.dart'
    show FakeAnnouncementsRepository, news;
import '../features/gym_card/fakes.dart';
import '../features/gym_requests/fakes.dart' show FakeGymRequestsRepository;
import '../helpers/fake_rest_alarm.dart';
import '../helpers/fake_rest_timer.dart';
import '../helpers/gym_app.dart';
import '../helpers/gym_fakes.dart' show anonymousSession, coachMember, member;
import '../helpers/memory_body.dart';
import '../helpers/memory_notes.dart';
import '../helpers/memory_nutrition.dart';
import '../helpers/message_fakes.dart';
import '../helpers/pump_app.dart' show l10nEn;

/// Deep links are untrusted input: unknown or crafted paths must land on a
/// safe screen, never crash or open something unexpected.
void main() {
  Future<void> pumpRouter(
    WidgetTester tester, {
    List<Override> extraOverrides = const [],
  }) async {
    tester.view
      ..physicalSize = const Size(1125, 2436)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workoutRepositoryProvider.overrideWithValue(
            LocalWorkoutRepository(prefs),
          ),
          settingsRepositoryProvider.overrideWithValue(
            SharedPrefsSettingsRepository(prefs),
          ),
          ...extraOverrides,
        ],
        child: AppUi.testWrap(
          AppScreenScale(
            builder: (context) => MaterialApp.router(
              routerConfig: appRouter,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('unknown and crafted paths show the not-found page', (
    tester,
  ) async {
    await pumpRouter(tester);

    for (final path in [
      '/does-not-exist',
      '/settings/../../etc/passwd',
      '/%2e%2e/admin',
    ]) {
      appRouter.go(path);
      await tester.pumpAndSettle();
      expect(find.byType(NotFoundPage), findsOneWidget, reason: path);
    }
  });

  group('/join with the gym_join flag off (the default)', () {
    testWidgets('/join and /join/<code> open home and read nothing', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final path in [
        '/join',
        '/join/abc',
        '/join/K7M2QX',
        '/join/K7M2QXHJ',
        '/join/requested',
        '/join/%3Cscript%3Ealert(1)%3C%2Fscript%3E',
        "/join/'; drop table plans;--",
        '/join/${'x' * 5000}',
        '/join/abc?redirect=https://evil.example.com',
        '/join/abc?plan=delete&day=-1',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
        expect(find.byType(JoinPage), findsNothing, reason: path);
      }
    });

    testWidgets('look-alike and extra paths are not found', (tester) async {
      await pumpRouter(tester);
      for (final path in ['/joinx/abc', '/join/abc/def', '/join/K7M2QX/x']) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NotFoundPage), findsOneWidget, reason: path);
      }
    });
  });

  group('/join with the gym_join flag on', () {
    var submits = <InviteCode>[];

    setUp(() {
      submits = [];
      FeatureFlags.overrides[Flags.gymJoin] = true;
    });
    tearDown(FeatureFlags.overrides.clear);

    Future<void> pump(WidgetTester tester) => pumpRouter(
      tester,
      extraOverrides: [
        joinSubmitProvider.overrideWithValue(
          (code, via) async => submits.add(code),
        ),
      ],
    );

    String typed(WidgetTester tester) => tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(const Key('join_code')),
            matching: find.byType(TextField),
          ),
        )
        .controller!
        .text;

    String message(WidgetTester tester) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const Key('join_message')),
            matching: find.byType(Text),
            matchRoot: true,
          ),
        )
        .data!;

    testWidgets('a valid code from a link only fills the field', (
      tester,
    ) async {
      await pump(tester);
      for (final path in [
        '/join/K7M2QX',
        '/join/k7m2qx',
        '/join/%4B7M2QX',
        '/join/K7M2QX?redirect=https://evil.example.com',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(JoinPage), findsOneWidget, reason: path);
        expect(typed(tester), 'K7M2QX', reason: path);
      }
      expect(submits, isEmpty, reason: 'a link must never join by itself');
    });

    testWidgets('a link cannot sign in; only a tap on Join does', (
      tester,
    ) async {
      await pump(tester);
      appRouter.go('/join/K7M2QX');
      await tester.pumpAndSettle();
      // Time passes and the app is backgrounded: still nothing.
      await tester.pump(const Duration(minutes: 5));
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pumpAndSettle();
      expect(submits, isEmpty);

      await tester.tap(find.byKey(const Key('join_submit')));
      await tester.pumpAndSettle();
      expect(submits.map((c) => c.value), ['K7M2QX']);
    });

    testWidgets('hostile codes show an empty field and an error, never join', (
      tester,
    ) async {
      await pump(tester);
      for (final path in [
        '/join/abc',
        '/join/ABC230', // 0 is not in the alphabet
        '/join/ABC23', // too short
        '/join/ABC2345', // too long
        '/join/%3Cscript%3Ealert(1)%3C%2Fscript%3E',
        "/join/'; drop table plans;--",
        '/join/${'x' * 5000}',
        '/join/%C3%9F%C5%BF%EF%BC%A1%EF%BC%A2%EF%BC%A3%EF%BC%94', // ß ſ Ａ…
        '/join/javascript:alert(1)',
        '/join/https:%2F%2Fevil.example',
        '/join/%00ABC23',
        '/join/abc?redirect=https://evil.example.com',
        '/join/abc?plan=delete&day=-1',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(JoinPage), findsOneWidget, reason: path);
        expect(typed(tester), isEmpty, reason: path);
        expect(message(tester), l10nEn.joinLinkIncomplete, reason: path);
        // Still on the join screen: a query parameter cannot redirect it.
        expect(
          appRouter.routeInformationProvider.value.uri.path,
          startsWith('/join'),
          reason: path,
        );
      }
      expect(submits, isEmpty);
    });

    testWidgets('a bare /join opens the screen empty, a query is ignored', (
      tester,
    ) async {
      await pump(tester);
      for (final path in ['/join', '/join?c=K7M2QX', '/join?code=K7M2QX']) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(find.byType(JoinPage), findsOneWidget, reason: path);
        expect(typed(tester), isEmpty, reason: path);
        expect(
          message(tester),
          l10nEn.joinHint,
          reason: 'not an error: nothing was wrong with the link',
        );
      }
      expect(submits, isEmpty);
    });

    testWidgets('extra segments and look-alikes are still not found', (
      tester,
    ) async {
      await pump(tester);
      for (final path in [
        '/join/K7M2QX/extra',
        '/joinx/K7M2QX',
        '/join/K7M2QX/',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        if (path == '/join/K7M2QX/') {
          // A trailing slash is the same link.
          expect(typed(tester), 'K7M2QX');
        } else {
          expect(find.byType(NotFoundPage), findsOneWidget, reason: path);
        }
      }
    });

    testWidgets('without a submit handler Join stays off after a link', (
      tester,
    ) async {
      await pumpRouter(
        tester,
        extraOverrides: [joinSubmitProvider.overrideWithValue(null)],
      );
      appRouter.go('/join/K7M2QX');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('join_not_ready')), findsOneWidget);
    });
  });

  group('/join/<8 letters> (a coach link)', () {
    var submits = <InviteCode>[];

    setUp(() {
      submits = [];
      Dependencies.flagCache = InMemoryFlagCache();
      FeatureFlags.overrides[Flags.gymJoin] = true;
    });
    tearDown(FeatureFlags.overrides.clear);

    Future<void> pump(WidgetTester tester, {required bool coaching}) async {
      FeatureFlags.overrides[Flags.onlineCoaching] = coaching;
      await pumpRouter(
        tester,
        extraOverrides: [
          joinSubmitProvider.overrideWithValue(
            (code, via) async => submits.add(code),
          ),
        ],
      );
    }

    String typed(WidgetTester tester) => tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(const Key('join_code')),
            matching: find.byType(TextField),
          ),
        )
        .controller!
        .text;

    testWidgets('with online coaching on a valid link only fills the field', (
      tester,
    ) async {
      await pump(tester, coaching: true);
      for (final path in [
        '/join/K7M2QXHJ',
        '/join/k7m2qxhj',
        '/join/K7M2QXHJ?redirect=https://evil.example.com',
        '/join/K7M2QXHJ/',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(JoinPage), findsOneWidget, reason: path);
        expect(typed(tester), 'K7M2QXHJ', reason: path);
      }
      expect(submits, isEmpty, reason: 'a link must never join by itself');
    });

    testWidgets('with online coaching off it is not a code: empty field', (
      tester,
    ) async {
      await pump(tester, coaching: false);
      appRouter.go('/join/K7M2QXHJ');
      await tester.pumpAndSettle();
      expect(find.byType(JoinPage), findsOneWidget);
      expect(typed(tester), isEmpty);
      expect(submits, isEmpty);
    });

    testWidgets(
      '7 and 9 letters, look-alikes, traversal and junk are refused',
      (tester) async {
        await pump(tester, coaching: true);
        for (final path in [
          '/join/K7M2QXH', // 7
          '/join/K7M2QXHJK', // 9
          '/join/K7M2QXH0', // 0 is not in the alphabet
          '/join/K7M2QXHI', // I is not
          '/join/K7M2QXHO', // O is not
          '/join/K7M2QXH1', // 1 is not
          '/join/..%2F..%2Fetc%2Fpasswd',
          '/join/%2e%2e%2fK7M2QXHJ',
          '/join/K7M2QXHJ%00',
          '/join/K7M2QXHJ;drop',
          '/join/K7M2QXHJ%20K7M2QXHJ',
          '/join/%EF%BC%AB7M2QXHJ', // fullwidth K
          '/join/K7M2QXHJ?plan=delete&day=-1',
        ]) {
          appRouter.go(path);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: path);
          if (path.endsWith('plan=delete&day=-1')) {
            expect(typed(tester), 'K7M2QXHJ', reason: 'junk query is ignored');
          } else {
            expect(typed(tester), isEmpty, reason: path);
          }
        }
        expect(submits, isEmpty);
      },
    );

    testWidgets('/join/requested without a request goes home, not to a code', (
      tester,
    ) async {
      await pump(tester, coaching: true);
      for (final path in ['/join/requested', '/join/requested?code=K7M2QXHJ']) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
      }
      expect(submits, isEmpty);
    });
  });

  group('backup screen', () {
    const paths = [
      '/backup',
      '/backup?email=a@b.c&code=123456',
      '/backup#code=123456',
      '/backup/',
      '/backup/extra',
      '/BACKUP',
    ];

    testWidgets('with the flag off every path opens home', (tester) async {
      final app = GymApp();
      await app.pump(tester);
      FeatureFlags.overrides[Flags.trainingBackup] = false;
      for (final path in paths) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(BackupSignInView), findsNothing, reason: path);
      }
      expect(app.account.codesSentTo, isEmpty);
    });

    testWidgets(
      'with it on, only /backup opens it; a link sends and fills in nothing',
      (tester) async {
        final app = GymApp();
        await app.pump(tester);
        FeatureFlags.overrides[Flags.trainingBackup] = true;
        for (final path in [
          '/backup',
          '/backup?email=a@b.c&code=123456',
          '/backup#code=123456',
        ]) {
          appRouter.go(path);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: path);
          expect(find.byType(BackupSignInView), findsOneWidget, reason: path);
          // Nothing from the address reached the form or the server.
          expect(find.text('a@b.c'), findsNothing, reason: path);
          appRouter.go('/');
          await tester.pumpAndSettle();
        }
        expect(app.account.codesSentTo, isEmpty);
        expect(app.account.codesTried, isEmpty);
        for (final path in ['/backup/extra', '/BACKUP']) {
          appRouter.go(path);
          await tester.pumpAndSettle();
          expect(find.byType(BackupSignInView), findsNothing, reason: path);
        }
      },
    );
  });

  group('gym account screens', () {
    const accountPaths = ['/profile', '/profile/delete'];
    const joinPaths = ['/join/scan', '/join/joined', '/welcome'];

    testWidgets('with the flag off every one of them opens home', (
      tester,
    ) async {
      final app = GymApp(flagOn: false, session: anonymousSession);
      await app.pump(tester);
      for (final path in [...accountPaths, ...joinPaths]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
      }
      expect(app.gyms.redeemed, isEmpty);
    });

    testWidgets('signed-out people never reach the account screens', (
      tester,
    ) async {
      final app = GymApp();
      await app.pump(tester);
      for (final path in [
        ...accountPaths,
        '/profile?redirect=https://evil.example.com',
        '/profile/delete?confirm=delete',
        '/profile/',
        '/profile/delete/',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(ProfileView), findsNothing, reason: path);
        expect(find.byType(DeleteAccountView), findsNothing, reason: path);
        expect(find.byType(WelcomeView), findsOneWidget, reason: path);
      }
      expect(app.account.deletes, 0, reason: 'a link never deletes anything');
    });

    testWidgets('signed-in people reach them; a link changes nothing', (
      tester,
    ) async {
      final app = GymApp(session: anonymousSession);
      await app.pump(tester);
      appRouter.go('/profile');
      await tester.pumpAndSettle();
      expect(find.byType(ProfileView), findsOneWidget);
      appRouter.go('/profile/delete?confirm=delete&eraseLocal=true');
      await tester.pumpAndSettle();
      expect(find.byType(DeleteAccountView), findsOneWidget);
      expect(app.account.deletes, 0, reason: 'only the button deletes');
      expect(app.account.signOuts, 0);
    });

    testWidgets('/join/joined without a join goes home, never crashes', (
      tester,
    ) async {
      final app = GymApp();
      await app.pump(tester);
      appRouter.go('/join/joined');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(JoinedView), findsNothing);
      expect(find.byType(NextWorkoutPage), findsOneWidget);
    });

    testWidgets('the scanner screen reads nothing from its address', (
      tester,
    ) async {
      final app = GymApp();
      await app.pump(tester);
      for (final path in [
        '/join/scan',
        '/join/scan?c=K7M2QX',
        '/join/scan?code=K7M2QX&auto=true',
        '/join/scan#K7M2QX',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(ScannerView), findsOneWidget, reason: path);
      }
      expect(app.gyms.redeemed, isEmpty);
    });

    testWidgets('"scan" and "joined" are routes, never codes', (tester) async {
      final app = GymApp();
      await app.pump(tester);
      appRouter.go('/join/scan');
      await tester.pumpAndSettle();
      expect(find.byType(JoinPage), findsNothing);
      // Paths are case sensitive: "SCAN" is only a (wrong) code.
      appRouter.go('/join/SCAN');
      await tester.pumpAndSettle();
      expect(find.byType(ScannerView), findsNothing);
      expect(find.byType(JoinPage), findsOneWidget);
      expect(app.gyms.redeemed, isEmpty);
    });

    testWidgets('look-alike and extra paths are not found', (tester) async {
      final app = GymApp(session: anonymousSession);
      await app.pump(tester);
      for (final path in [
        '/gym',
        '/profile/delete/now',
        '/profile/other',
        '/welcome/x',
        '/join/scan/x',
        '/join/joined/x',
        '/account',
        '/delete-account',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NotFoundPage), findsOneWidget, reason: path);
      }
    });

    testWidgets('a link cannot fake a session or a join result', (
      tester,
    ) async {
      final app = GymApp();
      await app.pump(tester);
      for (final path in [
        '/join/joined?gym=Evil&role=owner',
        '/join/joined?membership=m1',
        '/profile?session=abc&role=owner',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(find.byType(JoinedView), findsNothing, reason: path);
        expect(find.byType(ProfileView), findsNothing, reason: path);
      }
      expect(app.local.workspace, const SoloWorkspace());
    });
  });

  testWidgets('query parameters cannot redirect the app', (tester) async {
    await pumpRouter(tester);

    appRouter.go('/?redirect=https://evil.example.com');
    await tester.pumpAndSettle();

    expect(find.byType(NextWorkoutPage), findsOneWidget);
  });

  testWidgets('/workout with no workout in progress is safe', (tester) async {
    await pumpRouter(tester);
    for (final path in [
      '/workout',
      '/workout?day=999',
      '/workout?day=-1&sets=%3Cscript%3E',
      '/workout/../settings',
    ]) {
      appRouter.go(path);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: path);
      if (path.startsWith('/workout?') || path == '/workout') {
        expect(find.byType(ActiveWorkoutPage), findsOneWidget, reason: path);
        expect(find.byKey(const Key('workout_go_home')), findsOneWidget);
      }
    }
  });

  testWidgets('leaving an empty /workout goes home', (tester) async {
    await pumpRouter(tester);
    appRouter.go('/workout');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workout_go_home')));
    await tester.pumpAndSettle();
    expect(find.byType(NextWorkoutPage), findsOneWidget);
    expect(find.byType(ActiveWorkoutView), findsNothing);
  });

  testWidgets('/progress opens with no plan and no history', (tester) async {
    await pumpRouter(tester);
    appRouter.go('/progress?redirect=https://evil.example.com');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(ProgressPage), findsOneWidget);
  });

  testWidgets('/progress/<id>: unknown or crafted ids are safe', (
    tester,
  ) async {
    await pumpRouter(tester);
    for (final id in [
      'not_an_exercise',
      '%3Cscript%3Ealert(1)%3C%2Fscript%3E',
      "x'%3B%20DROP%20TABLE%20s%3B--",
      'a' * 2000,
      '%F0%9F%92%A5',
    ]) {
      appRouter.go('/progress/$id');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: id);
      expect(find.byType(ExerciseHistoryPage), findsOneWidget, reason: id);
      expect(find.byType(ExerciseHistoryView), findsOneWidget, reason: id);
    }
  });

  testWidgets('/progress/<id> with extra segments is not found', (
    tester,
  ) async {
    await pumpRouter(tester);
    appRouter.go('/progress/flat_db_press/../../settings/x');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('/notes', () {
    tearDown(() => FeatureFlags.overrides.remove(Flags.notes));
    const hostile = [
      '/notes',
      '/notes?compose=1',
      '/notes?exercise=flat_db_press',
      '/notes?exercise=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
      "/notes?exercise=x'%3B%20DROP%20TABLE%20notes%3B--",
      '/notes?exercise=../../settings',
      '/notes?compose=1&redirect=https://evil.example.com',
    ];

    testWidgets('flag off (the default): every /notes link opens home', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
        expect(find.byType(NotesPage), findsNothing, reason: path);
      }
    });

    testWidgets('flag on: crafted query values only ever show the thread', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.notes] = true;
      await pumpRouter(
        tester,
        extraOverrides: [
          notesRepositoryProvider.overrideWithValue(MemoryNotesRepository()),
        ],
      );
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NotesPage), findsOneWidget, reason: path);
      }
      // A bad exercise id is dropped, not used.
      expect(
        NotesPage.fromQuery(const {'exercise': '../../settings'}).exerciseId,
        isNull,
      );
      expect(
        NotesPage.fromQuery(const {'exercise': 'flat_db_press'}).exerciseId,
        'flat_db_press',
      );
    });

    testWidgets('look-alike paths are not found', (tester) async {
      FeatureFlags.overrides[Flags.notes] = true;
      await pumpRouter(tester);
      for (final path in ['/notes/x', '/notesx', '/notes/../settings/x']) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NotesPage), findsNothing, reason: path);
      }
    });
  });

  group('/body', () {
    tearDown(() => FeatureFlags.overrides.remove(Flags.bodyProgress));
    final hostile = [
      '/body',
      '/body?x=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
      "/body?metric=x'%3B%20DROP%20TABLE%20body_entries%3B--",
      '/body?redirect=https://evil.example.com',
      '/body?${'a=b&' * 500}',
      '/body?q=${'x' * 5000}',
    ];

    testWidgets('flag off (the default): every /body link opens home', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
        expect(find.byType(BodyPage), findsNothing, reason: path);
      }
    });

    testWidgets('flag on: crafted queries only ever show the Body screen', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      await pumpRouter(
        tester,
        extraOverrides: [
          bodyRepositoryProvider.overrideWithValue(MemoryBodyRepository()),
          bodyQueueProvider.overrideWithValue(MemoryBodyQueue()),
          bodyRemoteProvider.overrideWithValue(MemoryBodyRemote()),
          bodyConsentRemoteProvider.overrideWithValue(
            MemoryBodyConsentRemote(),
          ),
        ],
      );
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(BodyPage), findsOneWidget, reason: path);
      }
    });

    testWidgets('look-alike paths are not found', (tester) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      await pumpRouter(tester);
      for (final path in ['/body/x', '/bodyx', '/body/../settings/x']) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(BodyPage), findsNothing, reason: path);
      }
    });
  });

  group('/nutrition', () {
    tearDown(() => FeatureFlags.overrides.remove(Flags.nutrition));
    final hostile = [
      for (final path in ['/nutrition', '/nutrition/targets']) ...[
        path,
        '$path?x=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
        "$path?day=x'%3B%20DROP%20TABLE%20nutrition_days%3B--",
        '$path?protein=999999&carbs=-1&save=true',
        '$path?redirect=https://evil.example.com',
        '$path?${'a=b&' * 500}',
      ],
    ];

    testWidgets('flag off (the default): every link opens home', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
        expect(find.byType(NutritionPage), findsNothing, reason: path);
      }
    });

    testWidgets('flag on: a link fills and saves nothing', (tester) async {
      FeatureFlags.overrides[Flags.nutrition] = true;
      final fakes = NutritionFakes();
      await pumpRouter(tester, extraOverrides: fakes.overrides());
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(
          path.startsWith('/nutrition/targets')
              ? find.byType(NutritionTargetsPage)
              : find.byType(NutritionPage),
          findsOneWidget,
          reason: path,
        );
      }
      expect(fakes.repo.plans, isEmpty);
      expect(fakes.repo.stored, isEmpty);
    });

    testWidgets('look-alike paths are not found', (tester) async {
      FeatureFlags.overrides[Flags.nutrition] = true;
      await pumpRouter(tester);
      for (final path in [
        '/nutrition/x',
        '/nutritionx',
        '/nutrition/targets/x',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NotFoundPage), findsOneWidget, reason: path);
      }
    });
  });

  group('/settings/privacy', () {
    tearDown(() => FeatureFlags.overrides.remove(Flags.bodyProgress));
    final hostile = [
      '/settings/privacy',
      '/settings/privacy?agree=true&kinds=body,body_photos',
      '/settings/privacy?withdraw=body&x=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
      '/settings/privacy?redirect=https://evil.example.com',
      '/settings/privacy?${'a=b&' * 500}',
      '/settings/privacy?q=${'x' * 5000}',
    ];

    testWidgets('flag off (the default): every link opens home', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
        expect(find.byType(BodyPrivacyPage), findsNothing, reason: path);
      }
    });

    testWidgets('flag on: a link agrees to and deletes nothing', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      final consent = MemoryBodyConsentRemote();
      await pumpRouter(
        tester,
        extraOverrides: [
          bodyConsentRemoteProvider.overrideWithValue(consent),
          bodyConsentStoreProvider.overrideWithValue(
            InMemoryBodyConsentStore(),
          ),
        ],
      );
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(BodyPrivacyPage), findsOneWidget, reason: path);
      }
      expect(consent.given, isEmpty);
      expect(consent.withdrawn, isEmpty);
    });

    testWidgets('extra segments and look-alikes are not found', (tester) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      await pumpRouter(tester);
      for (final path in ['/settings/privacy/x', '/settings/privacyx']) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NotFoundPage), findsOneWidget, reason: path);
      }
    });
  });

  group('/body/photos', () {
    tearDown(() => FeatureFlags.overrides.remove(Flags.bodyProgress));
    final hostile = [
      '/body/photos',
      '/body/photos?x=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
      "/body/photos?pose=x'%3B%20DROP%20TABLE%20body_photos%3B--",
      '/body/photos?redirect=https://evil.example.com',
      '/body/photos?path=../../../etc/passwd',
      '/body/photos?id=00000000-0000-0000-0000-000000000000',
      '/body/photos?${'a=b&' * 500}',
      '/body/photos?q=${'x' * 5000}',
    ];

    testWidgets('flag off (the default): every /body/photos link opens home', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
        expect(find.byType(BodyPhotosPage), findsNothing, reason: path);
      }
    });

    testWidgets('flag on: crafted queries only ever show the Photos screen', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      await pumpRouter(
        tester,
        extraOverrides: [
          bodyRepositoryProvider.overrideWithValue(MemoryBodyRepository()),
          bodyQueueProvider.overrideWithValue(MemoryBodyQueue()),
          bodyRemoteProvider.overrideWithValue(MemoryBodyRemote()),
          bodyConsentRemoteProvider.overrideWithValue(
            MemoryBodyConsentRemote(),
          ),
          bodyPhotoFilesProvider.overrideWithValue(InMemoryBodyPhotoFiles()),
        ],
      );
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(BodyPhotosPage), findsOneWidget, reason: path);
      }
    });

    testWidgets('extra segments and look-alikes are not found', (tester) async {
      FeatureFlags.overrides[Flags.bodyProgress] = true;
      await pumpRouter(tester);
      for (final path in [
        '/body/photos/x',
        '/body/photos/../../settings',
        '/body/photosx',
        '/body/photo',
        '/photos',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(BodyPhotosPage), findsNothing, reason: path);
      }
    });
  });

  group('/coach/checkin/<membership> (the weekly check-in)', () {
    final hostile = [
      '/coach/checkin/cm1',
      '/coach/checkin/cm1?x=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
      '/coach/checkin/cm1?redirect=https://evil.example.com',
      '/coach/checkin/cm1?${'a=b&' * 500}',
      '/coach/checkin/cm1?q=${'x' * 5000}',
      '/coach/checkin/not-mine',
      '/coach/checkin/..%2F..%2Fprofile',
      '/coach/checkin/%2e%2e',
      '/coach/checkin/cm1%00',
      '/coach/checkin/cm1%0Aextra',
      "/coach/checkin/x'%3B%20DROP%20TABLE%20coach_checkins%3B--",
      '/coach/checkin/${'x' * 5000}',
    ];

    setUp(() {
      Dependencies.flagCache = InMemoryFlagCache();
      FeatureFlags.overrides[Flags.onlineCoaching] = true;
    });
    tearDown(FeatureFlags.overrides.clear);

    Future<GymApp> open(
      WidgetTester tester, {
      AccountSession session = const AccountSession(
        isSignedIn: true,
        email: 'a@b.co',
      ),
    }) async {
      final app = GymApp(session: session);
      app.local
        ..memberships = [coachMember()]
        ..workspace = const GymWorkspace('cm1');
      app.gyms.membershipsResult = Success([coachMember()]);
      await app.pump(tester);
      return app;
    }

    testWidgets('only my own coach opens the check-in; anything else '
        'lands on Profile and never crashes', (tester) async {
      await open(tester);
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        final mine =
            path.startsWith('/coach/checkin/cm1') &&
            !path.startsWith('/coach/checkin/cm1%');
        expect(
          find.byType(coach.CheckinView),
          mine ? findsOneWidget : findsNothing,
          reason: path,
        );
        if (path.contains('%2e')) {
          // The URL parser resolves the dots: not a check-in path any more.
          expect(find.byType(NotFoundPage), findsOneWidget, reason: path);
        } else if (!mine) {
          expect(find.byType(ProfileView), findsOneWidget, reason: path);
        }
      }
    });

    testWidgets('the online coaching flag off: every link opens home', (
      tester,
    ) async {
      await open(tester);
      FeatureFlags.overrides[Flags.onlineCoaching] = false;
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(coach.CheckinView), findsNothing, reason: path);
        expect(
          find.byType(path.contains('%2e') ? NotFoundPage : NextWorkoutPage),
          findsOneWidget,
          reason: path,
        );
      }
    });

    testWidgets('signed out: the welcome screen, nothing of the coach', (
      tester,
    ) async {
      await open(tester, session: AccountSession.signedOut);
      appRouter.go('/coach/checkin/cm1');
      await tester.pumpAndSettle();
      expect(find.byType(coach.CheckinView), findsNothing);
      expect(find.byType(WelcomeView), findsOneWidget);
    });

    testWidgets('look-alike paths are not found', (tester) async {
      await open(tester);
      for (final path in [
        '/coach/checkin',
        '/coach/checkin/cm1/extra',
        '/coach/checkinx/cm1',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(coach.CheckinView), findsNothing, reason: path);
      }
    });
  });

  group('/coach/messages/<membership> (messages with the coach)', () {
    final hostile = [
      '/coach/messages/cm1',
      '/coach/messages/cm1?x=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
      '/coach/messages/cm1?redirect=https://evil.example.com',
      '/coach/messages/cm1?${'a=b&' * 500}',
      '/coach/messages/cm1?q=${'x' * 5000}',
      '/coach/messages/not-mine',
      '/coach/messages/..%2F..%2Fprofile',
      '/coach/messages/%2e%2e',
      '/coach/messages/cm1%00',
      '/coach/messages/cm1%0Aextra',
      "/coach/messages/x'%3B%20DROP%20TABLE%20coach_messages%3B--",
      '/coach/messages/${'x' * 5000}',
    ];

    setUp(() {
      Dependencies.flagCache = InMemoryFlagCache();
      FeatureFlags.overrides[Flags.onlineCoaching] = true;
    });
    tearDown(FeatureFlags.overrides.clear);

    Future<GymApp> open(
      WidgetTester tester, {
      AccountSession session = const AccountSession(
        isSignedIn: true,
        email: 'a@b.co',
      ),
    }) async {
      final app = GymApp(session: session);
      app.local
        ..memberships = [coachMember()]
        ..workspace = const GymWorkspace('cm1');
      app.gyms.membershipsResult = Success([coachMember()]);
      await app.pump(
        tester,
        overrides: [
          coachMessagesRepositoryProvider.overrideWithValue(
            FakeCoachMessagesRepository(),
          ),
          coachMessageStoreProvider.overrideWithValue(
            InMemoryCoachMessageStore(),
          ),
        ],
      );
      return app;
    }

    testWidgets('only my own coach opens the messages; anything else '
        'lands on Profile and never crashes', (tester) async {
      await open(tester);
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        final mine =
            path.startsWith('/coach/messages/cm1') &&
            !path.startsWith('/coach/messages/cm1%');
        expect(
          find.byType(CoachMessagesView),
          mine ? findsOneWidget : findsNothing,
          reason: path,
        );
        if (path.contains('%2e')) {
          expect(find.byType(NotFoundPage), findsOneWidget, reason: path);
        } else if (!mine) {
          expect(find.byType(ProfileView), findsOneWidget, reason: path);
        }
      }
    });

    testWidgets('the online coaching flag off: every link opens home', (
      tester,
    ) async {
      await open(tester);
      FeatureFlags.overrides[Flags.onlineCoaching] = false;
      for (final path in hostile) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(CoachMessagesView), findsNothing, reason: path);
        expect(
          find.byType(path.contains('%2e') ? NotFoundPage : NextWorkoutPage),
          findsOneWidget,
          reason: path,
        );
      }
    });

    testWidgets('signed out: the welcome screen, nothing of the coach', (
      tester,
    ) async {
      await open(tester, session: AccountSession.signedOut);
      appRouter.go('/coach/messages/cm1');
      await tester.pumpAndSettle();
      expect(find.byType(CoachMessagesView), findsNothing);
      expect(find.byType(WelcomeView), findsOneWidget);
    });

    testWidgets('look-alike paths are not found', (tester) async {
      await open(tester);
      for (final path in [
        '/coach/messages',
        '/coach/messages/cm1/extra',
        '/coach/messagesx/cm1',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(CoachMessagesView), findsNothing, reason: path);
      }
    });
  });

  group('/profile/card (the gym card)', () {
    const paths = [
      '/profile/card',
      '/profile/card/link',
      '/profile/card/checkin',
      '/profile/card?gym=g-m1',
      '/profile/card?redirect=https://evil.example.com',
      '/profile/card/link?code=K7M2QX',
      '/profile/card/checkin?code=ABCDEFGHJKMNPQRS',
      '/profile/card/checkin?code=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
      "/profile/card?gym=x'%3B%20DROP%20TABLE%20gym_card_links%3B--",
    ];

    Future<GymApp> open(
      WidgetTester tester, {
      required bool flag,
      FakeGymCardRepository? server,
      AccountSession session = const AccountSession(
        isSignedIn: true,
        email: 'a@b.co',
      ),
    }) async {
      final app = GymApp(session: session);
      app.gyms.membershipsResult = Success([member()]);
      app.local.workspace = const GymWorkspace('m1');
      await app.pump(
        tester,
        overrides: [
          gymCardRepositoryProvider.overrideWithValue(FakeGymCardRepository()),
          gymCardCacheProvider.overrideWithValue(InMemoryGymCardCache()),
          gymCardRemindersProvider.overrideWithValue(FakeReminders()),
          screenBrightnessProvider.overrideWithValue(FakeBrightness()),
        ],
      );
      FeatureFlags.overrides[Flags.gymCard] = flag;
      return app;
    }

    testWidgets('flag off (the default): every link opens home', (
      tester,
    ) async {
      await open(tester, flag: false);
      for (final path in paths) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
        expect(find.byType(GymCardView), findsNothing, reason: path);
        expect(find.byType(LinkView), findsNothing, reason: path);
      }
    });

    testWidgets('signed out: every link opens home, even with the flag on', (
      tester,
    ) async {
      await open(tester, flag: true, session: AccountSession.signedOut);
      for (final path in paths) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(GymCardView), findsNothing, reason: path);
        expect(find.byType(LinkView), findsNothing, reason: path);
      }
    });

    testWidgets('flag on: query values are ignored, never used', (
      tester,
    ) async {
      final server = FakeGymCardRepository();
      await open(tester, flag: true, server: server);
      for (final path in paths) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
      }
      // Nothing in a link can link a card or check in.
      expect(server.linked, isEmpty);
      expect(server.checkedIn, isEmpty);
    });

    testWidgets('look-alike paths are not found', (tester) async {
      await open(tester, flag: true);
      for (final path in [
        '/profile/card/x',
        '/profile/card/link/x',
        '/profile/card/checkin/x',
        '/profile/cards',
        '/profile/card/../../settings/x',
        '/card',
        '/checkin',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(GymCardView), findsNothing, reason: path);
        expect(find.byType(LinkView), findsNothing, reason: path);
      }
    });

    testWidgets('a check-in code in a link opens nothing', (tester) async {
      await open(tester, flag: true);
      for (final path in [
        'azm-checkin:ABCDEFGHJKMNPQRS',
        'azm://checkin/ABCDEFGHJKMNPQRS',
        '/azm-checkin:ABCDEFGHJKMNPQRS',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(CheckinResultView), findsNothing, reason: path);
      }
    });
  });

  group('/profile/card/requests (My requests)', () {
    const paths = [
      '/profile/card/requests',
      '/profile/card/requests?gym=g-m1',
      '/profile/card/requests?redirect=https://evil.example.com',
      '/profile/card/requests?id=55555555-5555-4555-8555-555555555555',
      "/profile/card/requests?gym=x'%3B%20DROP%20TABLE%20member_requests%3B--",
      '/profile/card/requests?kind=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
    ];

    Future<FakeGymRequestsRepository> open(
      WidgetTester tester, {
      required bool flag,
      AccountSession session = const AccountSession(
        isSignedIn: true,
        email: 'a@b.co',
      ),
    }) async {
      final server = FakeGymRequestsRepository();
      final app = GymApp(session: session);
      app.gyms.membershipsResult = Success([member()]);
      app.local.workspace = const GymWorkspace('m1');
      await app.pump(
        tester,
        overrides: [
          gymCardRepositoryProvider.overrideWithValue(FakeGymCardRepository()),
          gymCardCacheProvider.overrideWithValue(InMemoryGymCardCache()),
          gymCardRemindersProvider.overrideWithValue(FakeReminders()),
          screenBrightnessProvider.overrideWithValue(FakeBrightness()),
          gymRequestsRepositoryProvider.overrideWithValue(server),
        ],
      );
      FeatureFlags.overrides[Flags.gymCard] = true;
      FeatureFlags.overrides[Flags.gymRequests] = flag;
      return server;
    }

    testWidgets('flag off: every link opens the card, nothing is asked', (
      tester,
    ) async {
      final server = await open(tester, flag: false);
      for (final path in paths) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(RequestsView), findsNothing, reason: path);
      }
      expect(server.cancelled, isEmpty);
      expect(server.renewals, isEmpty);
    });

    testWidgets('signed out: every link opens home, even with the flag on', (
      tester,
    ) async {
      await open(tester, flag: true, session: AccountSession.signedOut);
      for (final path in paths) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(RequestsView), findsNothing, reason: path);
      }
    });

    testWidgets('flag on: query values are ignored and nothing is changed', (
      tester,
    ) async {
      final server = await open(tester, flag: true);
      for (final path in paths) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
      }
      expect(server.cancelled, isEmpty);
      expect(server.renewals, isEmpty);
      expect(server.freezes, isEmpty);
    });

    testWidgets('look-alike paths are not found', (tester) async {
      await open(tester, flag: true);
      for (final path in [
        '/profile/card/requests/x',
        '/profile/card/request',
        '/profile/requests',
        '/requests',
        '/profile/card/requests/../../settings/x',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(RequestsView), findsNothing, reason: path);
      }
    });
  });

  group('/profile/news (the gym news)', () {
    const paths = [
      '/profile/news',
      '/profile/news?gym=g-m1',
      '/profile/news?redirect=https://evil.example.com',
      '/profile/news?title=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
      "/profile/news?gym=x'%3B%20DROP%20TABLE%20gym_announcements%3B--",
    ];

    Future<(GymApp, FakeAnnouncementsRepository)> open(
      WidgetTester tester, {
      AccountSession session = const AccountSession(
        isSignedIn: true,
        email: 'a@b.co',
      ),
    }) async {
      final server = FakeAnnouncementsRepository(
        result: Success([news('a', title: '<b>hi</b>')]),
      );
      final app = GymApp(session: session);
      app.gyms.membershipsResult = Success([member()]);
      app.local.workspace = const GymWorkspace('m1');
      await app.pump(
        tester,
        overrides: [
          announcementsRepositoryProvider.overrideWithValue(server),
          announcementsSeenProvider.overrideWithValue(
            InMemoryAnnouncementsSeen(),
          ),
        ],
      );
      return (app, server);
    }

    testWidgets('signed out: every link opens home', (tester) async {
      await open(tester, session: AccountSession.signedOut);
      for (final path in paths) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(AnnouncementsView), findsNothing, reason: path);
      }
    });

    testWidgets('signed in: query values are ignored, text stays plain', (
      tester,
    ) async {
      final (_, server) = await open(tester);
      for (final path in paths) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(AnnouncementsView), findsOneWidget, reason: path);
        expect(find.text('<b>hi</b>'), findsOneWidget, reason: path);
      }
      // The gym is always the active workspace's, never a link's.
      expect(server.fetched.toSet(), {'g-m1'});
    });

    testWidgets('look-alike paths are not found', (tester) async {
      await open(tester);
      for (final path in [
        '/profile/news/x',
        '/profile/newss',
        '/profile/news/../../settings/x',
        '/news',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(AnnouncementsView), findsNothing, reason: path);
      }
    });
  });

  group('"Rest over" notification tapped after the app was killed', () {
    tearDown(() {
      Dependencies.restAlarm = const SilentRestAlarm();
      Dependencies.restTimer = const NoRestTimer();
    });

    testWidgets('opens /workout only, and safely with no workout', (
      tester,
    ) async {
      await pumpRouter(tester);
      appRouter.go(AppRoutes.home);
      Dependencies.restAlarm = FakeRestAlarm()..opened = true;
      await openWorkoutFromRestAlarm();
      await tester.pumpAndSettle();
      expect(
        appRouter.routerDelegate.currentConfiguration.uri.path,
        AppRoutes.workout,
      );
      expect(find.byType(ActiveWorkoutView), findsOneWidget);
      expect(find.byKey(const Key('workout_go_home')), findsOneWidget);
    });

    testWidgets('a normal launch stays home', (tester) async {
      await pumpRouter(tester);
      appRouter.go(AppRoutes.home);
      Dependencies.restAlarm = FakeRestAlarm();
      await openWorkoutFromRestAlarm();
      await tester.pumpAndSettle();
      expect(find.byType(NextWorkoutPage), findsOneWidget);
    });

    testWidgets('a tap while the app runs (Android service) opens /workout '
        'only', (tester) async {
      await pumpRouter(tester);
      appRouter.go(AppRoutes.home);
      final timer = FakeRestTimer();
      Dependencies.restTimer = timer;
      await followRestTimerTaps();
      timer.tap();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        appRouter.routerDelegate.currentConfiguration.uri.path,
        AppRoutes.workout,
      );
    });

    test('the payload never steers the app', () {
      // A rest or card notification carries no route: bootstrap goes to one
      // route. The only payload read is the gym news one (W8b), handed
      // unparsed to NewsPushHost, which accepts a bare UUID and nothing else
      // (PushNewsTap.tryParse), never a path or a link.
      final source = File('lib/core/notifications/local_notifications.dart')
          .readAsStringSync();
      expect(source, isNot(contains('go_router')));
      expect(source, isNot(contains('AppRoutes')));
      expect(source, isNot(contains('appRouter')));
      expect(source, contains('payload.length <= 512'));
      final push = File('lib/core/push/push_service.dart').readAsStringSync();
      expect(push, contains('tryParse'));
    });
  });

  testWidgets('/plan opens with no plan (the "Build your plan" editor)', (
    tester,
  ) async {
    await pumpRouter(tester);
    appRouter.go('/plan?redirect=https://evil.example.com&day=999');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(PlanPage), findsOneWidget);
    expect(find.byKey(const Key('plan_add_first_day')), findsOneWidget);
  });

  testWidgets('/plan/<day>[/<exercise>]: unknown or crafted ids are safe', (
    tester,
  ) async {
    await pumpRouter(tester);
    const hostile = [
      'not_a_day',
      '%3Cscript%3Ealert(1)%3C%2Fscript%3E',
      "x'%3B%20DROP%20TABLE%20plan%3B--",
      '%F0%9F%92%A5',
      '%00',
    ];
    for (final id in [...hostile, 'a' * 2000]) {
      appRouter.go('/plan/$id');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: id);
      expect(find.byType(PlanDayPage), findsOneWidget, reason: id);
      expect(find.text("This day isn't in your plan."), findsOneWidget);
    }
    for (final id in hostile) {
      appRouter.go('/plan/day-1/$id');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: id);
      expect(find.byType(PlanExercisePage), findsOneWidget, reason: id);
      expect(find.text("This exercise isn't in your plan."), findsOneWidget);
    }
  });

  group('the in-app guide (docs/designs/in_app_guide.md §10)', () {
    test('no guide action points at a deny-list route', () {
      for (final action in GuideAction.values) {
        expect(
          guideDeniedRoutes,
          isNot(contains(action.route)),
          reason: action.name,
        );
      }
    });

    testWidgets(
      'a link to /plan, /progress, /settings and / shows no spotlight',
      (tester) async {
        await pumpRouter(tester);
        for (final path in [
          '/plan',
          '/progress',
          '/settings',
          '/',
          '/plan?spotlight=planDays',
          '/settings?target=settingsTheme',
        ]) {
          appRouter.go(path);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: path);
          expect(
            find.byKey(const Key('app_spotlight')),
            findsNothing,
            reason: path,
          );
          // Wait out the first-frame callback a spotlight would use.
          await tester.pump(const Duration(milliseconds: 500));
          expect(
            find.byKey(const Key('app_spotlight')),
            findsNothing,
            reason: path,
          );
        }
      },
    );
  });

  testWidgets('/plan with extra segments is not found, never a crash', (
    tester,
  ) async {
    await pumpRouter(tester);
    for (final path in [
      '/plan/day-1/flat_db_press/extra',
      '/plan/../settings/x/y',
      '/plan/day-1/x/../../../etc/passwd',
    ]) {
      appRouter.go(path);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: path);
    }
  });

  testWidgets('a crafted link can only open the editor, never change it', (
    tester,
  ) async {
    await pumpRouter(tester);
    appRouter.go('/plan/new?add=1&name=%3Cscript%3E&delete=day-1');
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(LocalWorkoutRepository.planKey), isNull);
  });

  group('/library (exercise library)', () {
    testWidgets('/library without a day: nothing to add to, no crash', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final path in [
        '/library',
        '/library?redirect=https://evil.example.com',
        '/library?day=',
        '/library?day=nope',
        "/library?day=x'%3B%20DROP%20TABLE%20plan%3B--",
        '/library?day=%3Cscript%3Ealert(1)%3C%2Fscript%3E',
        '/library?day=${'a' * 3000}',
        '/library?day=%00',
        '/library?day=a&day=b',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.text("This day isn't in your plan."), findsOneWidget);
        expect(find.byKey(const Key('library_add_pec_deck')), findsNothing);
      }
    });

    testWidgets('/library/<id>: unknown or crafted ids are safe', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final id in [
        'not_an_exercise',
        '%3Cscript%3Ealert(1)%3C%2Fscript%3E',
        "x'%3B%20DROP%20TABLE%20plan%3B--",
        '%F0%9F%92%A5',
        '%00',
        'FLAT_DB_PRESS',
        'a' * 2000,
      ]) {
        appRouter.go('/library/$id');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: id);
        expect(
          find.text("This exercise isn't in the library."),
          findsOneWidget,
          reason: id,
        );
      }
    });

    testWidgets('/library/ex-<id>: no gym data means not in the library', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final id in [
        'ex-abc123',
        'ex-',
        'ex-%3Cscript%3E',
        "ex-x'%3B%20DROP%20TABLE%20plan%3B--",
        'ex-${'a' * 2000}',
        'ex-abc123-99999',
        'ex-%00',
      ]) {
        appRouter.go('/library/$id');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: id);
        expect(
          find.text("This exercise isn't in the library."),
          findsOneWidget,
          reason: id,
        );
      }
    });

    testWidgets('/library/gx_<id>: no gym data means not in the library', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final id in [
        'gx_abc123',
        'gx_',
        'gx_%3Cscript%3E',
        "gx_x'%3B%20DROP%20TABLE%20plan%3B--",
        'gx_${'a' * 2000}',
        'gx_abc',
        'gx_ABC123',
        'gx_%00',
      ]) {
        appRouter.go('/library/$id');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: id);
        expect(
          find.text("This exercise isn't in the library."),
          findsOneWidget,
          reason: id,
        );
      }
    });

    testWidgets('a link can read an exercise, never add one', (tester) async {
      await pumpRouter(tester);
      appRouter.go('/library/pec_deck?day=day-1&add=1&redirect=https://x.y');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Pec Deck'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(LocalWorkoutRepository.planKey), isNull);
    });

    testWidgets('extra segments and look-alikes are not found', (tester) async {
      await pumpRouter(tester);
      for (final path in [
        '/library/pec_deck/extra',
        '/libraryx',
        '/library/x/../../etc/passwd',
        '/Library',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NotFoundPage), findsOneWidget, reason: path);
      }
    });

    test('built paths encode their ids', () {
      expect(AppRoutes.libraryFor("a b&c=d'"), '/library?day=a+b%26c%3Dd%27');
      expect(AppRoutes.libraryExercise('a/b'), '/library/a%2Fb');
      expect(
        AppRoutes.libraryExercise('x', dayId: '../y'),
        '/library/x?day=..%2Fy',
      );
    });
  });

  group('/move/check (pose check, testers only)', () {
    var made = 0;
    late PoseSource Function() original;
    setUp(() {
      made = 0;
      original = Dependencies.poseSource;
      Dependencies.poseSource = () {
        made++;
        return original();
      };
    });
    tearDown(() {
      Dependencies.poseSource = original;
      FeatureFlags.overrides.clear();
    });

    testWidgets('flag off: home, and the camera is never touched', (
      tester,
    ) async {
      await pumpRouter(tester);
      for (final path in [
        '/move/check',
        '/move/check?start=1',
        '/move/check?camera=on&redirect=https://evil.example.com',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
        expect(find.byType(MoveCheckPage), findsNothing, reason: path);
      }
      expect(made, 0);
    });

    testWidgets('a store (prod) build never opens it, even with the flag', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.moveGamesDebug] = true;
      await pumpRouter(tester);
      appRouter.go(AppRoutes.moveCheck);
      await tester.pumpAndSettle();
      expect(find.byType(NextWorkoutPage), findsOneWidget);
      expect(find.byType(MoveCheckPage), findsNothing);
      expect(made, 0);
    });

    testWidgets('look-alike and extra paths are not found', (tester) async {
      await pumpRouter(tester);
      for (final path in [
        '/move',
        '/move/checkx',
        '/move/check/start',
        '/move/push_ups',
        '/move/../settings/../move/check/x',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(MoveCheckPage), findsNothing, reason: path);
      }
      expect(made, 0);
    });
  });

  group('/move (Move games)', () {
    var made = 0;
    late PoseSource Function() original;
    setUp(() {
      made = 0;
      original = Dependencies.poseSource;
      Dependencies.poseSource = () {
        made++;
        return original();
      };
    });
    tearDown(() {
      Dependencies.poseSource = original;
      FeatureFlags.overrides.clear();
    });

    testWidgets('flag off: every /move link opens home', (tester) async {
      await pumpRouter(tester);
      for (final path in [
        '/move',
        '/move/push_ups',
        '/move/push_ups/play',
        '/move/push_ups/count',
        '/move/plank',
        '/move/plank/play',
        '/move/plank/count?round=hmax',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
      }
      expect(made, 0);
    });

    testWidgets('a link never opens the camera: play lands on the tip', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.moveGames] = true;
      await pumpRouter(tester);
      for (final path in [
        '/move/push_ups/play',
        '/move/push_ups/play?camera=on',
        '/move/push_ups/play?round=s30&start=1',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(MoveSetupPage), findsOneWidget, reason: path);
        expect(find.byType(CameraRoundPage), findsNothing, reason: path);
      }
      expect(made, 0);
    });

    testWidgets('the hub, the tip and the manual counter open from links', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.moveGames] = true;
      await pumpRouter(tester);
      appRouter.go('/move?from=evil');
      await tester.pumpAndSettle();
      expect(find.byType(MoveHubPage), findsOneWidget);
      appRouter.go('/move/push_ups?round=r10');
      await tester.pumpAndSettle();
      expect(find.byType(MoveSetupPage), findsOneWidget);
      for (final round in ['r20', 'x', '%3Cscript%3E', "'; drop table;--"]) {
        appRouter.go('/move/push_ups/count?round=$round');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: round);
        expect(find.byType(ManualCounterPage), findsOneWidget, reason: round);
      }
      expect(made, 0);
    });

    testWidgets('plank links: never the camera; a round must be a hold', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.moveGames] = true;
      await pumpRouter(tester);
      appRouter.go('/move/plank/play?round=hmax');
      await tester.pumpAndSettle();
      expect(find.byType(MoveSetupPage), findsOneWidget);
      expect(find.byType(CameraRoundPage), findsNothing);
      for (final (round, kind) in [
        ('r10', RoundKind.h30), // a push-up round is not a plank round
        ('hmax', RoundKind.hMax),
        ('h60', RoundKind.h60),
        ('%3Cscript%3E', RoundKind.h30),
        ("'; drop table;--", RoundKind.h30),
      ]) {
        appRouter.go('/move/plank/count?round=$round');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: round);
        final page = tester.widget<ManualCounterPage>(
          find.byType(ManualCounterPage),
        );
        expect(page.launch.kind, kind, reason: round);
        expect(page.launch.exercise, MoveExerciseId.plank, reason: round);
      }
      // And no push-up round takes a hold.
      appRouter.go('/move/push_ups/count?round=hmax');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ManualCounterPage>(find.byType(ManualCounterPage))
            .launch
            .kind,
        RoundKind.s60,
      );
      expect(made, 0);
    });

    testWidgets('unknown or crafted exercises go to the hub, never crash', (
      tester,
    ) async {
      FeatureFlags.overrides[Flags.moveGames] = true;
      await pumpRouter(tester);
      for (final path in [
        '/move/pull_ups',
        '/move/PUSH_UPS',
        '/move/%3Cscript%3Ealert(1)%3C%2Fscript%3E',
        '/move/${'x' * 5000}',
        '/move/../settings',
        '/move/x/play',
        '/move/x/count',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(CameraRoundPage), findsNothing, reason: path);
      }
      expect(made, 0);
    });

    testWidgets('extra segments are not found', (tester) async {
      FeatureFlags.overrides[Flags.moveGames] = true;
      await pumpRouter(tester);
      for (final path in [
        '/move/push_ups/play/x',
        '/move/push_ups/count/x',
        '/movex',
      ]) {
        appRouter.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(find.byType(NotFoundPage), findsOneWidget, reason: path);
      }
    });

    test('built paths encode their parts', () {
      expect(
        AppRoutes.moveSetup('a/b', round: 'x&y'),
        '/move/a%2Fb?round=x%26y',
      );
      expect(AppRoutes.movePlay('a b'), '/move/a%20b/play');
      expect(AppRoutes.moveCount('p', round: 's30'), '/move/p/count?round=s30');
    });
  });
}
