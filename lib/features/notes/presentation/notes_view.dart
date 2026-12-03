import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/usecases/note_rules.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/plan_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show Bidi, DateFormat;

/// The notes thread, like your own messages in a chat: newest at the
/// bottom, a header per day, a composer pinned at the bottom
/// (docs/designs/notes.md §5). Data + callbacks only; `NotesPage` wires it.
class NotesView extends StatefulWidget {
  const new({
    required this.title,
    required this.state,
    required this.onRetry,
    required this.onSend,
    required this.onEdit,
    required this.onDelete,
    required this.onCopy,
    required this.now,
    this.names = const {},
    this.exercises = const [],
    this.lockedExerciseId,
    this.autofocus = false,
    this.onOpenExercise,
    super.key,
  });

  final String title;
  final AsyncValue<List<Note>> state;
  final VoidCallback onRetry;

  /// Saves a new note; true when saved (the composer then clears).
  final Future<bool> Function(String text, String? exerciseId) onSend;
  final Future<bool> Function(Note note, String text, String? exerciseId)
  onEdit;

  /// Deletes a note (already confirmed).
  final Future<bool> Function(Note note) onDelete;
  final ValueChanged<Note> onCopy;
  final DateTime Function() now;

  /// Exercise names for the chips, by id.
  final Map<String, LocalizedName> names;

  /// What the link button offers, in order.
  final List<Exercise> exercises;

  /// A thread of one exercise: new notes are linked to it, no link button.
  final String? lockedExerciseId;

  /// Open with the keyboard up (the home button).
  final bool autofocus;
  final ValueChanged<String>? onOpenExercise;

  @override
  State<NotesView> createState() => _NotesViewState();
}

