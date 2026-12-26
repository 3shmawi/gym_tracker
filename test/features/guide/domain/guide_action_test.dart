import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/router/app_route_name.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_target.dart';

void main() {
  test('the shared list, in order', () {
    expect(GuideAction.values.map((a) => a.name), [
      'changePlan',
      'startWorkout',
      'seeProgress',
      'exerciseHistory',
      'howToExercise',
      'browseLibrary',
      'writeNote',
      'trackBody',
      'backUp',
      'changeLanguage',
      'changeTheme',
      'myProfile',
      'gymNews',
      'gymCard',
      'joinGym',
      'moveGames',
      'trackNutrition',
      'logEffort',
    ]);
  });

  test('routes, params and targets follow the spec table', () {
    expect(GuideAction.changePlan.route, AppRouteName.plan);
    expect(GuideAction.changePlan.target, GuideTarget.planDays);
    expect(GuideAction.startWorkout.route, AppRouteName.home);
    expect(GuideAction.startWorkout.target, GuideTarget.homeStart);
    expect(GuideAction.exerciseHistory.route, AppRouteName.progress);
    expect(GuideAction.exerciseHistory.target, GuideTarget.progressLifts);
    expect(GuideAction.howToExercise.route, AppRouteName.libraryExercise);
    expect(GuideAction.howToExercise.param, GuideParam.exerciseId);
    expect(GuideAction.changeLanguage.target, GuideTarget.settingsLanguage);
    expect(GuideAction.changeTheme.target, GuideTarget.settingsTheme);
    expect(GuideAction.joinGym.route, AppRouteName.join);
    expect(GuideAction.moveGames.route, AppRouteName.move);
    expect(GuideAction.trackNutrition.route, AppRouteName.nutrition);
    expect(GuideAction.logEffort.route, AppRouteName.home);
    expect(GuideAction.logEffort.target, GuideTarget.homeStart);
    expect(GuideAction.values.where((a) => a.param != null), [
      GuideAction.howToExercise,
    ]);
  });

  test('no action points at the deny list', () {
    for (final action in GuideAction.values) {
      expect(
        guideDeniedRoutes,
        isNot(contains(action.route)),
        reason: action.name,
      );
    }
  });

  test('the deny list is part of the router', () {
    expect(guideDeniedRoutes.length, 20);
    expect(AppRouteName.values, containsAll(guideDeniedRoutes));
  });

  group('suggestedFor', () {
    test('home: the first three that list home', () {
      expect(GuideAction.suggestedFor('home'), [
        GuideAction.changePlan,
        GuideAction.startWorkout,
        GuideAction.seeProgress,
      ]);
    });

    test('settings and progress use their own rows', () {
      expect(GuideAction.suggestedFor('settings'), [
        GuideAction.backUp,
        GuideAction.changeLanguage,
        GuideAction.changeTheme,
      ]);
      expect(GuideAction.suggestedFor('progress'), [
        GuideAction.startWorkout,
        GuideAction.exerciseHistory,
        GuideAction.trackBody,
      ]);
      expect(GuideAction.suggestedFor('profile'), [
        GuideAction.gymNews,
        GuideAction.gymCard,
      ]);
    });

    test('never more than three', () {
      for (final r in AppRouteName.values) {
        expect(GuideAction.suggestedFor(r.id).length, lessThanOrEqualTo(3));
      }
    });

    test('an unknown or missing screen gets the common three', () {
      const common = [
        GuideAction.changePlan,
        GuideAction.startWorkout,
        GuideAction.seeProgress,
      ];
      expect(GuideAction.suggestedFor(null), common);
      expect(GuideAction.suggestedFor('nope'), common);
      expect(GuideAction.suggestedFor('move_play'), common);
    });
  });
}
