import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_series.dart';
import 'package:gym_tracker/features/body/presentation/body_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_format.dart';
import 'package:gym_tracker/features/body/presentation/body_share_gyms.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_share_card.dart';
import 'package:gym_tracker/features/workout/presentation/progress_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The Body screen (docs/designs/body_progress.md §3.8): metric chips, the
/// latest value with its change, the chart, the range, the entries, then the
/// share card of each gym. Data + callbacks only; `BodyPage` wires it.
class BodyView extends StatelessWidget {
  const new({
    required this.state,
    required this.onRetry,
    required this.onAdd,
    required this.onOpenEntry,
    required this.onPickMetric,
    required this.onPickRange,
    this.gyms = const [],
    this.onShare,
    this.onOpenPhotos,
    this.onBackUp,
    this.onReviewConsent,
    super.key,
  });

  final AsyncValue<BodyData> state;
  final VoidCallback onRetry;
  final VoidCallback onAdd;

  /// Tap on an entry: the page opens the edit sheet, or for a gym's entry
  /// the sheet that only deletes.
  final ValueChanged<BodyEntry> onOpenEntry;
  final ValueChanged<BodyMetric> onPickMetric;
  final ValueChanged<BodyRange> onPickRange;

  /// The gyms the member can share with, and the switch's callback (true
  /// when the account took the change).
  final List<BodyShareGym> gyms;
  final Future<bool> Function(
    String membershipId, {
    required bool on,
    bool photos,
  })?
  onShare;

  /// The app bar's Photos button; null hides it.
  final VoidCallback? onOpenPhotos;

  /// Set when the measurements are only on this phone: a banner over them
  /// offers backup.
  final VoidCallback? onBackUp;

  /// Set when backup or a share is on but there is no consent: the entries
  /// stay on this phone, and this opens the question.
  final VoidCallback? onReviewConsent;

  List<Widget> _shareCards() => [
    for (final g in gyms)
      Padding(
        padding: EdgeInsetsDirectional.only(top: AppDimens.sm2),
        child: BodyShareCard(
          key: Key('body_share_${g.membershipId}'),
          gymName: g.name,
          initials: g.initials,
          on: g.on,
          photos: g.photos,
          logo: g.logo,
          color: g.color,
          onChanged: ({required on}) async =>
              await onShare?.call(g.membershipId, on: on) ?? false,
          onPhotosChanged: ({required on}) async =>
              await onShare?.call(g.membershipId, on: true, photos: on) ??
              false,
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppScaffold(
      title: l10n.bodyTitle,
      actions: [
        if (onOpenPhotos != null)
          AppIconButton(
            key: const Key('body_photos_button'),
            icon: AdaptiveIcons.photo(context),
            tooltip: l10n.bodyPhotosAction,
            onPressed: onOpenPhotos!,
          ),
      ],
      padBottom: false,
      body: switch (state) {
        AsyncError(:final error) => ErrorView(
          failure: AppFailure.from(error),
          onRetry: onRetry,
        ),
        AsyncData(:final value) when value.entries.isEmpty => CustomScrollView(
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    EmptyView(
                      icon: AdaptiveIcons.scale(context),
                      message: l10n.bodyEmptyTitle,
                      detail: l10n.bodyEmptyDetail,
                      action: AppPrimaryButton(
                        key: const Key('body_add_button'),
                        label: l10n.bodyAddMeasurement,
                        icon: AdaptiveIcons.add(context),
                        onPressed: onAdd,
                      ),
                    ),
                    Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(
                        AppDimens.md,
                        0,
                        AppDimens.md,
                        AppDimens.md + context.bottomInset,
                      ),
                      child: Column(children: _shareCards()),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        AsyncData(:final value) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _Content(
                data: value,
                onOpenEntry: onOpenEntry,
                onPickMetric: onPickMetric,
                onPickRange: onPickRange,
                shareCards: _shareCards(),
                onBackUp: onBackUp,
                onReviewConsent: onReviewConsent,
              ),
            ),
            // The dock: the button pads itself above the home indicator.
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                AppDimens.sm,
                AppDimens.md,
                AppDimens.md,
              ),
              child: SafeArea(
                top: false,
                child: AppPrimaryButton(
                  key: const Key('body_add_button'),
                  label: l10n.bodyAddMeasurement,
                  icon: AdaptiveIcons.add(context),
                  onPressed: onAdd,
                ),
              ),
            ),
          ],
        ),
        _ => const LoadingView(),
      },
    );
  }
}

