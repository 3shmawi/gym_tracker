import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_format.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/gym_labels.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/workspace_tile.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Profile → "My coaches": the join requests still waiting for a coach, each
/// with Cancel request. Shows nothing when there are none (and none loading
/// or failed). Pure UI.
class MyCoachesCard extends StatelessWidget {
  const new({
    required this.requests,
    required this.onCancel,
    required this.onRetry,
    super.key,
  });

  final AsyncValue<List<CoachJoinRequest>> requests;

  /// Runs after the person confirmed.
  final ValueChanged<CoachJoinRequest> onCancel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final pending = [
      for (final r in requests.value ?? const <CoachJoinRequest>[])
        if (r.isPending) r,
    ];
    final Widget body;
    switch (requests) {
      case AsyncLoading() when pending.isEmpty:
        body = const _BusyRow(key: Key('my_coaches_loading'));
      case AsyncError(:final error) when pending.isEmpty:
        body = _ErrorRow(
          key: const Key('my_coaches_error'),
          failure: AppFailure.from(error),
          onRetry: onRetry,
        );
      default:
        if (pending.isEmpty) return const SizedBox.shrink();
        body = Column(
          children: [
            for (final (i, r) in pending.indexed)
              _RequestRow(
                request: r,
                last: i == pending.length - 1,
                onCancel: () async {
                  final yes = await askCancelCoachRequest(context, r);
                  if (yes) onCancel(r);
                },
              ),
          ],
        );
    }
    return Column(
      key: const Key('my_coaches'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(container: true, child: AppSectionLabel(l10n.myCoachesTitle)),
        SizedBox(height: AppDimens.sm),
        AppCard(child: body),
        SizedBox(height: AppDimens.sm2),
      ],
    );
  }
}

class _RequestRow extends StatelessWidget {
  const new({
    required this.request,
    required this.last,
    required this.onCancel,
  });

  final CoachJoinRequest request;
  final bool last;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppListRow(
          key: Key('coach_request_${request.id}'),
          leading: AppLogoTile(initials: request.initials),
          title: l10n.coachWorkspaceName(request.coachName),
          detail: l10n.coachRequestWaiting,
          divider: false,
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: Key('coach_request_cancel_${request.id}'),
            onPressed: onCancel,
            style: TextButton.styleFrom(
              foregroundColor: palette.error,
              minimumSize: Size(AppDimens.targetLog, AppDimens.targetLog),
            ),
            child: Text(l10n.coachRequestCancel),
          ),
        ),
        if (!last) Divider(height: 1, color: palette.fillSubtle),
      ],
    );
  }
}

/// "Cancel your request?" Returns true when the person confirms.
Future<bool> askCancelCoachRequest(
  BuildContext context,
  CoachJoinRequest request,
) async {
  final l10n = context.l10n;
  final answer = await showAppSheet<bool>(
    context: context,
    builder: (sheet) => CoachConfirmSheet(
      title: l10n.coachRequestCancelTitle,
      body: l10n.coachRequestCancelBody(request.coachName),
      confirmKey: const Key('coach_request_cancel_confirm'),
      confirmLabel: l10n.coachRequestCancelConfirm,
      stayKey: const Key('coach_request_cancel_keep'),
      stayLabel: l10n.coachRequestKeep,
    ),
  );
  return answer ?? false;
}

/// "Leave coach {name}?" Returns true when the person confirms.
Future<bool> askLeaveCoach(BuildContext context, Membership coach) async {
  final l10n = context.l10n;
  final answer = await showAppSheet<bool>(
    context: context,
    builder: (sheet) => CoachConfirmSheet(
      title: l10n.coachLeaveTitle(coach.gym.name),
      body: l10n.coachLeaveBody,
      confirmKey: const Key('coach_leave_confirm'),
      confirmLabel: l10n.coachLeave,
      stayKey: const Key('coach_leave_stay'),
      stayLabel: l10n.coachLeaveStay,
    ),
  );
  return answer ?? false;
}

/// A question with a safe answer (the primary button) and a destructive one.
class CoachConfirmSheet extends StatelessWidget {
  const new({
    required this.title,
    required this.body,
    required this.confirmKey,
    required this.confirmLabel,
    required this.stayKey,
    required this.stayLabel,
    super.key,
  });

