import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/router/app_route_name.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_target.dart';

/// A value the screen needs to open, besides its route.
enum GuideParam { exerciseId }

/// What the guide can send a user to: the shared list
/// (docs/designs/in_app_guide.md §4.3). Adding one means a new row in
/// `supabase/functions/guide/actions.json` and texts in both ARB files.
enum GuideAction {
  changePlan(
    AppRouteName.plan,
    target: GuideTarget.planDays,
    suggestedOn: {AppRouteName.home, AppRouteName.plan},
  ),
  startWorkout(
    AppRouteName.home,
    target: GuideTarget.homeStart,
    suggestedOn: {AppRouteName.home, AppRouteName.progress},
  ),
  seeProgress(
    AppRouteName.progress,
    suggestedOn: {AppRouteName.home, AppRouteName.workout},
  ),
  exerciseHistory(
    AppRouteName.progress,
    target: GuideTarget.progressLifts,
    suggestedOn: {AppRouteName.progress},
  ),
  howToExercise(
    AppRouteName.libraryExercise,
    param: GuideParam.exerciseId,
    suggestedOn: {AppRouteName.libraryExercise, AppRouteName.workout},
  ),
  browseLibrary(
    AppRouteName.exerciseLibrary,
    suggestedOn: {AppRouteName.plan, AppRouteName.planDay},
  ),
  writeNote(
    AppRouteName.notes,
    suggestedOn: {AppRouteName.home, AppRouteName.workout},
  ),
  trackBody(AppRouteName.body, suggestedOn: {AppRouteName.progress}),
  backUp(AppRouteName.backup, suggestedOn: {AppRouteName.settings}),
  changeLanguage(
    AppRouteName.settings,
    target: GuideTarget.settingsLanguage,
    suggestedOn: {AppRouteName.settings},
  ),
  changeTheme(
    AppRouteName.settings,
    target: GuideTarget.settingsTheme,
    suggestedOn: {AppRouteName.settings},
  ),
  myProfile(AppRouteName.profile, suggestedOn: {AppRouteName.settings}),
  gymNews(AppRouteName.gymNews, suggestedOn: {AppRouteName.profile}),
  gymCard(AppRouteName.gymCard, suggestedOn: {AppRouteName.profile}),
  joinGym(
    AppRouteName.join,
    suggestedOn: {AppRouteName.home, AppRouteName.settings},
  ),
  moveGames(AppRouteName.move, suggestedOn: {AppRouteName.home}),
  trackNutrition(AppRouteName.nutrition, suggestedOn: {AppRouteName.home}),
  logEffort(
    AppRouteName.home,
    target: GuideTarget.homeStart,
    flag: Flags.setEffort,
    suggestedOn: {AppRouteName.workout},
  );

  new(
    this.route, {
    this.param,
    this.target,
    this.flag,
    this.suggestedOn = const {},
  });

  /// The screen it opens.
  final AppRouteName route;

  /// A value the route needs (the guide checks it before navigating).
  final GuideParam? param;

  /// The control the spotlight points at, if any.
  final GuideTarget? target;

  /// The feature flag it needs besides its route's own rules: for a feature
  /// that lives on a screen everyone can open.
  final String? flag;

  /// The screens (route names) where it is offered first.
  final Set<AppRouteName> suggestedOn;

  /// At most three actions to offer on [routeName] (a `GoRoute` name), in
  /// list order. An unknown screen, or none, gets the common three.
  static List<GuideAction> suggestedFor(String? routeName) {
    final screen = AppRouteName.values.where((r) => r.id == routeName);
    if (screen.isNotEmpty) {
      final hits = [
        for (final a in values)
          if (a.suggestedOn.contains(screen.first)) a,
      ];
      if (hits.isNotEmpty) return hits.take(3).toList();
    }
    return const [changePlan, startWorkout, seeProgress];
  }
}

/// Screens no guide action may open: they delete data, start a camera or
/// need state the guide can't give (a deep link or the app opens them from
/// their own flow). A test keeps every [GuideAction] away from them.
const guideDeniedRoutes = <AppRouteName>{
  AppRouteName.profileDelete,
  AppRouteName.gymCardLink,
  AppRouteName.gymCardCheckin,
  AppRouteName.gymCardRequests,
  AppRouteName.coachCheckin,
  AppRouteName.coachMessages,
  AppRouteName.joinScan,
  AppRouteName.joinCode,
  AppRouteName.joinJoined,
  AppRouteName.joinRequested,
  AppRouteName.welcome,
  AppRouteName.movePlay,
  AppRouteName.moveCount,
  AppRouteName.moveSetup,
  AppRouteName.moveCheck,
  AppRouteName.bodyPhotos,
  AppRouteName.settingsPrivacy,
  AppRouteName.planDay,
  AppRouteName.planExercise,
  AppRouteName.exerciseHistory,
  AppRouteName.workout,
};
