import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_colors.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/presentation/body_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// A square photo in the grid with its pose on it. A photo whose picture is
/// not on this phone (another phone's) is a quiet tile that says "Tap to
/// load"; the tap downloads it, then opens it.
class BodyPhotoTile extends StatefulWidget {
  const new({
    required this.photo,
    required this.size,
    required this.dateLabel,
    required this.loadBytes,
    required this.onDownload,
    required this.onOpen,
    super.key,
  });

  final BodyPhoto photo;
  final double size;
  final String dateLabel;
  final Future<Uint8List?> Function(String id) loadBytes;
  final Future<bool> Function(String id) onDownload;
  final ValueChanged<Uint8List> onOpen;

  @override
  State<BodyPhotoTile> createState() => _BodyPhotoTileState();
}

class _BodyPhotoTileState extends State<BodyPhotoTile> {
  late Future<Uint8List?> _bytes = widget.loadBytes(widget.photo.id);
  bool _loading = false;

  @override
  void didUpdateWidget(BodyPhotoTile old) {
    super.didUpdateWidget(old);
    if (old.photo.id != widget.photo.id) {
      _bytes = widget.loadBytes(widget.photo.id);
    }
  }

  Future<void> _tap(Uint8List? bytes) async {
    if (bytes != null) {
      widget.onOpen(bytes);
      return;
    }
    if (_loading) return;
    setState(() => _loading = true);
    final ok = await widget.onDownload(widget.photo.id);
    if (!mounted) return;
    final next = ok ? widget.loadBytes(widget.photo.id) : _bytes;
    setState(() {
      _loading = false;
      _bytes = next;
    });
    final got = ok ? await next : null;
    if (got != null && mounted) widget.onOpen(got);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final pose = BodyFormat.poseName(l10n, widget.photo.pose);
    const spinner = CircularProgressIndicator.adaptive();
    final label = ColoredBox(
      color: AppColors.photoLabelScrim,
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(
          horizontal: AppDimens.xs,
          vertical: 2,
        ),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            pose,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.caption.copyWith(
              color: AppColors.photoLabelInk,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
    return FutureBuilder<Uint8List?>(
      future: _bytes,
      builder: (context, snapshot) {
        final done = snapshot.connectionState == ConnectionState.done;
        final bytes = snapshot.data;
        final missing = done && bytes == null;
        final caption = missing
            ? (widget.photo.hasLocalFile
                  ? l10n.bodyPhotosTapToLoad
                  : l10n.bodyPhotosOnOtherPhone)
            : null;
        return Semantics(
          button: true,
          label:
              '$pose, ${widget.dateLabel}'
              '${caption == null ? '' : ', $caption'}',
          excludeSemantics: true,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppDimens.radiusSm),
              child: InkWell(
                onTap: done ? () => unawaited(_tap(bytes)) : null,
                child: bytes != null
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(
                            bytes,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            cacheWidth: 360,
                            excludeFromSemantics: true,
                          ),
                          PositionedDirectional(
                            start: 0,
                            end: 0,
                            bottom: 0,
                            child: label,
                          ),
                        ],
                      )
                    // Without a picture the words sit above the pose label
                    // and shrink to fit a small tile at any text size
                    // instead of being cut off.
                    : ColoredBox(
                        color: palette.fillSubtle,
                        child: Column(
                          children: [
                            Expanded(
                              child: Padding(
                                padding: EdgeInsetsDirectional.all(
                                  AppDimens.xs,
                                ),
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: SizedBox(
                                      width: widget.size - 2 * AppDimens.xs,
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        spacing: AppDimens.xs,
                                        children: [
                                          if (_loading || !done)
                                            SizedBox(
                                              width: AppDimens.iconMd,
                                              height: AppDimens.iconMd,
                                              child: spinner,
                                            )
                                          else
                                            Icon(
                                              AdaptiveIcons.photo(context),
                                              color: palette.textSecondary,
                                            ),
                                          if (caption != null)
                                            Text(
                                              caption,
                                              textAlign: TextAlign.center,
                                              style: AppTextStyles.caption
                                                  .copyWith(
                                                    color:
                                                        palette.textSecondary,
                                                  ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            label,
                          ],
                        ),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}