  final String title;
  final String body;
  final Key confirmKey;
  final String confirmLabel;
  final Key stayKey;
  final String stayLabel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        0,
        AppDimens.md,
        AppDimens.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: AppTextStyles.title.copyWith(
                color: palette.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            body,
            style: AppTextStyles.body.copyWith(
              color: palette.textSecondary,
              height: 1.6,
            ),
          ),
          AppPrimaryButton(
            key: stayKey,
            label: stayLabel,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          AppDangerButton(
            key: confirmKey,
            style: AppDangerStyle.outlined,
            label: confirmLabel,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
  }
}

/// Profile → the coach card, while the active workspace is a coach's space:
/// the coach, the "share my solo workouts" switch, the phone the coach saved
/// and Leave coach. Pure UI.
class CoachCard extends StatelessWidget {
  const new({
    required this.coach,
    required this.coaching,
    required this.onSharing,
    required this.onLeave,
    required this.onRetry,
    this.logo,
    this.color,
    this.checkin,
    this.onCheckin,
    this.messagesUnread,
    this.onMessages,
    this.coachFee,
    this.now,
    super.key,
  });

  final Membership coach;
  final AsyncValue<CoachingInfo> coaching;

  /// "Weekly check-in" row (the `online_coaching` flag is on): this week's
  /// window. Null hides the row; while it loads or failed the row says
  /// nothing about the week but still opens the screen.
  final AsyncValue<CheckinState>? checkin;
  final VoidCallback? onCheckin;

  /// "Messages" row: the coach's messages not read yet (a badge while there
  /// are some; while it loads or failed there is no badge). Null [onMessages]
  /// hides the row.
  final AsyncValue<int>? messagesUnread;
  final VoidCallback? onMessages;

  /// The one line under the check-in row: "Paid until 15 Jan" or "Due since
  /// 3 days", from the date the coach recorded (a date state only: no
  /// amount, no way to pay). Nothing while it loads, failed or the coach
  /// recorded no date; null (the flag is off) hides it.
  final AsyncValue<CoachFeeStatus?>? coachFee;

  /// The phone's clock, to tell before, inside and after the window.
  final DateTime? now;

  /// null disables the switch (while it is being saved).
  final ValueChanged<bool>? onSharing;

  /// Runs after the person confirmed.
  final VoidCallback onLeave;
  final VoidCallback onRetry;
  final ImageProvider? logo;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final info = coaching.value;
    return Column(
      key: const Key('coach_card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(container: true, child: AppSectionLabel(l10n.coachCardTitle)),
        SizedBox(height: AppDimens.sm),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppListRow(
                key: const Key('coach_card_header'),
                leading: WorkspaceTile(
                  gym: coach.gym,
                  colorIndex: 0,
                  image: logo,
                  brandColor: color,
                ),
                title: workspaceTitle(l10n, coach.gym),
                divider: false,
              ),
              if (checkin != null)
                _CheckinRow(
                  checkin: checkin!,
                  now: now ?? DateTime.now(),
                  onTap: onCheckin,
                ),
              if (coachFee?.value case final fee?)
                _CoachFeeLine(fee: fee, now: now ?? DateTime.now()),
              if (onMessages != null)
                _MessagesRow(
                  unread: messagesUnread?.value ?? 0,
                  onTap: onMessages,
                ),
              switch (coaching) {
                AsyncData(:final value) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppSwitchRow(
                      key: const Key('coach_share_solo'),
                      label: l10n.coachShareSolo,
                      detail: l10n.coachShareSoloNote,
                      value: value.sharing,
                      onChanged: onSharing,
                    ),
                    if (value.contactPhone != null)
                      Padding(
                        padding: EdgeInsetsDirectional.only(
                          top: AppDimens.xs,
                          bottom: AppDimens.sm,
                        ),
                        child: Text(
                          l10n.coachPhoneSaved(value.contactPhone!),
                          key: const Key('coach_phone'),
                          style: AppTextStyles.body.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
                AsyncError(:final error) when info == null => _ErrorRow(
                  key: const Key('coach_card_error'),
                  failure: AppFailure.from(error),
                  onRetry: onRetry,
                ),
                _ => const _BusyRow(key: Key('coach_card_loading')),
              },
              AppDangerButton(
                key: const Key('coach_leave'),
                style: AppDangerStyle.outlined,
                label: l10n.coachLeave,
                onPressed: () async {
                  if (await askLeaveCoach(context, coach)) onLeave();
                },
              ),
            ],
          ),
        ),
        SizedBox(height: AppDimens.sm2),
      ],
    );
  }
}

/// The "Weekly check-in" row of the coach card: what is due, with a badge
/// while it is open and not sent. Opens the check-in screen.
class _CheckinRow extends StatelessWidget {
  const new({required this.checkin, required this.now, required this.onTap});

