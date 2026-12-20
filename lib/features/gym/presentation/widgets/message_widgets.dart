import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/presentation/message_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// One message of the thread: a bubble at the end (mine) or at the start (the
/// coach's) with its time under it. Plain text only: no link is ever made
/// clickable. Each text takes the direction of its own first letter, so an
/// English line in an Arabic thread (and the other way round) reads right.
///
/// A long press (and a screen reader action) opens what can be done with it:
/// [onDelete] on my own recent message, [onReport] on the coach's.
class MessageBubble extends StatelessWidget {
  const new({
    required this.message,
    required this.now,
    this.seen = false,
    this.onDelete,
    this.onReport,
    super.key,
  });

  final CoachMessage message;
  final DateTime now;

  /// The coach read the thread after this message (shown on my newest).
  final bool seen;
  final VoidCallback? onDelete;
  final VoidCallback? onReport;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final mine = message.mine;
    final body = message.body;
    final deleted = message.deleted || body == null;
    final text = deleted ? l10n.messagesDeleted : body;
    final fill = deleted
        ? palette.fillSubtle
        : mine
        ? palette.brand
        : palette.fillSubtle;
    final ink = deleted
        ? palette.textSecondary
        : mine
        ? palette.onBrand
        : palette.textPrimary;
    final action = deleted ? null : (mine ? onDelete : onReport);
    final actionLabel = mine ? l10n.messagesDelete : l10n.messagesReport;
    final time = MessageFormat.time(l10n, message.createdAt, now);
    return _Aligned(
      mine: mine,
      child: Semantics(
        container: true,
        label: mine ? l10n.messagesSenderYou : l10n.messagesSenderCoach,
        customSemanticsActions: action == null
            ? null
            : {CustomSemanticsAction(label: actionLabel): action},
        child: Column(
          crossAxisAlignment: mine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onLongPress: action,
              child: _Bubble(
                fill: fill,
                mine: mine,
                child: Text(
                  text,
                  textDirection: deleted
                      ? null
                      : MessageFormat.directionOf(text),
                  style: AppTextStyles.body.copyWith(
                    color: ink,
                    fontStyle: deleted ? FontStyle.italic : null,
                  ),
                ),
              ),
            ),
            _Caption(
              children: [
                Text(time, style: _captionStyle(palette.textSecondary)),
                if (seen)
                  Text(
                    l10n.messagesSeen,
                    key: const Key('messages_seen'),
                    style: _captionStyle(palette.textSecondary),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

TextStyle _captionStyle(Color color) =>
    AppTextStyles.caption.copyWith(color: color);

/// A message that waits in the outbox (a clock) or could not be sent ("Not
/// sent. Tap to retry"). Tap on a failed one tries again; a long press on it
/// offers to remove it ([onDiscard]).
class OutboxBubble extends StatelessWidget {
  const new({
    required this.message,
    required this.now,
    required this.onRetry,
    required this.onDiscard,
    super.key,
  });

  final OutboxMessage message;
  final DateTime now;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final failed = message.failed;
    final body = message.body;
    return _Aligned(
      mine: true,
      child: Semantics(
        container: true,
        label: l10n.messagesSenderYou,
        customSemanticsActions: {
          if (failed) CustomSemanticsAction(label: l10n.retry): onRetry,
          if (failed)
            CustomSemanticsAction(label: l10n.messagesDelete): onDiscard,
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: failed ? onRetry : null,
              onLongPress: failed ? onDiscard : null,
              child: _Bubble(
                fill: failed
                    ? palette.error.withValues(alpha: 0.18)
                    : palette.brand.withValues(alpha: 0.75),
                mine: true,
                child: Text(
                  body,
                  textDirection: MessageFormat.directionOf(body),
                  style: AppTextStyles.body.copyWith(
                    color: failed ? palette.textPrimary : palette.onBrand,
                  ),
                ),
              ),
            ),
            _Caption(
              children: [
                if (failed)
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: AppDimens.minTouchTarget,
                      ),
                      child: Center(
                        child: Text(
                          l10n.messagesNotSent,
                          key: const Key('messages_not_sent'),
                          style: _captionStyle(palette.error)
                              .copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  )
                else ...[
                  Icon(
                    AdaptiveIcons.clock(context),
                    key: const Key('messages_pending'),
                    size: AppDimens.scaled(14),
                    color: palette.textSecondary,
                    semanticLabel: l10n.messagesPending,
                  ),
                  Text(
                    MessageFormat.time(l10n, message.createdAt, now),
                    style: _captionStyle(palette.textSecondary),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Puts a bubble at the end (mine) or the start edge, never wider than most
/// of the row.
class _Aligned extends StatelessWidget {
  const new({required this.mine, required this.child});

  final bool mine;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: mine
        ? AlignmentDirectional.centerEnd
        : AlignmentDirectional.centerStart,
    child: Padding(
      padding: EdgeInsetsDirectional.only(
        top: AppDimens.xs,
        bottom: AppDimens.xs,
        start: mine ? AppDimens.xl : 0,
        end: mine ? 0 : AppDimens.xl,
      ),
      child: child,
    ),
  );
}

class _Bubble extends StatelessWidget {
  const new({required this.fill, required this.mine, required this.child});

  final Color fill;
  final bool mine;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final big = Radius.circular(AppDimens.radiusLg);
    final small = Radius.circular(AppDimens.radiusSm);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppDimens.minTouchTarget),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadiusDirectional.only(
            topStart: big,
            topEnd: big,
            bottomStart: mine ? big : small,
            bottomEnd: mine ? small : big,
          ),
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.symmetric(
            horizontal: AppDimens.sm2,
            vertical: AppDimens.sm,
          ),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            heightFactor: 1,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const new({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(
      top: AppDimens.xs,
      start: AppDimens.xs,
      end: AppDimens.xs,
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: AppDimens.sm,
      children: children,
    ),
  );
}

/// The field and the Send button at the bottom of the thread. Several lines;
/// the counter shows only near the end of the 2000 characters; Send is off
/// while the text is empty or the server would refuse it.
class MessageComposer extends StatefulWidget {
  const new({required this.onSend, super.key});

  /// Takes the text; true when it was taken (the field is cleared then).
  final Future<bool> Function(String text) onSend;

  @override
  State<MessageComposer> createState() => _MessageComposerState();
}

class _MessageComposerState extends State<MessageComposer> {
  final _controller = TextEditingController();
  var _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final cleaned = MessageText.clean(_controller.text);
    if (_sending || !MessageText.isValid(cleaned)) return;
    setState(() => _sending = true);
    final taken = await widget.onSend(cleaned);
    if (!mounted) return;
    if (taken) _controller.clear();
    setState(() => _sending = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _controller,
      builder: (context, value, _) {
        final cleaned = MessageText.clean(value.text);
        final length = value.text.runes.length;
        final tooLong = length > MessageText.maxLength;
        final invalid = cleaned.isNotEmpty && !MessageText.isValid(cleaned);
        final canSend = !_sending && MessageText.isValid(cleaned);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (invalid || length >= MessageText.counterFrom)
              Padding(
                padding: EdgeInsetsDirectional.only(bottom: AppDimens.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: invalid
                          ? Text(
                              l10n.messagesTextInvalid,
                              key: const Key('messages_text_invalid'),
                              style: _captionStyle(palette.error)
                                  .copyWith(fontWeight: FontWeight.w700),
                            )
                          : const SizedBox.shrink(),
                    ),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        '$length/${MessageText.maxLength}',
                        key: const Key('messages_counter'),
                        style: _captionStyle(
                          tooLong ? palette.error : palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: AppDimens.sm,
              children: [
                Expanded(
                  child: Semantics(
                    textField: true,
                    label: l10n.messagesComposerHint,
                    child: TextField(
                      key: const Key('messages_composer'),
                      controller: _controller,
                      minLines: 1,
                      maxLines: 5,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      textDirection: cleaned.isEmpty
                          ? null
                          : MessageFormat.directionOf(cleaned),
                      style: AppTextStyles.body.copyWith(
                        color: palette.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: l10n.messagesComposerHint,
                        hintStyle: AppTextStyles.body.copyWith(
                          color: palette.textSecondary,
                        ),
                        filled: true,
                        fillColor: palette.fillSubtle,
                        constraints: const BoxConstraints(
                          minHeight: AppDimens.minTouchTarget,
                        ),
                        contentPadding: EdgeInsetsDirectional.symmetric(
                          horizontal: AppDimens.md,
                          vertical: AppDimens.sm2,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            AppDimens.radiusLg,
                          ),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            AppDimens.radiusLg,
                          ),
                          borderSide: BorderSide(
                            color: invalid ? palette.error : palette.fillSubtle,
                            width: invalid ? 2 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _SendButton(
                  key: const Key('messages_send'),
                  label: l10n.messagesSend,
                  icon: AdaptiveIcons.send(context),
                  onPressed: canSend ? _send : null,
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _SendButton extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    required this.onPressed,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final press = onPressed;
    if (press != null) {
      return AppIconButton(icon: icon, tooltip: label, onPressed: press);
    }
    // Off: dimmed, not pressable, read as a disabled button.
    return Semantics(
      button: true,
      enabled: false,
      label: label,
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: Opacity(
            opacity: 0.4,
            child: AppIconButton(icon: icon, tooltip: label, onPressed: () {}),
          ),
        ),
      ),
    );
  }
}

/// The sheet of "Report message": a reason, an optional note, Send. Pops
/// `(reason, note)`; the caller sends it.
class ReportSheet extends StatefulWidget {
  const new({super.key});

  @override
  State<ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<ReportSheet> {
  final _note = TextEditingController();
  ReportReason? _reason;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  String _label(AppLocalizations l10n, ReportReason reason) => switch (reason) {
    ReportReason.spam => l10n.messagesReportSpam,
    ReportReason.abuse => l10n.messagesReportAbuse,
    ReportReason.sexual => l10n.messagesReportSexual,
    ReportReason.danger => l10n.messagesReportDanger,
    ReportReason.other => l10n.messagesReportOther,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _note,
      builder: (context, value, _) {
        final cleaned = MessageText.clean(value.text);
        final noteBad = cleaned.isNotEmpty && !MessageText.isValidNote(cleaned);
        final reason = _reason;
        return SingleChildScrollView(
          padding: EdgeInsetsDirectional.fromSTEB(
            AppDimens.md,
            0,
            AppDimens.md,
            AppDimens.lg + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppDimens.sm,
            children: [
              Semantics(
                header: true,
                child: Text(
                  l10n.messagesReportTitle,
                  style: AppTextStyles.title.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              for (final r in ReportReason.values)
                AppListRow(
                  key: Key('report_reason_${r.name}'),
                  leading: AppRadioMark(selected: r == reason),
                  title: _label(l10n, r),
                  selected: r == reason,
                  divider: false,
                  onTap: () => setState(() => _reason = r),
                ),
              AppTextField(
                key: const Key('report_note'),
                label: l10n.messagesReportNote,
                controller: _note,
                maxLength: MessageText.maxNote,
                minLines: 2,
                maxLines: 4,
                textDirection: cleaned.isEmpty
                    ? null
                    : MessageFormat.directionOf(cleaned),
                error: noteBad ? l10n.messagesReportNoteInvalid : null,
              ),
              AppPrimaryButton(
                key: const Key('report_send'),
                label: l10n.messagesReportSend,
                onPressed: reason == null || noteBad
                    ? null
                    : () =>
                          Navigator.of(context)
                              .pop((reason, cleaned.isEmpty ? null : cleaned)),
              ),
            ],
          ),
        );
      },
    );
  }
}
