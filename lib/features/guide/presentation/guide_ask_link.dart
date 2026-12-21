import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/guide/presentation/guide_sheet.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "Not sure what to do? Ask": a small link under an empty or error message.
/// It opens the help sheet with [query] already typed (the AI is not called
/// until the person presses Ask). Nothing shows while the help is off
/// (`Flags.inAppGuide`).
class GuideAskLink extends ConsumerWidget {
  const new({required this.query, this.error = false, super.key});

  /// The question put in the help search.
  final String query;

  /// Under an error message (analytics source `error_state`) rather than an
  /// empty one (`empty_state`).
  final bool error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(inAppGuideEnabledProvider)) return const SizedBox.shrink();
    final label = context.l10n.guideAskLink;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppDimens.minTouchTarget),
        child: InkWell(
          key: const Key('guide_ask_link'),
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          onTap: () => showGuideSheet(
            context,
            query: query,
            source: error ? 'error_state' : 'empty_state',
          ),
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: AppDimens.md,
              vertical: AppDimens.sm,
            ),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: AppTextStyles.body.copyWith(
                  // Readable on both themes (the brand red is not, as text).
                  color: context.palette.textSecondary,
                  decoration: TextDecoration.underline,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
