import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/usecases/note_rules.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show Bidi, DateFormat;

/// One note on the end side, like your own message. Long press for its
/// menu; the exercise chip opens the exercise.
class NoteBubble extends StatelessWidget {
  const new({
    required this.note,
    this.onLongPress,
    this.name,
    this.onOpenExercise,
    super.key,
  });

  final Note note;
  final LocalizedName? name;

  /// The note's menu (copy, edit, delete); null: none here.
  final VoidCallback? onLongPress;
  final VoidCallback? onOpenExercise;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final time = (DateFormat.jm(
      l10n.localeName,
    )..useNativeDigits = false).format(note.createdAt.toLocal());
    final radius = Radius.circular(AppDimens.radiusMd + 4);
    final exercise = name?.of(lang);
    final open = onOpenExercise;
    return Padding(
      padding: EdgeInsets.only(bottom: AppDimens.sm),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.8,
          ),
          child: Material(
            color: palette.brandTint,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadiusDirectional.only(
                topStart: radius,
                topEnd: radius,
                bottomStart: radius,
                bottomEnd: Radius.circular(AppDimens.xs),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Semantics(
              label: l10n.notesBubbleLabel(time, note.body),
              hint: onLongPress == null ? null : l10n.notesBubbleHint,
              onLongPress: onLongPress,
              excludeSemantics: open == null,
              child: InkWell(
                onLongPress: onLongPress,
                splashColor: palette.brandTint,
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    AppDimens.sm2,
                    AppDimens.sm,
                    AppDimens.sm2,
                    AppDimens.xs + 2,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: AppDimens.xs,
                    children: [
                      if (exercise != null)
                        NoteExerciseChip(name: exercise, onTap: open),
                      ExcludeSemantics(
                        child: Text(
                          note.body,
                          // The note's own direction: an English note in the
                          // Arabic app keeps its punctuation at its end.
                          textDirection: Bidi.detectRtlDirectionality(note.body)
                              ? TextDirection.rtl
                              : TextDirection.ltr,
                          textAlign: TextAlign.start,
                          style: AppTextStyles.body.copyWith(
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: ExcludeSemantics(
                          child: Text(
                            time,
                            style: AppTextStyles.caption.copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class NoteExerciseChip extends StatelessWidget {
  const new({required this.name, this.onTap, super.key});

  final String name;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final primary = Theme.of(context).colorScheme.primary;
    final chip = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: AppDimens.xs,
      children: [
        Icon(
          AdaptiveIcons.link(context),
          size: AppDimens.scaled(16),
          color: primary,
        ),
        Flexible(
          child: Text(
            name,
            style: AppTextStyles.caption.copyWith(
              color: palette.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
    return Semantics(
      button: onTap != null,
      label: context.l10n.notesAbout(name),
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: AppDimens.minTouchTarget,
          ),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            child: chip,
          ),
        ),
      ),
    );
  }
}

/// The bar at the bottom: link, text, send; an "editing" strip and the
/// linked exercise above it.
class NoteComposer extends StatelessWidget {
  const new({
    required this.controller,
    required this.focus,
    required this.autofocus,
    required this.busy,
    required this.editing,
    required this.canLink,
    required this.onLink,
    required this.onCancelEdit,
    required this.onSend,
    super.key,
    this.linkedName,
    this.onUnlink,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool autofocus;
  final bool busy;
  final bool editing;
  final String? linkedName;
  final bool canLink;
  final VoidCallback onLink;
  final VoidCallback? onUnlink;
  final VoidCallback onCancelEdit;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final length = NoteRules.length(NoteRules.clean(controller.text));
    final over = length > NoteRules.maxLength;
    final valid = NoteRules.check(controller.text) == null;
    final linked = linkedName;
    final unlink = onUnlink;
    return Material(
      color: palette.surfaceSolid,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.fillSubtle)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              AppDimens.sm,
              AppDimens.xs,
              AppDimens.sm,
              // The lite scaffold doesn't lift the body over the keyboard;
              // the glass one does (and then this is 0).
              AppDimens.xs + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (editing)
                  Row(
                    children: [
                      Icon(
                        AdaptiveIcons.edit(context),
                        size: AppDimens.scaled(18),
                        color: scheme.primary,
                      ),
                      SizedBox(width: AppDimens.sm),
                      Expanded(
                        child: Text(
                          l10n.notesEditing,
                          style: AppTextStyles.caption.copyWith(
                            color: palette.textSecondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      AppIconButton(
                        key: const Key('note_cancel_edit'),
                        plain: true,
                        icon: AdaptiveIcons.close(context),
                        tooltip: l10n.notesCancelEdit,
                        onPressed: onCancelEdit,
                      ),
                    ],
                  ),
                if (linked != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: InputChip(
                      key: const Key('note_linked_chip'),
                      avatar: Icon(
                        AdaptiveIcons.link(context),
                        size: AppDimens.scaled(16),
                        color: scheme.primary,
                      ),
                      label: Text(linked),
                      labelStyle: AppTextStyles.caption.copyWith(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                      backgroundColor: palette.brandTint,
                      side: BorderSide.none,
                      onDeleted: unlink,
                      deleteButtonTooltipMessage: l10n.notesUnlink,
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (canLink)
                      AppIconButton(
                        key: const Key('note_link_button'),
                        plain: true,
                        icon: AdaptiveIcons.link(context),
                        tooltip: l10n.notesLinkExercise,
                        onPressed: onLink,
                      ),
                    Expanded(
                      child: TextField(
                        key: const Key('note_field'),
                        controller: controller,
                        focusNode: focus,
                        autofocus: autofocus,
                        minLines: 1,
                        maxLines: 6,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        style: AppTextStyles.body.copyWith(
                          color: palette.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: l10n.notesComposerHint,
                          hintStyle: AppTextStyles.body.copyWith(
                            color: palette.textSecondary,
                          ),
                          filled: true,
                          fillColor: palette.fillSubtle,
                          // At least 48 high with one line (tap target).
                          constraints: const BoxConstraints(
                            minHeight: AppDimens.minTouchTarget,
                          ),
                          contentPadding: EdgeInsetsDirectional.symmetric(
                            horizontal: AppDimens.sm2,
                            vertical: AppDimens.sm2,
                          ),
                          counterText: '',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              AppDimens.radiusMd + 8,
                            ),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    // Dimmed while there is nothing valid to send; a tap
                    // then does nothing.
                    Opacity(
                      opacity: valid && !busy ? 1 : 0.4,
                      child: AppIconButton(
                        key: const Key('note_send'),
                        plain: true,
                        icon: AdaptiveIcons.send(context),
                        tooltip: l10n.notesSend,
                        onPressed: valid && !busy ? onSend : () {},
                      ),
                    ),
                  ],
                ),
                if (length > NoteRules.maxLength - 100)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Text(
                      l10n.notesCounter(length, NoteRules.maxLength),
                      key: const Key('note_counter'),
                      style: AppTextStyles.caption.copyWith(
                        color: over ? palette.error : palette.textSecondary,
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

/// An exercise's latest note, quiet (the workout card, the home list): the
/// note icon and the whole text, wrapping (the app never cuts text off).
/// Read the moment it matters: "Seat on 4".
class NoteLine extends StatelessWidget {
  const new({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      label: context.l10n.notesLatestLabel(text),
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppDimens.xs,
        children: [
          Icon(
            AdaptiveIcons.note(context),
            size: AppDimens.scaled(16),
            color: palette.textSecondary,
          ),
          Flexible(
            child: Text(
              // New lines in the note become spaces: it reads as one hint.
              text.replaceAll('\n', ' '),
              textDirection: Bidi.detectRtlDirectionality(text)
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              style: AppTextStyles.caption.copyWith(
                color: palette.textSecondary,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
