import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:intl/intl.dart' show DateFormat;

/// One point of an [AppLineChart]: a value at a moment.
@immutable
class AppChartPoint {
  const new(this.at, this.value);

  final DateTime at;
  final double value;
}

/// Where the points of a chart sit inside a box: pure maths, so it can be
/// tested without painting ([chartLayout]).
@immutable
class ChartGeometry {
  const new({required this.offsets, required this.yMin, required this.yMax});

  /// One per point, in the box's pixels (origin top start of the *left* edge:
  /// already mirrored for right-to-left).
  final List<Offset> offsets;

  /// The value at the bottom and at the top of the box (padded, never equal).
  final double yMin;
  final double yMax;
}

/// The positions of [points] (oldest first) in a box of [size], with [inset]
/// room at the sides for the end dots. Time runs along x, in proportion to
/// the time between points; [rtl] mirrors it (oldest at the right). One
/// point sits in the centre; points at the same moment share the centre. A
/// flat series gets a padded y range, so there is never a division by zero.
ChartGeometry chartLayout({
  required List<AppChartPoint> points,
  required Size size,
  required bool rtl,
  double inset = 0,
}) {
  if (points.isEmpty) {
    return const ChartGeometry(offsets: [], yMin: 0, yMax: 1);
  }
  var lo = points.first.value;
  var hi = points.first.value;
  for (final p in points) {
    lo = math.min(lo, p.value);
    hi = math.max(hi, p.value);
  }
  final span = hi - lo;
  // Flat: one unit (or 5 %) either side; otherwise 12 % of the range.
  final pad = span == 0 ? math.max(1, lo.abs() * 0.05) : span * 0.12;
  final yMin = lo - pad;
  final yMax = hi + pad;
  final t0 = points.first.at.millisecondsSinceEpoch;
  final t1 = points.last.at.millisecondsSinceEpoch;
  final width = math.max(0, size.width - 2 * inset);
  double x(AppChartPoint p) {
    final f = t1 == t0 ? 0.5 : (p.at.millisecondsSinceEpoch - t0) / (t1 - t0);
    final fromStart = inset + (points.length == 1 ? 0.5 : f) * width;
    return rtl ? size.width - fromStart : fromStart;
  }

  return ChartGeometry(
    offsets: [
      for (final p in points)
        Offset(x(p), size.height * (1 - (p.value - yMin) / (yMax - yMin))),
    ],
    yMin: yMin,
    yMax: yMax,
  );
}

/// The index of the offset nearest to [dx] along x (ties: the later point);
/// -1 for no points.
int nearestChartIndex(List<Offset> offsets, double dx) {
  var best = -1;
  var bestDistance = double.infinity;
  for (final (i, o) in offsets.indexed) {
    final d = (o.dx - dx).abs();
    if (d <= bestDistance) {
      best = i;
      bestDistance = d;
    }
  }
  return best;
}

/// A line chart for one series over time (docs/designs/body_progress.md
/// §3.8), drawn with a `CustomPainter`: the line in the primary colour, three
/// faint grid lines, a dot on the first and last points, three date labels.
/// Touch or drag to read a point. The time axis follows the reading
/// direction: in right-to-left the oldest point is at the right.
///
/// [compact] is the tiny trend line of a card: no labels, no touch, no grid.
class AppLineChart extends StatefulWidget {
  const new({
    required this.points,
    required this.semanticsLabel,
    this.formatValue,
    this.formatDate,
    this.height = 160,
    this.compact = false,
    super.key,
  });

  /// Oldest first. Empty draws nothing (the screen shows an empty state).
  final List<AppChartPoint> points;

  /// A text summary of the whole chart ("Weight, 3 months: from 84.2 to 81.0
  /// kg"), read instead of the picture.
  final String semanticsLabel;

  /// The value in the touch label; one decimal by default.
  final String Function(double)? formatValue;

  /// A date in the touch label and under the chart; "Dec 2" by default.
  final String Function(DateTime)? formatDate;

  /// Design pixels of the plot (scaled); [compact] ignores it for 28.
  final double height;
  final bool compact;

  @override
  State<AppLineChart> createState() => _AppLineChartState();
}

class _AppLineChartState extends State<AppLineChart> {
  int? _selected;

  String _value(double v) =>
      (widget.formatValue ?? (v) => v.toStringAsFixed(1))(v);

  String _date(BuildContext context, DateTime d) =>
      (widget.formatDate ??
      (d) => (DateFormat.MMMd(
        Localizations.localeOf(context).toString(),
      )..useNativeDigits = false).format(d.toLocal()))(d);

