import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_target.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';
import 'package:gym_tracker/features/settings/domain/entities/app_settings.dart';
import 'package:gym_tracker/features/settings/presentation/widgets/settings_tiles.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Language, theme and app version settings. Pure UI: state comes in,
/// changes go out through callbacks, so it works with any state-management
/// choice.
class SettingsView extends StatelessWidget {
  const new({
    required this.settings,
    required this.onLocaleChanged,
    required this.onThemeModeChanged,
    this.onOpenHelp,
    this.guideAi,
    this.onGuideAiChanged,
    this.onOpenPlan,
    this.backup,
    this.onOpenAccount,
    this.onJoinGym,
    this.onOpenLicenses,
    this.onOpenPrivacy,
    this.onOpenBodyPrivacy,
    this.onOpenTerms,
    this.onOpenMoveCheck,
    this.bodyUnits,
    this.onBodyUnitsChanged,
    this.askEffort,
    this.onAskEffortChanged,
    super.key,
  });

  /// The units body numbers show in (`body_progress` flag on); the Body
  /// units row is hidden while null.
  final BodyUnitSystem? bodyUnits;
  final ValueChanged<BodyUnitSystem>? onBodyUnitsChanged;

  /// Whether the workout asks how many reps were left; the switch row (in the
  /// Workout card) is hidden while null (the `set_effort` flag is off).
  final bool? askEffort;
  final ValueChanged<bool>? onAskEffortChanged;

  final AppSettings settings;
  final ValueChanged<Locale?> onLocaleChanged;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  /// Opens the help sheet; the Help row is hidden while null (the
  /// `in_app_guide` flag is off).
  final VoidCallback? onOpenHelp;

  /// Whether AI answers in Help are allowed; the switch row is hidden while
  /// null (the `in_app_guide_ai` flag is off).
  final bool? guideAi;
  final ValueChanged<bool>? onGuideAiChanged;

  /// Opens the plan editor; the Workout section is hidden while null.
  final VoidCallback? onOpenPlan;

  /// The Backup card (`BackupCard`), or null while backup is not offered.
  final Widget? backup;

  /// "My account" for people signed in to a gym; else [onJoinGym] offers
  /// "Join your gym". Both null (gym accounts off) hides the section.
  final VoidCallback? onOpenAccount;
  final VoidCallback? onJoinGym;

  /// Opens the open-source licenses page (fonts, exercise pictures); the row
  /// is hidden while null.
  final VoidCallback? onOpenLicenses;

  /// The privacy policy and the terms on the website: always one tap away
  /// (YouTube API Services Developer Policies III.A).
  final VoidCallback? onOpenPrivacy;
  final VoidCallback? onOpenTerms;

  /// "Measurements and photos" (consent): null while body progress is off or
  /// nobody is signed in.
  final VoidCallback? onOpenBodyPrivacy;

