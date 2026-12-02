import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/notes/domain/usecases/note_rules.dart';
import 'package:gym_tracker/features/notes/presentation/notes_controller.dart';
import 'package:gym_tracker/features/notes/presentation/notes_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/notes[?exercise=<id>][&compose=1]`: every note, or one exercise's.
/// Both query values are untrusted: a bad exercise id shows the whole
/// thread, `compose=1` only opens the keyboard.
class NotesPage extends ConsumerStatefulWidget {
  const new({this.exerciseId, this.compose = false, super.key});

  /// The page for a link's query values.
  factory fromQuery(Map<String, String> query) => NotesPage(
    exerciseId: NoteRules.isId(query['exercise']) ? query['exercise'] : null,
    compose: query['compose'] == '1',
  );

  final String? exerciseId;
  final bool compose;

  @override
  ConsumerState<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends ConsumerState<NotesPage> {
  @override
  void initState() {
    super.initState();
    unawaited(
      Analytics.capture('notes_opened', {
        'source': widget.compose ? 'home' : 'link',
      }),
    );
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// True when saved; otherwise says why and keeps the text.
  bool _done<T>(Result<T> result) {
    if (result case Failed(:final failure) when mounted) {
      _say(
        failure is ValidationFailure
            ? context.l10n.notesSaveFailed
            : failure.message(context.l10n),
      );
    }
    return result is Success<T>;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final id = widget.exerciseId;
    final provider = notesControllerProvider(id);
    final controller = ref.read(provider.notifier);
    final names = ref.watch(noteExerciseNamesProvider);
    return NotesView(
      title: id == null
          ? l10n.notesTitle
          : names[id]?.of(lang) ?? l10n.notesTitle,
      state: ref.watch(provider),
      names: names,
      exercises: ref.watch(noteExercisesProvider).value ?? const [],
      lockedExerciseId: id,
      autofocus: widget.compose,
      now: ref.read(clockProvider),
      onRetry: () => unawaited(controller.retry()),
      onSend: (text, exerciseId) async => _done(
        await controller.add(
          text,
          exerciseId: exerciseId,
          source: widget.compose ? NoteSource.home : NoteSource.link,
        ),
      ),
      onEdit: (note, text, exerciseId) async =>
          _done(await controller.edit(note, text, exerciseId: exerciseId)),
      onDelete: (note) async => _done(await controller.delete(note)),
      onCopy: (note) {
        unawaited(Clipboard.setData(ClipboardData(text: note.body)));
        _say(l10n.notesCopied);
      },
      onOpenExercise: (exerciseId) =>
          unawaited(context.push<void>(AppRoutes.exerciseHistory(exerciseId))),
    );
  }
}
