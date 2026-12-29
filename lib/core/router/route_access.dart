import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/router/app_route_name.dart';

/// The rules that decide whether a route opens for this person right now
/// (feature flags and sign-in). The router's redirects and the in-app guide
/// both ask here, so there is one copy of the rules.
///
/// Not covered, because they depend on state or link parameters and not on
/// flags: the first-launch check of the home screen and the Move exercise id.
class RouteAccess {
  const new({required this.isEnabled, required this.isSignedIn});

  /// `FeatureFlags.isEnabled`.
  final Future<bool> Function(String flag) isEnabled;

  /// `Dependencies.accountRepository.session.isSignedIn`.
  final bool Function() isSignedIn;

  /// The invite and join screens (`gym_join`).
  Future<bool> get joinOpen => isEnabled(Flags.gymJoin);

  /// Backup (`training_backup`).
  Future<bool> get backupOpen => isEnabled(Flags.trainingBackup);

  /// Screens that need an account: the join flag on and signed in.
  Future<bool> get accountOpen async => await joinOpen && isSignedIn();

  /// The coach screens: an account and `online_coaching`.
  Future<bool> get coachOpen async =>
      await accountOpen && await isEnabled(Flags.onlineCoaching);

  /// The gym card screens (`gym_card`).
  Future<bool> get gymCardOpen => isEnabled(Flags.gymCard);

  /// `/profile/card/requests` (`gym_requests`).
  Future<bool> get gymRequestsOpen => isEnabled(Flags.gymRequests);

  /// Move games (`move_games`).
  Future<bool> get moveOpen => isEnabled(Flags.moveGames);

  /// Notes (`notes`).
  Future<bool> get notesOpen => isEnabled(Flags.notes);

  /// Body progress (`body_progress`).
  Future<bool> get bodyOpen => isEnabled(Flags.bodyProgress);

  /// Nutrition (`nutrition`).
  Future<bool> get nutritionOpen => isEnabled(Flags.nutrition);

  /// Whether [route] opens now, counting every gate above it in the tree.
  Future<bool> allows(AppRouteName route) async => switch (route) {
    AppRouteName.welcome ||
    AppRouteName.join ||
    AppRouteName.joinScan ||
    AppRouteName.joinJoined ||
    AppRouteName.joinRequested ||
    AppRouteName.joinCode => await joinOpen,
    AppRouteName.backup => await backupOpen,
    AppRouteName.profile ||
    AppRouteName.profileDelete ||
    AppRouteName.gymNews => await accountOpen,
    AppRouteName.gymCard ||
    AppRouteName.gymCardLink ||
    AppRouteName.gymCardCheckin => await accountOpen && await gymCardOpen,
    AppRouteName.gymCardRequests =>
      await accountOpen && await gymCardOpen && await gymRequestsOpen,
    AppRouteName.coachCheckin || AppRouteName.coachMessages => await coachOpen,
    AppRouteName.notes => await notesOpen,
    AppRouteName.body ||
    AppRouteName.bodyPhotos ||
    AppRouteName.settingsPrivacy => await bodyOpen,
    AppRouteName.nutrition ||
    AppRouteName.nutritionTargets => await nutritionOpen,
    AppRouteName.moveCheck ||
    AppRouteName.move ||
    AppRouteName.moveSetup ||
    AppRouteName.movePlay ||
    AppRouteName.moveCount => await moveOpen,
    AppRouteName.home ||
    AppRouteName.workout ||
    AppRouteName.progress ||
    AppRouteName.exerciseHistory ||
    AppRouteName.plan ||
    AppRouteName.planDay ||
    AppRouteName.planExercise ||
    AppRouteName.exerciseLibrary ||
    AppRouteName.libraryExercise ||
    AppRouteName.settings => true,
  };
}

/// The app's real rules: PostHog flags and the Supabase session.
final appRouteAccess = RouteAccess(
  isEnabled: FeatureFlags.isEnabled,
  isSignedIn: () => Dependencies.accountRepository.session.isSignedIn,
);

/// Tests override this with fake flags and a fake session.
final routeAccessProvider = Provider<RouteAccess>((ref) => appRouteAccess);
