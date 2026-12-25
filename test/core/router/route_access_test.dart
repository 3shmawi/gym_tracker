import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/router/app_route_name.dart';
import 'package:gym_tracker/core/router/route_access.dart';

RouteAccess access({Set<String> on = const {}, bool signedIn = false}) =>
    RouteAccess(
      isEnabled: (flag) async => on.contains(flag),
      isSignedIn: () => signedIn,
    );

void main() {
  Future<bool> allows(
    AppRouteName route, {
    Set<String> on = const {},
    bool signedIn = false,
  }) => access(on: on, signedIn: signedIn).allows(route);

  test('screens without a gate always open', () async {
    for (final route in [
      AppRouteName.home,
      AppRouteName.workout,
      AppRouteName.progress,
      AppRouteName.exerciseHistory,
      AppRouteName.plan,
      AppRouteName.planDay,
      AppRouteName.planExercise,
      AppRouteName.exerciseLibrary,
      AppRouteName.libraryExercise,
      AppRouteName.settings,
    ]) {
      expect(await allows(route), isTrue, reason: route.name);
    }
  });

  test('join screens need gym_join', () async {
    for (final route in [
      AppRouteName.welcome,
      AppRouteName.join,
      AppRouteName.joinScan,
      AppRouteName.joinJoined,
      AppRouteName.joinRequested,
      AppRouteName.joinCode,
    ]) {
      expect(await allows(route), isFalse, reason: route.name);
      expect(await allows(route, on: {Flags.gymJoin}), isTrue);
    }
  });

  test('backup needs training_backup', () async {
    expect(await allows(AppRouteName.backup), isFalse);
    expect(await allows(AppRouteName.backup, on: {Flags.gymJoin}), isFalse);
    expect(
      await allows(AppRouteName.backup, on: {Flags.trainingBackup}),
      isTrue,
    );
  });

  test('profile and its plain children need gym_join and a session', () async {
    for (final route in [
      AppRouteName.profile,
      AppRouteName.profileDelete,
      AppRouteName.gymNews,
    ]) {
      expect(await allows(route, signedIn: true), isFalse, reason: route.name);
      expect(await allows(route, on: {Flags.gymJoin}), isFalse);
      expect(
        await allows(route, on: {Flags.gymJoin}, signedIn: true),
        isTrue,
        reason: route.name,
      );
    }
  });

  test('the gym card tree also needs gym_card', () async {
    final base = {Flags.gymJoin};
    for (final route in [
      AppRouteName.gymCard,
      AppRouteName.gymCardLink,
      AppRouteName.gymCardCheckin,
    ]) {
      expect(await allows(route, on: base, signedIn: true), isFalse);
      expect(
        await allows(route, on: {...base, Flags.gymCard}, signedIn: true),
        isTrue,
        reason: route.name,
      );
      expect(await allows(route, on: {Flags.gymCard}, signedIn: true), isFalse);
      expect(await allows(route, on: {...base, Flags.gymCard}), isFalse);
    }
  });

  test('gym card requests also need gym_requests', () async {
    final on = {Flags.gymJoin, Flags.gymCard};
    expect(
      await allows(AppRouteName.gymCardRequests, on: on, signedIn: true),
      isFalse,
    );
    expect(
      await allows(
        AppRouteName.gymCardRequests,
        on: {...on, Flags.gymRequests},
        signedIn: true,
      ),
      isTrue,
    );
  });

  test('coach screens need an account and online_coaching', () async {
    for (final route in [
      AppRouteName.coachCheckin,
      AppRouteName.coachMessages,
    ]) {
      final on = {Flags.gymJoin};
      expect(await allows(route, on: on, signedIn: true), isFalse);
      expect(
        await allows(route, on: {...on, Flags.onlineCoaching}, signedIn: true),
        isTrue,
      );
      expect(await allows(route, on: {...on, Flags.onlineCoaching}), isFalse);
    }
  });

  test('notes need the notes flag', () async {
    expect(await allows(AppRouteName.notes), isFalse);
    expect(await allows(AppRouteName.notes, on: {Flags.notes}), isTrue);
  });

  test('body screens need body_progress', () async {
    for (final route in [AppRouteName.body, AppRouteName.bodyPhotos]) {
      expect(await allows(route), isFalse);
      expect(await allows(route, on: {Flags.bodyProgress}), isTrue);
    }
  });

  test('nutrition screens need nutrition', () async {
    for (final route in [
      AppRouteName.nutrition,
      AppRouteName.nutritionTargets,
    ]) {
      expect(await allows(route), isFalse);
      expect(await allows(route, on: {Flags.nutrition}), isTrue);
    }
  });

  test('the move tree needs move_games', () async {
    for (final route in [
      AppRouteName.move,
      AppRouteName.moveSetup,
      AppRouteName.movePlay,
      AppRouteName.moveCount,
      AppRouteName.moveCheck,
    ]) {
      expect(await allows(route), isFalse, reason: route.name);
      expect(await allows(route, on: {Flags.moveGames}), isTrue);
    }
  });

  test('every route has a rule', () async {
    for (final route in AppRouteName.values) {
      expect(await allows(route), isA<bool>());
    }
  });
}
