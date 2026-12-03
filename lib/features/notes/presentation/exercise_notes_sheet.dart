import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/usecases/note_rules.dart';
import 'package:gym_tracker/features/notes/presentation/notes_controller.dart';
import 'package:gym_tracker/features/notes/presentation/widgets/note_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// One exercise's notes in a sheet (docs/designs/notes.md §5): the last
/// [ExerciseNotesSheet.shown], newest at the bottom, and a composer already
/// linked to the exercise (and the day, during a workout). "See all" opens
/// the exercise's whole thread.
Future<void> showExerciseNotesSheet(
  BuildContext context, {
  required String exerciseId,
  required String title,
  required NoteSource source,
  String? dayId,
  VoidCallback? onSeeAll,
}) => showAppSheet<void>(
  context: context,
  builder: (sheet) => ExerciseNotesSheet(
    exerciseId: exerciseId,
    title: title,
    source: source,
    dayId: dayId,
    onSeeAll: onSeeAll == null
        ? null
        : () {
            Navigator.of(sheet).pop();
            onSeeAll();
          },
  ),
);

class ExerciseNotesSheet extends ConsumerStatefulWidget {
  const new({
    required this.exerciseId,
    required this.title,
    required this.source,
    this.dayId,
    this.onSeeAll,
    super.key,
  });

  /// How many notes the sheet shows; the rest are one tap away.
  static const shown = 20;

  final String exerciseId;
  final String title;
  final NoteSource source;
  final String? dayId;
  final VoidCallback? onSeeAll;

  @override
  ConsumerState<ExerciseNotesSheet> createState() => _ExerciseNotesSheetState();
}

class _ExerciseNotesSheetState extends ConsumerState<ExerciseNotesSheet> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  AppFailure? _failure;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy || NoteRules.check(_text.text) != null) return;
    setState(() => _busy = true);
    final result = await ref
        .read(notesControllerProvider(widget.exerciseId).notifier)
        .add(_text.text, source: widget.source, dayId: widget.dayId);
    if (!mounted) return;
    setState(() {
      _busy = false;
      switch (result) {
        case Success():
          _failure = null;
          _text.clear();
        case Failed(:final failure):
          _failure = failure;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final state = ref.watch(notesControllerProvider(widget.exerciseId));
    final failure = _failure;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.md),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    widget.title,
                    style: AppTextStyles.title.copyWith(
                      color: palette.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (widget.onSeeAll != null)
                TextButton(
                  key: const Key('notes_sheet_see_all'),
                  onPressed: widget.onSeeAll,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(
                      AppDimens.minTouchTarget,
                      AppDimens.minTouchTarget,
                    ),
                  ),
                  child: Text(l10n.notesSeeAll),
                ),
            ],
          ),
        ),
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.45,
            ),
            child: switch (state) {
              AsyncData(:final value) when value.isEmpty => Padding(
                padding: EdgeInsets.all(AppDimens.md),
                child: Text(
                  l10n.notesNoneForExercise,
                  key: const Key('notes_sheet_empty'),
                  style: AppTextStyles.body.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ),
              AsyncData(:final value) => _Recent(
                notes: value.length > ExerciseNotesSheet.shown
                    ? value.sublist(value.length - ExerciseNotesSheet.shown)
                    : value,
              ),
              AsyncError(:final error) => Padding(
                padding: EdgeInsets.all(AppDimens.md),
                child: Text(
                  (error is AppFailure ? error : UnknownFailure(error)).message(
                    l10n,
                  ),
                  style: AppTextStyles.body.copyWith(color: palette.error),
                ),
              ),
              _ => const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator.adaptive()),
              ),
            },
          ),
        ),
        if (failure != null)
          Padding(
            padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.md),
            child: Text(
              failure is ValidationFailure
                  ? l10n.notesSaveFailed
                  : failure.message(l10n),
              key: const Key('notes_sheet_error'),
              style: AppTextStyles.caption.copyWith(color: palette.error),
            ),
          ),
        if (state is AsyncData<List<Note>>)
          NoteComposer(
            controller: _text,
            focus: _focus,
            autofocus: false,
            busy: _busy,
            editing: false,
            canLink: false,
            onLink: () {},
            onCancelEdit: () {},
            onSend: () => unawaited(_send()),
          ),
      ],
    );
  }
}

/// The latest notes, oldest first, newest at the bottom (like the thread).
class _Recent extends StatelessWidget {
  const new({required this.notes});

  final List<Note> notes;

  @override
  Widget build(BuildContext context) => ListView.builder(
    key: const Key('notes_sheet_list'),
    reverse: true,
    shrinkWrap: true,
    padding: EdgeInsets.all(AppDimens.md),
    itemCount: notes.length,
    itemBuilder: (context, i) {
      final note = notes[notes.length - 1 - i];
      return NoteBubble(
        key: Key('note_${note.id}'),
        // Editing and deleting live in the full thread ("See all").
        note: note,
      );
    },
  );
}
