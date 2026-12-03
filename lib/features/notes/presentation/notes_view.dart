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
import 'package:gym_tracker/features/notes/presentation/widgets/note_widgets.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/plan_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show DateFormat;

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
            NoteComposer(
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
        final Note n => NoteBubble(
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
