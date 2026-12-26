import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_entry.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_target.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The texts of the guide in one language, read from the ARB files.
extension GuideTexts on AppLocalizations {
  String guideTitleOf(GuideAction action) => switch (action) {
    GuideAction.changePlan => guideChangePlanTitle,
    GuideAction.startWorkout => guideStartWorkoutTitle,
    GuideAction.seeProgress => guideSeeProgressTitle,
    GuideAction.exerciseHistory => guideExerciseHistoryTitle,
    GuideAction.howToExercise => guideHowToExerciseTitle,
    GuideAction.browseLibrary => guideBrowseLibraryTitle,
    GuideAction.writeNote => guideWriteNoteTitle,
    GuideAction.trackBody => guideTrackBodyTitle,
    GuideAction.backUp => guideBackUpTitle,
    GuideAction.changeLanguage => guideChangeLanguageTitle,
    GuideAction.changeTheme => guideChangeThemeTitle,
    GuideAction.myProfile => guideMyProfileTitle,
    GuideAction.gymNews => guideGymNewsTitle,
    GuideAction.gymCard => guideGymCardTitle,
    GuideAction.joinGym => guideJoinGymTitle,
    GuideAction.moveGames => guideMoveGamesTitle,
    GuideAction.trackNutrition => guideTrackNutritionTitle,
    GuideAction.logEffort => guideLogEffortTitle,
  };

  String guideStepsOf(GuideAction action) => switch (action) {
    GuideAction.changePlan => guideChangePlanSteps,
    GuideAction.startWorkout => guideStartWorkoutSteps,
    GuideAction.seeProgress => guideSeeProgressSteps,
    GuideAction.exerciseHistory => guideExerciseHistorySteps,
    GuideAction.howToExercise => guideHowToExerciseSteps,
    GuideAction.browseLibrary => guideBrowseLibrarySteps,
    GuideAction.writeNote => guideWriteNoteSteps,
    GuideAction.trackBody => guideTrackBodySteps,
    GuideAction.backUp => guideBackUpSteps,
    GuideAction.changeLanguage => guideChangeLanguageSteps,
    GuideAction.changeTheme => guideChangeThemeSteps,
    GuideAction.myProfile => guideMyProfileSteps,
    GuideAction.gymNews => guideGymNewsSteps,
    GuideAction.gymCard => guideGymCardSteps,
    GuideAction.joinGym => guideJoinGymSteps,
    GuideAction.moveGames => guideMoveGamesSteps,
    GuideAction.trackNutrition => guideTrackNutritionSteps,
    GuideAction.logEffort => guideLogEffortSteps,
  };

  /// Comma-separated search words (Latin or Arabic comma).
  String guideKeywordsOf(GuideAction action) => switch (action) {
    GuideAction.changePlan => guideChangePlanKeywords,
    GuideAction.startWorkout => guideStartWorkoutKeywords,
    GuideAction.seeProgress => guideSeeProgressKeywords,
    GuideAction.exerciseHistory => guideExerciseHistoryKeywords,
    GuideAction.howToExercise => guideHowToExerciseKeywords,
    GuideAction.browseLibrary => guideBrowseLibraryKeywords,
    GuideAction.writeNote => guideWriteNoteKeywords,
    GuideAction.trackBody => guideTrackBodyKeywords,
    GuideAction.backUp => guideBackUpKeywords,
    GuideAction.changeLanguage => guideChangeLanguageKeywords,
    GuideAction.changeTheme => guideChangeThemeKeywords,
    GuideAction.myProfile => guideMyProfileKeywords,
    GuideAction.gymNews => guideGymNewsKeywords,
    GuideAction.gymCard => guideGymCardKeywords,
    GuideAction.joinGym => guideJoinGymKeywords,
    GuideAction.moveGames => guideMoveGamesKeywords,
    GuideAction.trackNutrition => guideTrackNutritionKeywords,
    GuideAction.logEffort => guideLogEffortKeywords,
  };

  /// What the spotlight says about [target].
  String guideSpotOf(GuideTarget target) => switch (target) {
    GuideTarget.planDays => guideSpotPlanDays,
    GuideTarget.homeStart => guideSpotHomeStart,
    GuideTarget.progressLifts => guideSpotProgressLifts,
    GuideTarget.settingsLanguage => guideSpotSettingsLanguage,
    GuideTarget.settingsTheme => guideSpotSettingsTheme,
  };

  /// One searchable entry per action, in this language.
  List<GuideEntry> guideEntries() => [
    for (final action in GuideAction.values)
      GuideEntry(
        action: action,
        title: guideTitleOf(action),
        steps: guideStepsOf(action),
        keywords: [
          for (final k in guideKeywordsOf(action).split(RegExp('[,،]')))
            if (k.trim().isNotEmpty) k.trim(),
        ],
      ),
  ];
}