  @override
  void didUpdateWidget(AppLineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.points != widget.points) _selected = null;
  }

  void _select(double dx, ChartGeometry geometry) {
    final i = nearestChartIndex(geometry.offsets, dx);
    if (i >= 0 && i != _selected) setState(() => _selected = i);
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.points;
    if (points.isEmpty) return const SizedBox.shrink();
    final palette = context.palette;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final compact = widget.compact;
    final plotHeight = compact
        ? AppDimens.scaled(28)
        : AppDimens.scaled(widget.height);
    final inset = AppDimens.scaled(compact ? 4 : 8);
    final plot = LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, plotHeight);
        final geometry = chartLayout(
          points: points,
          size: size,
          rtl: rtl,
          inset: inset,
        );
        final selected = _selected;
        final canvas = ExcludeSemantics(
          child: CustomPaint(
            size: size,
            painter: _ChartPainter(
              offsets: geometry.offsets,
              line: Theme.of(context).colorScheme.primary,
              grid: palette.fillSubtle,
              ring: palette.surfaceSolid,
              compact: compact,
              selected: selected,
              scale: AppDimens.scale,
            ),
          ),
        );
        if (compact) return SizedBox(height: plotHeight, child: canvas);
        return SizedBox(
          height: plotHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  key: const Key('chart_touch'),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _select(d.localPosition.dx, geometry),
                  onHorizontalDragStart: (d) =>
                      _select(d.localPosition.dx, geometry),
                  onHorizontalDragUpdate: (d) =>
                      _select(d.localPosition.dx, geometry),
                  child: canvas,
                ),
              ),
              if (selected != null)
                _SelectedLabel(
                  key: const Key('chart_selected'),
                  at: geometry.offsets[selected],
                  width: size.width,
                  value: _value(points[selected].value),
                  date: _date(context, points[selected].at),
                ),
            ],
          ),
        );
      },
    );
    return Semantics(
      label: widget.semanticsLabel,
      container: true,
      image: true,
      excludeSemantics: true,
      child: compact
          ? plot
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppDimens.xs,
              children: [
                plot,
                _DateLabels(points: points, date: (d) => _date(context, d)),
              ],
            ),
    );
  }
}

/// First, middle (in time) and last date under the chart.
class _DateLabels extends StatelessWidget {
  const new({required this.points, required this.date});

  final List<AppChartPoint> points;
  final String Function(DateTime) date;

  @override
  Widget build(BuildContext context) {
    final first = points.first.at;
    final last = points.last.at;
    final middle = DateTime.fromMillisecondsSinceEpoch(
      (first.millisecondsSinceEpoch + last.millisecondsSinceEpoch) ~/ 2,
    );
    final style = AppTextStyles.caption.copyWith(
      color: context.palette.textSecondary,
    );
    Widget label(String text, TextAlign align) => Expanded(
      child: Text(text, textAlign: align, style: style),
    );
    return Padding(
      padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppDimens.sm,
        children: [
          label(date(first), TextAlign.start),
          if (points.length > 1) label(date(middle), TextAlign.center),
          if (points.length > 1) label(date(last), TextAlign.end),
        ],
      ),
    );
  }
}

/// The value and date of the touched point, in a small pill above it.
class _SelectedLabel extends StatelessWidget {
  const new({
    required this.at,
    required this.width,
    required this.value,
    required this.date,
    super.key,
  });

  final Offset at;
  final double width;
  final String value;
  final String date;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final labelWidth = math.min(width, AppDimens.scaled(132));
    final left = (at.dx - labelWidth / 2).clamp(0.0, width - labelWidth);
    return Positioned(
      left: left,
      top: -AppDimens.scaled(30),
      width: labelWidth,
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surfaceSolid,
            borderRadius: BorderRadius.circular(AppDimens.radiusSm),
            border: Border.all(color: palette.fillSubtle),
          ),
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: AppDimens.sm,
              vertical: AppDimens.xs,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '$value · $date',
                style: AppTextStyles.caption.copyWith(
                  color: palette.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChartPainter extends CustomPainter {
  const new({
    required this.offsets,
    required this.line,
    required this.grid,
    required this.ring,
    required this.compact,
    required this.selected,
    required this.scale,
  });

  final List<Offset> offsets;
  final Color line;
  final Color grid;
  final Color ring;
  final bool compact;
  final int? selected;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    if (offsets.isEmpty) return;
    if (!compact) {
      final gridPaint = Paint()
        ..color = grid
        ..strokeWidth = 1;
      for (var i = 0; i < 3; i++) {
        final y = size.height * (0.1 + 0.4 * i);
        canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
      }
    }
    final linePaint = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = compact ? 2 : 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (offsets.length > 1) {
      final path = Path()..moveTo(offsets.first.dx, offsets.first.dy);
      for (final o in offsets.skip(1)) {
        path.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(path, linePaint);
    }
    final fill = Paint()..color = line;
    final ringPaint = Paint()..color = ring;
    void dot(Offset o, double radius, {bool withRing = false}) {
      if (withRing) canvas.drawCircle(o, radius + 2.5, ringPaint);
      canvas.drawCircle(o, radius, fill);
    }

    final r = compact ? 2.5 : 3.5 * scale;
    if (offsets.length > 1) dot(offsets.first, r);
    dot(offsets.last, compact ? 3.5 : 6 * scale, withRing: !compact);
    final s = selected;
    if (s != null && !compact) dot(offsets[s], 6 * scale, withRing: true);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.offsets != offsets ||
      old.line != line ||
      old.grid != grid ||
      old.ring != ring ||
      old.compact != compact ||
      old.selected != selected;
}
