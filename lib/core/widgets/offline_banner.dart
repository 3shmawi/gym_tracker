import 'package:flutter/material.dart';
import 'package:gym_tracker/core/network/connectivity.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// While offline, a slim strip at the top of every screen, under the status
/// bar: the screen moves down by its height, so it never covers a button
/// (the bottom one covered Start, the sheets' buttons and the workout pill).
/// It uses the screen's own surface and text colours, so it reads well in
/// light and dark mode, with the amber "down" colour on the icon only.
class OfflineBanner extends StatelessWidget {
  const new({required this.child, this.onlineChanges, super.key});

  final Widget child;

  /// Defaults to the device connectivity; tests pass their own stream.
  final Stream<bool>? onlineChanges;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: onlineChanges ?? ConnectivityStatus.onlineChanges,
      initialData: true,
      builder: (context, snapshot) {
        final offline = snapshot.data == false;
        final media = MediaQuery.of(context);
        return Column(
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              alignment: AlignmentDirectional.topCenter,
              child: offline
                  ? _Strip(topInset: media.padding.top)
                  : const SizedBox(width: double.infinity),
            ),
            Expanded(
              // The strip already sits under the status bar: the screen
              // below starts at its bottom edge.
              child: offline
                  ? MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      child: child,
                    )
                  : child,
            ),
          ],
        );
      },
    );
  }
}

class _Strip extends StatelessWidget {
  const new({required this.topInset});

  final double topInset;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        key: const Key('offline_banner'),
        color: palette.surfaceSolid,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.fillSubtle)),
          ),
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              AppDimens.md,
              topInset + AppDimens.xs,
              AppDimens.md,
              AppDimens.xs + 2,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: AppDimens.sm,
              children: [
                Icon(
                  Icons.cloud_off_outlined,
                  color: palette.trendDown,
                  size: AppDimens.scaled(18),
                ),
                Flexible(
                  child: Text(
                    context.l10n.offlineBanner,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
