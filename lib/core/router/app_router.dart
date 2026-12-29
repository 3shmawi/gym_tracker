import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/monitoring/monitoring.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_route_name.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/router/link_guard.dart';
import 'package:gym_tracker/core/router/not_found_page.dart';
import 'package:gym_tracker/core/router/popup_route_tracker.dart';
import 'package:gym_tracker/core/router/route_access.dart';
import 'package:gym_tracker/core/router/route_return.dart';
import 'package:gym_tracker/core/router/router_refresh.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_page.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sign_in_page.dart';
import 'package:gym_tracker/features/body/presentation/body_page.dart';
import 'package:gym_tracker/features/body/presentation/body_photos_page.dart';
import 'package:gym_tracker/features/body/presentation/body_privacy_page.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_analytics.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_page.dart';
import 'package:gym_tracker/features/gym/presentation/coach_messages_page.dart';
import 'package:gym_tracker/features/gym/presentation/coach_request_sent_page.dart';
import 'package:gym_tracker/features/gym/presentation/coaching_providers.dart';
import 'package:gym_tracker/features/gym/presentation/delete_account_page.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/join_page.dart';
import 'package:gym_tracker/features/gym/presentation/joined_page.dart';
import 'package:gym_tracker/features/gym/presentation/message_analytics.dart';
import 'package:gym_tracker/features/gym/presentation/profile_page.dart';
import 'package:gym_tracker/features/gym/presentation/scanner_page.dart';
import 'package:gym_tracker/features/gym/presentation/welcome_page.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_page.dart';
import 'package:gym_tracker/features/gym_card/presentation/checkin_page.dart';
import 'package:gym_tracker/features/gym_card/presentation/link_page.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_page.dart';
import 'package:gym_tracker/features/library/presentation/exercise_guide_page.dart';
import 'package:gym_tracker/features/library/presentation/library_page.dart';
import 'package:gym_tracker/features/move/domain/entities/move_exercise.dart';
import 'package:gym_tracker/features/move/domain/move_exercises.dart';
import 'package:gym_tracker/features/move/presentation/move_check_controller.dart';
import 'package:gym_tracker/features/move/presentation/move_check_page.dart';
import 'package:gym_tracker/features/move/presentation/move_pages.dart';
import 'package:gym_tracker/features/move/presentation/move_providers.dart';
import 'package:gym_tracker/features/notes/presentation/notes_page.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_page.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_targets_page.dart';
import 'package:gym_tracker/features/settings/presentation/settings_page.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_page.dart';
import 'package:gym_tracker/features/workout/presentation/exercise_history_page.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_page.dart';
import 'package:gym_tracker/features/workout/presentation/plan_day_page.dart';
import 'package:gym_tracker/features/workout/presentation/plan_exercise_page.dart';
import 'package:gym_tracker/features/workout/presentation/plan_page.dart';
import 'package:gym_tracker/features/workout/presentation/progress_page.dart';

/// Root navigator, used to show app-wide dialogs (e.g. the update dialog).
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Invite links lead to the enter-code screen only while the `gym_join` flag
/// is on; otherwise they open the home screen.
Future<String?> _joinGate(BuildContext context, GoRouterState state) async =>
    await appRouteAccess.joinOpen ? null : AppRoutes.home;

/// Backup shows only while the `training_backup` flag is on; otherwise a
/// link to it opens the home screen.
Future<String?> _backupGate(BuildContext context, GoRouterState state) async =>
    await appRouteAccess.backupOpen ? null : AppRoutes.home;

/// Screens that only make sense with an account (profile, delete account):
/// signed-out people go to the "how do you want to start?" screen. With the
/// flag off they open the home screen like every other gym link.
Future<String?> _accountGate(BuildContext context, GoRouterState state) async {
  final gate = await _joinGate(context, state);
  if (gate != null) return gate;
  return appRouteAccess.isSignedIn() ? null : AppRoutes.welcome;
}

/// The coach screens: signed-in people only (like Profile) and behind the
/// `online_coaching` flag (off: the home screen).
Future<String?> _coachGate(BuildContext context, GoRouterState state) async {
  final gate = await _accountGate(context, state);
  if (gate != null) return gate;
  return await appRouteAccess.isEnabled(Flags.onlineCoaching)
      ? null
      : AppRoutes.home;
}

/// `/profile/card/requests` needs the `gym_requests` flag. Off: the gym card.
Future<String?> _gymRequestsGate(
  BuildContext context,
  GoRouterState state,
) async => await appRouteAccess.gymRequestsOpen ? null : AppRoutes.gymCard;

