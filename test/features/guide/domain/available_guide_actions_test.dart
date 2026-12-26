import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/router/route_access.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/usecases/available_guide_actions.dart';

RouteAccess access({Set<String> on = const {}, bool signedIn = false}) =>
    RouteAccess(
      isEnabled: (flag) async => on.contains(flag),
      isSignedIn: () => signedIn,
    );

void main() {
  test('with every flag off, only the ungated screens', () async {
    final set = await availableGuideActions(access: access(), hasGym: false);
    expect(set, {
      GuideAction.changePlan,
      GuideAction.startWorkout,
      GuideAction.seeProgress,
      GuideAction.exerciseHistory,
      GuideAction.howToExercise,
      GuideAction.browseLibrary,
      GuideAction.changeLanguage,
      GuideAction.changeTheme,
    });
  });

  test('joinGym shows with the join flag and no gym', () async {
    final on = access(on: {Flags.gymJoin});
    expect(
      await availableGuideActions(access: on, hasGym: false),
      contains(GuideAction.joinGym),
    );
  });

  test('joinGym hides once the person has a gym', () async {
    final on = access(on: {Flags.gymJoin}, signedIn: true);
    final set = await availableGuideActions(access: on, hasGym: true);
    expect(set, isNot(contains(GuideAction.joinGym)));
    expect(set, containsAll([GuideAction.myProfile, GuideAction.gymNews]));
  });

  test('a flag that is off hides its actions', () async {
    final set = await availableGuideActions(
      access: access(on: {Flags.gymJoin}),
      hasGym: false,
    );
    expect(set, isNot(contains(GuideAction.writeNote)));
    expect(set, isNot(contains(GuideAction.trackBody)));
    expect(set, isNot(contains(GuideAction.backUp)));
    expect(set, isNot(contains(GuideAction.moveGames)));
    expect(set, isNot(contains(GuideAction.trackNutrition)));
    expect(set, isNot(contains(GuideAction.logEffort)));
    expect(set, isNot(contains(GuideAction.myProfile)), reason: 'signed out');

    final all = await availableGuideActions(
      access: access(
        on: {
          Flags.gymJoin,
          Flags.notes,
          Flags.bodyProgress,
          Flags.trainingBackup,
          Flags.moveGames,
          Flags.gymCard,
          Flags.nutrition,
          Flags.setEffort,
        },
        signedIn: true,
      ),
      hasGym: false,
    );
    expect(all, GuideAction.values.toSet());
  });

  test('nutrition and effort each follow their own flag', () async {
    final nutrition = await availableGuideActions(
      access: access(on: {Flags.nutrition}),
      hasGym: false,
    );
    expect(nutrition, contains(GuideAction.trackNutrition));
    expect(nutrition, isNot(contains(GuideAction.logEffort)));

    final effort = await availableGuideActions(
      access: access(on: {Flags.setEffort}),
      hasGym: false,
    );
    expect(effort, contains(GuideAction.logEffort));
    expect(effort, isNot(contains(GuideAction.trackNutrition)));
  });

  test('every offered action opens its route', () async {
    final states = [
      access(),
      access(on: {Flags.gymJoin}),
      access(on: {Flags.gymJoin}, signedIn: true),
      access(on: {Flags.gymJoin, Flags.gymCard}, signedIn: true),
      access(on: {Flags.notes, Flags.moveGames}),
    ];
    for (final state in states) {
      final set = await availableGuideActions(access: state, hasGym: false);
      for (final action in set) {
        expect(await state.allows(action.route), isTrue, reason: action.name);
      }
    }
  });
}