class _Content extends StatelessWidget {
  const new({
    required this.data,
    required this.onOpenEntry,
    required this.onPickMetric,
    required this.onPickRange,
    required this.shareCards,
    required this.onBackUp,
    required this.onReviewConsent,
  });

  final BodyData data;
  final ValueChanged<BodyEntry> onOpenEntry;
  final ValueChanged<BodyMetric> onPickMetric;
  final ValueChanged<BodyRange> onPickRange;
  final List<Widget> shareCards;
  final VoidCallback? onBackUp;
  final VoidCallback? onReviewConsent;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final metric = data.metric!;
    final header = <Widget>[
      if (onBackUp != null)
        Padding(
          padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm2),
          child: AppBanner(
            key: const Key('body_only_phone_banner'),
            icon: AdaptiveIcons.cloudUpload(context),
            text: l10n.bodyOnlyOnPhone,
            actionLabel: l10n.bodyOnlyOnPhoneAction,
            onAction: onBackUp,
            actionKey: const Key('body_only_phone_action'),
          ),
        ),
      if (onReviewConsent != null)
        Padding(
          padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm2),
          child: AppBanner(
            key: const Key('body_consent_line'),
            icon: AdaptiveIcons.privacy(context),
            text: l10n.bodyConsentLineText,
            actionLabel: l10n.bodyConsentLineAction,
            onAction: onReviewConsent,
            actionKey: const Key('body_consent_review'),
          ),
        ),
      if (data.pendingCount > 0)
        Padding(
          padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm2),
          child: AppBanner(
            key: const Key('body_pending_banner'),
            icon: AdaptiveIcons.offline(context),
            text: l10n.bodyPendingBanner(data.pendingCount),
          ),
        ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm2),
        child: Row(
          spacing: AppDimens.sm,
          children: [
            for (final m in data.metrics)
              AppChoiceChip(
                key: Key('body_metric_${m.name}'),
                label: BodyFormat.metricName(l10n, m),
                selected: m == metric,
                onTap: () => onPickMetric(m),
              ),
          ],
        ),
      ),
      _ChartCard(data: data, metric: metric, onPickRange: onPickRange),
      Padding(
        padding: EdgeInsetsDirectional.only(top: AppDimens.sm),
        child: AppSectionLabel(l10n.bodyEntriesLabel),
      ),
    ];
    final entries = data.entries;
    return ListView.builder(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        AppDimens.sm,
        AppDimens.md,
        AppDimens.sm,
      ),
      itemCount: header.length + entries.length + 1,
      itemBuilder: (context, i) {
        if (i < header.length) return header[i];
        final at = i - header.length;
        if (at == entries.length) return Column(children: shareCards);
        final e = entries[at];
        return _EntryRow(
          entry: e,
          data: data,
          divider: at < entries.length - 1,
          onTap: () => onOpenEntry(e),
        );
      },
    );
  }
}

class _ChartCard extends StatelessWidget {
  const new({
    required this.data,
    required this.metric,
    required this.onPickRange,
  });

