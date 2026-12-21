import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Opens a sheet to pick one of [choices] (language, theme, body units).
/// [subtitle] is a line under the title; [keys] gives each choice its own
/// key (default `settings_choice_<i>`). Returns the picked index, or null
/// when dismissed.
Future<int?> showSettingsChoice({
  required BuildContext context,
  required String title,
  required List<String> choices,
  required int selected,
  String? subtitle,
  List<Key>? keys,
}) => showAppSheet<int>(
  context: context,
  builder: (sheet) => SafeArea(
    child: Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        0,
        AppDimens.md,
        AppDimens.md,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.xs,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: AppTextStyles.title.copyWith(
                color: sheet.palette.textPrimary,
              ),
            ),
          ),
          if (subtitle != null)
            Text(
              subtitle,
              style: AppTextStyles.caption.copyWith(
                color: sheet.palette.textSecondary,
              ),
            ),
          for (final (i, label) in choices.indexed)
            AppChoiceRow(
              key: keys?[i] ?? Key('settings_choice_$i'),
              label: label,
              selected: i == selected,
              onTap: () => Navigator.of(sheet).pop(i),
            ),
        ],
      ),
    ),
  ),
);

/// The installed app version and build number, e.g. `1.2.3 (45)`. Read from
/// the platform (pubspec `version: 1.2.3+45`), so it always matches what the
/// stores and the update gate see. Empty until it loads.
class SettingsVersionTile extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, snapshot) {
        final info = snapshot.data;
        return AppMenuRow(
          icon: AdaptiveIcons.info(context),
          label: l10n.settingsVersion,
          info: true,
          onTap: null,
          chevron: false,
          detailKey: const Key('settings_version'),
          detailDirection: TextDirection.ltr,
          detail: info == null
              ? null
              : l10n.settingsVersionValue(info.version, info.buildNumber),
        );
      },
    );
  }
}