  /// The pose check for testers (null in prod builds and with the
  /// `move_games_debug` flag off).
  final VoidCallback? onOpenMoveCheck;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final languageCode = settings.locale?.languageCode;
    final languages = <(String, Locale?)>[
      (l10n.settingsLanguageSystem, null),
      (l10n.languageEnglish, const Locale('en')),
      (l10n.languageArabic, const Locale('ar')),
    ];
    final languageIndex = switch (languageCode) {
      'en' => 1,
      'ar' => 2,
      _ => 0,
    };
    String themeLabel(ThemeMode mode) => switch (mode) {
      ThemeMode.system => l10n.settingsThemeSystem,
      ThemeMode.light => l10n.settingsThemeLight,
      ThemeMode.dark => l10n.settingsThemeDark,
    };
    return AppScaffold(
      title: l10n.settingsTitle,
      padBottom: false,
      // Grouped cards of compact rows, the value at the end (design board
      // 4: the familiar iOS settings layout, readable on glass).
      body: ListView(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppDimens.md,
          0,
          AppDimens.md,
          AppDimens.xl + context.bottomInset,
        ),
        children: [
          if (onOpenHelp != null)
            AppMenuCard(
              rows: [
                AppMenuRow(
                  key: const Key('settings_help'),
                  label: l10n.guideTitle,
                  icon: AdaptiveIcons.help(context),
                  onTap: onOpenHelp,
                ),
                if (guideAi != null)
                  AppSwitchRow(
                    key: const Key('settings_guide_ai'),
                    label: l10n.settingsGuideAi,
                    detail: l10n.settingsGuideAiDetail,
                    value: guideAi!,
                    onChanged: onGuideAiChanged,
                  ),
              ],
            ),
          if (onOpenPlan != null) ...[
            AppGroupHeader(l10n.settingsWorkout),
            AppMenuCard(
              rows: [
                AppMenuRow(
                  key: const Key('settings_plan'),
                  label: l10n.planTitle,
                  detail: l10n.homeMenuPlanDetail,
                  icon: AdaptiveIcons.planList(context),
                  onTap: onOpenPlan,
                ),
                if (askEffort != null)
                  AppSwitchRow(
                    key: const Key('settings_ask_effort'),
                    label: l10n.settingsAskEffort,
                    detail: l10n.settingsAskEffortDetail,
                    value: askEffort!,
                    onChanged: onAskEffortChanged,
                  ),
              ],
            ),
          ],
          ?backup,
          AppGroupHeader(l10n.settingsAppearance),
          AppMenuCard(
            rows: [
              GuideTargetMarker(
                target: GuideTarget.settingsLanguage,
                child: AppMenuRow(
                  key: const Key('settings_language'),
                  label: l10n.settingsLanguage,
                  icon: AdaptiveIcons.language(context),
                  detail: languages[languageIndex].$1,
                  onTap: () async {
                    final picked = await showSettingsChoice(
                      context: context,
                      title: l10n.settingsLanguage,
                      choices: [for (final l in languages) l.$1],
                      selected: languageIndex,
                    );
                    if (picked != null) onLocaleChanged(languages[picked].$2);
                  },
                ),
              ),
              GuideTargetMarker(
                target: GuideTarget.settingsTheme,
                child: AppMenuRow(
                  key: const Key('settings_theme'),
                  label: l10n.settingsTheme,
                  icon: AdaptiveIcons.theme(context),
                  detail: themeLabel(settings.themeMode),
                  onTap: () async {
                    final picked = await showSettingsChoice(
                      context: context,
                      title: l10n.settingsTheme,
                      choices: [
                        for (final m in ThemeMode.values) themeLabel(m),
                      ],
                      selected: settings.themeMode.index,
                    );
                    if (picked != null) {
                      onThemeModeChanged(ThemeMode.values[picked]);
                    }
                  },
                ),
              ),
              if (bodyUnits case final system? when onBodyUnitsChanged != null)
                AppMenuRow(
                  key: const Key('settings_body_units'),
                  label: l10n.bodyUnitsTitle,
                  icon: AdaptiveIcons.scale(context),
                  detail: system == BodyUnitSystem.metric
                      ? l10n.bodyUnitsMetric
                      : l10n.bodyUnitsImperial,
                  onTap: () async {
                    final picked = await showSettingsChoice(
                      context: context,
                      title: l10n.bodyUnitsTitle,
                      subtitle: l10n.bodyUnitsHelper,
                      choices: [l10n.bodyUnitsMetric, l10n.bodyUnitsImperial],
                      keys: const [
                        Key('settings_body_units_metric'),
                        Key('settings_body_units_imperial'),
                      ],
                      selected: system == BodyUnitSystem.metric ? 0 : 1,
                    );
                    if (picked != null) {
                      onBodyUnitsChanged!(
                        picked == 0
                            ? BodyUnitSystem.metric
                            : BodyUnitSystem.imperial,
                      );
                    }
                  },
                ),
            ],
          ),
          if (onOpenAccount != null || onJoinGym != null) ...[
            AppGroupHeader(l10n.settingsAccount),
            AppMenuCard(
              rows: [
                if (onOpenAccount != null)
                  AppMenuRow(
                    key: const Key('settings_account'),
                    label: l10n.settingsMyAccount,
                    icon: AdaptiveIcons.account(context),
                    onTap: onOpenAccount,
                  )
                else
                  AppMenuRow(
                    key: const Key('settings_join_gym'),
                    label: l10n.settingsJoinGym,
                    icon: AdaptiveIcons.scanQr(context),
                    onTap: onJoinGym,
                  ),
              ],
            ),
          ],
          // The consent text says "Settings → Privacy": keep this heading.
          if (onOpenBodyPrivacy != null) ...[
            AppGroupHeader(l10n.settingsPrivacy),
            AppMenuCard(
              rows: [
                AppMenuRow(
                  key: const Key('settings_body_privacy'),
                  label: l10n.bodyPrivacyRow,
                  icon: AdaptiveIcons.body(context),
                  onTap: onOpenBodyPrivacy,
                ),
              ],
            ),
          ],
          AppGroupHeader(l10n.settingsAbout),
          AppMenuCard(
            rows: [
              const SettingsVersionTile(),
              if (onOpenPrivacy != null)
                AppMenuRow(
                  key: const Key('settings_privacy'),
                  label: l10n.legalPrivacy,
                  icon: AdaptiveIcons.privacy(context),
                  onTap: onOpenPrivacy,
                ),
              if (onOpenTerms != null)
                AppMenuRow(
                  key: const Key('settings_terms'),
                  label: l10n.legalTerms,
                  icon: AdaptiveIcons.terms(context),
                  onTap: onOpenTerms,
                ),
              if (onOpenLicenses != null)
                AppMenuRow(
                  key: const Key('settings_licenses'),
                  label: l10n.settingsLicenses,
                  icon: AdaptiveIcons.licenses(context),
                  onTap: onOpenLicenses,
                ),
              if (onOpenMoveCheck != null)
                AppMenuRow(
                  key: const Key('settings_move_check'),
                  label: l10n.settingsMoveCheck,
                  icon: AdaptiveIcons.moveCheck(context),
                  onTap: onOpenMoveCheck,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