  final BodyData data;
  final BodyMetric metric;
  final ValueChanged<BodyRange> onPickRange;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final units = data.units;
    final series = data.series;
    final range = BodyFormat.rangeLong(l10n, data.range);
    final latest = data.latest(metric)!;
    final change = series.change;
    final first = series.first;
    final caption = change != null && first != null
        ? l10n.bodyFromCaption(
            range,
            BodyFormat.value(l10n, units, metric, first.value),
          )
        : series.points.length == 1
        ? '$range · ${l10n.bodyOnlyOne}'
        : range;
    final unit = BodyFormat.unit(l10n, units, metric);
    final bigNumber = BodyFormat.number(units, metric, latest);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          Text(
            BodyFormat.metricName(l10n, metric),
            style: AppTextStyles.caption.copyWith(
              color: palette.textSecondary,
              fontWeight: FontWeight.w700,
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: AppDimens.sm2,
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text.rich(
                      key: const Key('body_latest'),
                      // The root style carries the hero number's tabular
                      // figures; the unit beside it is smaller.
                      style: AppTextStyles.numXL.copyWith(
                        color: palette.textPrimary,
                      ),
                      TextSpan(
                        text: bigNumber,
                        children: [
                          TextSpan(
                            text: metric.unit == '%' ? '%' : ' $unit',
                            style: AppTextStyles.body.copyWith(
                              color: palette.textSecondary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Never a good-or-bad colour: losing or gaining can both be
              // the goal.
              if (change != null)
                Text(
                  BodyFormat.change(l10n, units, metric, change),
                  key: const Key('body_change'),
                  style: AppTextStyles.label.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
            ],
          ),
          Text(
            caption,
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
          if (series.points.isEmpty)
            Padding(
              padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.md),
              child: Text(
                l10n.bodyNoDataInRange,
                key: const Key('body_no_data'),
                textAlign: TextAlign.center,
                style: AppTextStyles.body.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            )
          else
            AppLineChart(
              key: const Key('body_chart'),
              points: [
                for (final p in series.points) AppChartPoint(p.at, p.value),
              ],
              semanticsLabel: series.points.length > 1
                  ? l10n.bodyChartSummary(
                      BodyFormat.metricName(l10n, metric),
                      range,
                      BodyFormat.value(
                        l10n,
                        units,
                        metric,
                        series.first!.value,
                      ),
                      BodyFormat.value(l10n, units, metric, series.last!.value),
                    )
                  : l10n.bodyChartSingle(
                      BodyFormat.metricName(l10n, metric),
                      range,
                      BodyFormat.value(l10n, units, metric, series.last!.value),
                    ),
              formatValue: (v) => BodyFormat.value(l10n, units, metric, v),
            ),
          Row(
            spacing: AppDimens.xs,
            children: [
              for (final r in BodyRange.values)
                Expanded(
                  child: AppChoiceChip(
                    key: Key('body_range_${r.name}'),
                    label: BodyFormat.rangeShort(l10n, r),
                    semanticLabel: BodyFormat.rangeLong(l10n, r),
                    selected: r == data.range,
                    onTap: () => onPickRange(r),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const new({
    required this.entry,
    required this.data,
    required this.divider,
    required this.onTap,
  });

  final BodyEntry entry;
  final BodyData data;
  final bool divider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final gym = entry.source == BodySource.gym;
    return AppListRow(
      key: Key('body_entry_${entry.id}'),
      leading: AppLogoTile.icon(
        entry.values.containsKey(BodyMetric.weight)
            ? AdaptiveIcons.scale(context)
            : AdaptiveIcons.body(context),
        size: 40,
      ),
      title: BodyFormat.rowTitle(l10n, data.units, entry),
      detail: ProgressFormat.date(l10n, entry.measuredAt, data.now.toLocal()),
      divider: divider,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: AppDimens.sm,
        children: [
          if (data.photoCounts[entry.id] case final count? when count > 0)
            Semantics(
              label: l10n.bodyEntryPhotoCount(count),
              excludeSemantics: true,
              child: Row(
                key: Key('body_entry_photos_${entry.id}'),
                mainAxisSize: MainAxisSize.min,
                spacing: AppDimens.xs,
                children: [
                  Icon(
                    AdaptiveIcons.photo(context),
                    size: AppDimens.iconMd,
                    color: palette.textSecondary,
                  ),
                  Text(
                    '$count',
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          if (gym)
            AppBadge(
              label: entry.kind == BodyEntryKind.inbody
                  ? l10n.bodyBadgeGymInbody
                  : l10n.bodyBadgeGym,
              tone: AppTone.keep,
            ),
          Icon(
            AdaptiveIcons.forward(context),
            textDirection: Directionality.of(context),
            color: palette.textSecondary,
          ),
        ],
      ),
      onTap: onTap,
    );
  }
}
