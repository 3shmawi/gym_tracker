import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';

/// Where the spotlight's parts go: the hole around the control and the hint
/// bubble next to it.
class SpotlightLayout {
  const new({required this.hole, required this.bubble, required this.below});

  /// The lit area (the control plus padding), clipped to the screen.
  final Rect hole;

  /// The hint bubble's rectangle.
  final Rect bubble;

  /// True when the bubble is under the hole, false when it is above.
  final bool below;
}

/// How many spotlights are up (0 or 1 in practice).
final ValueNotifier<int> _spotlightsUp = ValueNotifier(0);

/// Whether a spotlight is up. What floats above the whole router (the
/// workout pill) steps aside, so it never covers the lit control or the hint.
final appSpotlightUpProvider = NotifierProvider<_SpotlightUp, bool>(
  _SpotlightUp.new,
);

class _SpotlightUp extends Notifier<bool> {
  @override
  bool build() {
    void update() {
      final up = _spotlightsUp.value > 0;
      if (ref.mounted && up != state) state = up;
    }

    _spotlightsUp.addListener(update);
    ref.onDispose(() => _spotlightsUp.removeListener(update));
    return _spotlightsUp.value > 0;
  }
}

/// Works out the spotlight layout. The bubble goes under the hole when it
/// fits, otherwise above; it lines up with the hole's start edge (the left
/// in LTR, the right in RTL) and is kept inside the screen.
SpotlightLayout layoutSpotlight({
  required Rect target,
  required Size screen,
  required Size bubble,
  required TextDirection direction,
  required double padding,
  required double gap,
  required double margin,
}) {
  final screenRect = Offset.zero & screen;
  final hole = target.inflate(padding).intersect(screenRect);
  final fitsBelow = hole.bottom + gap + bubble.height <= screen.height - margin;
  final top = fitsBelow
      ? hole.bottom + gap
      : math.max(margin, hole.top - gap - bubble.height);
  final startX = direction == TextDirection.rtl
      ? hole.right - bubble.width
      : hole.left;
  final maxX = math.max(margin, screen.width - margin - bubble.width);
  final left = startX.clamp(margin, maxX);
  return SpotlightLayout(
    hole: hole,
    bubble: Rect.fromLTWH(left, top, bubble.width, bubble.height),
    below: fitsBelow,
  );
}

/// Dims the screen, leaves a rounded hole around [rect] (global
/// coordinates) and shows [hint] in a bubble next to it: "Tap a day to
/// change it". A tap anywhere, or [autoDismiss], closes it. No animation
/// when the system asks for none; the hint is announced to screen readers.
/// Completes when it closes.
Future<void> showAppSpotlight(
  BuildContext context, {
  required Rect rect,
  required String hint,
  Duration autoDismiss = const Duration(seconds: 4),
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return Future.value();
  final done = Completer<void>();
  late final OverlayEntry entry;
  var closed = false;
  void close() {
    if (closed) return;
    closed = true;
    _spotlightsUp.value--;
    entry
      ..remove()
      ..dispose();
    done.complete();
  }

  final direction = Directionality.of(context);
  final animate = !MediaQuery.disableAnimationsOf(context);
  entry = OverlayEntry(
    builder: (context) => _Spotlight(
      key: const Key('app_spotlight'),
      rect: rect,
      hint: hint,
      animate: animate,
      autoDismiss: autoDismiss,
      onClose: close,
    ),
  );
  overlay.insert(entry);
  _spotlightsUp.value++;
  unawaited(
    SemanticsService.sendAnnouncement(View.of(context), hint, direction),
  );
  return done.future;
}

class _Spotlight extends StatefulWidget {
  const new({
    required this.rect,
    required this.hint,
    required this.animate,
    required this.autoDismiss,
    required this.onClose,
    super.key,
  });

  final Rect rect;
  final String hint;
  final bool animate;
  final Duration autoDismiss;
  final VoidCallback onClose;

  @override
  State<_Spotlight> createState() => _SpotlightState();
}

class _SpotlightState extends State<_Spotlight>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: widget.animate ? 0 : 1,
  );
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.animate) _fade.forward();
    _timer = Timer(widget.autoDismiss, widget.onClose);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = context.palette;
    final direction = Directionality.of(context);
    final screen = MediaQuery.sizeOf(context);
    return FadeTransition(
      opacity: _fade,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onClose,
        child: Semantics(
          container: true,
          liveRegion: true,
          label: widget.hint,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _ScrimPainter(
                    hole: layoutSpotlight(
                      target: widget.rect,
                      screen: screen,
                      bubble: Size.zero,
                      direction: direction,
                      padding: AppDimens.spotlightPadding,
                      gap: AppDimens.sm,
                      margin: AppDimens.md,
                    ).hole,
                    radius: AppDimens.radiusMd,
                    color: scheme.scrim.withValues(
                      alpha: AppDimens.spotlightScrimOpacity,
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: CustomSingleChildLayout(
                  delegate: _BubbleDelegate(
                    target: widget.rect,
                    direction: direction,
                    padding: AppDimens.spotlightPadding,
                    gap: AppDimens.sm,
                    margin: AppDimens.md,
                    maxWidth: AppDimens.spotlightMaxWidth,
                  ),
                  child: ExcludeSemantics(
                    child: Material(
                      color: palette.surfaceSolid,
                      borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                      elevation: 4,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: AppDimens.md,
                          vertical: AppDimens.sm2,
                        ),
                        child: Text(
                          widget.hint,
                          style: AppTextStyles.body.copyWith(
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BubbleDelegate extends SingleChildLayoutDelegate {
  const new({
    required this.target,
    required this.direction,
    required this.padding,
    required this.gap,
    required this.margin,
    required this.maxWidth,
  });

  final Rect target;
  final TextDirection direction;
  final double padding;
  final double gap;
  final double margin;
  final double maxWidth;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.min(maxWidth, constraints.maxWidth - 2 * margin),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final layout = layoutSpotlight(
      target: target,
      screen: size,
      bubble: childSize,
      direction: direction,
      padding: padding,
      gap: gap,
      margin: margin,
    );
    return layout.bubble.topLeft;
  }

  @override
  bool shouldRelayout(_BubbleDelegate old) =>
      old.target != target ||
      old.direction != direction ||
      old.padding != padding ||
      old.gap != gap ||
      old.margin != margin ||
      old.maxWidth != maxWidth;
}

class _ScrimPainter extends CustomPainter {
  const new({required this.hole, required this.radius, required this.color});

  final Rect hole;
  final double radius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      Path()..addRRect(RRect.fromRectAndRadius(hole, Radius.circular(radius))),
    );
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ScrimPainter old) =>
      old.hole != hole || old.radius != radius || old.color != color;
}
