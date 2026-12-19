import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/presentation/body_format.dart';
import 'package:gym_tracker/features/body/presentation/body_photos_controller.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_compare_sheet.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_photo_tile.dart';
import 'package:gym_tracker/features/workout/presentation/progress_format.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/plan_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The progress photos (docs/designs/body_progress.md §3.8): a grid grouped by
/// measurement day, a full-screen viewer with delete, and "Compare". Data +
/// callbacks only; `BodyPhotosPage` wires it.
class BodyPhotosView extends StatelessWidget {
  const new({
    required this.state,
    required this.onRetry,
    required this.loadBytes,
    required this.onDownload,
    required this.onDelete,
    this.onCompared,
    super.key,
  });

  final AsyncValue<BodyPhotosData> state;
  final VoidCallback onRetry;

  /// The picture on this phone (or a downloaded copy); null when there is
  /// none.
  final Future<Uint8List?> Function(String id) loadBytes;

  /// Downloads a photo the phone doesn't have; true when it is there now
  /// (the callback says why when not).
  final Future<bool> Function(String id) onDownload;

  /// Deletes a photo; true when done.
  final Future<bool> Function(String id) onDelete;

  /// The member opened a comparison (analytics).
  final ValueChanged<BodyPose>? onCompared;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppScaffold(
      title: l10n.bodyPhotosTitle,
      body: switch (state) {
        AsyncError(:final error) => ErrorView(
          failure: AppFailure.from(error),
          onRetry: onRetry,
        ),
        AsyncData(:final value) when value.photos.isEmpty => EmptyView(
          icon: AdaptiveIcons.photo(context),
          message: l10n.bodyPhotosEmptyTitle,
          detail: l10n.bodyPhotosEmptyDetail,
        ),
        AsyncData(:final value) => Column(
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                AppDimens.sm,
                AppDimens.md,
                0,
              ),
              child: AppSecondaryButton(
                key: const Key('body_photos_compare'),
                compact: true,
                label: l10n.bodyPhotosCompare,
                onPressed: () => unawaited(
                  showAppSheet<void>(
                    context: context,
                    builder: (_) => BodyCompareSheet(
                      days: value.days,
                      units: value.units,
                      loadBytes: loadBytes,
                      onCompared: onCompared,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _Days(
                data: value,
                loadBytes: loadBytes,
                onDownload: onDownload,
                onDelete: onDelete,
              ),
            ),
          ],
        ),
        _ => const LoadingView(),
      },
    );
  }
}

class _Days extends StatelessWidget {
  const new({
    required this.data,
    required this.loadBytes,
    required this.onDownload,
    required this.onDelete,
  });

  final BodyPhotosData data;
  final Future<Uint8List?> Function(String id) loadBytes;
  final Future<bool> Function(String id) onDownload;
  final Future<bool> Function(String id) onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final days = data.days;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - 2 * AppDimens.md;
        final columns = width >= 520 ? 5 : 3;
        final gap = AppDimens.sm;
        final tile = (width - gap * (columns - 1)) / columns;
        return ListView.builder(
          padding: EdgeInsetsDirectional.fromSTEB(
            AppDimens.md,
            AppDimens.sm,
            AppDimens.md,
            AppDimens.md + context.bottomInset,
          ),
          itemCount: days.length,
          itemBuilder: (context, i) {
            final day = days[i];
            final weight = day.entry?.values[BodyMetric.weight];
            final date = ProgressFormat.date(l10n, day.day, data.now.toLocal());
            return Padding(
              key: Key('body_photos_day_$i'),
              padding: EdgeInsetsDirectional.only(bottom: AppDimens.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppDimens.sm,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            date,
                            style: AppTextStyles.label.copyWith(
                              color: palette.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      if (weight != null)
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            BodyFormat.value(
                              l10n,
                              data.units,
                              BodyMetric.weight,
                              weight,
                            ),
                            style: AppTextStyles.caption.copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                  Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final p in day.photos)
                        BodyPhotoTile(
                          key: Key('body_photo_${p.id}'),
                          photo: p,
                          size: tile,
                          dateLabel: date,
                          loadBytes: loadBytes,
                          onDownload: onDownload,
                          onOpen: (bytes) =>
                              unawaited(_open(context, p, date, bytes)),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _open(
    BuildContext context,
    BodyPhoto photo,
    String date,
    Uint8List bytes,
  ) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => BodyPhotoViewer(
        bytes: bytes,
        title: '$date · ${BodyFormat.poseName(context.l10n, photo.pose)}',
        onDelete: () => onDelete(photo.id),
      ),
    ),
  );
}

/// One photo, full screen: pinch to zoom, and Delete (after a question).
class BodyPhotoViewer extends StatefulWidget {
  const new({
    required this.bytes,
    required this.title,
    required this.onDelete,
    super.key,
  });

  final Uint8List bytes;
  final String title;

  /// true when deleted (the viewer closes).
  final Future<bool> Function() onDelete;

  @override
  State<BodyPhotoViewer> createState() => _BodyPhotoViewerState();
}

class _BodyPhotoViewerState extends State<BodyPhotoViewer> {
  bool _busy = false;

  Future<void> _delete() async {
    final l10n = context.l10n;
    final sure = await showPlanDeleteSheet(
      context,
      title: l10n.bodyPhotoDeleteTitle,
      body: l10n.bodyPhotoDeleteBody,
      confirmLabel: l10n.bodyPhotoDelete,
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    final done = await widget.onDelete();
    if (!mounted) return;
    if (done) {
      Navigator.of(context).pop();
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppScaffold(
      title: widget.title,
      leading: AppIconButton(
        key: const Key('body_photo_close'),
        icon: AdaptiveIcons.close(context),
        tooltip: l10n.commonClose,
        onPressed: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: InteractiveViewer(
              key: const Key('body_photo_zoom'),
              maxScale: 5,
              child: Center(
                child: Image.memory(
                  widget.bytes,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  semanticLabel: widget.title,
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsetsDirectional.all(AppDimens.md),
            child: AppDangerButton(
              key: const Key('body_photo_delete'),
              label: l10n.bodyPhotoDelete,
              icon: AdaptiveIcons.delete(context),
              onPressed: _busy ? null : () => unawaited(_delete()),
            ),
          ),
        ],
      ),
    );
  }
}