class _NotesViewState extends State<NotesView> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  String? _linked;
  Note? _editing;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _linked = widget.lockedExerciseId;
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || NoteRules.check(_text.text) != null) return;
    setState(() => _busy = true);
    final editing = _editing;
    final saved = editing == null
        ? await widget.onSend(_text.text, _linked)
        : await widget.onEdit(editing, _text.text, _linked);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (saved) {
        _text.clear();
        _editing = null;
        _linked = widget.lockedExerciseId;
      }
    });
    if (saved) _focus.requestFocus();
  }

  void _startEdit(Note note) {
    setState(() {
      _editing = note;
      _linked = note.exerciseId;
      _text
        ..text = note.body
        ..selection = TextSelection.collapsed(offset: note.body.length);
    });
    _focus.requestFocus();
  }

  void _cancelEdit() => setState(() {
    _editing = null;
    _linked = widget.lockedExerciseId;
    _text.clear();
  });

  Future<void> _pickExercise() async {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final picked = await showAppSheet<String>(
      context: context,
      builder: (sheet) => SingleChildScrollView(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppDimens.md,
          0,
          AppDimens.md,
          AppDimens.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.sm2,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.notesPickExercise,
                style: AppTextStyles.title.copyWith(
                  color: sheet.palette.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            AppMenuCard(
              rows: [
                for (final e in widget.exercises)
                  AppMenuRow(
                    key: Key('note_link_${e.id}'),
                    icon: AdaptiveIcons.link(sheet),
                    label: e.name.of(lang),
                    chevron: false,
                    trailing: e.id == _linked
                        ? Icon(
                            AdaptiveIcons.check(sheet),
                            color: Theme.of(sheet).colorScheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(sheet).pop(e.id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _linked = picked);
  }

  Future<void> _actions(Note note) async {
    final l10n = context.l10n;
    final action = await showAppSheet<_NoteAction>(
      context: context,
      builder: (sheet) => Padding(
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
            AppMenuCard(
              rows: [
                AppMenuRow(
                  key: const Key('note_action_copy'),
                  icon: AdaptiveIcons.copy(sheet),
                  label: l10n.notesCopy,
                  chevron: false,
                  onTap: () => Navigator.of(sheet).pop(_NoteAction.copy),
                ),
                AppMenuRow(
                  key: const Key('note_action_edit'),
                  icon: AdaptiveIcons.edit(sheet),
                  label: l10n.notesEdit,
                  chevron: false,
                  onTap: () => Navigator.of(sheet).pop(_NoteAction.edit),
                ),
              ],
            ),
            AppMenuCard(
              rows: [
                AppMenuRow(
                  key: const Key('note_action_delete'),
                  icon: AdaptiveIcons.delete(sheet),
                  label: l10n.notesDelete,
                  danger: true,
                  chevron: false,
                  onTap: () => Navigator.of(sheet).pop(_NoteAction.delete),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case _NoteAction.copy:
        widget.onCopy(note);
      case _NoteAction.edit:
        _startEdit(note);
      case _NoteAction.delete:
        final sure = await showPlanDeleteSheet(
          context,
          title: l10n.notesDeleteTitle,
          body: l10n.notesDeleteBody,
          confirmLabel: l10n.notesDelete,
        );
        if (sure) {
          if (_editing?.id == note.id) _cancelEdit();
          await widget.onDelete(note);
        }
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = widget.state;
    return AppScaffold(
      title: widget.title,
      padBottom: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: switch (state) {
              AsyncData(:final value) when value.isEmpty => EmptyView(
                icon: AdaptiveIcons.note(context),
                message: l10n.notesEmpty,
              ),
              AsyncData(:final value) => _Thread(
                notes: value,
                now: widget.now(),
                names: widget.names,
                onLongPress: (n) => unawaited(_actions(n)),
                onOpenExercise: widget.onOpenExercise,
              ),
              AsyncError(:final error) => ErrorView(
                failure: error is AppFailure ? error : UnknownFailure(error),
                onRetry: widget.onRetry,
              ),
              _ => const LoadingView(),
            },
          ),
          if (state is AsyncData<List<Note>>)
            _Composer(
              controller: _text,
              focus: _focus,
              autofocus: widget.autofocus,
              busy: _busy,
              editing: _editing != null,
              linkedName: _linked == null
                  ? null
                  : widget.names[_linked]?.of(
                      Localizations.localeOf(context).languageCode,
                    ),
              canLink:
                  widget.lockedExerciseId == null &&
                  widget.exercises.isNotEmpty,
              onLink: () => unawaited(_pickExercise()),
              onUnlink: widget.lockedExerciseId == null
                  ? () => setState(() => _linked = null)
                  : null,
              onCancelEdit: _cancelEdit,
              onSend: () => unawaited(_submit()),
            ),
        ],
      ),
    );
  }
}

enum _NoteAction { copy, edit, delete }

/// Newest at the bottom; a header above each day's first note. Built as it
/// scrolls (reversed), so a long history stays cheap.
class _Thread extends StatelessWidget {
  const new({
    required this.notes,
    required this.now,
    required this.names,
    required this.onLongPress,
    this.onOpenExercise,
  });

  /// Oldest first.
  final List<Note> notes;
  final DateTime now;
  final Map<String, LocalizedName> names;
  final ValueChanged<Note> onLongPress;
  final ValueChanged<String>? onOpenExercise;

  static DateTime _day(DateTime t) {
    final l = t.toLocal();
    return DateTime(l.year, l.month, l.day);
  }

  @override
  Widget build(BuildContext context) {
    // Reversed list: index 0 is the newest note. A header follows (sits
    // above) the oldest note of each day.
    final items = <Object>[];
    for (var i = notes.length - 1; i >= 0; i--) {
      final note = notes[i];
      items.add(note);
      final older = i > 0 ? notes[i - 1] : null;
      if (older == null || _day(older.createdAt) != _day(note.createdAt)) {
        items.add(_day(note.createdAt));
      }
    }
    return ListView.builder(
      key: const Key('notes_thread'),
      reverse: true,
      padding: EdgeInsets.all(AppDimens.md),
      itemCount: items.length,
      itemBuilder: (context, i) => switch (items[i]) {
        final Note n => _Bubble(
          key: Key('note_${n.id}'),
          note: n,
          name: n.exerciseId == null ? null : names[n.exerciseId],
          onLongPress: () => onLongPress(n),
          onOpenExercise: n.exerciseId == null || onOpenExercise == null
              ? null
              : () => onOpenExercise!(n.exerciseId!),
        ),
        final DateTime d => _DayHeader(day: d, now: now),
        _ => const SizedBox.shrink(),
      },
    );
  }
}

class _DayHeader extends StatelessWidget {
  const new({required this.day, required this.now});

  final DateTime day;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final today = DateTime(now.year, now.month, now.day);
    final label = day == today
        ? l10n.progressToday
        : day == today.subtract(const Duration(days: 1))
        ? l10n.notesYesterday
        : ((day.year == today.year
                    ? DateFormat.MMMEd(l10n.localeName)
                    : DateFormat.yMMMEd(l10n.localeName))
                ..useNativeDigits = false)
              .format(day);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: AppDimens.sm),
      child: Center(
        child: Semantics(
          header: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.fillSubtle,
              borderRadius: BorderRadius.circular(AppDimens.radiusMd),
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: AppDimens.sm2,
                vertical: AppDimens.xs,
              ),
              child: Text(
                label,
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One note on the end side, like your own message. Long press for its
/// menu; the exercise chip opens the exercise.
class _Bubble extends StatelessWidget {
  const new({
    required this.note,
    required this.onLongPress,
    this.name,
    this.onOpenExercise,
    super.key,
  });

  final Note note;
  final LocalizedName? name;
  final VoidCallback onLongPress;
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
              hint: l10n.notesBubbleHint,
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
                        _ExerciseChip(name: exercise, onTap: open),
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

class _ExerciseChip extends StatelessWidget {
  const new({required this.name, this.onTap});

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
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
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
class _Composer extends StatelessWidget {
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
