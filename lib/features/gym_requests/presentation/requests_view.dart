import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show AsyncData, AsyncError, AsyncLoading, AsyncValue;
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/presentation/request_format.dart';
import 'package:gym_tracker/features/gym_requests/presentation/request_widgets.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// My requests: what the member asked their gym and where each request is.
/// The gym's texts (decline reason, note, package) are shown as plain text.
/// Pure UI: [now] is passed so the dates (and the screenshots) are stable.
class RequestsView extends StatelessWidget {
  const new({
    required this.state,
    required this.now,
    required this.onRetry,
    required this.onCancel,
    this.onRefresh,
    super.key,
  });

  final AsyncValue<RequestsLoad> state;

  /// Pull down to read the list again. Null: no pull-to-refresh.
  final Future<void> Function()? onRefresh;
  final DateTime now;
  final VoidCallback onRetry;
  final ValueChanged<MemberRequest> onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppScaffold(
      title: l10n.reqMyRequests,
      padBottom: false,
      body: switch (state) {
        AsyncLoading() => const LoadingView(),
        AsyncError(:final error) => ErrorView(
          failure: AppFailure.from(error),
          onRetry: onRetry,
        ),
        AsyncData(:final value) when value.items.isEmpty => AppRefreshable(
          onRefresh: onRefresh,
          fill: true,
          child: EmptyView(
            key: const Key('requests_empty'),
            icon: AdaptiveIcons.requests(context),
            message: l10n.reqEmptyTitle,
            detail: l10n.reqEmptyBody,
          ),
        ),
        AsyncData(:final value) => AppRefreshable(
          onRefresh: onRefresh,
          child: _List(load: value, now: now, onCancel: onCancel),
        ),
      },
    );
  }
}

class _List extends StatelessWidget {
  const new({required this.load, required this.now, required this.onCancel});

  final RequestsLoad load;
  final DateTime now;
  final ValueChanged<MemberRequest> onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListView(
      physics: AppRefreshable.physics,
      padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.md),
      children: [
        if (load.fromMemory) ...[
          AppBanner(
            key: const Key('requests_offline'),
            icon: AdaptiveIcons.offline(context),
            tone: AppBannerTone.warning,
            text: l10n.reqOfflineNote,
          ),
          SizedBox(height: AppDimens.sm2),
        ],
        for (final item in load.items) ...[
          _Item(
            item: item,
            now: now,
            busy: load.cancellingId == item.id,
            // One cancel at a time; and none while offline (it would fail).
            canCancel: load.cancellingId == null && !load.fromMemory,
            onCancel: () => onCancel(item),
          ),
          SizedBox(height: AppDimens.sm2),
        ],
        SizedBox(height: AppDimens.lg + context.bottomInset),
      ],
    );
  }
}

AppTone _tone(RequestStatus status) => switch (status) {
  RequestStatus.pending => AppTone.neutral,
  RequestStatus.checking => AppTone.keep,
  RequestStatus.accepted => AppTone.fresh,
  RequestStatus.done => AppTone.up,
  RequestStatus.declined ||
  RequestStatus.failed ||
  RequestStatus.expired => AppTone.down,
  RequestStatus.cancelled || RequestStatus.closed => AppTone.neutral,
};

class _Item extends StatelessWidget {
  const new({
    required this.item,
    required this.now,
    required this.busy,
    required this.canCancel,
    required this.onCancel,
  });

  final MemberRequest item;
  final DateTime now;
  final bool busy;
  final bool canCancel;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    TextStyle? body(Color? color) =>
        AppTextStyles.body.copyWith(color: color, height: 1.5);
    final status = item.couldNotApply ? RequestStatus.failed : item.status;
    return AppCard(
      key: Key('request_${item.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.xs,
        children: [
          Semantics(
            header: true,
            child: Text(
              requestKindLabel(l10n, item.kind),
              style: AppTextStyles.title.copyWith(
                color: palette.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            requestDate(l10n, item.createdAt, now),
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppBadge(
              key: Key('request_status_${item.id}'),
              label: requestStatusLabel(l10n, status),
              tone: _tone(status),
            ),
          ),
          if (item.packageName != null)
            Text(
              item.packageName!,
              key: Key('request_package_${item.id}'),
              textDirection: ownDirection(item.packageName!),
              style: body(palette.textPrimary)
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          if (item.status == RequestStatus.checking &&
              item.checkingNote != null)
            Text(
              l10n.reqCheckingNote(item.checkingNote!),
              key: Key('request_note_${item.id}'),
              style: body(palette.textPrimary),
            ),
          if (item.status == RequestStatus.declined &&
              item.declineReason != null)
            Text(
              l10n.reqDeclineReason(item.declineReason!),
              key: Key('request_decline_${item.id}'),
              style: body(palette.textPrimary),
            ),
          if (item.waitingForDesk)
            Text(
              l10n.reqWaitingDesk,
              key: Key('request_waiting_${item.id}'),
              style: body(palette.textSecondary),
            ),
          if (item.couldNotApply)
            Text(
              requestFailText(l10n, item.fail ?? RequestFail.other),
              key: Key('request_fail_${item.id}'),
              style: body(palette.textPrimary),
            ),
          if (item.canCancel) ...[
            SizedBox(height: AppDimens.xs),
            AppSecondaryButton(
              key: Key('request_cancel_${item.id}'),
              compact: true,
              label: l10n.reqCancel,
              onPressed: canCancel && !busy ? onCancel : null,
            ),
          ],
        ],
      ),
    );
  }
}
