import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/presentation/message_format.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/coach_profile_cards.dart'
    show CoachConfirmSheet;
import 'package:gym_tracker/features/gym/presentation/widgets/message_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The thread with a coach: bubbles (mine at the end, the coach's at the
/// start, newest at the bottom), older messages on request at the top, the
/// field pinned at the bottom. Pure UI: [data] and callbacks.
///
/// With no field ([ThreadData.canSend] false) a banner says why: the coach
/// paused messages, or the person left and this is the read-only window.
class CoachMessagesView extends StatelessWidget {
  const new({
    required this.coachName,
    required this.data,
    required this.now,
    required this.onSend,
    required this.onRetry,
    required this.onRefresh,
    required this.onLoadOlder,
    required this.onRetryMessage,
    required this.onDiscardMessage,
    required this.onDelete,
    required this.onReport,
    this.ended = false,
    this.readOnlyUntil,
    super.key,
  });

  final String coachName;
  final AsyncValue<ThreadData> data;

  /// The phone's clock: "24 hours" for deleting, and the times shown.
  final DateTime now;

  /// The membership ended: the thread is read-only (no field).
  final bool ended;

  /// The last day this thread can be read (left + 30 days), when known.
  final DateTime? readOnlyUntil;

  /// Takes the text; true when it was taken (the field is cleared then).
  final Future<bool> Function(String text) onSend;
  final VoidCallback onRetry;
  final Future<void> Function() onRefresh;
  final VoidCallback onLoadOlder;
  final ValueChanged<OutboxMessage> onRetryMessage;
  final ValueChanged<OutboxMessage> onDiscardMessage;

  /// Run after the person confirmed.
  final ValueChanged<CoachMessage> onDelete;

  /// Run with the reason (and note) the person picked.
  final void Function(CoachMessage message, ReportReason reason, String? note)
  onReport;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final value = data.value;
    return AppScaffold(
      title: l10n.coachWorkspaceName(coachName),
      padBottom: false,
      body: value != null
          ? _thread(context, value)
          : switch (data) {
              AsyncError(:final error) => ErrorView(
                failure: AppFailure.from(error),
                onRetry: onRetry,
              ),
              _ => const LoadingView(),
            },
    );
  }

  Widget _thread(BuildContext context, ThreadData thread) {
    final l10n = context.l10n;
    final palette = context.palette;
    // Newest first, because the list runs from the bottom up: the waiting
    // messages are the newest, then what the server has.
    final newestMine = thread.messages
        .where((m) => m.mine && !m.deleted)
        .firstOrNull;
    final readAt = thread.otherReadAt;
    final seenId =
        newestMine != null &&
            readAt != null &&
            !readAt.isBefore(newestMine.createdAt)
        ? newestMine.id
        : null;
    final entries = <Widget>[
      for (final m in thread.outbox.reversed)
        OutboxBubble(
          key: Key('outbox_${m.clientId}'),
          message: m,
          now: now,
          onRetry: () => onRetryMessage(m),
          onDiscard: () => _askDiscard(context, m),
        ),
      for (final m in thread.messages)
        MessageBubble(
          key: Key('message_${m.id}'),
          message: m,
          now: now,
          seen: m.id == seenId,
          onDelete: m.canDeleteAt(now) ? () => _askDelete(context, m) : null,
          onReport: m.fromCoach && !m.deleted
              ? () => _askReport(context, m)
              : null,
        ),
    ];
    final older = thread.more
        ? Center(
            child: thread.loadingOlder
                ? const LoadingView(size: LoadingSize.inline)
                : TextButton(
                    key: const Key('messages_load_older'),
                    onPressed: onLoadOlder,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(
                        AppDimens.minTouchTarget,
                        AppDimens.minTouchTarget,
                      ),
                    ),
                    child: Text(l10n.messagesLoadOlder),
                  ),
          )
        : null;
    final Widget list = thread.isEmpty
        ? AppRefreshable(
            onRefresh: onRefresh,
            fill: true,
            child: EmptyView(
              key: const Key('messages_empty'),
              icon: AdaptiveIcons.chat(context),
              message: l10n.messagesEmpty,
            ),
          )
        : ListView.builder(
            reverse: true,
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: AppDimens.md,
              vertical: AppDimens.sm,
            ),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: entries.length + (older == null ? 0 : 1),
            itemBuilder: (context, i) =>
                i < entries.length ? entries[i] : older!,
          );
    final banner = _banner(context, thread);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: list),
        if (banner != null)
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.all(AppDimens.md),
              child: Semantics(liveRegion: true, child: banner),
            ),
          )
        else
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: palette.fillSubtle)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  AppDimens.md,
                  AppDimens.sm,
                  AppDimens.md,
                  AppDimens.sm,
                ),
                child: MessageComposer(onSend: onSend),
              ),
            ),
          ),
      ],
    );
  }

  /// What stands in the field's place, or null when the field shows.
  Widget? _banner(BuildContext context, ThreadData thread) {
    final l10n = context.l10n;
    if (ended) {
      final until = readOnlyUntil;
      return AppBanner(
        key: const Key('messages_ended'),
        icon: AdaptiveIcons.needsDesk(context),
        text: until == null
            ? l10n.messagesEndedBannerNoDate
            : l10n.messagesEndedBanner(MessageFormat.day(l10n, until)),
      );
    }
    if (!thread.canSend) {
      return AppBanner(
        key: const Key('messages_muted'),
        icon: AdaptiveIcons.needsDesk(context),
        text: l10n.messagesMutedBanner,
      );
    }
    return null;
  }

  Future<void> _askDelete(BuildContext context, CoachMessage message) async {
    final l10n = context.l10n;
    final yes = await _confirmDelete(context, l10n);
    if (yes) onDelete(message);
  }

  Future<void> _askDiscard(BuildContext context, OutboxMessage message) async {
    final l10n = context.l10n;
    final yes = await _confirmDelete(context, l10n);
    if (yes) onDiscardMessage(message);
  }

  Future<bool> _confirmDelete(
    BuildContext context,
    AppLocalizations l10n,
  ) async {
    final answer = await showAppSheet<bool>(
      context: context,
      builder: (sheet) => CoachConfirmSheet(
        title: l10n.messagesDeleteTitle,
        body: l10n.messagesDeleteBody,
        confirmKey: const Key('message_delete_confirm'),
        confirmLabel: l10n.messagesDelete,
        stayKey: const Key('message_delete_keep'),
        stayLabel: l10n.messagesDeleteKeep,
      ),
    );
    return answer ?? false;
  }

  Future<void> _askReport(BuildContext context, CoachMessage message) async {
    final picked = await showAppSheet<(ReportReason, String?)>(
      context: context,
      builder: (sheet) => const ReportSheet(),
    );
    if (picked != null) onReport(message, picked.$1, picked.$2);
  }
}