/// The gym card screens: behind the `gym_card` flag (off, and off when the
/// flag service has no value: they open the home screen). They hang from
/// `/profile`, whose own gate keeps signed-out people out.
Future<String?> _gymCardGate(BuildContext context, GoRouterState state) async =>
    await appRouteAccess.gymCardOpen ? null : AppRoutes.home;

/// First launch with gym accounts on: ask "join a gym or train alone?" once.
/// People who already have a plan, or an account, are never asked.
Future<String?> _homeGate(BuildContext context, GoRouterState state) async {
  try {
    if (!await appRouteAccess.joinOpen) return null;
    if (appRouteAccess.isSignedIn()) return null;
    final local = Dependencies.gymLocalRepository;
    final done = switch (await local.loadOnboardingDone()) {
      Success(:final value) => value,
      Failed() => true,
    };
    if (done) return null;
    final plan = await Dependencies.workoutRepository.loadPlan();
    if (plan case Success(:final value) when value != null) {
      await local.saveOnboardingDone();
      return null;
    }
    return AppRoutes.welcome;
    // The start-up check must never block the app from opening.
  } on Object {
    return null;
  }
}

/// Move games are behind the `move_games` flag: off, every /move link opens
/// the home screen.
Future<String?> _moveGate(BuildContext context, GoRouterState state) async =>
    await appRouteAccess.moveOpen ? null : AppRoutes.home;

/// Notes are behind the `notes` flag: off, every /notes link opens home.
Future<String?> _notesGate(BuildContext context, GoRouterState state) async =>
    await appRouteAccess.notesOpen ? null : AppRoutes.home;

/// Body progress is behind the `body_progress` flag: off, every /body link
/// opens home.
Future<String?> _bodyGate(BuildContext context, GoRouterState state) async =>
    await appRouteAccess.bodyOpen ? null : AppRoutes.home;

/// Nutrition is behind the `nutrition` flag: off, every /nutrition link
/// opens home.
Future<String?> _nutritionGate(
  BuildContext context,
  GoRouterState state,
) async => await appRouteAccess.nutritionOpen ? null : AppRoutes.home;

/// Own targets are for a person on their own: in a coach's space the coach
/// sets them, so the link opens the nutrition screen.
Future<String?> _nutritionTargetsGate(
  BuildContext context,
  GoRouterState state,
) async {
  final gate = await _nutritionGate(context, state);
  if (gate != null || !context.mounted) return gate;
  final container = ProviderScope.containerOf(context, listen: false);
  try {
    await container.read(gymControllerProvider.future);
  } on Object {
    // No gyms could be read: the person is on their own.
  }
  return container.read(activeCoachMembershipProvider) == null
      ? null
      : AppRoutes.nutrition;
}

/// An exercise Move games know; anything else (a crafted link) goes to the
/// hub.
Future<String?> _moveExerciseGate(
  BuildContext context,
  GoRouterState state,
) async {
  final gate = await _moveGate(context, state);
  if (gate != null) return gate;
  return MoveExerciseId.fromId(state.pathParameters['exercise']) == null
      ? AppRoutes.move
      : null;
}