  final AsyncValue<CheckinState> checkin;
  final DateTime now;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = checkin.value;
    final needsIt =
        state != null &&
        !state.submitted &&
        state.phaseAt(now) == CheckinPhase.open;
    return AppListRow(
      key: const Key('coach_checkin_row'),
      leading: AppOrb(
        icon: state?.submitted ?? false
            ? AdaptiveIcons.check(context)
            : AdaptiveIcons.calendar(context),
        size: 40,
        tone: needsIt ? AppOrbTone.primary : AppOrbTone.muted,
      ),
      title: l10n.checkinCardTitle,
      detail: state == null ? null : CheckinFormat.cardLine(l10n, state, now),
      trailing: needsIt
          ? AppBadge(label: l10n.checkinBadgeOpen, tone: AppTone.fresh)
          : Icon(
              AdaptiveIcons.forward(context),
              textDirection: Directionality.of(context),
              size: AppDimens.iconMd,
              color: context.palette.textSecondary,
            ),
      onTap: onTap,
      divider: false,
    );
  }
}

/// The coach card's date line: "Paid until 15 Jan" or "Due since 3 days".
/// A late date also has the warning colour, never colour alone. Nothing
/// else about money is shown, and nothing here can be tapped.
class _CoachFeeLine extends StatelessWidget {
  const new({required this.fee, required this.now});

  final CoachFeeStatus fee;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final late = fee.phaseAt(now) == CoachFeePhase.due;
    final text = late
        ? l10n.coachFeeDue(fee.daysDueAt(now))
        : l10n.coachFeePaidUntil(CheckinFormat.day(l10n, fee.paidUntil));
    return Semantics(
      key: const Key('coach_fee_status'),
      container: true,
      label: text,
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.xs),
        child: Row(
          spacing: AppDimens.sm2,
          children: [
            SizedBox(
              width: AppDimens.scaled(40),
              child: Icon(
                AdaptiveIcons.calendar(context),
                size: AppDimens.iconMd,
                color: late ? palette.trendDown : palette.textSecondary,
              ),
            ),
            Expanded(
              child: Text(
                text,
                style: AppTextStyles.caption.copyWith(
                  color: late ? palette.trendDown : palette.textSecondary,
                  fontWeight: late ? FontWeight.w700 : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The "Messages" row of the coach card: a badge with the number of unread
/// messages. Opens the thread.
class _MessagesRow extends StatelessWidget {
  const new({required this.unread, required this.onTap});

  final int unread;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Semantics(
      label: unread > 0
          ? l10n.messagesCardSemantics(unread)
          : l10n.messagesCardTitle,
      button: true,
      excludeSemantics: true,
      onTap: onTap,
      child: AppListRow(
        key: const Key('coach_messages_row'),
        leading: AppOrb(
          icon: AdaptiveIcons.chat(context),
          size: 40,
          tone: unread > 0 ? AppOrbTone.primary : AppOrbTone.muted,
        ),
        title: l10n.messagesCardTitle,
        detail: unread > 0 ? null : l10n.messagesCardDetail,
        trailing: unread > 0
            ? AppBadge(
                key: const Key('coach_messages_badge'),
                label: l10n.messagesCardNew(unread),
                tone: AppTone.fresh,
              )
            : Icon(
                AdaptiveIcons.forward(context),
                textDirection: Directionality.of(context),
                size: AppDimens.iconMd,
                color: context.palette.textSecondary,
              ),
        onTap: onTap,
        divider: false,
      ),
    );
  }
}

/// A quiet placeholder where the rows will be (no spinner).
class _BusyRow extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final fill = context.palette.fillSubtle;
    return Semantics(
      label: context.l10n.loading,
      liveRegion: true,
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.sm),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          ),
          child: SizedBox(height: AppDimens.scaled(56), width: double.infinity),
        ),
      ),
    );
  }
}

class _ErrorRow extends StatelessWidget {
  const new({required this.failure, required this.onRetry, super.key});

  final AppFailure failure;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final offline = failure is NetworkFailure || failure is TimeoutFailure;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.sm,
      children: [
        Semantics(
          liveRegion: true,
          child: AppBanner(
            icon: offline
                ? AdaptiveIcons.offline(context)
                : AdaptiveIcons.needsDesk(context),
            tone: offline ? AppBannerTone.warning : AppBannerTone.error,
            text: failure.message(l10n),
          ),
        ),
        AppSecondaryButton(
          key: const Key('coach_retry'),
          label: l10n.retry,
          onPressed: onRetry,
        ),
      ],
    );
  }
}