/// The app's router. Deep links are handled by go_router automatically.
final appRouter = GoRouter(
  navigatorKey: rootNavigatorKey,
  // The link that opened the app, if it can be decoded (`LinkGuard`).
  initialLocation: LinkGuard.initialLocation(),
  overridePlatformDefaultLocation: true,
  refreshListenable: routerRefresh,
  // Root navigator only. Tabs added later (StatefulShellBranch) need their
  // own `observers: Analytics.navigatorObservers` to be tracked.
  observers: [
    // Screens that read again when the one above them closes.
    appRouteObserver,
    // Sheets and dialogs: the floating pill steps aside for them.
    popupRouteTracker,
    ...Monitoring.navigatorObservers,
    ...Analytics.navigatorObservers,
  ],
  // Every route has a `name`: it is the screen name in analytics ($screen)
  // and monitoring. Without one a nested route reports only its own path
  // piece (e.g. ':exerciseId'). Names are stable; never put ids in them.
  routes: [
    GoRoute(
      path: AppRoutes.home,
      name: AppRouteName.home.id,
      redirect: _homeGate,
      builder: (context, state) => const NextWorkoutPage(),
    ),
    GoRoute(
      path: AppRoutes.welcome,
      name: AppRouteName.welcome.id,
      redirect: _joinGate,
      builder: (context, state) => const WelcomePage(),
    ),
    GoRoute(
      path: AppRoutes.backup,
      name: AppRouteName.backup.id,
      redirect: _backupGate,
      builder: (context, state) => const BackupSignInPage(),
    ),
    GoRoute(
      path: AppRoutes.profile,
      name: AppRouteName.profile.id,
      redirect: _accountGate,
      builder: (context, state) => const ProfilePage(),
      routes: [
        GoRoute(
          path: 'delete',
          name: AppRouteName.profileDelete.id,
          builder: (context, state) => const DeleteAccountPage(),
        ),
        GoRoute(
          path: 'news',
          name: AppRouteName.gymNews.id,
          builder: (context, state) => const AnnouncementsPage(),
        ),
        GoRoute(
          path: 'card',
          name: AppRouteName.gymCard.id,
          redirect: _gymCardGate,
          builder: (context, state) => const GymCardPage(),
          routes: [
            GoRoute(
              path: 'link',
              name: AppRouteName.gymCardLink.id,
              builder: (context, state) => const GymCardLinkPage(),
            ),
            GoRoute(
              path: 'checkin',
              name: AppRouteName.gymCardCheckin.id,
              builder: (context, state) => const GymCheckinPage(),
            ),
            GoRoute(
              path: 'requests',
              name: AppRouteName.gymCardRequests.id,
              redirect: _gymRequestsGate,
              builder: (context, state) => const RequestsPage(),
            ),
          ],
        ),
      ],
    ),
    // This week's check-in with a coach. The id is checked against the
    // person's own memberships by the page; `extra` only says where the app
    // opened it from (a link never carries one).
    GoRoute(
      path: '${AppRoutes.coachCheckinBase}/:membershipId',
      name: AppRouteName.coachCheckin.id,
      redirect: _coachGate,
      builder: (context, state) => CheckinPage(
        membershipId: state.pathParameters['membershipId']!,
        source: switch (state.extra) {
          final CheckinSource source => source,
          _ => CheckinSource.card,
        },
      ),
    ),
    // The messages with a coach. Same rules as the check-in: the page checks
    // the id against the person's own memberships; `extra` only says where the
    // app opened it from.
    GoRoute(
      path: '${AppRoutes.coachMessagesBase}/:membershipId',
      name: AppRouteName.coachMessages.id,
      redirect: _coachGate,
      builder: (context, state) => CoachMessagesPage(
        membershipId: state.pathParameters['membershipId']!,
        source: switch (state.extra) {
          final MessagesSource source => source,
          _ => MessagesSource.card,
        },
      ),
    ),
    // Each join screen is its own top-level route (not a child of `/join`):
    // a child would stack on top of an empty enter-code screen, and both
    // would react to the same join result. `scan` and `joined` come before
    // `:code`, so they are never read as codes.
    GoRoute(
      path: AppRoutes.join,
      name: AppRouteName.join.id,
      // Off (default): invite links open the home screen, as before gym
      // accounts. On: the enter-code screen.
      redirect: _joinGate,
      builder: (context, state) => const JoinPage(),
    ),
    GoRoute(
      path: AppRoutes.joinScan,
      name: AppRouteName.joinScan.id,
      redirect: _joinGate,
      builder: (context, state) => const ScannerPage(),
    ),
    GoRoute(
      path: AppRoutes.joined,
      name: AppRouteName.joinJoined.id,
      redirect: _joinGate,
      builder: (context, state) => const JoinedPage(),
    ),
    GoRoute(
      path: AppRoutes.joinRequested,
      name: AppRouteName.joinRequested.id,
      redirect: _joinGate,
      builder: (context, state) => const CoachRequestSentPage(),
    ),
    GoRoute(
      path: '${AppRoutes.join}/:code',
      name: AppRouteName.joinCode.id,
      redirect: _joinGate,
      // The code is untrusted: JoinPage parses it, shows it in the field
      // and never joins; the member has to confirm.
      builder: (context, state) =>
          JoinPage(rawCode: state.pathParameters['code']),
    ),
    GoRoute(
      path: AppRoutes.workout,
      name: AppRouteName.workout.id,
      builder: (context, state) => const ActiveWorkoutPage(),
    ),
    GoRoute(
      path: AppRoutes.progress,
      name: AppRouteName.progress.id,
      builder: (context, state) => const ProgressPage(),
      routes: [
        GoRoute(
          path: ':exerciseId',
          name: AppRouteName.exerciseHistory.id,
          builder: (context, state) => ExerciseHistoryPage(
            exerciseId: state.pathParameters['exerciseId']!,
          ),
        ),
      ],
    ),
    GoRoute(
      path: AppRoutes.notes,
      name: AppRouteName.notes.id,
      redirect: _notesGate,
      builder: (context, state) =>
          NotesPage.fromQuery(state.uri.queryParameters),
    ),
    GoRoute(
      path: AppRoutes.body,
      name: AppRouteName.body.id,
      redirect: _bodyGate,
      builder: (context, state) => const BodyPage(),
      routes: [
        GoRoute(
          path: 'photos',
          name: AppRouteName.bodyPhotos.id,
          redirect: _bodyGate,
          builder: (context, state) => const BodyPhotosPage(),
        ),
      ],
    ),
    GoRoute(
      path: AppRoutes.nutrition,
      name: AppRouteName.nutrition.id,
      redirect: _nutritionGate,
      builder: (context, state) => const NutritionPage(),
      routes: [
        GoRoute(
          path: 'targets',
          name: AppRouteName.nutritionTargets.id,
          redirect: _nutritionTargetsGate,
          builder: (context, state) => const NutritionTargetsPage(),
        ),
      ],
    ),
    GoRoute(
      path: AppRoutes.plan,
      name: AppRouteName.plan.id,
      builder: (context, state) => const PlanPage(),
      routes: [
        GoRoute(
          path: ':dayId',
          name: AppRouteName.planDay.id,
          builder: (context, state) =>
              PlanDayPage(dayId: state.pathParameters['dayId']!),
          routes: [
            GoRoute(
              path: ':exerciseId',
              name: AppRouteName.planExercise.id,
              builder: (context, state) => PlanExercisePage(
                dayId: state.pathParameters['dayId']!,
                exerciseId: state.pathParameters['exerciseId']!,
              ),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: AppRoutes.library,
      name: AppRouteName.exerciseLibrary.id,
      builder: (context, state) =>
          LibraryPage(dayId: state.uri.queryParameters['day']),
      routes: [
        GoRoute(
          path: ':exerciseId',
          name: AppRouteName.libraryExercise.id,
          builder: (context, state) => ExerciseGuidePage(
            exerciseId: state.pathParameters['exerciseId']!,
            dayId: state.uri.queryParameters['day'],
          ),
        ),
      ],
    ),
    GoRoute(
      path: AppRoutes.settings,
      name: AppRouteName.settings.id,
      builder: (context, state) => const SettingsPage(),
      routes: [
        GoRoute(
          path: 'privacy',
          name: AppRouteName.settingsPrivacy.id,
          redirect: _bodyGate,
          builder: (context, state) => const BodyPrivacyPage(),
        ),
      ],
    ),
    // Testers only: never in prod builds, and only with the
    // `move_games_debug` flag; otherwise the home screen.
    GoRoute(
      path: AppRoutes.moveCheck,
      name: AppRouteName.moveCheck.id,
      redirect: (context, state) async =>
          await moveCheckAllowed() ? null : AppRoutes.home,
      builder: (context, state) => const MoveCheckPage(),
    ),
    // Move games (behind `move_games`). After /move/check, so "check" is
    // never read as an exercise. A link can open the hub, the tip and the
    // manual counter; never the camera (docs/deep_links.md).
    GoRoute(
      path: AppRoutes.move,
      name: AppRouteName.move.id,
      redirect: _moveGate,
      builder: (context, state) => MoveHubPage(
        source: MoveSource.fromQuery(state.uri.queryParameters['from']),
      ),
      routes: [
        GoRoute(
          path: ':exercise',
          name: AppRouteName.moveSetup.id,
          redirect: _moveExerciseGate,
          builder: (context, state) {
            final exercise = MoveExerciseId.fromId(
              state.pathParameters['exercise'],
            )!;
            return MoveSetupPage(
              exercise: exercise,
              kind: MoveExercises.kindFor(
                exercise,
                state.uri.queryParameters['round'],
              ),
            );
          },
          routes: [
            GoRoute(
              path: 'play',
              name: AppRouteName.movePlay.id,
              redirect: (context, state) async {
                final gate = await _moveExerciseGate(context, state);
                if (gate != null) return gate;
                final exercise = state.pathParameters['exercise']!;
                // Only the app passes a launch: a link never opens the
                // camera, it lands on the tip / "why the camera" screen.
                return switch (state.extra) {
                  MoveLaunch(exercise: final e) when e.id == exercise => null,
                  _ => AppRoutes.moveSetup(exercise),
                };
              },
              builder: (context, state) =>
                  CameraRoundPage(launch: state.extra! as MoveLaunch),
            ),
            GoRoute(
              path: 'count',
              name: AppRouteName.moveCount.id,
              redirect: _moveExerciseGate,
              builder: (context, state) {
                final exercise = MoveExerciseId.fromId(
                  state.pathParameters['exercise'],
                )!;
                return ManualCounterPage(
                  launch: MoveLaunch(
                    exercise,
                    MoveExercises.kindFor(
                      exercise,
                      state.uri.queryParameters['round'],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ],
    ),
  ],
  errorBuilder: (context, state) => const NotFoundPage(),
);
